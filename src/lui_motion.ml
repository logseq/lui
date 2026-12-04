(* Typed, declarative motion vocabulary shared by layout animation and
   element transitions (ADR 0008). *)

type channel =
  | Colors
  | Opacity
  | Frame
  | Scale
  | Position

type easing =
  | Linear
  | Standard
  | Emphasized

type spring = {
  response : float;
  damping : float;
}

type motion = {
  channels : channel list;
  duration_ms : int;
  easing : easing;
  spring : spring option;
}

let motion ?(channels = []) ?(duration_ms = 150) ?(easing = Standard) ?spring
    () =
  { channels; duration_ms; easing; spring }

let spring ~response ~damping =
  if not (response > 0. && Float.is_finite response) then
    invalid_arg "Lui_motion.spring: response must be positive and finite";
  if not (damping > 0. && Float.is_finite damping) then
    invalid_arg "Lui_motion.spring: damping must be positive and finite";
  { response; damping }

let spatial_default =
  { channels = [ Frame; Scale ];
    duration_ms = 250;
    easing = Standard;
    spring = Some { response = 0.28; damping = 0.8 } }

let color_default =
  { channels = [ Colors; Opacity ];
    duration_ms = 150;
    easing = Standard;
    spring = None }

let uses_spring record channel =
  match record.spring, channel with
  | Some _, (Frame | Scale | Position) -> true
  | _ -> false

let easing_of_string = function
  | "linear" -> Some Linear
  | "standard" -> Some Standard
  | "emphasized" -> Some Emphasized
  | _ -> None

let string_of_easing = function
  | Linear -> "linear"
  | Standard -> "standard"
  | Emphasized -> "emphasized"

(* Cubic Bézier solver over the control points every backend shares;
   mirrors the host's timed-curve interpolation. *)
let eval_easing easing progress =
  if progress <= 0. then 0.
  else if progress >= 1. then 1.
  else match easing with
    | Linear -> progress
    | (Standard | Emphasized) as curve ->
      let x1, y1, x2, y2 =
        match curve with
        | Standard -> 0.42, 0., 0.58, 1.
        | Emphasized -> 0.2, 0., 0., 1.
        | Linear -> assert false
      in
      let coordinate a b t =
        let inv = 1. -. t in
        3. *. inv *. inv *. t *. a +. 3. *. inv *. t *. t *. b +. t *. t *. t
      in
      let low = ref 0. and high = ref 1. in
      for _ = 1 to 16 do
        let middle = (!low +. !high) /. 2. in
        if coordinate x1 x2 middle < progress then low := middle
        else high := middle
      done;
      coordinate y1 y2 ((!low +. !high) /. 2.)

module Spring = struct
  type state = {
    x : float;
    v : float;
  }

  let state ~x ~v = { x; v }

  let coefficients spring =
    let omega = 2. *. Float.pi /. spring.response in
    omega, spring.damping

  (* Fixed-dt semi-implicit (symplectic) Euler substeps. Stability needs
     2·ζ·ω·h well below 2 — fast overdamped springs (small response,
     damping ratio ≥ 1) would otherwise diverge at the default substep,
     so the step shortens adaptively for those. *)
  let substep = 1. /. 240.

  let step spring ~target ~dt current =
    if dt <= 0. then current
    else begin
      let omega, zeta = coefficients spring in
      let hmax =
        if zeta *. omega <= 0. then substep
        else Float.min substep (0.9 /. (2. *. zeta *. omega))
      in
      let steps = max 1 (int_of_float (Float.ceil (dt /. hmax))) in
      let h = dt /. float_of_int steps in
      let x = ref current.x and v = ref current.v in
      for _ = 1 to steps do
        let accel =
          omega *. omega *. (target -. !x) -. 2. *. zeta *. omega *. !v
        in
        v := !v +. accel *. h;
        x := !x +. !v *. h
      done;
      { x = !x; v = !v }
    end

  (* Analytic solutions of x'' = ω²(target − x) − 2ζωx' in the frame
     shifted so the target rests at zero. *)
  let eval_both spring ~x0 ~v0 ~t =
    let omega, zeta = coefficients spring in
    if t <= 0. then x0, v0
    else if zeta < 1. then begin
      (* Underdamped: decaying oscillation. *)
      let wd = omega *. Float.sqrt (1. -. (zeta *. zeta)) in
      let decay = Float.exp (-.zeta *. omega *. t) in
      let a = x0 in
      let b = (v0 +. zeta *. omega *. x0) /. wd in
      let cos = Float.cos (wd *. t) and sin = Float.sin (wd *. t) in
      let x = decay *. ((a *. cos) +. (b *. sin)) in
      let v =
        decay
        *. ((b *. wd -. a *. zeta *. omega) *. cos
           -. (a *. wd +. b *. zeta *. omega) *. sin)
      in
      x, v
    end
    else if zeta = 1. then begin
      (* Critically damped: fastest return without overshoot. *)
      let decay = Float.exp (-.omega *. t) in
      let a = x0 in
      let b = v0 +. omega *. x0 in
      let x = (a +. b *. t) *. decay in
      let v = (b -. omega *. (a +. b *. t)) *. decay in
      x, v
    end
    else begin
      (* Overdamped: two real exponential rates. *)
      let r = omega *. Float.sqrt ((zeta *. zeta) -. 1.) in
      let r1 = -.zeta *. omega +. r in
      let r2 = -.zeta *. omega -. r in
      let c2 = (v0 -. r1 *. x0) /. (r2 -. r1) in
      let c1 = x0 -. c2 in
      let e1 = Float.exp (r1 *. t) and e2 = Float.exp (r2 *. t) in
      let x = c1 *. e1 +. c2 *. e2 in
      let v = c1 *. r1 *. e1 +. c2 *. r2 *. e2 in
      x, v
    end

  let eval spring ~target ~x0 ~v0 ~t =
    let x, _ = eval_both spring ~x0:(x0 -. target) ~v0 ~t in
    x +. target

  let eval_velocity spring ~target ~x0 ~v0 ~t =
    let _, v = eval_both spring ~x0:(x0 -. target) ~v0 ~t in
    v

  let settled ?(epsilon = 0.001) spring ~target current =
    ignore spring;
    Float.abs (current.x -. target) <= epsilon
    && Float.abs current.v <= epsilon
end
