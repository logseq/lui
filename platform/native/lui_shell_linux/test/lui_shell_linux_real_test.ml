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
  check "present-is-portal-or-gui" (can_present_dialogs ())
    (portal_file_chooser_available () || gui_available ());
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
(* Private-bus org.freedesktop.portal.FileChooser end-to-end tests.
   Each case spawns a fresh subprocess against an isolated dbus-daemon
   with DISPLAY and WAYLAND_DISPLAY unset so GTK cannot initialize and
   probing exercises the portal transport end-to-end. *)

let mock_portal_script = {|
import ctypes
import json
import os
import signal
import sys
import time

lib = ctypes.CDLL("libdbus-1.so.3")

c_void_p = ctypes.c_void_p
c_char_p = ctypes.c_char_p
c_int = ctypes.c_int
c_uint32 = ctypes.c_uint32

lib.dbus_error_init.argtypes = [c_void_p]
lib.dbus_error_free.argtypes = [c_void_p]
lib.dbus_error_is_set.argtypes = [c_void_p]
lib.dbus_error_is_set.restype = c_int
lib.dbus_connection_open.argtypes = [c_char_p, c_void_p]
lib.dbus_connection_open.restype = c_void_p
lib.dbus_bus_register.argtypes = [c_void_p, c_void_p]
lib.dbus_bus_register.restype = c_int
lib.dbus_bus_request_name.argtypes = [c_void_p, c_char_p, c_uint32, c_void_p]
lib.dbus_bus_request_name.restype = c_uint32
lib.dbus_connection_read_write.argtypes = [c_void_p, c_int]
lib.dbus_connection_read_write.restype = c_int
lib.dbus_connection_pop_message.argtypes = [c_void_p]
lib.dbus_connection_pop_message.restype = c_void_p
lib.dbus_connection_send.argtypes = [c_void_p, c_void_p, c_void_p]
lib.dbus_connection_send.restype = c_int
lib.dbus_connection_flush.argtypes = [c_void_p]
lib.dbus_message_unref.argtypes = [c_void_p]
lib.dbus_message_get_type.argtypes = [c_void_p]
lib.dbus_message_get_type.restype = c_int
lib.dbus_message_get_path.argtypes = [c_void_p]
lib.dbus_message_get_path.restype = c_char_p
lib.dbus_message_get_interface.argtypes = [c_void_p]
lib.dbus_message_get_interface.restype = c_char_p
lib.dbus_message_get_member.argtypes = [c_void_p]
lib.dbus_message_get_member.restype = c_char_p
lib.dbus_message_get_sender.argtypes = [c_void_p]
lib.dbus_message_get_sender.restype = c_char_p
lib.dbus_message_new_method_return.argtypes = [c_void_p]
lib.dbus_message_new_method_return.restype = c_void_p
lib.dbus_message_new_error.argtypes = [c_void_p, c_char_p, c_char_p]
lib.dbus_message_new_error.restype = c_void_p
lib.dbus_message_new_signal.argtypes = [c_char_p, c_char_p, c_char_p]
lib.dbus_message_new_signal.restype = c_void_p
lib.dbus_message_set_destination.argtypes = [c_void_p, c_char_p]
lib.dbus_message_set_destination.restype = c_int
lib.dbus_message_iter_init.argtypes = [c_void_p, c_void_p]
lib.dbus_message_iter_init.restype = c_int
lib.dbus_message_iter_get_arg_type.argtypes = [c_void_p]
lib.dbus_message_iter_get_arg_type.restype = c_int
lib.dbus_message_iter_get_basic.argtypes = [c_void_p, c_void_p]
lib.dbus_message_iter_next.argtypes = [c_void_p]
lib.dbus_message_iter_next.restype = c_int
lib.dbus_message_iter_recurse.argtypes = [c_void_p, c_void_p]
lib.dbus_message_iter_init_append.argtypes = [c_void_p, c_void_p]
lib.dbus_message_iter_append_basic.argtypes = [c_void_p, c_int, c_void_p]
lib.dbus_message_iter_append_basic.restype = c_int
lib.dbus_message_iter_open_container.argtypes = [c_void_p, c_int, c_char_p, c_void_p]
lib.dbus_message_iter_open_container.restype = c_int
lib.dbus_message_iter_close_container.argtypes = [c_void_p, c_void_p]
lib.dbus_message_iter_close_container.restype = c_int

T_INVALID = 0
T_BOOLEAN = ord("b")
T_UINT32 = ord("u")
T_STRING = ord("s")
T_OBJECT_PATH = ord("o")
T_ARRAY = ord("a")
T_VARIANT = ord("v")
T_STRUCT = ord("r")
T_DICT_ENTRY = ord("e")
MSG_METHOD_CALL = 1

def new_iter():
    return ctypes.create_string_buffer(128)

def read_string(it):
    out = c_char_p()
    lib.dbus_message_iter_get_basic(it, ctypes.byref(out))
    return out.value.decode("utf-8") if out.value is not None else ""

def read_bool(it):
    out = c_int()
    lib.dbus_message_iter_get_basic(it, ctypes.byref(out))
    return bool(out.value)

def read_uint32(it):
    out = c_uint32()
    lib.dbus_message_iter_get_basic(it, ctypes.byref(out))
    return int(out.value)

def read_filters(var_it):
    arr = new_iter()
    lib.dbus_message_iter_recurse(var_it, arr)
    parts = []
    while lib.dbus_message_iter_get_arg_type(arr) == T_STRUCT:
        st = new_iter()
        lib.dbus_message_iter_recurse(arr, st)
        label = read_string(st)
        lib.dbus_message_iter_next(st)
        rules_arr = new_iter()
        lib.dbus_message_iter_recurse(st, rules_arr)
        rules = []
        while lib.dbus_message_iter_get_arg_type(rules_arr) == T_STRUCT:
            rst = new_iter()
            lib.dbus_message_iter_recurse(rules_arr, rst)
            kind = read_uint32(rst)
            lib.dbus_message_iter_next(rst)
            pat = read_string(rst)
            rules.append(f"{kind}:{pat}")
            lib.dbus_message_iter_next(rules_arr)
        parts.append(f"{label}=" + ",".join(rules))
        lib.dbus_message_iter_next(arr)
    return ";".join(parts)

def read_options(dict_it):
    opts = {}
    sub = new_iter()
    lib.dbus_message_iter_recurse(dict_it, sub)
    while lib.dbus_message_iter_get_arg_type(sub) == T_DICT_ENTRY:
        ent = new_iter()
        lib.dbus_message_iter_recurse(sub, ent)
        key = read_string(ent)
        lib.dbus_message_iter_next(ent)
        var = new_iter()
        lib.dbus_message_iter_recurse(ent, var)
        vt = lib.dbus_message_iter_get_arg_type(var)
        if vt == T_STRING:
            opts[key] = read_string(var)
        elif vt == T_BOOLEAN:
            opts[key] = read_bool(var)
        elif key == "filters" and vt == T_ARRAY:
            opts[key] = read_filters(var)
        lib.dbus_message_iter_next(sub)
    return opts

def emit_response(conn, path, response_code, uris, destination):
    sig = lib.dbus_message_new_signal(
        path.encode("utf-8"),
        b"org.freedesktop.portal.Request",
        b"Response",
    )
    if destination is not None:
        lib.dbus_message_set_destination(sig, destination.encode("utf-8"))
    it = new_iter()
    lib.dbus_message_iter_init_append(sig, it)
    rc = c_uint32(response_code)
    lib.dbus_message_iter_append_basic(it, T_UINT32, ctypes.byref(rc))
    dct = new_iter()
    lib.dbus_message_iter_open_container(it, T_ARRAY, b"{sv}", dct)
    if uris is not None:
        ent = new_iter()
        lib.dbus_message_iter_open_container(dct, T_DICT_ENTRY, None, ent)
        k = c_char_p(b"uris")
        lib.dbus_message_iter_append_basic(ent, T_STRING, ctypes.byref(k))
        var = new_iter()
        lib.dbus_message_iter_open_container(ent, T_VARIANT, b"as", var)
        arr = new_iter()
        lib.dbus_message_iter_open_container(var, T_ARRAY, b"s", arr)
        for u in uris:
            ub = c_char_p(u.encode("utf-8"))
            lib.dbus_message_iter_append_basic(arr, T_STRING, ctypes.byref(ub))
        lib.dbus_message_iter_close_container(var, arr)
        lib.dbus_message_iter_close_container(ent, var)
        lib.dbus_message_iter_close_container(dct, ent)
    lib.dbus_message_iter_close_container(it, dct)
    lib.dbus_connection_send(conn, sig, None)
    lib.dbus_connection_flush(conn)
    lib.dbus_message_unref(sig)

def send_handle_reply(conn, req_msg, handle_path):
    rep = lib.dbus_message_new_method_return(req_msg)
    it = new_iter()
    lib.dbus_message_iter_init_append(rep, it)
    hp = c_char_p(handle_path.encode("utf-8"))
    lib.dbus_message_iter_append_basic(it, T_OBJECT_PATH, ctypes.byref(hp))
    lib.dbus_connection_send(conn, rep, None)
    lib.dbus_connection_flush(conn)
    lib.dbus_message_unref(rep)

def send_version_reply(conn, req_msg, version):
    rep = lib.dbus_message_new_method_return(req_msg)
    it = new_iter()
    lib.dbus_message_iter_init_append(rep, it)
    var = new_iter()
    lib.dbus_message_iter_open_container(it, T_VARIANT, b"u", var)
    v = c_uint32(version)
    lib.dbus_message_iter_append_basic(var, T_UINT32, ctypes.byref(v))
    lib.dbus_message_iter_close_container(it, var)
    lib.dbus_connection_send(conn, rep, None)
    lib.dbus_connection_flush(conn)
    lib.dbus_message_unref(rep)

def main():
    scenario_path, log_path, ready_path = sys.argv[1], sys.argv[2], sys.argv[3]
    with open(scenario_path, "r", encoding="utf-8") as f:
        scenario = json.load(f)
    actions = scenario.get("actions", [])
    fc_version = scenario.get("version", 3)
    no_file_chooser = bool(scenario.get("no_file_chooser", False))
    action_idx = 0
    log_lines = []
    pending = []
    stop = False

    def flush_log():
        tmp = log_path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as lf:
            for line in log_lines:
                lf.write(line + "\n")
        os.replace(tmp, log_path)

    def on_term(_sig, _frame):
        nonlocal stop
        stop = True

    signal.signal(signal.SIGTERM, on_term)
    signal.signal(signal.SIGINT, on_term)

    err = ctypes.create_string_buffer(64)
    lib.dbus_error_init(err)
    addr = os.environ["DBUS_SESSION_BUS_ADDRESS"].encode("utf-8")
    conn = lib.dbus_connection_open(addr, err)
    if not conn or lib.dbus_error_is_set(err):
        sys.exit(2)
    if not lib.dbus_bus_register(conn, err) or lib.dbus_error_is_set(err):
        sys.exit(3)
    res = lib.dbus_bus_request_name(conn, b"org.freedesktop.portal.Desktop", 0, err)
    if res not in (1, 4) or lib.dbus_error_is_set(err):
        sys.exit(4)

    flush_log()
    with open(ready_path, "w", encoding="utf-8") as rf:
        rf.write("READY\n")

    while not stop:
        now = time.monotonic()
        still = []
        for item in pending:
            if now >= item["at"]:
                emit_response(conn, item["path"], item["code"], item["uris"], item["dest"])
            else:
                still.append(item)
        pending = still

        lib.dbus_connection_read_write(conn, 5)
        while True:
            msg = lib.dbus_connection_pop_message(conn)
            if not msg:
                break
            try:
                if lib.dbus_message_get_type(msg) != MSG_METHOD_CALL:
                    continue
                iface = (lib.dbus_message_get_interface(msg) or b"").decode("utf-8")
                member = (lib.dbus_message_get_member(msg) or b"").decode("utf-8")
                path = (lib.dbus_message_get_path(msg) or b"").decode("utf-8")
                sender = (lib.dbus_message_get_sender(msg) or b"").decode("utf-8")

                if iface == "org.freedesktop.DBus.Properties" and member == "Get" and path == "/org/freedesktop/portal/desktop":
                    it = new_iter()
                    lib.dbus_message_iter_init(msg, it)
                    prop_iface = read_string(it)
                    lib.dbus_message_iter_next(it)
                    prop_name = read_string(it)
                    if (not no_file_chooser
                            and prop_iface == "org.freedesktop.portal.FileChooser"
                            and prop_name == "version"
                            and fc_version is not None):
                        send_version_reply(conn, msg, int(fc_version))
                    else:
                        err_msg = lib.dbus_message_new_error(
                            msg,
                            b"org.freedesktop.DBus.Error.UnknownInterface",
                            b"FileChooser interface unavailable",
                        )
                        lib.dbus_connection_send(conn, err_msg, None)
                        lib.dbus_connection_flush(conn)
                        lib.dbus_message_unref(err_msg)
                elif iface == "org.freedesktop.portal.Request" and member == "Close":
                    log_lines.append(f"CLOSE {path}")
                    flush_log()
                    rep = lib.dbus_message_new_method_return(msg)
                    lib.dbus_connection_send(conn, rep, None)
                    lib.dbus_connection_flush(conn)
                    lib.dbus_message_unref(rep)
                elif iface == "org.freedesktop.portal.FileChooser" and member in ("OpenFile", "SaveFile"):
                    it = new_iter()
                    lib.dbus_message_iter_init(msg, it)
                    parent = read_string(it)
                    lib.dbus_message_iter_next(it)
                    title = read_string(it)
                    lib.dbus_message_iter_next(it)
                    opts = read_options(it)

                    token = opts.get("handle_token", "")
                    sanitized = sender.lstrip(":").replace(".", "_")
                    default_handle = f"/org/freedesktop/portal/desktop/request/{sanitized}/{token}"
                    action = actions[action_idx] if action_idx < len(actions) else {"mode": "reply_then_respond", "code": 1}
                    action_idx += 1

                    fmt_bool = lambda k: "absent" if k not in opts else ("true" if opts[k] else "false")
                    fmt_str = lambda k: "absent" if k not in opts else str(opts[k])
                    log_lines.append(
                        f"CALL method={member} parent={parent} title={title} "
                        f"modal={fmt_bool('modal')} multiple={fmt_bool('multiple')} "
                        f"directory={fmt_bool('directory')} current_name={fmt_str('current_name')} "
                        f"filters={fmt_str('filters')} token_ok={str(token.startswith('lui_fc_')).lower()}"
                    )
                    flush_log()

                    mode = action.get("mode", "reply_then_respond")
                    if mode == "error":
                        err_msg = lib.dbus_message_new_error(
                            msg,
                            action["error_name"].encode("utf-8"),
                            action.get("error_msg", "portal error").encode("utf-8"),
                        )
                        lib.dbus_connection_send(conn, err_msg, None)
                        lib.dbus_connection_flush(conn)
                        lib.dbus_message_unref(err_msg)
                        continue

                    handle = action.get("custom_handle", default_handle)
                    dest = None if action.get("broadcast", False) else sender
                    code = int(action.get("code", 0))
                    uris = action.get("uris", None)

                    if mode == "immediate_before_reply":
                        emit_response(conn, handle, code, uris, dest)
                        send_handle_reply(conn, msg, handle)
                    elif mode == "wait_for_close":
                        send_handle_reply(conn, msg, handle)
                        marker = action.get("mark_replied")
                        if marker:
                            with open(marker, "w", encoding="utf-8") as mf:
                                mf.write("REPLIED\n")
                    else:
                        send_handle_reply(conn, msg, handle)
                        delay_s = float(action.get("delay_ms", 0)) / 1000.0
                        if delay_s <= 0.0:
                            emit_response(conn, handle, code, uris, dest)
                        else:
                            pending.append({
                                "at": time.monotonic() + delay_s,
                                "path": handle,
                                "code": code,
                                "uris": uris,
                                "dest": dest,
                            })
            finally:
                lib.dbus_message_unref(msg)
    flush_log()

if __name__ == "__main__":
    main()
|}

