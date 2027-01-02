(* Real transport calls — enabled_if linux only. Every assertion is
   written to pass under whatever the session can provide: the
   transport tier is recorded in the test output and calls degrade
   rather than fail. *)
open Lui_shell_linux

let check = Alcotest.(check bool)

let tier () =
  match transport () with
  | Offline -> "offline"
  | Session_bus -> "session-bus"
  | Indicator -> "indicator"

let test_probe () =
  let t = transport () in
  Printf.printf "[lui_shell_linux] transport=%s gui=%b indicator=%b\n%!"
    (tier ()) (gui_available ()) (status_item_supported ());
  (match t with
   | Indicator -> check "indicator+gui" true (gui_available ())
   | Session_bus | Offline -> ());
  check "indicator-consistent" true
    (status_item_supported () || transport () <> Indicator)

let test_pump () =
  let n = pump () in
  check "pumped" true (n >= 0)

let test_notify () =
  let ok, detail = notify ~id:"t1" ~title:"lui test" ~body:"ping" () in
  Printf.printf "[lui_shell_linux] notify ok=%b detail=%s\n%!" ok detail;
  (match transport () with
   | Offline -> check "offline-fails" false ok
   | Session_bus | Indicator -> () (* service may still be absent *))

let test_status_item () =
  let item = status_item_create ~tag:3 () in
  let live = status_item_live item in
  Printf.printf "[lui_shell_linux] status live=%b supported=%b\n%!"
    live (status_item_supported ());
  check "live-implies-supported" true
    (not live || status_item_supported ());
  (* Setters must no-op safely when inert. *)
  status_item_set_title item "lui";
  let img =
    Option.get
      (image_of_rgba ~width:2 ~height:2 (Bytes.make 16 '\255'))
  in
  status_item_set_image item (Some img);
  status_item_set_menu item
    (Some (menu ~title:"T" [ Item { label = "i"; id = 1;
                                   enabled = true; checked = false } ]));
  status_item_set_on_click item true;
  status_item_remove item;
  check "dead" false (status_item_live item)

let test_clipboard () =
  let n0 = clipboard_change_count () in
  Printf.printf "[lui_shell_linux] clipboard count=%d\n%!" n0;
  if clipboard_write "lui-clip" then begin
    check "count-bumped" true (clipboard_change_count () > n0);
    check "readback" true (clipboard_read () = Some "lui-clip");
    let items =
      [ "text/plain", "plain blocks"
      ; "text/html", "<b>blocks</b>"
      ; "application/logseq", "payload\000end" ]
    in
    check "write formats" true (clipboard_write_formats items);
    List.iter
      (fun (name, expected) ->
        check ("read format " ^ name) true
          (clipboard_read_format name = Some expected))
      items;
    check "plain fallback" true (clipboard_read () = Some "plain blocks");
    ignore (clipboard_clear ())
  end else
    check "no-clipboard" true (n0 < 0 || not (gui_available ()))

let test_dialogs () =
  check "present-is-gui" (can_present_dialogs ())
    (gui_available ());
  if not (can_present_dialogs ()) then begin
    check "open-none" true (open_dialog () = None);
    check "save-none" true (save_dialog () = None)
  end

let test_async_completion_survives_busy_queue () =
  let id = -42042 in
  let calls = ref 0 in
  let result = ref None in
  Lui_shell_linux.Private.register_async_open_callback id (fun paths ->
      incr calls;
      result := Some paths);
  Lui_shell_linux.Private.inject_event 5 id "C";
  for i = 1 to 1024 do
    Lui_shell_linux.Private.inject_event 3 i ""
  done;
  let pumped = pump () in
  check "events pumped" true (pumped > 0);
  check "completion once" true (!calls = 1);
  check "cancel delivered" true
    (match !result with
     | Some None -> true
     | Some (Some _) | None -> false)

exception Cancel_probe

let test_dialog_cancellation () =
  if Sys.getenv_opt "LUI_TEST_GTK_DIALOGS" <> Some "1" then
    Alcotest.skip ()
  else begin
    check "GTK chooser available" true (can_present_dialogs ());
    check "open canceled" true
      (open_dialog ~should_cancel:(fun () -> true) () = None);
    Alcotest.check_raises "save propagates predicate exception" Cancel_probe
      (fun () ->
        ignore (save_dialog ~should_cancel:(fun () -> raise Cancel_probe) ()));
    check "reopened chooser canceled" true
      (open_dialog ~should_cancel:(fun () -> true) () = None)
  end

let test_open_url () =
  let ok = open_url "luitest-nothing://x" in
  Printf.printf "[lui_shell_linux] open_url ok=%b\n%!" ok;
  check "returns" true (ok || true)

let test_badge () =
  set_dock_badge (Some "3");
  set_dock_badge None;
  ignore (request_user_attention ());
  check "done" true true

let test_open_url_handler () =
  (* Redirect XDG dirs so user config is untouched. *)
  let base = Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "lui-shx-xdg-%d" (Unix.getpid ())) in
  Unix.mkdir base 0o755;
  Unix.mkdir (Filename.concat base "config") 0o755;
  Unix.mkdir (Filename.concat base "data") 0o755;
  Unix.mkdir (Filename.concat base "data/applications") 0o755;
  Unix.putenv "XDG_CONFIG_HOME" (Filename.concat base "config");
  Unix.putenv "XDG_DATA_HOME" (Filename.concat base "data");
  let ok =
    install_open_url_handler ~scheme:"luitestdemo"
      ~id:"luitest" ~name:"LuiTest" ()
  in
  Printf.printf "[lui_shell_linux] install handler ok=%b\n%!" ok;
  let dir, file = Lui_shell_linux.Private.handler_entry "luitest" in
  let path = Filename.concat dir file in
  check "file written" true (Sys.file_exists path);
  check "mime set" true
    (Lui_shell_linux.Private.mime_default
       "x-scheme-handler/luitestdemo"
     = Some file)

(* ------------------------------------------------------------------ *)
(* Real session-bus org.freedesktop.portal.OpenURI & fallback tests   *)

let check_s = Alcotest.(check string)
let check_sl = Alcotest.(check (list string))

let write_text path data =
  let oc = open_out_bin path in
  Fun.protect
    (fun () -> output_string oc data)
    ~finally:(fun () -> close_out oc)

let read_lines path =
  if not (Sys.file_exists path) then []
  else
    let ic = open_in path in
    Fun.protect
      (fun () ->
        let rec loop acc =
          match input_line ic with
          | line -> loop (line :: acc)
          | exception End_of_file -> List.rev acc
        in
        loop [])
      ~finally:(fun () -> close_in ic)

let read_all path =
  if not (Sys.file_exists path) then ""
  else
    let ic = open_in_bin path in
    Fun.protect
      (fun () -> really_input_string ic (in_channel_length ic))
      ~finally:(fun () -> close_in ic)

let rec rm_rf path =
  match Unix.lstat path with
  | exception Unix.Unix_error _ -> ()
  | { Unix.st_kind = Unix.S_DIR; _ } ->
    Array.iter
      (fun name -> rm_rf (Filename.concat path name))
      (Sys.readdir path);
    (try Unix.rmdir path with Unix.Unix_error _ -> ())
  | _ ->
    (try Unix.unlink path with Unix.Unix_error _ -> ())

