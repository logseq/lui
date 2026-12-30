type sizing =
  | Intrinsic
  | Constrained
  | Fixed of { width : float; height : float }
  | Aspect_ratio of float

type size = { width : float; height : float }
type frame = { x : float; y : float; width : float; height : float }
type plan = { height : float; frames : frame array }
type algorithm = {
  widths : width:float -> ideal:float option array -> float array;
  layout : width:float -> sizes:size array -> plan;
}

type error =
  | Invalid_width
  | Too_many_children
  | Invalid_sizing of int
  | Invalid_measurement of int
  | Invalid_allocation of int
  | Invalid_count
  | Invalid_height
  | Invalid_frame of int
  | Callback_failed of exn

let max_children = 512
let nonnegative x = Float.is_finite x && x >= 0.
let positive x = Float.is_finite x && x > 0.

(* Fractional tracks may end a few ulps past the content edge. *)
let within edge limit =
  edge <= limit || (Float.is_finite edge && edge -. limit <= 1e-9)

exception Reject of error
let require condition error = if not condition then raise (Reject error)

let plan ~width ~children ~natural_width ~height_at algorithm =
  let n = Array.length children in
  if not (positive width) then Error Invalid_width
  else if n > max_children then Error Too_many_children
  else if n = 0 then Ok { height = 0.; frames = [||] }
  else
    try
      let ideal = Array.mapi (fun i -> function
        | Intrinsic ->
            let w = natural_width i in
            require (nonnegative w) (Invalid_measurement i);
            Some w
        | Constrained -> None
        | Fixed { width = w; height } ->
            require (positive w && w <= width && nonnegative height) (Invalid_sizing i);
            Some w
        | Aspect_ratio ratio ->
            require (positive ratio) (Invalid_sizing i);
            None) children in
      let widths = algorithm.widths ~width ~ideal in
      require (Array.length widths = n) Invalid_count;
      Array.iteri (fun i w ->
        require (positive w && w <= width) (Invalid_allocation i);
        match children.(i) with
        | Fixed s -> require (w = s.width) (Invalid_allocation i)
        | _ -> ()) widths;
      let sizes = Array.mapi (fun i width ->
        let height = match children.(i) with
          | Intrinsic | Constrained -> height_at i ~width
          | Fixed s -> s.height
          | Aspect_ratio ratio -> width /. ratio
        in
        require (nonnegative height) (Invalid_measurement i);
        { width; height }) widths in
      (* A callback can overwrite its array. Keep our measurements private. *)
      let result = algorithm.layout ~width ~sizes:(Array.copy sizes) in
      require (Array.length result.frames = n) Invalid_count;
      require (nonnegative result.height) Invalid_height;
      Array.iteri (fun i (f : frame) ->
        let measured = sizes.(i) in
        let fits = match children.(i) with
          | Intrinsic | Constrained -> f.height >= measured.height
          | Fixed _ | Aspect_ratio _ -> f.height = measured.height
        in
        require (f.width = measured.width && fits &&
                 nonnegative f.x && nonnegative f.y && nonnegative f.height &&
                 within (f.x +. f.width) width && within (f.y +. f.height) result.height)
          (Invalid_frame i)) result.frames;
      Ok { result with frames = Array.copy result.frames }
    with
    | Reject e -> Error e
    | (Out_of_memory | Stack_overflow | Sys.Break) as e -> raise e
    | exn -> Error (Callback_failed exn)