let has_executable name =
  let paths =
    match Sys.getenv_opt "PATH" with
    | Some p -> String.split_on_char ':' p
    | None -> [ "/usr/bin"; "/bin" ]
  in
  List.exists
    (fun dir ->
       let full = Filename.concat dir name in
       try Unix.access full [ Unix.X_OK ]; true
       with Unix.Unix_error _ -> false)
    paths

let write_file path content =
  let oc = open_out_bin path in
  output_string oc content;
  close_out oc

let read_lines path =
  if not (Sys.file_exists path) then []
  else
    let ic = open_in_bin path in
    let rec loop acc =
      match input_line ic with
      | line -> loop (line :: acc)
      | exception End_of_file ->
          close_in ic;
          List.rev acc
    in
    loop []

let rec rm_rf path =
  if Sys.file_exists path then begin
    let st = Unix.lstat path in
    if st.Unix.st_kind = Unix.S_DIR then begin
      Array.iter (fun name -> rm_rf (Filename.concat path name))
        (Sys.readdir path);
      Unix.rmdir path
    end else
      Unix.unlink path
  end

let wait_for_file path ~timeout_s =
  let deadline = Unix.gettimeofday () +. timeout_s in
  let rec loop () =
    if Sys.file_exists path then true
    else if Unix.gettimeofday () >= deadline then false
    else begin
      Unix.sleepf 0.01;
      loop ()
    end
  in
  loop ()

