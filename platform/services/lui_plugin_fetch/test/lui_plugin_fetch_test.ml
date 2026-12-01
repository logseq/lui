(* Loopback tests for lui_plugin_fetch: a real python HTTP server on
   127.0.0.1 exercises the full JSON service contract — methods,
   arbitrary headers, bodies, redirect following and status codes.

   The Windows CI job provisions Python and runs this suite explicitly.
   Missing WinHTTP or a usable interpreter is a test failure on Windows. *)

module F = Lui_plugin_fetch
module P = Lui_plugin

let check = Alcotest.check
let bool = Alcotest.bool
let int = Alcotest.int
let string = Alcotest.string

(* ---- python server plumbing (same pattern as lui_updater) ---- *)

let free_port () =
  let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Unix.bind sock (Unix.ADDR_INET (Unix.inet_addr_loopback, 0));
  let port =
    match Unix.getsockname sock with
    | Unix.ADDR_INET (_, p) -> p
    | _ -> assert false
  in
  Unix.close sock;
  port

let windows_python () =
  List.find_map
    (fun name ->
      let ic = Unix.open_process_args_in "where.exe" [| "where.exe"; name |] in
      let paths = In_channel.input_lines ic in
      ignore (Unix.close_process_in ic);
      List.find_map (fun path ->
          let path = String.trim path in
          (* Launching the App Installer aliases can open the Store. *)
          let directory = String.lowercase_ascii (Filename.basename (Filename.dirname path)) in
          if path = "" || directory = "windowsapps" then None
          else
            try
              let ic = Unix.open_process_args_in path
                  [| path; "-I"; "-S"; "-c"; "import sys; print(sys.version_info.major)" |] in
              let output = In_channel.input_all ic |> String.trim in
              if Unix.close_process_in ic = Unix.WEXITED 0 && output = "3"
              then Some path else None
            with Unix.Unix_error _ -> None)
        paths)
    ["python.exe"; "python3.exe"]

let python_bin () =
  if Sys.win32 then windows_python ()
  else List.find_map
    (fun name ->
      let ic = Unix.open_process_in ("command -v " ^ name ^ " 2>/dev/null") in
      let line = try String.trim (input_line ic) with End_of_file -> "" in
      let status = Unix.close_process_in ic in
      if line <> "" && status = Unix.WEXITED 0 then Some line else None)
    [ "python3"; "python" ]

let server_ready port =
  let s = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  match
    Unix.connect s (Unix.ADDR_INET (Unix.inet_addr_loopback, port))
  with
  | () ->
    Unix.close s;
    true
  | exception _ ->
    Unix.close s;
    false

(* [with_server f] spawns the echo server and calls [f base_url]. *)
let with_server f () =
  match python_bin () with
  | None when Sys.win32 ->
    Alcotest.fail "Install Python 3 and put its executable on PATH before running the Windows Fetch tests"
  | None -> Printf.printf "python3 not found, skipping\n%!"
  | Some python ->
    let port = free_port () in
    let stdin, stop = Unix.pipe ~cloexec:true () in
    let devnull = Unix.openfile Filename.null [ Unix.O_RDWR; Unix.O_CLOEXEC ] 0 in
    let pid =
      Fun.protect ~finally:(fun () -> Unix.close stdin; Unix.close devnull)
        (fun () ->
          match Unix.create_process python
            [| python; "fetch_test_server.py"; string_of_int port |]
            stdin devnull Unix.stderr with
          | pid -> pid
          | exception exn -> Unix.close stop; raise exn)
    in
    Fun.protect
      ~finally:(fun () ->
        Unix.close stop;
        ignore (Unix.waitpid [] pid))
      (fun () ->
        let deadline = Unix.gettimeofday () +. 5.0 in
        while (not (server_ready port)) && Unix.gettimeofday () < deadline do
          Unix.sleepf 0.05
        done;
        if not (server_ready port) then Alcotest.fail "server did not start";
        f (Printf.sprintf "http://127.0.0.1:%d" port))

(* ---- service calls through the plugin registry ---- *)

let request json = P.call ~service:"plugin:fetch" ~method_:"request" json

