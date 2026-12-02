(* Win32 window driver: creates the host window through [Lui_win32]
   (a Win32 CreateWindowW path — this build has no SDL, so the
   window, the decoded event queue, the IMM32 hooks and the DIB
   present all live in lui_window_windows_stubs.c), wires [Lui_host]
   with the renderer ladder below, feeds decoded events through
   [Lui_window.Ui] into [Lui_app.dispatch_event], serves the
   [Lui_a11y] tree through [Lui_ax_windows] (the window procedure
   forwards WM_GETOBJECT to the bridge — see the stubs) and hosts
   the desktop shell through [Lui_shell_windows].

   TODO multi-window: this driver is single-window. Port per
   platform/native/MULTIWINDOW.md — the pure Lui_window.Multi registry
   works unchanged: key surfaces by HWND, WndProc already receives
   the window handle for routing, WM_DPICHANGED feeds
   apply_drawable, WM_SETFOCUS/WM_KILLFOCUS drive the focused-window
   slot, WM_CLOSE unregisters and tears down one surface.

   Renderer ladder (see [Lui_window_windows.ladder]): the default
   tries [Lui_d3d11] on the window's HWND (a real DXGI swapchain),
   then a [Lui_d3d11] offscreen target whose frames are read back
   and blitted through the DIB path; "gl" reports unavailable on
   this build (no GL bindings installed) and falls through; "0"|"cpu"
   renders with [Lui_raster] and presents damaged rects (or the whole
   frame) via StretchDIBits. Every failed rung falls to the next,
   ending at a no-op loop renderer — the process never crashes for
   want of a GPU or display.

   Flags: --width N --height N --headless N. *)

open Lui_window

let log fmt = Printf.printf (fmt ^^ "\n%!")
let warn fmt = Printf.eprintf (fmt ^^ "\n%!")

let perf_s = Lui_win32.perf_s

type stats = {
  mutable frames : int;
  mutable acc_ms : float;
  mutable min_ms : float;
  mutable max_ms : float;
}

let stats_update st ms =
  st.frames <- st.frames + 1;
  st.acc_ms <- st.acc_ms +. ms;
  st.min_ms <- Float.min st.min_ms ms;
  st.max_ms <- Float.max st.max_ms ms

let stats_report st renderer_name =
  if st.frames > 0 then begin
    let avg = st.acc_ms /. float st.frames in
    log "stats: frames=%d fps=%.0f frame_ms=%.2f (min %.2f max %.2f) renderer=%s"
      st.frames (1000. /. Float.max avg 0.001) avg st.min_ms st.max_ms
      renderer_name;
    st.frames <- 0;
    st.acc_ms <- 0.;
    st.min_ms <- 1e9;
    st.max_ms <- 0.
  end