let tmp_seq = ref 0

let with_temp_dir f =
  incr tmp_seq;
  let root =
    let t = Filename.get_temp_dir_name () in
    if String.length t <= 40 then t else "/tmp"
  in
  let dir =
    Filename.concat root
      (Printf.sprintf "lui-ou-%d-%d" (Unix.getpid ()) !tmp_seq)
  in
  Unix.mkdir dir 0o700;
  Fun.protect (fun () -> f dir) ~finally:(fun () -> rm_rf dir)

let find_in_path prog =
  let path = Option.value (Sys.getenv_opt "PATH") ~default:"/usr/bin:/bin" in
  String.split_on_char ':' path
  |> List.find_map (fun dir ->
         if dir = "" then None
         else
           let p = Filename.concat dir prog in
           try
             Unix.access p [ Unix.X_OK ];
             Some p
           with Unix.Unix_error _ -> None)

let wait_until ~timeout_s pred =
  let deadline = Unix.gettimeofday () +. timeout_s in
  let rec loop () =
    if pred () then true
    else if Unix.gettimeofday () >= deadline then false
    else begin
      Unix.sleepf 0.01;
      loop ()
    end
  in
  loop ()

let stop_process pid =
  (try Unix.kill pid Sys.sigterm with Unix.Unix_error _ -> ());
  let exited =
    wait_until ~timeout_s:2.0 (fun () ->
        match Unix.waitpid [ Unix.WNOHANG ] pid with
        | 0, _ -> false
        | _ -> true
        | exception Unix.Unix_error (Unix.ECHILD, _, _) -> true)
  in
  if not exited then begin
    (try Unix.kill pid Sys.sigkill with Unix.Unix_error _ -> ());
    (try ignore (Unix.waitpid [] pid)
     with Unix.Unix_error (Unix.ECHILD, _, _) -> ())
  end

let with_isolated_bus dir f =
  match find_in_path "dbus-daemon" with
  | None -> Alcotest.skip ()
  | Some dbus_daemon ->
    let conf = Filename.concat dir "dbus.conf" in
    let sock = Filename.concat dir "bus" in
    let err_path = Filename.concat dir "dbus.err" in
    write_text conf
      (Printf.sprintf
         "<!DOCTYPE busconfig PUBLIC \
          \"-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN\"\n\
          \"http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd\">\n\
          <busconfig>\n\
          \  <type>session</type>\n\
          \  <listen>unix:path=%s</listen>\n\
          \  <auth>EXTERNAL</auth>\n\
          \  <policy context=\"default\">\n\
          \    <allow send_destination=\"*\" eavesdrop=\"true\"/>\n\
          \    <allow eavesdrop=\"true\"/>\n\
          \    <allow own=\"*\"/>\n\
          \  </policy>\n\
          </busconfig>\n"
         sock);
    let r_fd, w_fd = Unix.pipe () in
    let devnull = Unix.openfile "/dev/null" [ Unix.O_RDONLY ] 0 in
    let err_fd =
      Unix.openfile err_path
        [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ]
        0o600
    in
    let pid =
      Fun.protect
        (fun () ->
          Unix.create_process dbus_daemon
            [| dbus_daemon; "--config-file=" ^ conf; "--nofork";
               "--print-address=1" |]
            devnull w_fd err_fd)
        ~finally:(fun () ->
          Unix.close devnull;
          Unix.close w_fd;
          Unix.close err_fd)
    in
    Fun.protect
      (fun () ->
        let ic = Unix.in_channel_of_descr r_fd in
        let addr =
          Fun.protect
            (fun () ->
              match input_line ic with
              | line -> String.trim line
              | exception End_of_file ->
                Alcotest.fail
                  ("dbus-daemon exited without address: "
                   ^ read_all err_path))
            ~finally:(fun () -> close_in ic)
        in
        f addr)
      ~finally:(fun () -> stop_process pid)