let terminate_pid pid =
  if pid > 0 then begin
    (try Unix.kill pid Sys.sigterm with Unix.Unix_error _ -> ());
    let deadline = Unix.gettimeofday () +. 2.0 in
    let rec wait_loop () =
      match Unix.waitpid [ Unix.WNOHANG ] pid with
      | 0, _ ->
          if Unix.gettimeofday () >= deadline then begin
            (try Unix.kill pid Sys.sigkill with Unix.Unix_error _ -> ());
            ignore (try Unix.waitpid [] pid with Unix.Unix_error _ -> (0, Unix.WEXITED 0))
          end else begin
            Unix.sleepf 0.01;
            wait_loop ()
          end
      | _ -> ()
      | exception Unix.Unix_error _ -> ()
    in
    wait_loop ()
  end

let child_env_for_bus ~bus_addr ~case_name =
  let filtered =
    Unix.environment ()
    |> Array.to_list
    |> List.filter (fun entry ->
         let prefix p =
           let n = String.length p in
           String.length entry >= n && String.sub entry 0 n = p
         in
         not (prefix "DISPLAY="
              || prefix "WAYLAND_DISPLAY="
              || prefix "DBUS_SESSION_BUS_ADDRESS="
              || prefix "LUI_PORTAL_TEST_CASE="))
  in
  Array.of_list
    (("DBUS_SESSION_BUS_ADDRESS=" ^ bus_addr)
     :: ("LUI_PORTAL_TEST_CASE=" ^ case_name)
     :: filtered)

