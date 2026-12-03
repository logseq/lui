(* Lui_motion: spring physics and the timed easing curves. *)

let close ~eps expected actual =
  Alcotest.(check bool)
    (Printf.sprintf "%f ≈ %f (eps %f)" expected actual eps)
    true (Float.abs (expected -. actual) <= eps)

let test_easing_endpoints () =
  List.iter
    (fun easing ->
      close ~eps:1e-9 0. (Lui_motion.eval_easing easing 0.);
      close ~eps:1e-9 1. (Lui_motion.eval_easing easing 1.))
    Lui_motion.[ Linear; Standard; Emphasized ];
  close ~eps:1e-9 0.5 (Lui_motion.eval_easing Linear 0.5)

let test_easing_monotone () =
  List.iter
    (fun easing ->
      let rec check previous step =
        if step <= 100 then begin
          let value = Lui_motion.eval_easing easing (float_of_int step /. 100.) in
          Alcotest.(check bool) "monotone" true (value >= previous -. 1e-9);
          check value (step + 1)
        end
      in
      check 0. 1)
    Lui_motion.[ Linear; Standard; Emphasized ]

let test_spring_settles () =
  (* A critically-damped spring converges onto its target without
     overshoot. *)
  let spring = Lui_motion.spring ~response:0.28 ~damping:1.0 in
  let x = Lui_motion.Spring.eval spring ~target:100. ~x0:0. ~v0:0. ~t:1.0 in
  close ~eps:0.01 100. x;
  let x = Lui_motion.Spring.eval spring ~target:100. ~x0:0. ~v0:0. ~t:3.0 in
  close ~eps:1e-6 100. x;
  (* No overshoot for critical damping. *)
  let rec check_no_overshoot step =
    if step <= 200 then begin
      let x =
        Lui_motion.Spring.eval spring ~target:100. ~x0:0. ~v0:0.
          ~t:(float_of_int step /. 100.)
      in
      Alcotest.(check bool) "no overshoot" true (x <= 100. +. 1e-9);
      check_no_overshoot (step + 1)
    end
  in
  check_no_overshoot 1

let test_spring_underdamped_overshoots () =
  let spring = Lui_motion.spring ~response:0.28 ~damping:0.5 in
  let overshoots = ref false in
  for step = 1 to 100 do
    let x =
      Lui_motion.Spring.eval spring ~target:100. ~x0:0. ~v0:0.
        ~t:(float_of_int step /. 100.)
    in
    if x > 100.001 then overshoots := true
  done;
  Alcotest.(check bool) "underdamped springs overshoot" true !overshoots;
  close ~eps:0.01 100.
    (Lui_motion.Spring.eval spring ~target:100. ~x0:0. ~v0:0. ~t:3.0)

let test_spring_initial_conditions () =
  let spring = Lui_motion.spring ~response:0.28 ~damping:0.8 in
  close ~eps:1e-9 42. (Lui_motion.Spring.eval spring ~target:100. ~x0:42. ~v0:7. ~t:0.);
  close ~eps:1e-6 7.
    (Lui_motion.Spring.eval_velocity spring ~target:100. ~x0:42. ~v0:7. ~t:0.)

let test_integrator_matches_analytic () =
  (* The fixed-dt substep integrator must track the exact analytic
     solution closely — hosts advance with the integrator, tests and
     interpolation query the evaluator. *)
  let exercise ~response ~damping =
    let spring = Lui_motion.spring ~response ~damping in
    let frames = 120 in
    let dt = 1. /. 60. in
    let rec loop step state =
      if step = frames then state
      else loop (step + 1) (Lui_motion.Spring.step spring ~target:100. ~dt state)
    in
    let final = loop 0 (Lui_motion.Spring.state ~x:0. ~v:0.) in
    let expected =
      Lui_motion.Spring.eval spring ~target:100. ~x0:0. ~v0:0.
        ~t:(float_of_int frames *. dt)
    in
    close ~eps:0.5 expected final.x;
    close ~eps:2.0 0.
      (final.x -.
       Lui_motion.Spring.eval spring ~target:100. ~x0:0. ~v0:0.
         ~t:(float_of_int frames *. dt))
  in
  exercise ~response:0.28 ~damping:0.8;
  exercise ~response:0.28 ~damping:1.0;
  exercise ~response:0.5 ~damping:1.4;
  exercise ~response:0.15 ~damping:0.4

let test_integrator_large_dt_stable () =
  (* A dropped frame (large dt) must not explode the simulation. *)
  let spring = Lui_motion.spring ~response:0.28 ~damping:0.8 in
  let state = Lui_motion.Spring.step spring ~target:100. ~dt:0.5
    (Lui_motion.Spring.state ~x:0. ~v:0.) in
  Alcotest.(check bool) "finite" true
    (Float.is_finite state.x && Float.is_finite state.v);
  close ~eps:0.5
    (Lui_motion.Spring.eval spring ~target:100. ~x0:0. ~v0:0. ~t:0.5)
    state.x

let test_settled () =
  let spring = Lui_motion.spring ~response:0.28 ~damping:0.8 in
  Alcotest.(check bool) "settled at rest on target" true
    (Lui_motion.Spring.settled spring ~target:10.
       (Lui_motion.Spring.state ~x:10. ~v:0.));
  Alcotest.(check bool) "moving is not settled" false
    (Lui_motion.Spring.settled spring ~target:10.
       (Lui_motion.Spring.state ~x:10. ~v:3.))

let test_motion_vocabulary () =
  Alcotest.(check bool) "spatial channels spring" true
    (Lui_motion.uses_spring Lui_motion.spatial_default Frame);
  Alcotest.(check bool) "colors never spring" false
    (Lui_motion.uses_spring Lui_motion.spatial_default Colors);
  Alcotest.(check bool) "no spring in color default" false
    (Lui_motion.uses_spring Lui_motion.color_default Opacity);
  Alcotest.(check bool) "easing roundtrip" true
    (Lui_motion.easing_of_string
       (Lui_motion.string_of_easing Emphasized)
     = Some Emphasized)

let () =
  Alcotest.run "lui_motion"
    [
      "easing",
      [
        Alcotest.test_case "endpoints" `Quick test_easing_endpoints;
        Alcotest.test_case "monotone" `Quick test_easing_monotone;
      ];
      "spring",
      [
        Alcotest.test_case "settles without overshoot when critical" `Quick
          test_spring_settles;
        Alcotest.test_case "underdamped overshoots" `Quick
          test_spring_underdamped_overshoots;
        Alcotest.test_case "initial conditions" `Quick
          test_spring_initial_conditions;
        Alcotest.test_case "integrator matches analytic" `Quick
          test_integrator_matches_analytic;
        Alcotest.test_case "large dt stays stable" `Quick
          test_integrator_large_dt_stable;
        Alcotest.test_case "settled" `Quick test_settled;
      ];
      "vocabulary",
      [ Alcotest.test_case "channels and easing" `Quick test_motion_vocabulary ];
    ]