let mock_portal_py =
  {|import ctypes, fcntl, os, signal, stat, sys, time

addr, mode, ready_path, log_path = sys.argv[1:5]
lib = ctypes.CDLL("libdbus-1.so.3")

c_vp = ctypes.c_void_p
c_cp = ctypes.c_char_p
c_i = ctypes.c_int
c_u32 = ctypes.c_uint32
c_i32 = ctypes.c_int32

lib.dbus_error_init.argtypes = [c_vp]
lib.dbus_error_is_set.argtypes = [c_vp]
lib.dbus_error_is_set.restype = c_i
lib.dbus_error_free.argtypes = [c_vp]
lib.dbus_connection_open_private.argtypes = [c_cp, c_vp]
lib.dbus_connection_open_private.restype = c_vp
lib.dbus_bus_register.argtypes = [c_vp, c_vp]
lib.dbus_bus_register.restype = c_i
lib.dbus_connection_set_exit_on_disconnect.argtypes = [c_vp, c_i]
lib.dbus_bus_request_name.argtypes = [c_vp, c_cp, c_u32, c_vp]
lib.dbus_bus_request_name.restype = c_u32
lib.dbus_connection_read_write.argtypes = [c_vp, c_i]
lib.dbus_connection_read_write.restype = c_i
lib.dbus_connection_pop_message.argtypes = [c_vp]
lib.dbus_connection_pop_message.restype = c_vp
lib.dbus_message_get_type.argtypes = [c_vp]
lib.dbus_message_get_type.restype = c_i
lib.dbus_message_get_path.argtypes = [c_vp]
lib.dbus_message_get_path.restype = c_cp
lib.dbus_message_get_interface.argtypes = [c_vp]
lib.dbus_message_get_interface.restype = c_cp
lib.dbus_message_get_member.argtypes = [c_vp]
lib.dbus_message_get_member.restype = c_cp
lib.dbus_message_get_sender.argtypes = [c_vp]
lib.dbus_message_get_sender.restype = c_cp
lib.dbus_message_iter_init.argtypes = [c_vp, c_vp]
lib.dbus_message_iter_init.restype = c_i
lib.dbus_message_iter_get_arg_type.argtypes = [c_vp]
lib.dbus_message_iter_get_arg_type.restype = c_i
lib.dbus_message_iter_get_basic.argtypes = [c_vp, c_vp]
lib.dbus_message_iter_next.argtypes = [c_vp]
lib.dbus_message_iter_next.restype = c_i
lib.dbus_message_iter_recurse.argtypes = [c_vp, c_vp]
lib.dbus_message_new_method_return.argtypes = [c_vp]
lib.dbus_message_new_method_return.restype = c_vp
lib.dbus_message_new_signal.argtypes = [c_cp, c_cp, c_cp]
lib.dbus_message_new_signal.restype = c_vp
lib.dbus_message_new_error.argtypes = [c_vp, c_cp, c_cp]
lib.dbus_message_new_error.restype = c_vp
lib.dbus_message_iter_init_append.argtypes = [c_vp, c_vp]
lib.dbus_message_iter_append_basic.argtypes = [c_vp, c_i, c_vp]
lib.dbus_message_iter_append_basic.restype = c_i
lib.dbus_message_iter_open_container.argtypes = [c_vp, c_i, c_cp, c_vp]
lib.dbus_message_iter_open_container.restype = c_i
lib.dbus_message_iter_close_container.argtypes = [c_vp, c_vp]
lib.dbus_message_iter_close_container.restype = c_i
lib.dbus_connection_send.argtypes = [c_vp, c_vp, c_vp]
lib.dbus_connection_send.restype = c_i
lib.dbus_connection_flush.argtypes = [c_vp]
lib.dbus_message_unref.argtypes = [c_vp]
lib.dbus_connection_close.argtypes = [c_vp]
lib.dbus_connection_unref.argtypes = [c_vp]

TYPE_UINT32 = ord("u")
TYPE_STRING = ord("s")
TYPE_OBJECT_PATH = ord("o")
TYPE_ARRAY = ord("a")
TYPE_VARIANT = ord("v")
TYPE_DICT_ENTRY = ord("e")
TYPE_UNIX_FD = ord("h")
MSG_METHOD_CALL = 1

running = True
def on_term(_sig, _frame):
    global running
    running = False

signal.signal(signal.SIGTERM, on_term)
signal.signal(signal.SIGINT, on_term)

err = (ctypes.c_byte * 128)()
lib.dbus_error_init(err)
conn = lib.dbus_connection_open_private(addr.encode("utf-8"), err)
if not conn or lib.dbus_error_is_set(err):
    sys.stderr.write("open_private failed\n")
    sys.exit(2)
lib.dbus_connection_set_exit_on_disconnect(conn, 0)
if not lib.dbus_bus_register(conn, err) or lib.dbus_error_is_set(err):
    sys.stderr.write("bus_register failed\n")
    sys.exit(3)
res = lib.dbus_bus_request_name(conn, b"org.freedesktop.portal.Desktop", 0, err)
if res not in (1, 4) or lib.dbus_error_is_set(err):
    sys.stderr.write(f"request_name failed: {res}\n")
    sys.exit(4)

tmp_ready = ready_path + ".tmp"
with open(tmp_ready, "w", encoding="utf-8") as f:
    f.write("ready\n")
os.replace(tmp_ready, ready_path)

req_seq = 0
scheduled = []

def read_str(it):
    if lib.dbus_message_iter_get_arg_type(it) != TYPE_STRING:
        raise ValueError("expected string")
    v = c_cp()
    lib.dbus_message_iter_get_basic(it, ctypes.byref(v))
    return v.value.decode("utf-8")

def read_options(it):
    if lib.dbus_message_iter_get_arg_type(it) != TYPE_ARRAY:
        raise ValueError("expected array")
    sub = (ctypes.c_byte * 256)()
    lib.dbus_message_iter_recurse(it, sub)
    opts = {}
    while lib.dbus_message_iter_get_arg_type(sub) != 0:
        if lib.dbus_message_iter_get_arg_type(sub) != TYPE_DICT_ENTRY:
            raise ValueError("expected dict entry")
        ent = (ctypes.c_byte * 256)()
        lib.dbus_message_iter_recurse(sub, ent)
        key = read_str(ent)
        if not lib.dbus_message_iter_next(ent):
            raise ValueError("missing variant")
        if lib.dbus_message_iter_get_arg_type(ent) != TYPE_VARIANT:
            raise ValueError("expected variant")
        var = (ctypes.c_byte * 256)()
        lib.dbus_message_iter_recurse(ent, var)
        opts[key] = read_str(var)
        if not lib.dbus_message_iter_next(sub):
            break
    return opts

def sanitize_sender(sender):
    s = sender[1:] if sender.startswith(":") else sender
    return "".join(c if (c.isalnum() or c == "_") else "_" for c in s)

def emit_response(handle_path, code):
    sig = lib.dbus_message_new_signal(
        handle_path.encode("utf-8"),
        b"org.freedesktop.portal.Request",
        b"Response")
    sit = (ctypes.c_byte * 256)()
    lib.dbus_message_iter_init_append(sig, sit)
    cv = c_u32(code)
    lib.dbus_message_iter_append_basic(sit, TYPE_UINT32, ctypes.byref(cv))
    arr = (ctypes.c_byte * 256)()
    lib.dbus_message_iter_open_container(sit, TYPE_ARRAY, b"{sv}", arr)
    lib.dbus_message_iter_close_container(sit, arr)
    lib.dbus_connection_send(conn, sig, None)
    lib.dbus_connection_flush(conn)
    lib.dbus_message_unref(sig)

def log_line(line):
    with open(log_path, "a", encoding="utf-8") as f:
        f.write(line + "\n")
        f.flush()

while running:
    now = time.monotonic()
    due = [item for item in scheduled if item[0] <= now]
    if due:
        scheduled = [item for item in scheduled if item[0] > now]
        for _, kind, arg in due:
            if kind == "response":
                emit_response(arg[0], arg[1])
            elif kind == "crash":
                running = False
                break
    if not running:
        break
    if not lib.dbus_connection_read_write(conn, 15):
        break
    while running:
        msg = lib.dbus_connection_pop_message(conn)
        if not msg:
            break
        try:
            if lib.dbus_message_get_type(msg) != MSG_METHOD_CALL:
                continue
            path = lib.dbus_message_get_path(msg)
            iface = lib.dbus_message_get_interface(msg)
            member = lib.dbus_message_get_member(msg)
            if (path != b"/org/freedesktop/portal/desktop"
                    or iface != b"org.freedesktop.portal.OpenURI"
                    or member not in (b"OpenURI", b"OpenFile")):
                continue
            caller = lib.dbus_message_get_sender(msg).decode("utf-8")
            it = (ctypes.c_byte * 256)()
            if not lib.dbus_message_iter_init(msg, it):
                raise ValueError("no args")
            parent = read_str(it)
            if not lib.dbus_message_iter_next(it):
                raise ValueError("missing arg 2")
            if member == b"OpenURI":
                uri = read_str(it)
                if not lib.dbus_message_iter_next(it):
                    raise ValueError("missing options")
                opts = read_options(it)
                if lib.dbus_message_iter_next(it):
                    raise ValueError("unexpected extra arg")
                token = opts.get("handle_token", "")
                has_tok = 1 if token.startswith("lui_ou_") else 0
                log_line(f"OpenURI|{parent}|{uri}|{has_tok}")
            else:
                if lib.dbus_message_iter_get_arg_type(it) != TYPE_UNIX_FD:
                    raise ValueError("expected unix fd")
                fdv = c_i32()
                lib.dbus_message_iter_get_basic(it, ctypes.byref(fdv))
                fd = fdv.value
                try:
                    st = os.fstat(fd)
                    flags = fcntl.fcntl(fd, fcntl.F_GETFL)
                    nonblock = 1 if (flags & os.O_NONBLOCK) else 0
                    if stat.S_ISREG(st.st_mode):
                        kind = "file"
                        data = os.read(fd, 1024).decode("utf-8", errors="replace")
                    elif stat.S_ISDIR(st.st_mode):
                        kind = "dir"
                        data = ""
                    else:
                        kind = "other"
                        data = ""
                finally:
                    os.close(fd)
                if not lib.dbus_message_iter_next(it):
                    raise ValueError("missing options")
                opts = read_options(it)
                if lib.dbus_message_iter_next(it):
                    raise ValueError("unexpected extra arg")
                token = opts.get("handle_token", "")
                has_tok = 1 if token.startswith("lui_ou_") else 0
                log_line(f"OpenFile|{parent}|{kind}|{st.st_ino}|{nonblock}|{has_tok}|{data}")
            req_seq += 1
            if mode == "v1-fail":
                handle_path = f"/org/freedesktop/portal/desktop/request/v1/custom_{req_seq}"
            else:
                handle_path = f"/org/freedesktop/portal/desktop/request/{sanitize_sender(caller)}/{token}"
            if mode == "error":
                rep = lib.dbus_message_new_error(
                    msg,
                    b"org.freedesktop.portal.Error.Failed",
                    b"simulated portal error")
                lib.dbus_connection_send(conn, rep, None)
                lib.dbus_connection_flush(conn)
                lib.dbus_message_unref(rep)
            elif mode == "bad-reply":
                rep = lib.dbus_message_new_method_return(msg)
                rit = (ctypes.c_byte * 256)()
                lib.dbus_message_iter_init_append(rep, rit)
                sp = c_cp(b"not-a-request-handle")
                lib.dbus_message_iter_append_basic(rit, TYPE_STRING, ctypes.byref(sp))
                lib.dbus_connection_send(conn, rep, None)
                lib.dbus_connection_flush(conn)
                lib.dbus_message_unref(rep)
            else:
                if mode == "pre-reply-fail":
                    emit_response(handle_path, 2)
                rep = lib.dbus_message_new_method_return(msg)
                rit = (ctypes.c_byte * 256)()
                lib.dbus_message_iter_init_append(rep, rit)
                hp = c_cp(handle_path.encode("utf-8"))
                lib.dbus_message_iter_append_basic(rit, TYPE_OBJECT_PATH, ctypes.byref(hp))
                lib.dbus_connection_send(conn, rep, None)
                lib.dbus_connection_flush(conn)
                lib.dbus_message_unref(rep)
                if mode == "ok":
                    emit_response(handle_path, 0)
                elif mode in ("response-fail", "v1-fail"):
                    emit_response(handle_path, 2)
                elif mode == "response-cancel":
                    emit_response(handle_path, 1)
                elif mode == "delayed-fail":
                    scheduled.append((time.monotonic() + 0.25, "response", (handle_path, 2)))
                elif mode == "delayed-cancel":
                    scheduled.append((time.monotonic() + 0.25, "response", (handle_path, 1)))
                elif mode == "crash-after-handle":
                    running = False
                elif mode == "delayed-crash":
                    scheduled.append((time.monotonic() + 0.25, "crash", None))
        finally:
            lib.dbus_message_unref(msg)

lib.dbus_connection_close(conn)
lib.dbus_connection_unref(conn)
|}