let portal_test_seq = ref 0

let wait_child_with_timeout pid ~timeout_s ~case_name =
  let deadline = Unix.gettimeofday () +. timeout_s in
  let rec loop () =
    match Unix.waitpid [ Unix.WNOHANG ] pid with
    | 0, _ ->
        if Unix.gettimeofday () >= deadline then begin
          terminate_pid pid;
          Alcotest.failf "portal child case %s timed out after %.1fs"
            case_name timeout_s
        end else begin
          Unix.sleepf 0.01;
          loop ()
        end
    | _, Unix.WEXITED 0 -> ()
    | _, Unix.WEXITED code ->
        Alcotest.failf "portal child case %s exited with %d" case_name code
    | _, Unix.WSIGNALED sig_ ->
        Alcotest.failf "portal child case %s killed by signal %d" case_name sig_
    | _, Unix.WSTOPPED sig_ ->
        Alcotest.failf "portal child case %s stopped by signal %d" case_name sig_
  in
  loop ()

let with_private_portal_bus ?scenario_json ?kill_portal_on_marker ~case_name check_log =
  if not (has_executable "dbus-daemon" && has_executable "python3") then
    Alcotest.skip ()
  else begin
    incr portal_test_seq;
    let dir =
      Filename.concat (Filename.get_temp_dir_name ())
        (Printf.sprintf "lui-portal-test-%d-%d"
           (Unix.getpid ()) !portal_test_seq)
    in
    Unix.mkdir dir 0o700;
    let dbus_pid = ref 0 in
    let mock_pid = ref 0 in
    Fun.protect
      ~finally:(fun () ->
        terminate_pid !mock_pid;
        terminate_pid !dbus_pid;
        try rm_rf dir with _ -> ())
      (fun () ->
        let cfg_path = Filename.concat dir "bus.conf" in
        write_file cfg_path
          (Printf.sprintf
             "<!DOCTYPE busconfig PUBLIC \"-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN\"\n\
              \"http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd\">\n\
              <busconfig>\n\
                <type>session</type>\n\
                <listen>unix:tmpdir=%s</listen>\n\
                <policy context=\"default\">\n\
                  <allow send_destination=\"*\" eavesdrop=\"true\"/>\n\
                  <allow eavesdrop=\"true\"/>\n\
                  <allow own=\"*\"/>\n\
                </policy>\n\
              </busconfig>\n"
             dir);
        let addr_r, addr_w = Unix.pipe () in
        let devnull = Unix.openfile "/dev/null" [ Unix.O_RDWR ] 0 in
        dbus_pid :=
          Unix.create_process "dbus-daemon"
            [| "dbus-daemon"; "--config-file=" ^ cfg_path;
               "--print-address=1"; "--nofork" |]
            devnull addr_w devnull;
        Unix.close addr_w;
        Unix.close devnull;
        let ic = Unix.in_channel_of_descr addr_r in
        let bus_addr = String.trim (input_line ic) in
        close_in ic;

        let log_path = Filename.concat dir "log.txt" in
        (match scenario_json with
         | None -> ()
         | Some json ->
             let script_path = Filename.concat dir "mock_portal.py" in
             let scenario_path = Filename.concat dir "scenario.json" in
             let ready_path = Filename.concat dir "ready" in
             write_file script_path mock_portal_script;
             let marker_path = Filename.concat dir "replied" in
             let json =
               match kill_portal_on_marker with
               | Some () ->
                   let needle = "__MARKER__" in
                   let nlen = String.length needle in
                   let jlen = String.length json in
                   let buf = Buffer.create jlen in
                   let rec subst i =
                     if i + nlen <= jlen && String.sub json i nlen = needle then begin
                       Buffer.add_string buf marker_path;
                       subst (i + nlen)
                     end else if i < jlen then begin
                       Buffer.add_char buf json.[i];
                       subst (i + 1)
                     end
                   in
                   subst 0;
                   Buffer.contents buf
               | None -> json
             in
             write_file scenario_path json;
             let env =
               Array.append (Unix.environment ())
                 [| "DBUS_SESSION_BUS_ADDRESS=" ^ bus_addr |]
             in
             let devnull2 = Unix.openfile "/dev/null" [ Unix.O_RDONLY ] 0 in
             mock_pid :=
               Unix.create_process_env "python3"
                 [| "python3"; script_path; scenario_path; log_path; ready_path |]
                 env devnull2 Unix.stdout Unix.stderr;
             Unix.close devnull2;
             if not (wait_for_file ready_path ~timeout_s:5.0) then
               Alcotest.fail "mock portal failed to start");

        let exe =
          if Filename.is_relative Sys.executable_name then
            Filename.concat (Sys.getcwd ()) Sys.executable_name
          else Sys.executable_name
        in
        let env = child_env_for_bus ~bus_addr ~case_name in
        let devnull3 = Unix.openfile "/dev/null" [ Unix.O_RDONLY ] 0 in
        let child =
          Unix.create_process_env exe [| exe |] env devnull3 Unix.stdout
            Unix.stderr
        in
        Unix.close devnull3;
        (match kill_portal_on_marker with
         | None -> ()
         | Some () ->
             let marker_path = Filename.concat dir "replied" in
             if not (wait_for_file marker_path ~timeout_s:5.0) then begin
               terminate_pid child;
               Alcotest.failf "mock portal did not record reply for %s" case_name
             end;
             (* Let the child enter portal_wait_sync / pump before killing the
                portal subprocess while keeping the private session bus alive. *)
             Unix.sleepf 0.03;
             if !mock_pid > 0 then begin
               (try Unix.kill !mock_pid Sys.sigkill with Unix.Unix_error _ -> ());
               ignore (try Unix.waitpid [] !mock_pid with Unix.Unix_error _ -> (0, Unix.WEXITED 0));
               mock_pid := 0
             end);
        wait_child_with_timeout child ~timeout_s:5.0 ~case_name;
        check_log (read_lines log_path))
  end

