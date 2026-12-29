module Host = Lui_sdl3
module Raw = Sdl3.Sdl
module Types = Sdl3.T

let require = function Ok value -> value | Error (`Msg message) -> Alcotest.fail message

let with_windows f =
  require (Host.init Host.Init.video);
  Fun.protect ~finally:Host.quit (fun () ->
    let first = Host.create_window "first" ~w:100 ~h:80 Host.Window.hidden |> require in
    Fun.protect ~finally:(fun () -> Host.destroy_window first) (fun () ->
      let second = Host.create_window "second" ~w:100 ~h:80 Host.Window.hidden |> require in
      Fun.protect ~finally:(fun () -> Host.destroy_window second) (fun () -> f first second)))

let text_input_is_window_scoped () = with_windows (fun first second ->
  Host.start_text_input first;
  Host.start_text_input second;
  Host.stop_text_input first;
  Alcotest.(check bool) "first stopped" false (Host.is_text_input_active first);
  Alcotest.(check bool) "second remains active" true (Host.is_text_input_active second);
  Host.stop_text_input second)

let window_events_keep_logical_and_pixel_sizes_distinct () = with_windows (fun first _ ->
  let raw = Raw.Event.create () in
  let payload = Raw.Event.(get raw window) in
  Types.WindowEvent.set payload Types.WindowEvent.typ Raw.event_window_pixel_size_changed;
  Types.WindowEvent.set payload Types.WindowEvent.window_id (Host.get_window_id first);
  Types.WindowEvent.set payload Types.WindowEvent.data1 200;
  Types.WindowEvent.set payload Types.WindowEvent.data2 160;
  Types.WindowEvent.set payload Types.WindowEvent.timestamp 0x100000001L;
  Raw.Event.flushs 0 65535;
  Raw.Event.push raw |> require;
  let event = Host.Event.create () in
  Alcotest.(check bool) "event dequeued" true (Host.wait_event_timeout (Some event) 100);
  let snapshot = Host.Event.value event in
  Alcotest.(check bool) "pixel resize remains distinct" true
    (snapshot.kind = Host.Event.Window (Pixel_size_changed, 200, 160));
  Alcotest.(check (pair int int)) "logical size stays unchanged" (100, 80) (Host.get_window_size first);
  Alcotest.(check bool) "timestamp retains all bits" true (snapshot.timestamp_ns > 0xffffffffL);
  Host.push_key_event first ~down:true ~scancode:30 ~keycode:49 ~keymod:Host.Kmod.shift ~repeat:false;
  Alcotest.(check bool) "key dequeued" true (Host.wait_event_timeout (Some event) 100);
  Alcotest.(check bool) "previous snapshot remains owned" true
    (snapshot.kind = Host.Event.Window (Pixel_size_changed, 200, 160));
  Alcotest.(check bool) "key fields decoded" true
    (match (Host.Event.value event).kind with
     | Key_down key ->
         let translate keymod = Sdl3.Categories.Keyboard.Scancode.get_key_from 30 keymod false in
         key.scancode = 30 && key.keycode = 49
         && key.modified_keycode = translate Host.Kmod.shift
         && key.modified_keycode <> translate 0
         && key.keymod = Host.Kmod.shift && not key.repeat
     | _ -> false))

let cross_domain_work_wakes_ui () = with_windows (fun _ _ ->
  Raw.Event.flushs 0 65535;
  let ui = Domain.self () in
  let ran_on = ref None in
  let producer = Domain.spawn (fun () ->
    Host.run_on_main_thread (fun () -> ran_on := Some (Domain.self ()))) in
  Domain.join producer;
  let event = Host.Event.create () in
  Alcotest.(check bool) "work wakes event wait" true
    (Host.wait_event_timeout (Some event) 500);
  Alcotest.(check bool) "callback ran on waiting UI domain" true
    (!ran_on = Some ui))

let popup_pointer_coordinates () = with_windows (fun first _ ->
  let window = Host.create_popup_window first ~tooltip:false
      ~x:20 ~y:30 ~w:40 ~h:35 in
  let popup = match window with Error _ -> None | Ok w -> Some w in
  Fun.protect ~finally:(fun () -> Option.iter Host.destroy_window popup) (fun () ->
    let window_id = Host.get_window_id (Option.value popup ~default:first) in
    let e = Host.Event.(of_event (make ~window_id
      (Mouse_button_down { x = 3.; y = 5.; clicks = 2; button = 1 }))) in
    let routed = Host.Event.map_pointer (fun x y -> 20. +. x, 30. +. y) e in
    let raw = Ctypes.(from_voidp Types.event_raw (ptr_of_raw_address (Host.Event.unsafe_ptr routed))) in
    let b = Raw.Event.(get raw button) in
    Alcotest.(check bool) "native consumers see the mapped click" true
      Types.MouseButtonEvent.(get b typ = Raw.event_mouse_button_down && get b down
        && get b window_id = Host.get_window_id (Option.value popup ~default:first)
        && get b x = 23. && get b y = 35. && get b clicks = 2 && get b button = 1);
    ignore (Sys.opaque_identity routed);
    Alcotest.(check bool) "pointer reaches parent coordinates" true
      ((Host.Event.value routed).kind =
        Host.Event.Mouse_button_down { x = 23.; y = 35.; clicks = 2; button = 1 });
    Alcotest.(check int) "child window identity retained" window_id
      (Host.Event.value routed).window_id))

let touchscreen () = with_windows (fun first _ ->
  let open Host.Touch in
  let t = create () in
  let handle = handle ~drag_at:(fun ~x ~y -> x = 0. && y = 50.) t ~width:200. ~height:100. in
  let window_id = Host.get_window_id first in
  let e = Host.Event.create () in
  Raw.Event.flushs 0 65535;
  let finger ?(device=1L) typ id ms x y =
    (* SDL_TouchFingerEvent has two Uint64 IDs, even on Win64 where
       the binding's unsigned long fields are only 32 bits. *)
    let bytes = Bytes.make 56 '\000' in
    Bytes.set_int32_ne bytes 0 (Int32.of_int typ);
    Bytes.set_int64_ne bytes 8 (Int64.mul ms 1_000_000L);
    Bytes.set_int64_ne bytes 16 device;
    Bytes.set_int64_ne bytes 24 id;
    Bytes.set_int32_ne bytes 32 (Int32.bits_of_float x);
    Bytes.set_int32_ne bytes 36 (Int32.bits_of_float y);
    Bytes.set_int32_ne bytes 52 (Int32.of_int window_id);
    let raw = Raw.Event.create () in
    let buffer = Raw.Event.(get raw padding) in
    Bytes.iteri (fun i c -> Ctypes.CArray.set buffer i (Unsigned.UChar.of_int (Char.code c))) bytes;
    Raw.Event.push raw |> require;
    Alcotest.(check bool) "contact dequeued" true (Host.wait_event_timeout (Some e) 100);
    Alcotest.(check int) "touch window" window_id (Host.Event.value e).window_id;
    Option.get (handle e)
  in
  let down = finger Raw.event_finger_down and move = finger Raw.event_finger_motion
  and up = finger Raw.event_finger_up in
  let expect label expected actual = Alcotest.(check bool) label true (expected = actual) in
  expect "ignore pen down" [] (finger ~device:(-2L) Raw.event_finger_down 1L 1L 0.5 0.5);
  expect "no duplicate pen tap" [] (finger ~device:(-2L) Raw.event_finger_up 1L 2L 0.5 0.5);
  expect "defer tap" [] (down 1L 1L 0.5 0.5);
  expect "jitter" [] (move 1L 5L 0.53125 0.5);
  expect "one tap at origin" [Tap {x=100.; y=50.}] (up 1L 10L 0.53125 0.5);
  expect "new contact" [] (down 1L 20L 0.5 0.5);
  let swipe = [Scroll {x=100.; y=50.; dx=0.; dy= -25.}] in
  expect "swipe" swipe (move 1L 40L 0.5 0.25);
  expect "no click" [] (up 1L 41L 0.5 0.25);
  expect "deceleration" true
    (match tick t ~now_ns:61_000_000L with
     | [Scroll {dy; _}] -> dy < 0. && dy > -25.
     | _ -> false);
  expect "interrupt" [] (down 1L 80L 0.5 0.5);
  expect "stop inertia" false (active t);
  expect "another swipe" swipe (move 1L 100L 0.5 0.25);
  let second = 0x100000001L in
  expect "take over" [Pinch {phase=`Begin; x=125.; y=25.; scale=1.}]
    (down second 101L 0.75 0.25);
  expect "midpoint and scale" [Pinch {phase=`Update; x=150.; y=25.; scale=2.}]
    (move second 110L 1. 0.25);
  expect "end once" [Pinch {phase=`End; x=150.; y=25.; scale=1.}]
    (up second 120L 1. 0.25);
  expect "remaining finger moved" [] (move 1L 121L 0.25 0.25);
  expect "resume pinch" [Pinch {phase=`Begin; x=100.; y=25.; scale=1.}]
    (down second 122L 0.75 0.25);
  expect "cancel pinch" [Pinch {phase=`End; x=100.; y=25.; scale=1.}]
    (finger Raw.event_finger_canceled second 123L 0.75 0.25);
  expect "no trailing click" [] (up 1L 125L 0.5 0.25);
  expect "grip captures" [Drag {phase=`Begin; x=0.; y=50.}] (down 1L 130L 0. 0.5);
  expect "drag outside grip" [Drag {phase=`Update; x=50.; y=50.}] (move 1L 140L 0.25 0.5);
  expect "release grip before pinch"
    [Drag {phase=`End; x=50.; y=50.}; Pinch {phase=`Begin; x=100.; y=50.; scale=1.}]
    (down second 150L 0.75 0.5);
  ignore (cancel t);
  ignore (down 1L 160L 0. 0.5);
  expect "release on focus loss" [Drag {phase=`End; x=0.; y=50.}] (cancel t);
  expect "no duplicate release" [] (up 1L 170L 0. 0.5);
  expect "no trailing inertia" false (active t))

let () = Alcotest.run "lui_sdl3" [
  "Touch", [Alcotest.test_case "touchscreen gestures" `Quick touchscreen];
  "SDL3", [
    Alcotest.test_case "window-scoped IME" `Quick text_input_is_window_scoped;
    Alcotest.test_case "owned event snapshots and pixel sizes" `Quick window_events_keep_logical_and_pixel_sizes_distinct;
    Alcotest.test_case "cross-domain work wakes UI" `Quick cross_domain_work_wakes_ui;
    Alcotest.test_case "popup pointer coordinates" `Quick popup_pointer_coordinates;
  ]
]