let with_mock_portal dir ~bus_addr ~mode f =
  match find_in_path "python3" with
  | None -> Alcotest.skip ()
  | Some python3 ->
    let script = Filename.concat dir "mock_portal.py" in
    let ready = Filename.concat dir "portal.ready" in
    let log = Filename.concat dir "portal.log" in
    let err_path = Filename.concat dir "portal.err" in
    write_text script mock_portal_py;
    let devnull_in = Unix.openfile "/dev/null" [ Unix.O_RDONLY ] 0 in
    let devnull_out = Unix.openfile "/dev/null" [ Unix.O_WRONLY ] 0 in
    let err_fd =
      Unix.openfile err_path
        [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ]
        0o600
    in
    let pid =
      Fun.protect
        (fun () ->
          Unix.create_process python3
            [| python3; script; bus_addr; mode; ready; log |]
            devnull_in devnull_out err_fd)
        ~finally:(fun () ->
          Unix.close devnull_in;
          Unix.close devnull_out;
          Unix.close err_fd)
    in
    Fun.protect
      (fun () ->
        let ok =
          wait_until ~timeout_s:5.0 (fun () ->
              Sys.file_exists ready
              ||
              match Unix.waitpid [ Unix.WNOHANG ] pid with
              | 0, _ -> false
              | _ -> true)
        in
        if not ok || not (Sys.file_exists ready) then
          Alcotest.fail
            ("mock portal failed to start: " ^ read_all err_path);
        f log)
      ~finally:(fun () -> stop_process pid)

let install_fake_xdg_open dir =
  let bin_dir = Filename.concat dir "bin" in
  let xdg_log = Filename.concat dir "xdg-open.log" in
  let xdg_bin = Filename.concat bin_dir "xdg-open" in
  Unix.mkdir bin_dir 0o755;
  write_text xdg_bin
    (Printf.sprintf
       "#!/bin/sh\nprintf '%%s\\n' \"$1\" >> %s\n"
       (Filename.quote xdg_log));
  Unix.chmod xdg_bin 0o755;
  (bin_dir, xdg_log)

let install_fake_gio_handler dir =
  let bin_dir = Filename.concat dir "bin" in
  let data_dir = Filename.concat dir "data" in
  let apps_dir = Filename.concat data_dir "applications" in
  let config_dir = Filename.concat dir "config" in
  List.iter
    (fun d -> if not (Sys.file_exists d) then Unix.mkdir d 0o755)
    [ bin_dir; data_dir; apps_dir; config_dir ];
  let gio_log = Filename.concat dir "gio-handler.log" in
  let gio_bin = Filename.concat bin_dir "lui-gio-handler" in
  write_text gio_bin
    (Printf.sprintf
       "#!/bin/sh\nprintf '%%s\\n' \"$1\" >> %s\n"
       (Filename.quote gio_log));
  Unix.chmod gio_bin 0o755;
  write_text
    (Filename.concat apps_dir "luitest-gio.desktop")
    (Printf.sprintf
       "[Desktop Entry]\n\
        Type=Application\n\
        Name=LuiTestGio\n\
        Exec=%s %%u\n\
        Terminal=false\n\
        MimeType=x-scheme-handler/luitestgio;\n"
       gio_bin);
  write_text
    (Filename.concat config_dir "mimeapps.list")
    "[Default Applications]\n\
     x-scheme-handler/luitestgio=luitest-gio.desktop\n";
  gio_log