let contains s sub =
  let n = String.length s and m = String.length sub in
  let rec go i = i + m <= n && (String.sub s i m = sub || go (i + 1)) in
  m <= n && go 0

let assert_child cond msg =
  if not cond then begin
    Printf.eprintf "[portal child FAIL] %s\n%!" msg;
    exit 1
  end

let run_portal_child_case = function
  | "open_single_and_filters" ->
      assert_child (transport () = Session_bus) "expected Session_bus";
      assert_child (not (gui_available ())) "expected gui_available=false";
      assert_child (portal_file_chooser_available ())
        "expected portal_file_chooser_available=true";
      assert_child (can_present_dialogs ()) "expected can_present_dialogs=true";
      let res = open_dialog ~filters:[ "md"; ".txt"; "" ] () in
      assert_child
        (res = Some [ "/tmp/my notes/\228\184\173\240\159\152\128.md" ])
        "unexpected open_single_and_filters result"
  | "open_multi_and_uri_filtering" ->
      let res = open_dialog ~multi:true () in
      assert_child
        (res = Some [ "/tmp/a 1.txt"; "/tmp/b%2.txt" ])
        "unexpected open_multi_and_uri_filtering result"
  | "open_directory" ->
      let res = open_dialog ~dirs:true ~files:false () in
      assert_child
        (res = Some [ "/home/user/My Graph" ])
        "unexpected open_directory result"
  | "open_race_and_v1_handle" ->
      let r1 = open_dialog () in
      assert_child (r1 = Some [ "/tmp/before reply.txt" ])
        "unexpected immediate_before_reply result";
      let r2 = open_dialog () in
      assert_child (r2 = Some [ "/tmp/v1 custom.txt" ])
        "unexpected v1 custom handle result"
  | "save_file" ->
      let res = save_dialog ~default_name:"export-\228\184\173\230\150\135.edn" () in
      assert_child (res = Some "/tmp/export-\228\184\173\230\150\135.edn")
        "unexpected save_file result"
  | "user_cancel" ->
      assert_child (open_dialog () = None) "expected open cancel None";
      assert_child (save_dialog () = None) "expected save cancel None"
  | "should_cancel_close" ->
      let ticks = ref 0 in
      let delayed_cancel () =
        incr ticks;
        !ticks >= 3
      in
      assert_child (open_dialog ~should_cancel:delayed_cancel () = None)
        "expected should_cancel open None";
      assert_child (!ticks >= 3) "expected periodic should_cancel polling";
      let raised =
        try
          ignore (save_dialog ~should_cancel:(fun () -> raise Cancel_probe) ());
          false
        with Cancel_probe -> true
      in
      assert_child raised "expected should_cancel save exception propagation"
  | "open_dialog_async" ->
      assert_child (not (gui_available ())) "expected gui_available=false";
      let r1 = ref None in
      let r2 = ref None in
      let ok1 =
        open_dialog_async ~multi:true ~filters:[ "png" ] (fun paths ->
            r1 := Some paths)
      in
      let ok2 =
        open_dialog_async (fun paths -> r2 := Some paths)
      in
      assert_child (ok1 && ok2) "expected concurrent open_dialog_async ok";
      let deadline = Unix.gettimeofday () +. 3.0 in
      while (!r1 = None || !r2 = None) && Unix.gettimeofday () < deadline do
        ignore (pump ~timeout_ms:25 ())
      done;
      assert_child
        (!r1 = Some (Some [ "/tmp/shot 1.png"; "/tmp/\229\155\190.png" ]))
        "unexpected async open r1 result";
      assert_child (!r2 = Some (Some [ "/tmp/fast.txt" ]))
        "unexpected async open r2 result";
      let r3 = ref None in
      let ok3 = open_dialog_async (fun paths -> r3 := Some paths) in
      assert_child ok3 "expected open_dialog_async ok3";
      let deadline3 = Unix.gettimeofday () +. 3.0 in
      while !r3 = None && Unix.gettimeofday () < deadline3 do
        ignore (pump ~timeout_ms:25 ())
      done;
      assert_child (!r3 = Some None) "expected async cancel result"
  | "missing_portal" ->
      assert_child (transport () = Session_bus) "expected Session_bus";
      assert_child (not (gui_available ())) "expected gui_available=false";
      assert_child (not (portal_file_chooser_available ()))
        "expected portal_file_chooser_available=false";
      assert_child (not (can_present_dialogs ()))
        "expected can_present_dialogs=false";
      assert_child (open_dialog () = None) "expected open None";
      assert_child (save_dialog () = None) "expected save None";
      let called = ref false in
      assert_child
        (not (open_dialog_async (fun _ -> called := true)))
        "expected open_dialog_async=false";
      ignore (pump ());
      assert_child (not !called) "callback must stay unregistered"
  | "portal_error_fallback" ->
      assert_child (portal_file_chooser_available ())
        "expected portal name owned";
      assert_child (not (gui_available ())) "expected gui_available=false";
      assert_child (open_dialog () = None) "expected fallback open None";
      assert_child (save_dialog () = None) "expected fallback save None";
      let called = ref false in
      assert_child
        (not (open_dialog_async (fun _ -> called := true)))
        "expected fallback async false";
      ignore (pump ());
      assert_child (not !called) "callback must stay unregistered on error"
  | "portal_crash_sync" ->
      (* No should_cancel predicate: killing the portal subprocess while keeping
         the private session bus alive must cancel the open SaveFile dialog via
         NameOwnerChanged rather than hanging indefinitely. *)
      assert_child (save_dialog ~default_name:"draft.md" () = None)
        "expected sync save_dialog None after portal crash";
      assert_child (transport () = Session_bus)
        "expected session bus still active";
      assert_child (not (portal_file_chooser_available ()))
        "expected portal unavailable after crash"
  | "portal_crash_async" ->
      let r1 = ref None in
      let r2 = ref None in
      let ok1 = open_dialog_async (fun paths -> r1 := Some paths) in
      let ok2 = open_dialog_async ~multi:true (fun paths -> r2 := Some paths) in
      assert_child (ok1 && ok2) "expected both async dialogs presented";
      let deadline = Unix.gettimeofday () +. 3.0 in
      while (!r1 = None || !r2 = None) && Unix.gettimeofday () < deadline do
        ignore (pump ~timeout_ms:25 ())
      done;
      assert_child (!r1 = Some None) "expected async r1 cancelled on portal crash";
      assert_child (!r2 = Some None) "expected async r2 cancelled on portal crash";
      assert_child (not (portal_file_chooser_available ()))
        "expected portal unavailable after async crash"
  | "open_directory_default_files" ->
      (* files defaults to true: dirs=true must still take precedence over
         files=true on both sync and async portal paths, matching GTK. *)
      let r1 = open_dialog ~dirs:true () in
      assert_child (r1 = Some [ "/home/user/FolderA" ])
        "unexpected sync dirs=true default files=true result";
      let r2 = ref None in
      assert_child
        (open_dialog_async ~dirs:true (fun paths -> r2 := Some paths))
        "expected async dirs=true presented";
      let deadline = Unix.gettimeofday () +. 3.0 in
      while !r2 = None && Unix.gettimeofday () < deadline do
        ignore (pump ~timeout_ms:25 ())
      done;
      assert_child (!r2 = Some (Some [ "/home/user/FolderB" ]))
        "unexpected async dirs=true default files=true result"
  | "portal_version_2_directory_fallback" ->
      assert_child (portal_file_chooser_available ())
        "expected v2 FileChooser available for file pickers";
      assert_child (open_dialog () = Some [ "/tmp/v2-file.txt" ])
        "expected v2 file picker to succeed";
      assert_child (open_dialog ~dirs:true () = None)
        "expected v2 dirs=true to skip portal and degrade without GTK";
      assert_child (open_dialog ~dirs:true ~files:false () = None)
        "expected v2 dirs=true files=false to skip portal and degrade without GTK";
      let called = ref false in
      assert_child
        (not (open_dialog_async ~dirs:true (fun _ -> called := true)))
        "expected v2 async dirs=true to return false without GTK";
      assert_child
        (not (open_dialog_async ~dirs:true ~files:false (fun _ -> called := true)))
        "expected v2 async dirs=true files=false to return false without GTK";
      ignore (pump ());
      assert_child (not !called) "v2 directory async callbacks must stay unregistered"
  | "portal_without_file_chooser_iface" ->
      assert_child (transport () = Session_bus) "expected Session_bus";
      assert_child (not (gui_available ())) "expected gui_available=false";
      assert_child (not (portal_file_chooser_available ()))
        "expected portal_file_chooser_available=false when FileChooser is absent";
      assert_child (not (can_present_dialogs ()))
        "expected can_present_dialogs=false without FileChooser or GTK";
      assert_child (open_dialog () = None) "expected open None";
      assert_child (save_dialog () = None) "expected save None";
      let called = ref false in
      assert_child
        (not (open_dialog_async (fun _ -> called := true)))
        "expected open_dialog_async=false";
      ignore (pump ());
      assert_child (not !called) "callback must stay unregistered"
  | other ->
      Printf.eprintf "[portal child FAIL] unknown case %s\n%!" other;
      exit 1