let response_fields reply =
  let j = Yojson.Safe.from_string reply in
  let open Yojson.Safe.Util in
  let status = j |> member "status" |> to_int in
  let error = j |> member "error" |> to_string in
  let body =
    match F.Private.b64_decode (j |> member "body_base64" |> to_string) with
    | Ok b -> b
    | Error e -> Alcotest.fail e
  in
  let headers =
    j |> member "headers" |> to_list
    |> List.filter_map (function
         | `List [ `String k; `String v ] -> Some (k, v)
         | _ -> None)
  in
  (status, error, headers, body)

let must_call json =
  match request json with
  | Error e -> Alcotest.fail e
  | Ok reply -> response_fields reply

(* ---- cases ---- *)

let test_get base =
  let status, error, headers, body =
    must_call (Printf.sprintf {|{"url":"%s/get"}|} base)
  in
  check int "status" 200 status;
  check string "no error" "" error;
  check string "body" "lui fetch test body\n" body;
  check bool "server header" true
    (List.exists
       (fun (k, v) ->
         String.lowercase_ascii k = "x-test-server" && v = "lui-fetch-test")
       headers)

let test_post_echo base =
  let payload =
    Yojson.Safe.to_string
      (`Assoc
        [
          ("url", `String (base ^ "/echo"));
          ("method", `String "POST");
          ("headers", `Assoc [ ("X-Custom-Header", `String "lui-1") ]);
          ("body", `String "hello=42&x=y");
        ])
  in
  let status, _, _, body = must_call payload in
  check int "status" 200 status;
  let j = Yojson.Safe.from_string body in
  let open Yojson.Safe.Util in
  check string "method" "POST" (j |> member "method" |> to_string);
  check string "echoed body" "hello=42&x=y" (j |> member "body" |> to_string);
  check bool "custom header arrived" true
    (j |> member "headers" |> to_list
    |> List.exists (function
         | `List [ `String "X-Custom-Header"; `String "lui-1" ] -> true
         | _ -> false))

let test_concurrent_binary_posts base =
  let post seed =
    let payload = String.init 1024 (fun i -> Char.chr ((i + seed) mod 256)) in
    let json = Yojson.Safe.to_string
        (`Assoc [
          "url", `String (base ^ "/concurrent-post");
          "method", `String "POST";
          "body_base64", `String (F.Private.b64_encode payload);
        ]) in
    let status, error, _, echoed = must_call json in
    (payload, status, error, echoed)
  in
  let get path =
    let status, _, _, _ = must_call
        (Printf.sprintf {|{"url":"%s%s"}|} base path) in
    status
  in
  let first = Domain.spawn (fun () -> post 0) in
  let second = Domain.spawn (fun () -> post 137) in
  let ready = get "/concurrent-post-ready" in
  (* Both POSTs are waiting for the 307 response. Collect before libcurl
     follows the redirects and sends the same request bodies again. *)
  Gc.minor ();
  let released = get "/concurrent-post-release" in
  let first = Domain.join first in
  let second = Domain.join second in
  check int "both initial POSTs arrived" 200 ready;
  check int "POST redirects released" 200 released;
  List.iter (fun (payload, status, error, echoed) ->
      check string "no transport error" "" error;
      check int "POST succeeded" 200 status;
      check bool "exact binary payload echoed" true (payload = echoed))
    [first; second]

let test_redirect base =
  let status, _, _, body =
    must_call
      (Printf.sprintf {|{"url":"%s/redirect_chain","redirect":true}|} base)
  in
  check int "status after redirects" 200 status;
  check string "final body" "lui fetch test body\n" body

let test_no_redirect base =
  let status, _, _, _ =
    must_call
      (Printf.sprintf {|{"url":"%s/redirect","redirect":false}|} base)
  in
  check int "302 kept" 302 status