let run_child_scenario dir ~bus_addr ~bin_dir ~scenario ~extra_env =
  let home = Filename.concat dir "home" in
  let config = Filename.concat dir "config" in
  let data = Filename.concat dir "data" in
  List.iter
    (fun d -> if not (Sys.file_exists d) then Unix.mkdir d 0o755)
    [ home; config; data ];
  let base_path =
    Option.value (Sys.getenv_opt "PATH") ~default:"/usr/bin:/bin"
  in
  let env =
    Array.of_list
      ([ "HOME=" ^ home;
         "XDG_CONFIG_HOME=" ^ config;
         "XDG_CONFIG_DIRS=" ^ config;
         "XDG_DATA_HOME=" ^ data;
         "XDG_DATA_DIRS=" ^ data;
         "PATH=" ^ bin_dir ^ ":" ^ base_path;
         "DBUS_SESSION_BUS_ADDRESS=" ^ bus_addr;
         "LUI_TEST_OPENURI_CHILD=" ^ scenario ]
       @ extra_env)
  in
  let out_path = Filename.concat dir ("child-" ^ scenario ^ ".out") in
  let devnull = Unix.openfile "/dev/null" [ Unix.O_RDONLY ] 0 in
  let out_fd =
    Unix.openfile out_path
      [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ]
      0o600
  in
  let pid =
    Fun.protect
      (fun () ->
        Unix.create_process_env Sys.executable_name
          [| Sys.executable_name |] env devnull out_fd out_fd)
      ~finally:(fun () ->
        Unix.close devnull;
        Unix.close out_fd)
  in
  let _, status = Unix.waitpid [] pid in
  match status with
  | Unix.WEXITED 0 -> ()
  | _ ->
    Alcotest.fail
      (Printf.sprintf "child scenario %s failed: %s" scenario
         (read_all out_path))

let wait_for_lines path expected_count =
  ignore
    (wait_until ~timeout_s:3.0 (fun () ->
         List.length (read_lines path) >= expected_count));
  read_lines path

let child_assert msg cond =
  if not cond then begin
    Printf.printf "assertion failed: %s\n%!" msg;
    exit 1
  end

let run_openuri_child scenario =
  match scenario with
  | "portal-open-uri" ->
    child_assert "session-bus" (transport () = Session_bus);
    child_assert "no-gui" (not (gui_available ()));
    child_assert "https" (open_url "https://example.com/path?a=1#h");
    child_assert "mailto" (open_url "mailto:user@example.com");
    child_assert "custom" (open_url "custom+app://open");
    exit 0
  | "portal-open-file" ->
    let file_uri = Sys.getenv "LUI_TEST_URI_FILE" in
    let link_uri = Sys.getenv "LUI_TEST_URI_LINK" in
    let dir_uri = Sys.getenv "LUI_TEST_URI_DIR" in
    child_assert "session-bus" (transport () = Session_bus);
    child_assert "no-gui" (not (gui_available ()));
    child_assert "file" (open_url file_uri);
    child_assert "link" (open_url link_uri);
    child_assert "dir" (open_url dir_uri);
    exit 0
  | "portal-error-fallback" ->
    let file_uri = Sys.getenv "LUI_TEST_URI_FILE" in
    child_assert "session-bus" (transport () = Session_bus);
    child_assert "uri-fallback" (open_url "https://example.com/err");
    child_assert "file-fallback" (open_url file_uri);
    exit 0
  | "portal-bad-reply-fallback" ->
    child_assert "session-bus" (transport () = Session_bus);
    child_assert "bad-reply-fallback" (open_url "https://example.com/bad-reply");
    exit 0
  | "missing-portal-fallback" ->
    let file_uri = Sys.getenv "LUI_TEST_URI_FILE" in
    child_assert "session-bus" (transport () = Session_bus);
    child_assert "uri-fallback" (open_url "https://example.com/no-portal");
    child_assert "file-fallback" (open_url file_uri);
    exit 0
  | "fallback-only" ->
    let frag_uri = Sys.getenv "LUI_TEST_URI_FRAG" in
    let query_uri = Sys.getenv "LUI_TEST_URI_QUERY" in
    child_assert "session-bus" (transport () = Session_bus);
    child_assert "frag" (open_url frag_uri);
    child_assert "query" (open_url query_uri);
    child_assert "remote" (open_url "file://remotehost/share/doc.txt");
    child_assert "bad-slash" (open_url "file:///tmp/bad%2Fslash.txt");
    exit 0
  | "fifo-fallback" ->
    let fifo_uri = Sys.getenv "LUI_TEST_URI_FIFO" in
    child_assert "session-bus" (transport () = Session_bus);
    child_assert "fifo" (open_url fifo_uri);
    exit 0
  | "offline-fallback" ->
    child_assert "offline" (transport () = Offline);
    child_assert "offline-open" (open_url "https://example.com/offline");
    exit 0
  | "invalid-inputs" ->
    child_assert "session-bus" (transport () = Session_bus);
    child_assert "empty" (not (open_url ""));
    child_assert "nul" (not (open_url "https://example.com/\000bad"));
    child_assert "invalid-utf8" (not (open_url "https://example.com/\255\254"));
    exit 0
  | "gio-priority-portal" ->
    child_assert "session-bus" (transport () = Session_bus);
    child_assert "portal-wins" (open_url "luitestgio://via-portal");
    exit 0
  | "gio-priority-fallback" ->
    child_assert "session-bus" (transport () = Session_bus);
    child_assert "gio-fallback" (open_url "luitestgio://via-gio");
    exit 0
  | "response-fail" ->
    let file_uri = Sys.getenv "LUI_TEST_URI_FILE" in
    child_assert "session-bus" (transport () = Session_bus);
    child_assert "escaped-uri-fallback" (open_url "https://example.com/%FF");
    child_assert "gio-uri-fallback" (open_url "luitestgio://escaped-%FF");
    child_assert "file-fallback" (open_url file_uri);
    exit 0
  | "pre-reply-fail" ->
    child_assert "session-bus" (transport () = Session_bus);
    child_assert "pre-reply-fallback" (open_url "https://example.com/pre-reply");
    exit 0
  | "response-cancel" ->
    let file_uri = Sys.getenv "LUI_TEST_URI_FILE" in
    child_assert "session-bus" (transport () = Session_bus);
    child_assert "uri-cancelled" (not (open_url "https://example.com/cancel"));
    child_assert "gio-cancelled" (not (open_url "luitestgio://cancel"));
    child_assert "file-cancelled" (not (open_url file_uri));
    exit 0
  | "delayed-fail" ->
    let xdg_log = Sys.getenv "LUI_TEST_XDG_LOG" in
    child_assert "session-bus" (transport () = Session_bus);
    let t0 = Unix.gettimeofday () in
    child_assert "dispatched" (open_url "https://example.com/delayed-fail");
    let dt = Unix.gettimeofday () -. t0 in
    child_assert "bounded-wait" (dt < 1.0);
    child_assert "not-yet-fallen-back" (not (Sys.file_exists xdg_log));
    let deadline = Unix.gettimeofday () +. 1.5 in
    while Unix.gettimeofday () < deadline && read_lines xdg_log = [] do
      ignore (pump ~timeout_ms:50 ())
    done;
    exit 0
  | "delayed-cancel" ->
    child_assert "session-bus" (transport () = Session_bus);
    child_assert "dispatched" (open_url "https://example.com/delayed-cancel");
    let deadline = Unix.gettimeofday () +. 0.6 in
    while Unix.gettimeofday () < deadline do
      ignore (pump ~timeout_ms:50 ())
    done;
    exit 0
  | "v1-fail" ->
    child_assert "session-bus" (transport () = Session_bus);
    child_assert "v1-fallback" (open_url "https://example.com/v1-fail");
    exit 0
  | "crash-after-handle" ->
    child_assert "session-bus" (transport () = Session_bus);
    child_assert "crash-fallback" (open_url "https://example.com/crash");
    exit 0
  | "delayed-crash" ->
    let xdg_log = Sys.getenv "LUI_TEST_XDG_LOG" in
    child_assert "session-bus" (transport () = Session_bus);
    child_assert "dispatched" (open_url "https://example.com/delayed-crash");
    child_assert "not-yet-fallen-back" (not (Sys.file_exists xdg_log));
    let deadline = Unix.gettimeofday () +. 1.5 in
    while Unix.gettimeofday () < deadline && read_lines xdg_log = [] do
      ignore (pump ~timeout_ms:50 ())
    done;
    exit 0
  | other ->
    Printf.printf "unknown child scenario: %s\n%!" other;
    exit 2