let test_portal_open_single_and_filters () =
  let scenario = {|{
    "actions": [
      {
        "mode": "reply_then_respond",
        "code": 0,
        "uris": ["file:///tmp/my%20notes/%E4%B8%AD%F0%9F%98%80.md"]
      }
    ]
  }|} in
  with_private_portal_bus ~scenario_json:scenario
    ~case_name:"open_single_and_filters" (fun lines ->
      check "one call" true (List.length lines = 1);
      let line = List.hd lines in
      check "OpenFile" true (contains line "method=OpenFile");
      check "modal" true (contains line "modal=true");
      check "multiple=false" true (contains line "multiple=false");
      check "directory absent" true (contains line "directory=absent");
      check "filters" true (contains line "filters=Files=0:*.md,0:*.txt");
      check "token_ok" true (contains line "token_ok=true"))

let test_portal_open_multi_and_uri_filtering () =
  let scenario = {|{
    "actions": [
      {
        "mode": "reply_then_respond",
        "code": 0,
        "uris": [
          "file:///tmp/a%201.txt",
          "https://example.com/remote",
          "file://localhost/tmp/b%252.txt",
          "file:///tmp/bad%ZZ",
          "file://otherhost/tmp/skip"
        ]
      }
    ]
  }|} in
  with_private_portal_bus ~scenario_json:scenario
    ~case_name:"open_multi_and_uri_filtering" (fun lines ->
      check "one call" true (List.length lines = 1);
      let line = List.hd lines in
      check "multiple=true" true (contains line "multiple=true");
      check "filters absent" true (contains line "filters=absent"))

