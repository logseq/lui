external dimensions : unit -> int = "lui_tui_size"

let with_raw f =
  if not (Unix.isatty Unix.stdin && Unix.isatty Unix.stdout) then
    invalid_arg "Lui_tui.run requires a terminal on stdin and stdout";
  let saved = Unix.tcgetattr Unix.stdin in
  let raw = {saved with c_icanon = false; c_echo = false; c_isig = false;
    c_ixon = false; c_ixoff = false; c_icrnl = false; c_istrip = false;
    c_vmin = 1; c_vtime = 0} in
  Unix.tcsetattr Unix.stdin Unix.TCSANOW raw;
  Fun.protect ~finally:(fun () ->
    Unix.tcsetattr Unix.stdin Unix.TCSANOW saved;
    print_string "\027[0m\027[?2004l\027[?25h\027[?1049l"; flush stdout)
    (fun () ->
      print_string "\027[?1049h\027[?25l\027[?2004h"; flush stdout;
      f ())

let paint previous lines cursor =
  let b = Buffer.create 256 in
  Buffer.add_string b "\027[?25l";
  Array.iteri (fun i line ->
    if i >= Array.length previous || previous.(i) <> line then
      Printf.bprintf b "\027[%d;1H\027[2K%s" (i + 1) line) lines;
  Option.iter (fun (row, col) ->
    Printf.bprintf b "\027[%d;%dH\027[?25h" (row + 1) (col + 1)) cursor;
  output_string stdout (Buffer.contents b);
  flush stdout

let read decoder bytes =
  try
    match Unix.select [Unix.stdin] [] [] 0.05 with
    | [], _, _ -> Some (Input.Decoder.timeout decoder)
    | _ ->
        let n = Unix.read Unix.stdin bytes 0 (Bytes.length bytes) in
        if n = 0 then None
        else Some (Input.Decoder.feed decoder (Bytes.sub_string bytes 0 n))
  with Unix.Unix_error (Unix.EINTR, _, _) -> Some []