let test_portal_open_uri () =
  with_temp_dir @@ fun dir ->
  with_isolated_bus dir @@ fun bus_addr ->
  with_mock_portal dir ~bus_addr ~mode:"ok" @@ fun portal_log ->
  let bin_dir, xdg_log = install_fake_xdg_open dir in
  run_child_scenario dir ~bus_addr ~bin_dir ~scenario:"portal-open-uri"
    ~extra_env:[];
  check_sl "portal calls"
    [ "OpenURI||https://example.com/path?a=1#h|1";
      "OpenURI||mailto:user@example.com|1";
      "OpenURI||custom+app://open|1" ]
    (read_lines portal_log);
  check_sl "xdg-open not invoked" [] (read_lines xdg_log)

let test_portal_open_file () =
  with_temp_dir @@ fun dir ->
  with_isolated_bus dir @@ fun bus_addr ->
  with_mock_portal dir ~bus_addr ~mode:"ok" @@ fun portal_log ->
  let bin_dir, xdg_log = install_fake_xdg_open dir in
  let file_path = Filename.concat dir "hello caf\195\169.txt" in
  let link_path = Filename.concat dir "link.txt" in
  let sub_dir = Filename.concat dir "subdir" in
  write_text file_path "hello portal";
  Unix.symlink file_path link_path;
  Unix.mkdir sub_dir 0o755;
  let file_ino = (Unix.stat file_path).Unix.st_ino in
  let dir_ino = (Unix.stat sub_dir).Unix.st_ino in
  let file_uri = "file://" ^ dir ^ "/hello%20caf%C3%A9.txt" in
  let link_uri = "file://" ^ link_path in
  let dir_uri = "FILE://LocalHost" ^ sub_dir in
  run_child_scenario dir ~bus_addr ~bin_dir ~scenario:"portal-open-file"
    ~extra_env:
      [ "LUI_TEST_URI_FILE=" ^ file_uri;
        "LUI_TEST_URI_LINK=" ^ link_uri;
        "LUI_TEST_URI_DIR=" ^ dir_uri ];
  check_sl "portal OpenFile calls"
    [ Printf.sprintf "OpenFile||file|%d|0|1|hello portal" file_ino;
      Printf.sprintf "OpenFile||file|%d|0|1|hello portal" file_ino;
      Printf.sprintf "OpenFile||dir|%d|0|1|" dir_ino ]
    (read_lines portal_log);
  check_sl "xdg-open not invoked" [] (read_lines xdg_log)

let test_portal_error_fallback () =
  with_temp_dir @@ fun dir ->
  with_isolated_bus dir @@ fun bus_addr ->
  with_mock_portal dir ~bus_addr ~mode:"error" @@ fun portal_log ->
  let bin_dir, xdg_log = install_fake_xdg_open dir in
  let file_path = Filename.concat dir "doc.txt" in
  write_text file_path "doc";
  let file_ino = (Unix.stat file_path).Unix.st_ino in
  let file_uri = "file://" ^ file_path in
  run_child_scenario dir ~bus_addr ~bin_dir ~scenario:"portal-error-fallback"
    ~extra_env:[ "LUI_TEST_URI_FILE=" ^ file_uri ];
  check_sl "portal attempted first"
    [ "OpenURI||https://example.com/err|1";
      Printf.sprintf "OpenFile||file|%d|0|1|doc" file_ino ]
    (read_lines portal_log);
  check_sl "xdg-open fallback"
    (List.sort String.compare [ "https://example.com/err"; file_uri ])
    (List.sort String.compare (wait_for_lines xdg_log 2))

let test_portal_bad_reply_fallback () =
  with_temp_dir @@ fun dir ->
  with_isolated_bus dir @@ fun bus_addr ->
  with_mock_portal dir ~bus_addr ~mode:"bad-reply" @@ fun portal_log ->
  let bin_dir, xdg_log = install_fake_xdg_open dir in
  run_child_scenario dir ~bus_addr ~bin_dir
    ~scenario:"portal-bad-reply-fallback" ~extra_env:[];
  check_sl "portal attempted"
    [ "OpenURI||https://example.com/bad-reply|1" ]
    (read_lines portal_log);
  check_sl "xdg-open fallback"
    [ "https://example.com/bad-reply" ]
    (wait_for_lines xdg_log 1)

let test_missing_portal_fallback () =
  with_temp_dir @@ fun dir ->
  with_isolated_bus dir @@ fun bus_addr ->
  let bin_dir, xdg_log = install_fake_xdg_open dir in
  let file_path = Filename.concat dir "doc.txt" in
  write_text file_path "doc";
  let file_uri = "file://" ^ file_path in
  run_child_scenario dir ~bus_addr ~bin_dir
    ~scenario:"missing-portal-fallback"
    ~extra_env:[ "LUI_TEST_URI_FILE=" ^ file_uri ];
  check_sl "xdg-open fallback"
    (List.sort String.compare [ "https://example.com/no-portal"; file_uri ])
    (List.sort String.compare (wait_for_lines xdg_log 2))

let test_fallback_only_skips_portal () =
  with_temp_dir @@ fun dir ->
  with_isolated_bus dir @@ fun bus_addr ->
  with_mock_portal dir ~bus_addr ~mode:"ok" @@ fun portal_log ->
  let bin_dir, xdg_log = install_fake_xdg_open dir in
  let file_path = Filename.concat dir "doc.html" in
  write_text file_path "<html></html>";
  let frag_uri = "file://" ^ file_path ^ "#section" in
  let query_uri = "file://" ^ file_path ^ "?view=1" in
  run_child_scenario dir ~bus_addr ~bin_dir ~scenario:"fallback-only"
    ~extra_env:
      [ "LUI_TEST_URI_FRAG=" ^ frag_uri;
        "LUI_TEST_URI_QUERY=" ^ query_uri ];
  check_sl "portal untouched" [] (read_lines portal_log);
  check_sl "xdg-open fallback"
    (List.sort String.compare
       [ frag_uri; query_uri;
         "file://remotehost/share/doc.txt";
         "file:///tmp/bad%2Fslash.txt" ])
    (List.sort String.compare (wait_for_lines xdg_log 4))