let test_request_deadline base =
  List.iter (fun (path, timeout, expect_timeout) ->
      let status, error, _, body = must_call
        (Printf.sprintf {|{"url":"%s%s","timeout_ms":%d}|} base path timeout) in
      if expect_timeout then (
        check int "deadline returns a transport failure" 0 status;
        check bool "deadline error reported" true (error <> "")
      ) else (
        check int "disabled deadline permits completion" 200 status;
        check string "complete response body" "lui fetch test body\n" body
      ))
    (* Each redirect takes about 650 ms, with a fast final response. The
       chain can only time out if both redirects share the same budget. *)
    ["/slow_redirect", 1000, true; "/slow_body", 800, true; "/slow_redirect", 0, false]

let test_status_passthrough base =
  let status, error, _, _ =
    must_call (Printf.sprintf {|{"url":"%s/status/404"}|} base)
  in
  check int "404 passed through" 404 status;
  check string "404 not an error" "" error

let test_transport_error () =
  let status, error, _, _ =
    must_call
      {|{"url":"http://127.0.0.1:1/unreachable","timeout_ms":2000}|}
  in
  check int "status 0" 0 status;
  check bool "error populated" true (error <> "")


let test_url_policy () =
  let allowed = F.Private.url_allowed in
  check bool "https" true (allowed "https://example.com/a");
  check bool "http loopback" true (allowed "http://127.0.0.1:9/x");
  check bool "file default" false (allowed "file:///tmp/x");
  check bool "file opt-in" true (allowed ~allow_private:true "file:///tmp/x");
  check bool "rfc1918" false (allowed "http://192.168.1.1/");
  check bool "rfc1918 opt-in" true
    (allowed ~allow_private:true "http://192.168.1.1/");
  check bool "link-local" false (allowed "http://169.254.169.254/");
  check bool "ftp" false (allowed "ftp://example.com/x")

let test_bad_args () =
  match request {|{"method":"GET"}|} with
  | Error _ -> ()
  | Ok _ -> Alcotest.fail "missing url must be an error"

let check_cold_start_availability () =
  let waiting = Atomic.make 0 in
  let start = Atomic.make false in
  let workers =
    Array.init 4 (fun _ ->
        Domain.spawn (fun () ->
            Atomic.incr waiting;
            while not (Atomic.get start) do Domain.cpu_relax () done;
            F.available ()))
  in
  while Atomic.get waiting < Array.length workers do Domain.cpu_relax () done;
  Atomic.set start true;
  let results = Array.map Domain.join workers in
  let available = F.available () in
  if not (Array.for_all (( = ) available) results) then
    Alcotest.fail "A cold-start caller disagreed with transport availability";
  available

let () =
  P.reset ();
  (match P.use [ F.plugin ] with
   | Ok () -> ()
   | Error e -> Alcotest.fail e);
  let policy =
    [ ("policy", [ Alcotest.test_case "url allowlist" `Quick test_url_policy ]) ]
  in
  let available =
    if Sys.win32 then F.available () else check_cold_start_availability ()
  in
  if Sys.win32 && not available then Alcotest.fail "WinHTTP transport is unavailable";
  if available then
    Alcotest.run "lui_plugin_fetch"
      (policy
      @ [
          ( "loopback",
            [
              Alcotest.test_case "get" `Quick (with_server test_get);
              Alcotest.test_case "post echo" `Quick
                (with_server test_post_echo);
            ]
            @ (if Sys.win32 then [] else [
                Alcotest.test_case "concurrent binary posts survive GC" `Quick
                  (with_server test_concurrent_binary_posts);
              ])
            @ [
              Alcotest.test_case "redirect" `Quick (with_server test_redirect);
              Alcotest.test_case "no redirect" `Quick
                (with_server test_no_redirect);
              Alcotest.test_case "overall request deadline" `Quick
                (with_server test_request_deadline);
              Alcotest.test_case "status passthrough" `Quick
                (with_server test_status_passthrough);
              Alcotest.test_case "transport error" `Quick test_transport_error;
              Alcotest.test_case "bad args" `Quick test_bad_args;
            ] );
        ])
  else begin
    Printf.printf "HTTP transport unavailable, loopback tests skipped\n%!";
    Alcotest.run "lui_plugin_fetch"
      (policy
      @ [ ("skip", [ Alcotest.test_case "no HTTP transport" `Quick (fun () -> ()) ]) ])
  end