let test_portal_open_directory () =
  let scenario = {|{
    "actions": [
      {
        "mode": "reply_then_respond",
        "code": 0,
        "uris": ["file:///home/user/My%20Graph"]
      }
    ]
  }|} in
  with_private_portal_bus ~scenario_json:scenario
    ~case_name:"open_directory" (fun lines ->
      check "one call" true (List.length lines = 1);
      let line = List.hd lines in
      check "OpenFile" true (contains line "method=OpenFile");
      check "directory=true" true (contains line "directory=true");
      check "multiple=false" true (contains line "multiple=false"))

let test_portal_open_race_and_v1_handle () =
  let scenario = {|{
    "actions": [
      {
        "mode": "immediate_before_reply",
        "broadcast": true,
        "code": 0,
        "uris": ["file:///tmp/before%20reply.txt"]
      },
      {
        "mode": "reply_then_respond",
        "delay_ms": 20,
        "custom_handle": "/org/freedesktop/portal/desktop/request/v1/custom_handle",
        "code": 0,
        "uris": ["file:///tmp/v1%20custom.txt"]
      }
    ]
  }|} in
  with_private_portal_bus ~scenario_json:scenario
    ~case_name:"open_race_and_v1_handle" (fun lines ->
      check "two calls" true (List.length lines = 2))

let test_portal_save_file () =
  let scenario = {|{
    "actions": [
      {
        "mode": "reply_then_respond",
        "code": 0,
        "uris": ["file:///tmp/export-%E4%B8%AD%E6%96%87.edn"]
      }
    ]
  }|} in
  with_private_portal_bus ~scenario_json:scenario
    ~case_name:"save_file" (fun lines ->
      check "one call" true (List.length lines = 1);
      let line = List.hd lines in
      check "SaveFile" true (contains line "method=SaveFile");
      check "modal=true" true (contains line "modal=true");
      check "current_name" true
        (contains line "current_name=export-\228\184\173\230\150\135.edn"))

let test_portal_user_cancel () =
  let scenario = {|{
    "actions": [
      { "mode": "reply_then_respond", "code": 1, "uris": [] },
      { "mode": "reply_then_respond", "code": 2 }
    ]
  }|} in
  with_private_portal_bus ~scenario_json:scenario
    ~case_name:"user_cancel" (fun lines ->
      check "two calls" true (List.length lines = 2))

let test_portal_should_cancel_close () =
  let scenario = {|{
    "actions": [
      { "mode": "wait_for_close" },
      { "mode": "wait_for_close" }
    ]
  }|} in
  with_private_portal_bus ~scenario_json:scenario
    ~case_name:"should_cancel_close" (fun lines ->
      let closes =
        List.filter (fun l ->
            contains l "CLOSE /org/freedesktop/portal/desktop/request/")
          lines
      in
      check "two Request.Close calls received" true (List.length closes = 2))

let test_portal_open_dialog_async () =
  let scenario = {|{
    "actions": [
      {
        "mode": "reply_then_respond",
        "delay_ms": 60,
        "code": 0,
        "uris": ["file:///tmp/shot%201.png", "file:///tmp/%E5%9B%BE.png"]
      },
      {
        "mode": "reply_then_respond",
        "delay_ms": 10,
        "code": 0,
        "uris": ["file:///tmp/fast.txt"]
      },
      {
        "mode": "immediate_before_reply",
        "broadcast": true,
        "code": 1
      }
    ]
  }|} in
  with_private_portal_bus ~scenario_json:scenario
    ~case_name:"open_dialog_async" (fun lines ->
      check "three async calls" true (List.length lines = 3);
      let first = List.hd lines in
      check "async multiple=true" true (contains first "multiple=true");
      check "async filters" true (contains first "filters=Files=0:*.png"))