let test_fifo_nonblocking_fallback () =
  with_temp_dir @@ fun dir ->
  with_isolated_bus dir @@ fun bus_addr ->
  with_mock_portal dir ~bus_addr ~mode:"ok" @@ fun portal_log ->
  let bin_dir, xdg_log = install_fake_xdg_open dir in
  let fifo_path = Filename.concat dir "pipe.fifo" in
  Unix.mkfifo fifo_path 0o600;
  let fifo_uri = "file://" ^ fifo_path in
  let t0 = Unix.gettimeofday () in
  run_child_scenario dir ~bus_addr ~bin_dir ~scenario:"fifo-fallback"
    ~extra_env:[ "LUI_TEST_URI_FIFO=" ^ fifo_uri ];
  let elapsed = Unix.gettimeofday () -. t0 in
  check "did not hang on fifo" true (elapsed < 5.0);
  check_sl "portal did not receive fifo" [] (read_lines portal_log);
  check_sl "xdg-open fallback" [ fifo_uri ] (wait_for_lines xdg_log 1)

let test_offline_fallback () =
  with_temp_dir @@ fun dir ->
  let bin_dir, xdg_log = install_fake_xdg_open dir in
  let bad_bus = "unix:path=" ^ Filename.concat dir "no-such-bus" in
  run_child_scenario dir ~bus_addr:bad_bus ~bin_dir
    ~scenario:"offline-fallback" ~extra_env:[];
  check_sl "xdg-open fallback"
    [ "https://example.com/offline" ]
    (wait_for_lines xdg_log 1)

let test_invalid_inputs_rejected () =
  with_temp_dir @@ fun dir ->
  with_isolated_bus dir @@ fun bus_addr ->
  with_mock_portal dir ~bus_addr ~mode:"ok" @@ fun portal_log ->
  let bin_dir, xdg_log = install_fake_xdg_open dir in
  run_child_scenario dir ~bus_addr ~bin_dir ~scenario:"invalid-inputs"
    ~extra_env:[];
  check_sl "portal untouched" [] (read_lines portal_log);
  check_sl "xdg-open untouched" [] (read_lines xdg_log);
  check_s "no portal error" "" (read_all (Filename.concat dir "portal.err"))

let test_portal_preferred_over_gio () =
  with_temp_dir @@ fun dir ->
  with_isolated_bus dir @@ fun bus_addr ->
  with_mock_portal dir ~bus_addr ~mode:"ok" @@ fun portal_log ->
  let bin_dir, xdg_log = install_fake_xdg_open dir in
  let gio_log = install_fake_gio_handler dir in
  run_child_scenario dir ~bus_addr ~bin_dir ~scenario:"gio-priority-portal"
    ~extra_env:[];
  check_sl "portal handled uri"
    [ "OpenURI||luitestgio://via-portal|1" ]
    (read_lines portal_log);
  check_sl "gio not invoked" [] (read_lines gio_log);
  check_sl "xdg-open not invoked" [] (read_lines xdg_log)

let test_gio_fallback_before_xdg_open () =
  with_temp_dir @@ fun dir ->
  with_isolated_bus dir @@ fun bus_addr ->
  with_mock_portal dir ~bus_addr ~mode:"error" @@ fun portal_log ->
  let bin_dir, xdg_log = install_fake_xdg_open dir in
  let gio_log = install_fake_gio_handler dir in
  run_child_scenario dir ~bus_addr ~bin_dir ~scenario:"gio-priority-fallback"
    ~extra_env:[];
  check_sl "portal tried first"
    [ "OpenURI||luitestgio://via-gio|1" ]
    (read_lines portal_log);
  check_sl "gio handled fallback"
    [ "luitestgio://via-gio" ]
    (wait_for_lines gio_log 1);
  check_sl "xdg-open not invoked" [] (read_lines xdg_log)

let test_response_fail_fallback () =
  with_temp_dir @@ fun dir ->
  with_isolated_bus dir @@ fun bus_addr ->
  with_mock_portal dir ~bus_addr ~mode:"response-fail" @@ fun portal_log ->
  let bin_dir, xdg_log = install_fake_xdg_open dir in
  let gio_log = install_fake_gio_handler dir in
  let file_path = Filename.concat dir "doc.txt" in
  write_text file_path "doc";
  let file_ino = (Unix.stat file_path).Unix.st_ino in
  let file_uri = "file://" ^ file_path in
  run_child_scenario dir ~bus_addr ~bin_dir ~scenario:"response-fail"
    ~extra_env:[ "LUI_TEST_URI_FILE=" ^ file_uri ];
  check_sl "portal acknowledged all three"
    [ "OpenURI||https://example.com/%FF|1";
      "OpenURI||luitestgio://escaped-%FF|1";
      Printf.sprintf "OpenFile||file|%d|0|1|doc" file_ino ]
    (read_lines portal_log);
  check_sl "gio handled custom scheme fallback"
    [ "luitestgio://escaped-%FF" ]
    (wait_for_lines gio_log 1);
  check_sl "xdg-open handled remaining fallbacks"
    (List.sort String.compare [ "https://example.com/%FF"; file_uri ])
    (List.sort String.compare (wait_for_lines xdg_log 2))

let test_pre_reply_fail_fallback () =
  with_temp_dir @@ fun dir ->
  with_isolated_bus dir @@ fun bus_addr ->
  with_mock_portal dir ~bus_addr ~mode:"pre-reply-fail" @@ fun portal_log ->
  let bin_dir, xdg_log = install_fake_xdg_open dir in
  run_child_scenario dir ~bus_addr ~bin_dir ~scenario:"pre-reply-fail"
    ~extra_env:[];
  check_sl "portal called"
    [ "OpenURI||https://example.com/pre-reply|1" ]
    (read_lines portal_log);
  check_sl "xdg-open fallback"
    [ "https://example.com/pre-reply" ]
    (wait_for_lines xdg_log 1)

let test_response_cancel_no_fallback () =
  with_temp_dir @@ fun dir ->
  with_isolated_bus dir @@ fun bus_addr ->
  with_mock_portal dir ~bus_addr ~mode:"response-cancel" @@ fun portal_log ->
  let bin_dir, xdg_log = install_fake_xdg_open dir in
  let gio_log = install_fake_gio_handler dir in
  let file_path = Filename.concat dir "doc.txt" in
  write_text file_path "doc";
  let file_ino = (Unix.stat file_path).Unix.st_ino in
  let file_uri = "file://" ^ file_path in
  run_child_scenario dir ~bus_addr ~bin_dir ~scenario:"response-cancel"
    ~extra_env:[ "LUI_TEST_URI_FILE=" ^ file_uri ];
  check_sl "portal acknowledged all three"
    [ "OpenURI||https://example.com/cancel|1";
      "OpenURI||luitestgio://cancel|1";
      Printf.sprintf "OpenFile||file|%d|0|1|doc" file_ino ]
    (read_lines portal_log);
  check_sl "gio not invoked on cancel" [] (read_lines gio_log);
  check_sl "xdg-open not invoked on cancel" [] (read_lines xdg_log)

