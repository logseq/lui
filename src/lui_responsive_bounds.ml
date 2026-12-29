type t = {
  min_width : int;
  max_width : int option;
  min_height : int;
  max_height : int option;
  min_ratio : float option;
  max_ratio : float option;
}

let fail message = invalid_arg ("Lui_responsive_bounds: " ^ message)

let make ?(min_width = 0) ?max_width ?(min_height = 0) ?max_height ?min_ratio
    ?max_ratio () =
  let dimension lower upper =
    let limit = Option.value ~default:1_000_000 upper in
    if lower < 0 || limit > 1_000_000 || lower > limit then fail "invalid size range"
  in
  dimension min_width max_width;
  dimension min_height max_height;
  let check_ratio r =
    if not (Float.is_finite r && r > 0.) then fail "expected a finite positive ratio"
  in
  Option.iter check_ratio min_ratio;
  Option.iter check_ratio max_ratio;
  (match min_ratio, max_ratio with
   | Some lower, Some upper when lower > upper -> fail "inverted ratio range"
   | _ -> ());
  { min_width; max_width; min_height; max_height; min_ratio; max_ratio }

let matches ?(exclusive_max = false) t ~width ~height =
  let below n limit = if exclusive_max then n < limit else n <= limit in
  let within size lower upper =
    Float.is_finite size && size >= float_of_int lower &&
    Option.fold ~none:true ~some:(fun n -> below size (float_of_int n)) upper
  in
  within width t.min_width t.max_width && within height t.min_height t.max_height &&
  match t.min_ratio, t.max_ratio with
  | None, None -> true
  | lower, upper ->
      height > 0. &&
      let ratio = width /. height in
      Option.fold ~none:true ~some:(fun n -> ratio >= n) lower &&
      Option.fold ~none:true ~some:(fun n -> below ratio n) upper
