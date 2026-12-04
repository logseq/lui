(** Typed, declarative motion vocabulary shared by layout animation and
    element transitions (ADR 0008).

    Applications describe *what may animate* (channels), *how long* timed
    curves run, and *which physics* drive spatial movement. Every host
    lowers the same record to its platform: CSS transitions on web,
    SwiftUI/AppKit animation on Apple, Compose animate*AsState on Android,
    and per-frame interpolation in the self-drawn native backend.

    Springs are the preferred default for spatial movement; timed curves
    remain for color and opacity. *)

(** What may animate on an element, explicit per element. *)
type channel =
  | Colors  (** background, foreground, border *)
  | Opacity
  | Frame  (** position and size — layout animation, FLIP measurement *)
  | Scale
  | Position  (** Overlay-content origin only. [Frame] includes this channel. *)

(** Timed easing curves. [Standard] is ease-out; [Emphasized]
    accelerates then settles. *)
type easing =
  | Linear
  | Standard
  | Emphasized

(** Physically-simulated spring: [response] scales the stiffness
    (natural frequency is [2π / response], seconds); [damping] is the
    damping ratio — below 1.0 underdamped (overshoots), exactly 1.0
    critically damped, above overdamped. *)
type spring = {
  response : float;
  damping : float;
}

(** The motion record accepted by elements and layout animation. *)
type motion = {
  channels : channel list;
  duration_ms : int;  (** duration of timed curves, milliseconds *)
  easing : easing;
  spring : spring option;  (** when present, spatial channels use physics
                               instead of the timed curve *)
}

val motion :
  ?channels:channel list ->
  ?duration_ms:int ->
  ?easing:easing ->
  ?spring:spring ->
  unit -> motion

val spring : response:float -> damping:float -> spring

val spatial_default : motion
(** Spring-driven spatial motion: [Frame] and [Scale] channels, response
    0.28, damping 0.8 — the 250–300 ms class the ADR prescribes for split
    layout changes. *)

val color_default : motion
(** Timed color/opacity motion: [Colors] and [Opacity] over 150 ms with
    the standard curve. *)

val uses_spring : motion -> channel -> bool
(** Whether the channel animates with spring physics under this record:
    true when a spring is present and the channel is spatial
    ([Frame]/[Scale]/[Position]); color and opacity always use the timed curve. *)

val easing_of_string : string -> easing option
val string_of_easing : easing -> string

val eval_easing : easing -> float -> float
(** Timed curve value at linear progress [t] in \[0, 1\], solved from the
    same cubic Bézier control points every backend uses:
    standard (0.42, 0, 0.58, 1), emphasized (0.2, 0, 0, 1). *)

(** Spring physics. Integration advances in fixed-dt substeps so the
    simulation is stable regardless of frame cadence; {!Spring.eval} is
    the exact value-at-time evaluator backends use for interpolation and
    tests use as the integrator's reference. *)
module Spring : sig
  type state = {
    x : float;  (** current value *)
    v : float;  (** current velocity, units per second *)
  }

  val state : x:float -> v:float -> state

  val coefficients : spring -> float * float
  (** [(omega, zeta)]: undamped natural frequency [2π / response] and the
      damping ratio. *)

  val step : spring -> target:float -> dt:float -> state -> state
  (** Advance the spring by [dt] seconds toward [target] with semi-implicit
      integration in fixed substeps of at most 1/240 s. *)

  val eval : spring -> target:float -> x0:float -> v0:float -> t:float -> float
  (** Exact value at time [t] of a spring released from [x0] with velocity
      [v0] toward [target]: analytic solution for the underdamped,
      critically-damped and overdamped cases of the damping ratio. *)

  val eval_velocity :
    spring -> target:float -> x0:float -> v0:float -> t:float -> float
  (** Exact velocity at time [t], companion of {!eval}. *)

  val settled : ?epsilon:float -> spring -> target:float -> state -> bool
  (** True when the value is within [epsilon] of the target and the
      velocity is negligible — the animation can retire. *)
end