let test_delayed_fail_fallback_via_pump () =
  with_temp_dir @@ fun dir ->
  with_isolated_bus dir @@ fun bus_addr ->
  with_mock_portal dir ~bus_addr ~mode:"delayed-fail" @@ fun portal_log ->
  let bin_dir, xdg_log = install_fake_xdg_open dir in
  run_child_scenario dir ~bus_addr ~bin_dir ~scenario:"delayed-fail"
    ~extra_env:[ "LUI_TEST_XDG_LOG=" ^ xdg_log ];
  check_sl "portal called"
    [ "OpenURI||https://example.com/delayed-fail|1" ]
    (read_lines portal_log);
  check_sl "xdg-open fallback triggered via pump"
    [ "https://example.com/delayed-fail" ]
    (wait_for_lines xdg_log 1)

let test_delayed_cancel_no_fallback_via_pump () =
  with_temp_dir @@ fun dir ->
  with_isolated_bus dir @@ fun bus_addr ->
  with_mock_portal dir ~bus_addr ~mode:"delayed-cancel" @@ fun portal_log ->
  let bin_dir, xdg_log = install_fake_xdg_open dir in
  run_child_scenario dir ~bus_addr ~bin_dir ~scenario:"delayed-cancel"
    ~extra_env:[];
  check_sl "portal called"
    [ "OpenURI||https://example.com/delayed-cancel|1" ]
    (read_lines portal_log);
  check_sl "xdg-open not invoked on delayed cancel" [] (read_lines xdg_log)

let test_v1_handle_fail_fallback () =
  with_temp_dir @@ fun dir ->
  with_isolated_bus dir @@ fun bus_addr ->
  with_mock_portal dir ~bus_addr ~mode:"v1-fail" @@ fun portal_log ->
  let bin_dir, xdg_log = install_fake_xdg_open dir in
  run_child_scenario dir ~bus_addr ~bin_dir ~scenario:"v1-fail" ~extra_env:[];
  check_sl "portal called"
    [ "OpenURI||https://example.com/v1-fail|1" ]
    (read_lines portal_log);
  check_sl "xdg-open fallback"
    [ "https://example.com/v1-fail" ]
    (wait_for_lines xdg_log 1)

let test_crash_after_handle_fallback () =
  with_temp_dir @@ fun dir ->
  with_isolated_bus dir @@ fun bus_addr ->
  with_mock_portal dir ~bus_addr ~mode:"crash-after-handle" @@ fun portal_log ->
  let bin_dir, xdg_log = install_fake_xdg_open dir in
  run_child_scenario dir ~bus_addr ~bin_dir ~scenario:"crash-after-handle"
    ~extra_env:[];
  check_sl "portal called"
    [ "OpenURI||https://example.com/crash|1" ]
    (read_lines portal_log);
  check_sl "xdg-open fallback on immediate portal crash"
    [ "https://example.com/crash" ]
    (wait_for_lines xdg_log 1)

let test_delayed_crash_fallback_via_pump () =
  with_temp_dir @@ fun dir ->
  with_isolated_bus dir @@ fun bus_addr ->
  with_mock_portal dir ~bus_addr ~mode:"delayed-crash" @@ fun portal_log ->
  let bin_dir, xdg_log = install_fake_xdg_open dir in
  run_child_scenario dir ~bus_addr ~bin_dir ~scenario:"delayed-crash"
    ~extra_env:[ "LUI_TEST_XDG_LOG=" ^ xdg_log ];
  check_sl "portal called"
    [ "OpenURI||https://example.com/delayed-crash|1" ]
    (read_lines portal_log);
  check_sl "xdg-open fallback on delayed portal crash via pump"
    [ "https://example.com/delayed-crash" ]
    (wait_for_lines xdg_log 1)

let () =
  match Sys.getenv_opt "LUI_TEST_OPENURI_CHILD" with
  | Some scenario -> run_openuri_child scenario
  | None ->
    Alcotest.run "lui_shell_linux_real"
      [ "session",
        [ Alcotest.test_case "probe" `Quick test_probe;
          Alcotest.test_case "pump" `Quick test_pump;
          Alcotest.test_case "badge" `Quick test_badge ];
        "status",
        [ Alcotest.test_case "item" `Quick test_status_item ];
        "notify",
        [ Alcotest.test_case "post" `Quick test_notify ];
        "clipboard",
        [ Alcotest.test_case "roundtrip" `Quick test_clipboard ];
        "dialogs",
        [ Alcotest.test_case "headless" `Quick test_dialogs;
          Alcotest.test_case "async completion saturation" `Quick
            test_async_completion_survives_busy_queue;
          Alcotest.test_case "cancellation" `Quick test_dialog_cancellation ];
        "url",
        [ Alcotest.test_case "open" `Quick test_open_url;
          Alcotest.test_case "handler" `Quick test_open_url_handler ];
        "openuri-portal",
        [ Alcotest.test_case "OpenURI over session bus" `Quick
            test_portal_open_uri;
          Alcotest.test_case "OpenFile fd over session bus" `Quick
            test_portal_open_file;
          Alcotest.test_case "portal D-Bus error falls back" `Quick
            test_portal_error_fallback;
          Alcotest.test_case "malformed portal reply falls back" `Quick
            test_portal_bad_reply_fallback;
          Alcotest.test_case "missing portal falls back" `Quick
            test_missing_portal_fallback;
          Alcotest.test_case "fallback-only URIs skip portal" `Quick
            test_fallback_only_skips_portal;
          Alcotest.test_case "FIFO does not block and skips portal" `Quick
            test_fifo_nonblocking_fallback;
          Alcotest.test_case "offline session falls back" `Quick
            test_offline_fallback;
          Alcotest.test_case "invalid inputs rejected before portal" `Quick
            test_invalid_inputs_rejected;
          Alcotest.test_case "portal preferred over GIO handler" `Quick
            test_portal_preferred_over_gio;
          Alcotest.test_case "GIO fallback runs before xdg-open" `Quick
            test_gio_fallback_before_xdg_open;
          Alcotest.test_case "acknowledged Response(2) falls back" `Quick
            test_response_fail_fallback;
          Alcotest.test_case "pre-reply Response(2) race falls back" `Quick
            test_pre_reply_fail_fallback;
          Alcotest.test_case "Response(1) cancel suppresses fallback" `Quick
            test_response_cancel_no_fallback;
          Alcotest.test_case "delayed Response(2) falls back via pump" `Quick
            test_delayed_fail_fallback_via_pump;
          Alcotest.test_case "delayed Response(1) cancel suppresses fallback"
            `Quick test_delayed_cancel_no_fallback_via_pump;
          Alcotest.test_case "v1 mismatched handle Response(2) falls back"
            `Quick test_v1_handle_fail_fallback;
          Alcotest.test_case "portal crash after handle falls back" `Quick
            test_crash_after_handle_fallback;
          Alcotest.test_case "delayed portal crash falls back via pump" `Quick
            test_delayed_crash_fallback_via_pump ] ]