let () =
  let cfg =
    match parse_args (List.tl (Array.to_list Sys.argv)) with
    | Ok c -> c
    | Error msg ->
      warn "%s\nusage: lui_window_windows [--width N] [--height N] [--headless N]"
        msg;
      exit 2
  in
  let headless = Option.is_some cfg.headless_frames in
  let rungs =
    Lui_window_windows.ladder
      ~env:(try Sys.getenv "LUI_GPU" with Not_found -> "")
  in
  (* The window is created before renderer selection: the D3D11 rung
     wants the HWND for its swapchain, and a hidden window still owns
     a full Win32 message pump for headless runs. *)
  let hwnd =
    Lui_win32.create_window ~w:cfg.width ~h:cfg.height
      ~title:"lui_window_windows" ~hidden:headless
  in
  (* Client area in device pixels — under per-monitor-v2 awareness
     client coordinates are physical pixels, which is what the paint
     pass, the hit-test mirror and the DIB present all use. *)
  let drawable () =
    match Lui_win32.client_size hwnd with
    | 0, 0 -> (cfg.width, cfg.height)
    | d -> d
  in
  let dw, dh = drawable () in
  let scale = Float.max 0.01 (Lui_win32.dpi_scale hwnd) in
  (* Renderer selection. The ladder attempt's [state] keeps the live
     [Lui_d3d11.t] (when a D3D11 rung won) for release at shutdown;
     [present_last] remembers the last blitted frame so a WM_PAINT
     can be answered without a full repaint. *)
  let present_last = ref None in
  (* The ladder walk returns the renderer plus the live [Lui_d3d11.t]
     (when a D3D11 rung won) as the attempt state so shutdown can
     release the device. The walk/demote sequencing lives in
     [Lui_window.Renderer_ladder]; this supplies the per-rung init. *)
  let try_rung rung ~rest:_ =
    let attempt renderer state =
      Some { Renderer_ladder.renderer; state }
    in
    match rung with
    | Lui_window_windows.Cpu -> (
      (* CPU rung: Lui_raster renders the scene; StretchDIBits
         uploads the damaged rects (or the whole frame). *)
      match
        let rr = Lui_raster.Renderer.create () in
        { Lui_host.name = "lui_raster+dib";
          render =
            (fun s ->
               let dirty = Lui_raster.Renderer.render rr s in
               let img = Lui_raster.Renderer.image rr in
               let pix = img.Lui_raster.Image.pix in
               let stride = img.Lui_raster.Image.stride / 4 in
               let w = img.Lui_raster.Image.w
               and h = img.Lui_raster.Image.h in
               if Lui_raster.Renderer.whole rr || dirty = [] then
                 ignore (Lui_win32.present_frame hwnd pix ~w ~h)
               else
                 List.iter
                   (fun (r : Lui_scene.irect) ->
                      ignore
                        (Lui_win32.present_region hwnd ~x0:r.x0
                           ~y0:r.y0 ~x1:r.x1 ~y1:r.y1 ~pix ~stride))
                   dirty;
               present_last := Some (pix, w, h);
               pix) }
      with
      | r -> attempt r None
      | exception e ->
        warn "cpu rung init failed: %s" (Printexc.to_string e);
        None)
    | Lui_window_windows.D3d11 -> (
      (* Default rung: first a swapchain on the window's HWND —
         real presentation with GPU rasterization — then an
         offscreen render target whose frames are read back and
         uploaded through the same DIB path as the CPU rung.
         [Lui_d3d11.render] auto-resizes its target to the scene
         size, so resizes need no extra plumbing. *)
      let try_hwnd () =
        match Lui_d3d11.init_hwnd hwnd ~w:dw ~h:dh with
        | Ok d ->
          attempt
            { Lui_host.name = "lui_d3d11 (hwnd)";
              render =
                (fun s ->
                   Lui_d3d11.render d s;
                   Bytes.empty) }
            (Some d)
        | Error e ->
          warn "lui_d3d11.init_hwnd failed: %s" e;
          None
      in
      let try_offscreen () =
        match Lui_d3d11.init_offscreen ~w:dw ~h:dh with
        | Ok d ->
          attempt
            { Lui_host.name = "lui_d3d11 (offscreen+blit)";
              render =
                (fun s ->
                   Lui_d3d11.render d s;
                   let px =
                     Lui_d3d11.read_frame d ~w:s.Lui_scene.width
                       ~h:s.Lui_scene.height
                   in
                   ignore
                     (Lui_win32.present_frame hwnd px
                        ~w:s.Lui_scene.width
                        ~h:s.Lui_scene.height);
                   present_last :=
                     Some (px, s.Lui_scene.width, s.Lui_scene.height);
                   px) }
            (Some d)
        | Error e ->
          warn "lui_d3d11.init_offscreen failed: %s" e;
          None
      in
      match try_hwnd () with
      | Some v -> Some v
      | None -> try_offscreen ())
    | Lui_window_windows.Gl ->
      (* This build carries no GL bindings (SDL3/OpenGL bindings are not
         installed on the VM), so the rung can only report and
         yield — a build that links Lui_gl would create a WGL
         context on the HWND here. *)
      warn "lui_gl unavailable on this build (no GL bindings)";
      None
    | Lui_window_windows.Noop ->
      attempt Lui_window_windows.noop_renderer None
  in
  let ladder_t =
    Renderer_ladder.create
      ~warn:(fun m -> warn "%s" m)
      ~release:(fun a ->
        (match a.Renderer_ladder.state with
         | Some d -> Lui_d3d11.release d
         | None -> ());
        present_last := None)
      ~noop:{ Renderer_ladder.renderer =
                Lui_window_windows.noop_renderer;
              state = None }
      ~try_rung rungs
  in

  (* Runtime backend-loss recovery: a device-removed or any render
     exception demotes the active rung to the next ladder entry. The
     scene store is untouched, so the next repaint re-uploads a full
     scene — identical pixels on the CPU path by the parity
     contract. The host owns a stable record whose render delegates
     to the live rung, so a demote needs no host rebuild. *)
  let renderer_live = Renderer_ladder.renderer_live ladder_t in

  (* Shared host assembly: hooks, the real layout engine, the
     scroll-shifted hit-test mirror and the scroll caps are all wired
     by [Lui_window.Assembly] — the same code macOS and Linux run,
     so every platform paints, scrolls and hit-tests identically.
     The text engine's scene/store accessors are cell-reads because it
     must exist before the assembly hands the host back. *)
  let scale_cell = ref scale in
  let host_cell = ref None in
  let text_engine =
    Lui_window_text.create
      ~scene:(fun () -> Lui_host.scene (Option.get !host_cell))
      ~scale:(fun () -> !scale_cell)
      ~store:(fun () -> Lui_host.store (Option.get !host_cell))
  in
  let asm =
    Assembly.create ~layout:(module Lui_layout) ~scale_cell
      ~text:
        Assembly.
          { measure = Lui_window_text.measure_text text_engine;
            text_ops = Lui_window_text.text_ops text_engine;
            hit_text = Lui_window_text.hit_text text_engine;
            caret_ops = Lui_window_text.caret_ops text_engine }
      ~renderer:renderer_live ~width:dw ~height:dh ()
  in
  host_cell := Some (Assembly.host asm);
  let host = Assembly.host asm in
  let ui = Assembly.ui asm in
  let rects = Assembly.rects asm in
  let store = Assembly.store asm in
  let win_w = ref cfg.width and win_h = ref cfg.height in
  let backend =
    Assembly.backend asm
      (Lui_protocol.profile Lui_protocol.WindowsOS
         Lui_protocol.GenericHost)
  in
  let app = Demo_app.create backend in
  ignore (Lui_app.start app);
  ignore (Lui_app.flush app);
  (* Priming paint: syncs the flex engine and renders once so the
     hit-test mirror and scroll caps see real rects. *)
  ignore (Assembly.repaint asm);
  (* The a11y forest mirrors the store: synced after every repaint,
     focused along with the Ui focus, served over UIA by
     [Lui_ax_windows]. [frame_of] answers in client pixels — the
     bridge maps them to screen coordinates with ClientToScreen; the
     window procedure forwards WM_GETOBJECT to the bridge inside
     lui_window_windows_stubs.c, so no subclassing is needed here. *)
  let a11y = Lui_a11y.of_store ~hidden:(Lui_host.fit_child_hidden host) store in
  let ax =
    Lui_ax_windows.attach
      ~frame_of:(fun id ->
        let r = Rects.get rects id in
        if Lui_scene.rect_empty r then None
        else
          Some
            { Lui_ax_windows.x = r.Lui_scene.x;
              Lui_ax_windows.y = r.Lui_scene.y;
              Lui_ax_windows.w = r.Lui_scene.w;
              Lui_ax_windows.h = r.Lui_scene.h })
      a11y hwnd
  in
  let quit = ref false in
  (* Hand focus to the first autofocus field, if any — and open the
     IME context for it (IMM32 associate; headless is a no-op when
     the OS has no IME installed). *)
  (match Assembly.first_autofocus asm with
   | Some id ->
     Ui.set_focused ui store id;
     Lui_ax_windows.set_focused ax id;
     Lui_win32.set_ime_enabled hwnd true
   | None -> ());
  (* Shell integration — a tray status item with a real Win32 popup
     menu, plus the notify/clipboard calls the driver fires on model
     requests. Interactive only: none of it is wanted under headless
     and skipping it keeps the checksum deterministic. *)
  let pending : Demo_app.action Queue.t = Queue.create () in
  let status_item =
    if headless then None
    else begin
      let item = Lui_shell_windows.status_item_create ~tag:1 () in
      Lui_shell_windows.status_item_set_title item "lui_window_windows";
      (match
         Lui_shell_windows.image_of_rgba ~width:22 ~height:22
           (Lui_window_windows.tray_icon_rgba ())
       with
       | Some img ->
         Lui_shell_windows.status_item_set_image item (Some img)
       | None -> ());
      let spec label id =
        Lui_shell_windows.Item
          { Lui_shell_windows.label = label; Lui_shell_windows.id = id;
            enabled = true; checked = false }
      in
      Lui_shell_windows.status_item_set_menu item
        (Some
           (Lui_shell_windows.menu ~title:"lui_window_windows"
              [ spec "show toast" 1;
                spec "notify" 2;
                spec "copy stats" 3;
                spec "dump a11y" 4;
                Lui_shell_windows.Separator;
                spec "quit" 9 ]));
      Lui_shell_windows.set_menu_handler
        (Some
           (fun id ->
              match id with
              | 1 -> Queue.add (Demo_app.Open Demo_app.P_toast) pending
              | 2 -> Queue.add Demo_app.Req_notify pending
              | 3 -> Queue.add Demo_app.Req_clipboard pending
              | 4 -> Queue.add Demo_app.Req_a11y pending
              | 9 -> quit := true
              | _ -> ()));
      (* The renderer badge: static here, updated with fps once a
         second further down. *)
      ignore
        (Lui_app.send app
           (Demo_app.Badge
              (Renderer_ladder.active ladder_t).renderer.Lui_host.name));
      Some item
    end
  in
  (* IMM32 wants the candidate-window anchor in client (device)
     pixels — the same space rects are kept in, so no scaling. *)
  let set_ime_rect (r : Lui_scene.rect) =
    Lui_win32.set_ime_rect hwnd
      ~x:(int_of_float r.Lui_scene.x)
      ~y:(int_of_float r.Lui_scene.y)
      ~w:(max 1 (int_of_float r.Lui_scene.w))
      ~h:(max 1 (int_of_float r.Lui_scene.h))
  in
  (* Caret rect of the focused field, device px — the candidate-window
     anchor while composing. *)
  let caret_rect () = Assembly.caret_rect asm in
  let reconversion = ref None in
  let rec apply_actions acts = List.iter (function
    | Dispatch ev ->
      (try ignore (Lui_app.dispatch_event app ev)
       with Invalid_argument msg ->
         warn "dispatch rejected event: %s" msg)
    | Clipboard_write s ->
      if not headless then ignore (Lui_shell_windows.clipboard_write s)
    | Paste_request ->
      (* clipboard I/O is a driver concern: read + feed back as
         Input.Paste (interactive only — headless never types Ctrl-V) *)
      (match if headless then None else Lui_shell_windows.clipboard_read () with
       | Some s ->
         apply_actions (Assembly.handle asm (Input.Paste s))
       | None -> ())
    | Resize_host _ ->
      let dw, dh = drawable () in
      scale_cell := float dw /. float (max 1 !win_w);
      Ui.set_scale ui !scale_cell;
      Lui_host.resize host ~width:dw ~height:dh ~scale:!scale_cell;
      Lui_ax_windows.refresh_frames ax
    | Focus_changed id ->
      reconversion := None;
      if id = 0 then Lui_ax_windows.clear_focused ax
      else Lui_ax_windows.set_focused ax id;
      if id = 0 then Lui_win32.set_ime_enabled hwnd false
      else begin
        Lui_win32.set_ime_enabled hwnd true;
        set_ime_rect (Rects.get rects id)
      end
    | Ime_rect r -> set_ime_rect r
    | Quit -> quit := true)
    acts
  in
  if not headless then begin
    Callback.register "lui_win32_ime_surrounding"
      (fun () -> Assembly.ime_surrounding asm);
    Callback.register "lui_win32_ime_geometry" (fun marked at ->
      Option.map (fun (r : Lui_scene.rect) ->
        int_of_float r.x, int_of_float r.y, max 1 (int_of_float r.h))
        (Assembly.ime_marked_caret_rect asm marked at));
    Callback.register "lui_win32_ime_confirm" (fun start stop ->
      let range = { Lui_ime.start; stop } in
      match Assembly.ime_surrounding asm with
      | Some { text; _ } when Lui_ime.valid_range text range ->
        reconversion := Some (Ui.focused ui, text, range);
        true
      | _ -> reconversion := None; false);
    Callback.register "lui_win32_ime_replace" (fun replacement ->
      let expected = !reconversion in
      reconversion := None;
      match expected, Assembly.ime_surrounding asm with
      | Some (id, original, range), Some { text; _ }
        when text = original && id = Ui.focused ui ->
        apply_actions (Assembly.ime_replace asm range replacement)
      | _ -> apply_actions (Assembly.handle asm (Input.Text_input "")))
  end;
  (* UIA actions from assistive tech route through the same dispatch
     path as pointer input. [drain_actions] is pumped once per frame. *)
  let apply_ax_actions () =
    List.iter
      (fun (id, action) ->
         match action with
         | Lui_ax_windows.Focus ->
           if Lui_store.mem store id && node_enabled store id then begin
             Ui.set_focused ui store id;
             apply_actions [ Focus_changed id ]
           end
         | _ -> (
           match Lui_window_windows.a11y_event_of_action store id action with
           | Some ev -> apply_actions [ Dispatch ev ]
           | None -> ()))
      (Lui_ax_windows.drain_actions ax)
  in
  (* Model actions the shell layer queues out-of-band (tray menu):
     the event drain sends them into the app on the next frame, same
     as pointer input. *)
  let drain_events () =
    Queue.iter (fun a -> ignore (Lui_app.send app a)) pending;
    Queue.clear pending;
    let go = ref true in
    while !go do
      let ev = Lui_win32.next_event () in
      if ev.Lui_win32.tag = 0 then go := false
      else if ev.Lui_win32.tag = 10 then
        (* WM_PAINT: Windows owns no back-buffer for this window, so a
           damaged region must be re-blitted from the last frame --
           cheaper than forcing a repaint when a blit path is live. *)
        (match !present_last with
         | Some (pix, w, h) ->
           ignore (Lui_win32.present_frame hwnd pix ~w ~h)
         | None -> ())
      else
        match Lui_window_windows.input_of_event ~scale:!scale_cell ev with
        | Some (Input.Resize (w, h)) ->
          win_w := w;
          win_h := h;
          apply_actions
            (Assembly.handle asm (Input.Resize (w, h)))
        | Some input ->
          apply_actions (Assembly.handle asm input)
        | None -> ()
    done
  in
  let frames_target = cfg.headless_frames in
  let checksum = Checksum.create () in
  let st = { frames = 0; acc_ms = 0.; min_ms = 1e9; max_ms = 0. } in
  let frame = ref 0 in
  (* Side effects the demo requests through the model: a counter bump
     means the driver runs the shell call once, outside the
     deterministic store. Interactive only — headless frames never
     produce requests, keeping the checksum stable. *)
  let reqs_seen = Hashtbl.create 8 in
  let req_hit name n =
    let seen = Option.value ~default:0 (Hashtbl.find_opt reqs_seen name) in
    if n > seen then (Hashtbl.replace reqs_seen name n; true)
    else false
  in
  let poll_driver () =
    if not headless then begin
      let m = Lui_app.model app in
      if req_hit "notify" m.Demo_app.req_notify then begin
        let posted, detail =
          Lui_shell_windows.notify ~id:"demo" ~title:"lui_window_windows"
            ~body:"notification from the native demo" () in
        log "shell notify: posted=%b (%s)" posted detail
      end;
      if req_hit "clipboard" m.Demo_app.req_clipboard then begin
        let s =
          Printf.sprintf "lui_window_windows %dx%d renderer=%s frames=%d"
            dw dh (Renderer_ladder.active ladder_t).renderer.Lui_host.name !frame in
        log "shell clipboard: wrote %d chars (ok=%b)"
          (String.length s) (Lui_shell_windows.clipboard_write s)
      end;
      if req_hit "a11y" m.Demo_app.req_a11y then begin
        let names =
          List.map
            (fun n -> Lui_a11y.role_name n.Lui_a11y.role)
            (Lui_a11y.flatten a11y) in
        log "a11y: %d nodes — %s" (Lui_a11y.node_count a11y)
          (String.concat ", " names)
      end;
    end
  in
  let continue () =
    (not !quit)
    && (match frames_target with
        | Some n -> !frame < n
        | None -> true)
  in
  log "lui_window_windows: %dx%d drawable (scale %.2f), renderer=%s%s"
    dw dh scale (Renderer_ladder.active ladder_t).renderer.Lui_host.name
    (if headless then " [headless]" else "");
  while continue () do
    let t0 = perf_s () in
    Ui.tick_scrollbars ui ~now_ms:(t0 *. 1000.);
    drain_events ();
    let now_s = perf_s () in
    let now_ms = now_s *. 1000. in
    ignore (Lui_app.tick_clock app ~now:now_ms);
    Lui_host.tick host ~now:now_s;
    ignore (Lui_resource.drain_all ());
    Ui.tick_scrollbars ui ~now_ms;
    (* Patches queued by dispatched events land in the store here;
       the engine re-syncs inside the next repaint. *)
    ignore (Lui_app.flush app);
    (* Store-driven effects: Appear lifecycle events, scroll-target
       completions, visible-range reports, modal focus save/restore. *)
    apply_actions (Ui.store_changed ui store);
    if not headless then
      apply_actions (Ui.tick_toasts ui store ~now_ms:(perf_s () *. 1000.));
    (* Shell event pump: tray-menu selections and notification
       activations dispatch on this thread via the shell's hidden
       window. *)
    if not headless then ignore (Lui_shell_windows.pump_pending ());
    apply_ax_actions ();
    poll_driver ();
    (* Report the caret once per frame: while a composition is open
       the state machine emits Ime_rect on movement so the candidate
       window tracks the caret; idle, the rect is only remembered. *)
    if Ui.focused ui <> 0 then
      apply_actions
        (Assembly.handle asm (Input.Caret (caret_rect ())));
    (* Headless proves the loop: force a repaint every iteration so
       the frame counter and checksum actually run. *)
    let dirty = headless || Ui.want_frame ui host in
    if dirty then begin
      (* populate's anchor-drift corrections surface as VisibleRange
         dispatches — apply them like any other Ui action *)
      apply_actions (snd (Assembly.repaint asm));
      Ui.frame_done ui;
      incr frame;
      Checksum.add_scene checksum (Lui_host.scene host);
      if headless then
        log "frame=%d ops=%d" !frame
          (List.length (Lui_host.scene host).Lui_scene.ops);
      stats_update st ((perf_s () -. t0) *. 1000.);
      if !frame mod 60 = 0 then begin
        (* FPS for the badge rides the same ~1 s window as the stats
           log; headless never sends it, keeping the initial badge
           (empty) deterministic for the checksum. *)
        let fps =
          if st.frames > 0 && st.acc_ms > 0. then
            1000. /. (st.acc_ms /. float st.frames)
          else 0. in
        stats_report st (Renderer_ladder.active ladder_t).renderer.Lui_host.name;
        if not headless then
          ignore
            (Lui_app.send app
               (Demo_app.Badge
                  (Printf.sprintf "%s — %.0f fps"
                     (Renderer_ladder.active ladder_t).renderer.Lui_host.name fps)))
      end
    end;
    (* The semantic tree tracks the store every iteration — cheap
       when nothing changed, and UIA needs it between paints too
       (focus moves without a repaint). *)
    ignore (Lui_ax_windows.sync
      ~visibility_changed:(Assembly.take_fitting_visibility_changes asm) ax);
    (* No vsync on this path: pace the loop explicitly. An idle
       iteration (no repaint) also sleeps briefly so the poll loop
       does not spin at 100% CPU. *)
    if not headless then begin
      let now_ms = perf_s () *. 1000. in
      let wait =
        fold_wait_ms
          ~ui_deadline_ms:(Ui.next_input_deadline ui)
          ~clock_delay_ms:(Lui_clock.next_delay (Lui_app.clock app))
          ~host_wants_frame:false
          ~now_ms
      in
      if dirty then begin
        let remaining = Float.min wait (16.6 -. (now_ms -. t0 *. 1000.)) in
        if remaining > 0.5 then
          Lui_win32.delay_ms (int_of_float remaining)
      end
      else begin
        (* delay_ms is Sleep: cap idle so window messages still drain
           while folding timer deadlines down to an immediate wake. *)
        let cap = if wait = Float.infinity then 4. else Float.min wait 4. in
        if cap > 0.5 then
          Lui_win32.delay_ms (int_of_float (Float.ceil cap))
      end
    end
  done;
  stats_report st (Renderer_ladder.active ladder_t).renderer.Lui_host.name;
  log "a11y: %d nodes" (Lui_a11y.node_count a11y);
  (match frames_target with
   | Some _ ->
     log "headless done: frames=%d checksum=%016Lx" !frame
       (Checksum.value checksum)
   | None -> ());
  ignore (Lui_app.dispose app);
  Lui_ax_windows.detach ax;
  (match status_item with
   | Some item -> Lui_shell_windows.status_item_remove item
   | None -> ());
  (match (Renderer_ladder.active ladder_t).state with
   | Some d -> Lui_d3d11.release d
   | None -> ());
  Lui_win32.destroy_window hwnd