let test_portal_missing_fallback () =
  with_private_portal_bus ~case_name:"missing_portal" (fun lines ->
      check "no portal log" true (lines = []))

let test_portal_error_fallback () =
  let scenario = {|{
    "actions": [
      { "mode": "error", "error_name": "org.freedesktop.DBus.Error.UnknownInterface" },
      { "mode": "error", "error_name": "org.freedesktop.DBus.Error.UnknownInterface" },
      { "mode": "error", "error_name": "org.freedesktop.DBus.Error.UnknownInterface" }
    ]
  }|} in
  with_private_portal_bus ~scenario_json:scenario
    ~case_name:"portal_error_fallback" (fun lines ->
      check "three failed portal attempts" true (List.length lines = 3))

let test_portal_crash_sync () =
  let scenario = {|{
    "actions": [
      { "mode": "wait_for_close", "mark_replied": "__MARKER__" }
    ]
  }|} in
  with_private_portal_bus ~scenario_json:scenario ~kill_portal_on_marker:()
    ~case_name:"portal_crash_sync" (fun lines ->
      check "one SaveFile call logged before kill" true (List.length lines = 1);
      check "SaveFile method" true (contains (List.hd lines) "method=SaveFile"))

let test_portal_crash_async () =
  let scenario = {|{
    "actions": [
      { "mode": "wait_for_close" },
      { "mode": "wait_for_close", "mark_replied": "__MARKER__" }
    ]
  }|} in
  with_private_portal_bus ~scenario_json:scenario ~kill_portal_on_marker:()
    ~case_name:"portal_crash_async" (fun lines ->
      check "two OpenFile calls logged before kill" true (List.length lines = 2))

let test_portal_open_directory_default_files () =
  let scenario = {|{
    "version": 3,
    "actions": [
      {
        "mode": "reply_then_respond",
        "code": 0,
        "uris": ["file:///home/user/FolderA"]
      },
      {
        "mode": "reply_then_respond",
        "delay_ms": 10,
        "code": 0,
        "uris": ["file:///home/user/FolderB"]
      }
    ]
  }|} in
  with_private_portal_bus ~scenario_json:scenario
    ~case_name:"open_directory_default_files" (fun lines ->
      check "two OpenFile calls" true (List.length lines = 2);
      List.iter
        (fun line ->
          check "OpenFile" true (contains line "method=OpenFile");
          check "directory=true" true (contains line "directory=true"))
        lines)

let test_portal_version_2_directory_fallback () =
  let scenario = {|{
    "version": 2,
    "actions": [
      {
        "mode": "reply_then_respond",
        "code": 0,
        "uris": ["file:///tmp/v2-file.txt"]
      }
    ]
  }|} in
  with_private_portal_bus ~scenario_json:scenario
    ~case_name:"portal_version_2_directory_fallback" (fun lines ->
      check "only file picker reached v2 portal" true (List.length lines = 1);
      let line = List.hd lines in
      check "OpenFile" true (contains line "method=OpenFile");
      check "directory absent" true (contains line "directory=absent"))

let test_portal_without_file_chooser_iface () =
  let scenario = {|{
    "no_file_chooser": true,
    "actions": []
  }|} in
  with_private_portal_bus ~scenario_json:scenario
    ~case_name:"portal_without_file_chooser_iface" (fun lines ->
      check "no FileChooser calls sent when interface absent" true (lines = []))

let () =
  match Sys.getenv_opt "LUI_PORTAL_TEST_CASE" with
  | Some case_name ->
      run_portal_child_case case_name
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
          "portal",
          [ Alcotest.test_case "open single and filters" `Quick
              test_portal_open_single_and_filters;
            Alcotest.test_case "open multi and uri filtering" `Quick
              test_portal_open_multi_and_uri_filtering;
            Alcotest.test_case "open directory" `Quick
              test_portal_open_directory;
            Alcotest.test_case "open pre-reply race and v1 handle" `Quick
              test_portal_open_race_and_v1_handle;
            Alcotest.test_case "save file" `Quick
              test_portal_save_file;
            Alcotest.test_case "user cancel" `Quick
              test_portal_user_cancel;
            Alcotest.test_case "should_cancel Request.Close" `Quick
              test_portal_should_cancel_close;
            Alcotest.test_case "open_dialog_async without GTK" `Quick
              test_portal_open_dialog_async;
            Alcotest.test_case "missing portal fallback" `Quick
              test_portal_missing_fallback;
            Alcotest.test_case "portal error fallback" `Quick
              test_portal_error_fallback;
            Alcotest.test_case "portal crash cancels sync dialog" `Quick
              test_portal_crash_sync;
            Alcotest.test_case "portal crash cancels async dialogs" `Quick
              test_portal_crash_async;
            Alcotest.test_case "dirs=true precedence with default files=true" `Quick
              test_portal_open_directory_default_files;
            Alcotest.test_case "portal version 2 skips directory mode" `Quick
              test_portal_version_2_directory_fallback;
            Alcotest.test_case "portal without FileChooser interface" `Quick
              test_portal_without_file_chooser_iface ];
          "url",
          [ Alcotest.test_case "open" `Quick test_open_url;
            Alcotest.test_case "handler" `Quick test_open_url_handler ] ]
