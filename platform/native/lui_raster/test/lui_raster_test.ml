(* Golden fixtures under test/golden/ are raw RGBA dumps of the
   reference renderer on the scenes built below; a port that keeps the
   coverage and blend math matches them within a byte a channel (the
   reference computed float32 where this port computes float64). *)

open Lui_scene
open Lui_raster_testkit
open Testkit

(* ---------- golden comparison ---------- *)

let load_golden name =
  let path = Filename.concat "golden" (name ^ ".rgba") in
  let ic = open_in_bin path in
  let n = in_channel_length ic in
  let b = Bytes.create n in
  really_input ic b 0 n;
  close_in ic;
  b

let check_golden name img =
  let want = load_golden name in
  let got = Lui_raster.Image.rgba img in
  Alcotest.(check int) (name ^ " size") (Bytes.length want) (Bytes.length got);
  let diffs = ref 0 and first = ref (-1) and maxd = ref 0 in
  for i = 0 to min (Bytes.length want) (Bytes.length got) - 1 do
    let d = abs (Char.code (Bytes.get want i) - Char.code (Bytes.get got i)) in
    if d > 2 then begin
      incr diffs;
      if !first < 0 then first := i;
      if d > !maxd then maxd := d
    end
  done;
  Alcotest.(check int)
    (Printf.sprintf "%s: %d channels differ (first at %d, worst %d)" name !diffs
       !first !maxd)
    0 !diffs

let test_golden () =
  List.iter
    (fun (name, build) ->
      let s = build () in
      let img = Lui_raster.render ~scene:s () in
      check_golden name img)
    golden_scenes

(* ---------- semantic checks ---------- *)

let test_pixel_checks () =
  (* Inside a solid rounded fill the color is exact; outside it is the
     clear color; the border pixels carry the border color. *)
  let s =
    scene ~w:96 ~h:64
      [ ifill ~radii:(radii 12.) ~bw:(uniform 2.) ~bc:black
          (rect 12.25 10.5 60. 40.) (color 37 99 235 255) ]
  in
  let img = Lui_raster.render ~scene:s () in
  let px x y =
    let i = y * img.Lui_raster.Image.stride + 4 * x in
    (Char.code (Bytes.get img.Lui_raster.Image.pix (i + 2)),
     Char.code (Bytes.get img.Lui_raster.Image.pix (i + 1)),
     Char.code (Bytes.get img.Lui_raster.Image.pix i),
     Char.code (Bytes.get img.Lui_raster.Image.pix (i + 3)))
  in
  let rgba (r, g, b, a) = [ r; g; b; a ] in
  Alcotest.(check (list int)) "inside" [ 37; 99; 235; 255 ] (rgba (px 42 30));
  Alcotest.(check bool) "border red low" true (let r, _, _, _ = px 13 30 in r < 40);
  Alcotest.(check (list int)) "outside corner" [ 255; 255; 255; 255 ] (rgba (px 13 11))

let test_vector_pixels () =
  let spans =
    [ { vsrect = rect 2. 2. 3. 1.; vsalpha = 1. };
      { vsrect = rect 5. 2. 1. 1.; vsalpha = 0.5 } ]
  in
  let s =
    scene ~w:8 ~h:6
      [ ivector spans (rect 2. 2. 4. 1.) (color 255 0 0 255) ]
  in
  let img = Lui_raster.render ~workers:1 ~scene:s () in
  let px x y =
    let i = y * img.Lui_raster.Image.stride + 4 * x in
    ( Char.code (Bytes.get img.Lui_raster.Image.pix (i + 2)),
      Char.code (Bytes.get img.Lui_raster.Image.pix (i + 1)),
      Char.code (Bytes.get img.Lui_raster.Image.pix i),
      Char.code (Bytes.get img.Lui_raster.Image.pix (i + 3)) )
  in
  Alcotest.(check (list int)) "covered vector pixel" [ 255; 0; 0; 255 ]
    (let r, g, b, a = px 3 2 in [ r; g; b; a ]);
  Alcotest.(check (list int)) "coverage alpha composites" [ 255; 128; 128; 255 ]
    (let r, g, b, a = px 5 2 in [ r; g; b; a ]);
  Alcotest.(check (list int)) "outside vector" [ 255; 255; 255; 255 ]
    (let r, g, b, a = px 1 2 in [ r; g; b; a ])

let test_glyph_run_opacity () =
  List.iter (fun (colored,subpixel) -> List.iter (fun paint -> List.iter (fun glyph_alpha ->
    let mask=Atlas.create ~bpp:1 ~w:1 ~h:1
    and color_atlas=Atlas.create ~bpp:4 ~w:1 ~h:1 in
    Atlas.put mask ~x:0 ~y:0 ~w:1 ~h:1 ~src:(Bytes.make 1 '\255') ~stride:1;
    let pixel=if colored then Bytes.of_string "\000\000\000\255" else Bytes.make 4 '\255' in
    Atlas.put color_atlas ~x:0 ~y:0 ~w:1 ~h:1 ~src:pixel ~stride:4;
    let black=color 0 0 0 glyph_alpha in
    let s=scene ~w:1 ~h:1 ~mask ~color_atlas
      ~glyphs:[glyph ~colored ~subpixel ~x:0. ~y:0. ~w:1. ~h:1. ~u:0 ~v:0 ~uw:1 ~vh:1 black] [] in
    let renderer=Lui_raster.Renderer.create () in
    Fun.protect ~finally:(fun () -> Lui_raster.Renderer.release renderer) (fun () ->
      List.iter (fun opacity ->
        s.ops <- [iglyphs ~paint ~c:black ~c2:black ~opacity 0 1];
        ignore (Lui_raster.Renderer.render renderer s);
        let pixel=(Lui_raster.Renderer.image renderer).Lui_raster.Image.pix in
        let expected=int_of_float (Float.round (255.-.float glyph_alpha*.opacity)) in
        List.iter (fun channel -> Alcotest.(check int)
          (Printf.sprintf "glyph opacity %.2f and alpha %d, color=%b subpixel=%b"
            opacity glyph_alpha colored subpixel) expected (Char.code (Bytes.get pixel channel))) [0;1;2];
        Alcotest.(check int) "opaque destination stays opaque" 255 (Char.code (Bytes.get pixel 3)))
        [0.;0.25;0.5;1.;0.25;0.])) [255;128]) [Solid;Linear;Oklab])
    [false,false;false,true;true,false]

(* ---------- random scenes for damage and multicore ---------- *)

let bytes_of img = img.Lui_raster.Image.pix

(* A partial-damage render must equal a whole render, however a scene
   changes. *)
let test_damage_redraws effects =
  for seed = 0 to 11 do
    let m = Maker.make seed in
    m.with_effects <- effects;
    let s = Maker.scene m in
    let r = Lui_raster.Renderer.create () in
    let partial = ref 0 in
    for step = 0 to 29 do
      if step > 0 then ignore (Maker.change m s);
      let damage = Lui_raster.Renderer.render r s in
      let full = Lui_raster.render ~scene:s () in
      let same = Bytes.equal (bytes_of (Lui_raster.Renderer.image r)) (bytes_of full) in
      Alcotest.(check bool)
        (Printf.sprintf "seed %d step %d: redrawn matches whole" seed step)
        true same;
      (match damage with
       | [ d ] when d.Lui_scene.x1 - d.x0 = s.width && d.y1 - d.y0 = s.height -> ()
       | _ when step > 0 -> incr partial
       | _ -> ())
    done;
    Alcotest.(check bool)
      (Printf.sprintf "seed %d: some frames drew partially" seed)
      true (!partial > 0)
  done

let test_damage_redraws_plain () = test_damage_redraws false
let test_damage_redraws_effects () = test_damage_redraws true

let test_damage_skips () =
  let m = Maker.make 1 in
  let s = Maker.scene m in
  let r = Lui_raster.Renderer.create () in
  ignore (Lui_raster.Renderer.render r s);
  let d0 = Lui_raster.Renderer.render r s in
  Alcotest.(check int) "unchanged scene redraws nothing" 0 (List.length d0);
  (* One changed op redraws less than half the window. *)
  let rec take_fill i = function
    | [] -> -1
    | Fill _ :: _ | Shadow _ :: _ -> i
    | _ :: rest -> take_fill (i + 1) rest
  in
  let idx = take_fill 0 s.ops in
  Alcotest.(check bool) "a recolorable op exists" true (idx >= 0);
  s.ops <-
    List.mapi
      (fun i o -> if i = idx then match o with
        | Fill f -> Fill { f with fcolor = color 1 0 0 255 }
        | Shadow sh -> Shadow { sh with scolor = color 1 0 0 255 }
        | _ -> o
       else o)
      s.ops;
  let d1 = Lui_raster.Renderer.render r s in
  let area =
    List.fold_left (fun n d -> n + (d.Lui_scene.x1 - d.x0) * (d.y1 - d.y0)) 0 d1
  in
  Alcotest.(check bool) "one changed op redraws a small area"
    true (List.length d1 >= 1 && area < s.width * s.height / 2)

(* Many small changes far apart collapse into one rectangle past the
   merge cap; one change leaves one rectangle. *)
let test_damage_merge () =
  let m = Maker.make 5 in
  let s = Maker.scene m in
  let r = Lui_raster.Renderer.create () in
  ignore (Lui_raster.Renderer.render r s);
  (* Change one op: one rect. Find the first fill or shadow to be sure
     the change registers on any generated scene. *)
  let rec take_fill i = function
    | [] -> -1
    | Fill _ :: _ | Shadow _ :: _ -> i
    | _ :: rest -> take_fill (i + 1) rest
  in
  let idx = take_fill 0 s.ops in
  Alcotest.(check bool) "a recolorable op exists" true (idx >= 0);
  s.ops <-
    List.mapi
      (fun i o ->
        if i = idx then match o with
          | Fill f -> Fill { f with fcolor = color 1 0 0 255 }
          | Shadow sh -> Shadow { sh with scolor = color 1 0 0 255 }
          | _ -> o
        else o)
      s.ops;
  let d1 = Lui_raster.Renderer.render r s in
  Alcotest.(check bool) "one change merges to <=2 rects" true
    (List.length d1 >= 1 && List.length d1 <= 2);
  (* Change twelve ops' colors: the rects collapse to one. *)
  s.ops <-
    List.mapi
      (fun i o ->
        match o with
        | Fill f -> Fill { f with fcolor = color (min 255 (i * 20)) 0 0 255 }
        | Shadow sh -> Shadow { sh with scolor = color (min 255 (i * 20)) 0 0 255 }
        | Glyphs g -> Glyphs { g with gcolor = color (min 255 (i * 20)) 0 0 255 }
        | Image im -> Image { im with iopacity = 0.25 +. float i *. 0.05 }
        | _ -> o)
      s.ops;
  let d2 = Lui_raster.Renderer.render r s in
  Alcotest.(check bool) "widespread changes collapse" true (List.length d2 <= 8)

(* Multicore bands draw exactly what one worker draws. *)
let test_bands () =
  for i = 0 to 3 do
    let m = Maker.make (3 + i) in
    m.with_effects <- true;
    let s = Maker.scene m in
    (* Scale the scene up so the area splits into bands. *)
    let k = 8 in
    s.width <- s.width * k;
    s.height <- s.height * k;
    s.glyphs <-
      List.map
        (fun gl ->
         let copy = Lui_scene.copy_glyph gl in
         copy.gbox.gx <- copy.gbox.gx *. float k;
         copy.gbox.gy <- copy.gbox.gy *. float k;
         copy)
        s.glyphs;
    s.ops <-
      List.map
        (fun o ->
          let sc rc = { x = rc.x *. float k; y = rc.y *. float k;
                                w = rc.w *. float k; h = rc.h *. float k } in
          let rs (a, b, c, d) = (a *. float k, b *. float k, c *. float k, d *. float k) in
          match o with
          | Fill f -> Fill { f with frect = sc f.frect; fradii = rs f.fradii }
          | Shadow sh ->
            Shadow { sh with srect = sc sh.srect; sradii = rs sh.sradii;
                             sblur = sh.sblur *. float k; scast = sc sh.scast;
                             scast_radii = rs sh.scast_radii }
          | Image im -> Image { im with irect2 = sc im.irect2 }
          | Hole h -> Hole { h with hrect = sc h.hrect; hradii = rs h.hradii }
          | Effect e -> Effect { e with edrect = sc e.edrect; edradii = rs e.edradii }
          | Push_clip c -> Push_clip { c with crect = sc c.crect; cradii = rs c.cradii }
          | Glyphs g -> Glyphs g
          | Vector v ->
            Vector
              { v with vbounds = sc v.vbounds;
                       vspans = Array.map (fun span -> { span with vsrect = sc span.vsrect }) v.vspans }
          | Pop_clip -> Pop_clip)
        s.ops;
    let a = Lui_raster.render ~workers:1 ~scene:s () in
    let b = Lui_raster.render ~workers:8 ~scene:s () in
    Alcotest.(check bool)
      (Printf.sprintf "scene %d: bands draw as one" i)
      true (Bytes.equal (bytes_of a) (bytes_of b))
  done

(* Damage through a multicore renderer matches a whole render too. *)
let test_damage_bands () =
  let m = Maker.make 9 in
  m.with_effects <- true;
  let s = Maker.scene m in
  let r = Lui_raster.Renderer.create () in
  ignore (Lui_raster.Renderer.render ~workers:1 r s);
  for _ = 0 to 5 do
    ignore (Maker.change m s);
    ignore (Lui_raster.Renderer.render ~workers:8 r s);
    let full = Lui_raster.render ~workers:8 ~scene:s () in
    Alcotest.(check bool) "partial multicore matches whole"
      true
      (Bytes.equal (bytes_of (Lui_raster.Renderer.image r)) (bytes_of full))
  done

(* ---------- pixel-level semantics ---------- *)

let px_of img x y =
  let i = y * img.Lui_raster.Image.stride + 4 * x in
  (Char.code (Bytes.get img.Lui_raster.Image.pix (i + 2)),
   Char.code (Bytes.get img.Lui_raster.Image.pix (i + 1)),
   Char.code (Bytes.get img.Lui_raster.Image.pix i),
   Char.code (Bytes.get img.Lui_raster.Image.pix (i + 3)))

let gray_of img x y = let (r, _, _, _) = px_of img x y in r

(* A shadow whose casting rect occludes its middle still paints its
   blur outside that rect. *)
let test_shadow_outside_cast () =
  let cast = rect 24. 16. 16. 32. in
  let s =
    scene ~w:64 ~h:64 ~clear:white
      [ ishadow ~cast ~blur:8. cast (color 0 0 0 255) ]
  in
  let img = Lui_raster.render ~scene:s () in
  Alcotest.(check int) "inside cast stays clear" 255 (gray_of img 32 32);
  Alcotest.(check bool) "shadow shows outside" true
    (gray_of img 42 32 < 235);
  Alcotest.(check int) "far away clear" 255 (gray_of img 4 4)

(* Along a row through the middle of a sharp-cornered box the shadow
   profile is the Gaussian-blurred step: alpha(d) = 0.5 * erfc(d*k)
   with k = sqrt(0.5)/sigma, sigma = blur/2 — the same profile the GPU
   evaluator's shader uses. *)
let test_shadow_formula () =
  let s =
    scene ~w:96 ~h:64 ~clear:white
      [ ishadow ~blur:8. (rect 20. 12. 24. 40.) (color 0 0 0 255) ]
  in
  let img = Lui_raster.render ~scene:s () in
  (* sigma = blur/2 = 4; k spreads the profile. *)
  let k = sqrt 0.5 /. 4. in
  (* erfc via Abramowitz-Stegun 7.1.26 for erf. *)
  let erfc x =
    let erf x =
      let t = 1. /. (1. +. 0.3275911 *. Float.abs x) in
      let poly =
        t *. (0.254829592 +. t *. (-0.284496736 +. t *. (1.421413741
          +. t *. (-1.453152027 +. t *. 1.061405429))))
      in
      (if x < 0. then -1. else 1.) *. (1. -. poly *. exp (-.x *. x))
    in
    1. -. erf x
  in
  let y = 32 in
  (* The box's right edge is at x=44; each pixel's d is x+0.5-44. *)
  List.iter
    (fun x ->
      let d = float x +. 0.5 -. 44. in
      let want = 255. *. (1. -. 0.5 *. erfc (d *. k)) in
      let got = gray_of img x y in
      Alcotest.(check bool)
        (Printf.sprintf "x=%d d=%g want %g got %d" x d want got)
        true (Float.abs (float got -. want) <= 4.))
    [ 44; 46; 48; 50; 52; 56; 60 ]

(* An inset shadow concentrates inside the cast rect and leaves both
   the hole's interior and the outside untouched. *)
let test_inset_shadow_pixels () =
  let cast = rect 16. 16. 32. 32. and hole = rect 22. 22. 20. 20. in
  let s =
    scene ~w:64 ~h:64 ~clear:white
      [ ishadow ~inset:true ~cast ~blur:8. hole (color 0 0 0 255) ]
  in
  let img = Lui_raster.render ~scene:s () in
  Alcotest.(check bool) "shadow inside cast" true
    (gray_of img 19 32 < 245);
  Alcotest.(check bool) "hole interior clear" true
    (gray_of img 32 32 > 245);
  Alcotest.(check int) "outside cast clear" 255 (gray_of img 8 32)

(* Sub-pixel-thin fills get coverage proportional to the fraction of
   the pixel they cover. *)
let test_thin_line_coverage () =
  let s =
    scene ~w:64 ~h:64 ~clear:white
      [ ifill (rect 8. 8.0 48. 0.5) (color 0 0 0 255);
        ifill (rect 8. 24.0 48. 0.25) (color 0 0 0 255);
        ifill (rect 8. 40.0 48. 1.) (color 0 0 0 255) ]
  in
  let img = Lui_raster.render ~scene:s () in
  let check name want x y =
    Alcotest.(check bool)
      (Printf.sprintf "%s: want %d got %d" name want (gray_of img x y))
      true (abs (gray_of img x y - want) <= 4)
  in
  check "half px" 128 32 8;
  check "quarter px" 191 32 24;
  check "full px" 0 32 40

(* The opaque mask path blends every mask byte by integer math that
   matches the floating-point blend: out = src*m + dst*(255-m) over
   255, alpha accumulates to full. Exhaustive over mask values at a
   spread of destinations. *)
let test_opaque_mask_coverage () =
  let mask_atlas = Atlas.create ~bpp:1 ~w:64 ~h:16 in
  let (u0, v0) =
    match Atlas.alloc_transient mask_atlas 32 8 with
    | Some p -> p
    | None -> Alcotest.fail "atlas alloc failed"
  in
  let table = Bytes.init 256 Char.chr in
  Atlas.put mask_atlas ~x:u0 ~y:v0 ~w:32 ~h:8 ~src:table ~stride:32;
  let glyphs =
    List.init 256 (fun i ->
        glyph ~x:(float (i mod 16) *. 4.) ~y:(float (i / 16) *. 4.)
          ~w:1. ~h:1. ~u:(u0 + i mod 32) ~v:(v0 + i / 32) ~uw:1 ~vh:1
          (color 0 0 0 255))
  in
  List.iter
    (fun dst ->
      let s =
        scene ~w:64 ~h:64 ~clear:(color dst dst dst 255)
          ~mask:mask_atlas ~glyphs [ iglyphs 0 256 ]
      in
      let img = Lui_raster.render ~scene:s () in
      for m = 0 to 255 do
        let (r, _, _, a) = px_of img ((m mod 16) * 4) ((m / 16) * 4) in
        let want = float dst *. float (255 - m) /. 255. in
        if Float.abs (float r -. want) > 2. || a <> 255 then
          Alcotest.failf "dst %d mask %d: got (%d,a=%d) want ~%.1f" dst m
            r a want
      done)
    [ 0; 36; 73; 109; 146; 182; 219; 255 ]

(* Oklab gradient math checked against the published matrices, computed
   independently here. sRGB <-> Oklab must round-trip at the endpoints
   and the interior must follow the Oklab interpolation, not the sRGB
   one. *)
module Ref_oklab = struct
  let to_linear c =
    if c <= 0.04045 then c /. 12.92 else ((c +. 0.055) /. 1.055) ** 2.4
  let to_srgb c =
    if c <= 0.0031308 then 12.92 *. c
    else 1.055 *. (c ** (1. /. 2.4)) -. 0.055
  let oklab (r, g, b) =
    let r = to_linear r and g = to_linear g and b = to_linear b in
    let l = Float.cbrt (0.4122214708 *. r +. 0.5363325363 *. g
                        +. 0.0514459929 *. b) in
    let m = Float.cbrt (0.2119034982 *. r +. 0.6806995451 *. g
                        +. 0.1073969566 *. b) in
    let s = Float.cbrt (0.0883024619 *. r +. 0.2817188376 *. g
                        +. 0.6299787005 *. b) in
    (0.2104542553 *. l +. 0.7936177850 *. m -. 0.0040720468 *. s,
     1.9779984951 *. l -. 2.4285922050 *. m +. 0.4505937099 *. s,
     0.0259040371 *. l +. 0.7827717662 *. m -. 0.8086757660 *. s)
  let from_oklab (la, aa, ab) =
    let l = la +. 0.3963377774 *. aa +. 0.2158037573 *. ab in
    let m = la -. 0.1055613458 *. aa -. 0.0638541728 *. ab in
    let s = la -. 0.0894841775 *. aa -. 1.2914855480 *. ab in
    let l = l ** 3. and m = m ** 3. and s = s ** 3. in
    (to_srgb (4.0767416621 *. l -. 3.3077115913 *. m +. 0.2309699292 *. s),
     to_srgb (-1.2684380046 *. l +. 2.6097574011 *. m -. 0.3413193965 *. s),
     to_srgb (-0.0041960863 *. l -. 0.7034186147 *. m +. 1.7076147010 *. s))
  let mix (r1, g1, b1) (r2, g2, b2) t =
    let (l1, a1, b1_) = oklab (r1, g1, b1)
    and (l2, a2, b2_) = oklab (r2, g2, b2) in
    from_oklab
      (l1 *. (1. -. t) +. l2 *. t,
       a1 *. (1. -. t) +. a2 *. t,
       b1_ *. (1. -. t) +. b2_ *. t)
end

let test_oklab_gradient () =
  let s =
    scene ~w:64 ~h:64 ~clear:white
      [ ifill ~paint:Oklab ~c2:(color 255 255 255 255)
          ~g:(0., 0., 64., 0.) (rect 0. 0. 64. 8.) (color 0 0 0 255);
        ifill ~paint:Oklab ~c2:(color 0 0 255 255) ~g:(0., 0., 64., 0.)
          (rect 0. 16. 64. 8.) (color 255 0 0 255) ]
  in
  let img = Lui_raster.render ~scene:s () in
  (* black -> white in Oklab: midpoint L=0.5 -> srgb ~99, not the
     ~186 the sRGB mix gives. *)
  let mid = gray_of img 32 4 in
  Alcotest.(check bool)
    (Printf.sprintf "oklab midpoint %d" mid) true
    (abs (mid - 99) <= 4);
  (* Endpoints round-trip to the byte. *)
  Alcotest.(check bool) "t=0 black" true (gray_of img 0 4 <= 2);
  Alcotest.(check bool) "t=1 white" true (gray_of img 63 4 >= 252);
  (* red -> blue: every sampled pixel matches the reference Oklab mix
     within a few bytes. *)
  List.iter
    (fun x ->
      let t = (float x +. 0.5) /. 64. in
      let (er, eg, eb) =
        Ref_oklab.mix (1., 0., 0.) (0., 0., 1.) t
      in
      let (r, g, b, _) = px_of img x 20 in
      List.iter
        (fun (name, got, want) ->
          Alcotest.(check bool)
            (Printf.sprintf "x=%d %s: got %d want %d" x name got want)
            true (abs (got - want) <= 4))
        [ ("r", r, int_of_float (Float.round (er *. 255.)));
          ("g", g, int_of_float (Float.round (eg *. 255.)));
          ("b", b, int_of_float (Float.round (eb *. 255.))) ])
    [ 8; 16; 24; 32; 40; 48; 56 ]

let test_native_scroll_budget path () =
  let s : Lui_scene.t = In_channel.with_open_bin path Marshal.from_channel in
  let r = Lui_raster.Renderer.create () in
  let glyphs = s.glyphs in
  ignore (Lui_raster.Renderer.render r s);
  let times = Array.init 60 (fun frame ->
    s.glyphs <- List.map (fun (g : glyph) ->
      (let copy = Lui_scene.copy_glyph g in
       copy.gbox.gy <- copy.gbox.gy -. float (1 + frame mod 10);
       copy)) glyphs;
    Lui_scene.touch s;
    let started = Unix.gettimeofday () in
    ignore (Lui_raster.Renderer.render r s);
    (Unix.gettimeofday () -. started) *. 1000.) in
  let full = Lui_raster.render ~scene:s () in
  Alcotest.(check bool) "scrolled pixels match full rendering" true
    (Bytes.equal (bytes_of full) (bytes_of (Lui_raster.Renderer.image r)));
  Array.sort Float.compare times;
  let p95 = times.(57) in
  Printf.printf "native CPU scroll p50=%.2fms p95=%.2fms\n%!" times.(30) p95;
  Alcotest.(check bool) "native scroll redraw meets the 60 FPS work budget" true
    (p95 <= 16.67);
  Lui_raster.Renderer.release r

let window_painter () =
  let r = Lui_raster.Tile_renderer.create () in
  (fun s emit -> Lui_raster.Tile_renderer.render r s ~emit),
  (fun () -> Lui_raster.Tile_renderer.release r)

let test_window_pixel_retention () =
  let s = scene ~w:2880 ~h:1800 [] in
  Gc.full_major ();
  let before = (Gc.stat ()).live_words in
  let paint,release = window_painter () in
  paint s (fun _ _ -> ());
  Gc.full_major ();
  let retained = ((Gc.stat ()).live_words - before) * 8 in
  release ();
  Printf.printf "window painter retained %d bytes\n%!" retained;
  Alcotest.(check bool) "window painting retains less than 2 MB of staging pixels" true
    (retained < 2_000_000)

let test_window_tiles_match_whole () =
  let paint,release = window_painter () in
  List.iter (fun (w,h) ->
    let output = Lui_raster.Image.create ~w ~h in
    let emit (area : irect) (tile : Lui_raster.Image.t) =
      for y=area.y0 to area.y1 - 1 do
        Bytes.blit tile.pix ((y - area.y0) * tile.stride)
          output.pix (y * output.stride) (4 * w)
      done in
    for frame=0 to 3 do
      let s = scene ~w ~h ~clear:(color 31 47 83 255)
        [ifill ~radii:(radii 7.) ~bw:(uniform 1.) ~bc:black
           (rect 3.25 (50.5 +. float frame *. 9.) 70. 90.) (color 37 99 235 128);
         ifill (rect 1. 1. (float w -. 2.) 3.) (color 220 51 99 255)] in
      paint s emit;
      let expected = Lui_raster.render ~workers:1 ~scene:s () in
      Alcotest.(check bool) "window pixels match whole rendering across bands and resize" true
        (Bytes.equal output.pix expected.pix)
    done) [128,201; 91,73; 233,129];
  release ()

let test_window_unchanged_skips () =
  let paint,release = window_painter () in
  let s = scene ~w:128 ~h:201 [] in
  paint s (fun _ _ -> ());
  let emitted = ref 0 in
  paint s (fun _ _ -> incr emitted);
  release ();
  Alcotest.(check int) "unchanged window has no pixel upload" 0 !emitted

let test_window_golden_pixels () =
  List.iter (fun (name,build) ->
    let s = build () in
    if s.effects = [] then begin
      let paint,release = window_painter () in
      let output = Lui_raster.Image.create ~w:s.width ~h:s.height in
      paint s (fun (area : irect) (tile : Lui_raster.Image.t) ->
        for y=area.y0 to area.y1 - 1 do
          Bytes.blit tile.pix ((y - area.y0) * tile.stride)
            output.pix (y * output.stride) (4 * s.width)
        done);
      release ();
      check_golden name output
    end) golden_scenes

let test_parallel_window_pixels () =
  let owner = Domain.self () in
  let renderer = Lui_raster.Tile_renderer.create () in
  List.iter (fun workers -> List.iter (fun (w,h) ->
    let output = Lui_raster.Image.create ~w ~h in
    for frame=0 to 3 do
      let s = scene ~w ~h ~clear:(color 31 47 83 255)
        [ifill ~radii:(radii 7.) ~bw:(uniform 1.) ~bc:black
           (rect 3.25 (50.5 +. float frame *. 9.) 70. 190.) (color 37 99 235 128)] in
      Lui_raster.Tile_renderer.render ~workers renderer s
        ~emit:(fun (area : irect) (tile : Lui_raster.Image.t) ->
          Alcotest.(check bool) "pixel upload stays on its owning domain" true
            (Domain.self () = owner);
          for y=area.y0 to area.y1-1 do
            Bytes.blit tile.pix ((y-area.y0)*tile.stride) output.pix (y*output.stride) (4*w)
          done);
      let expected = Lui_raster.render ~workers:1 ~scene:s () in
      Alcotest.(check bool) "parallel bands preserve damage and resized pixels" true
        (Bytes.equal output.pix expected.pix)
    done) [128,509; 91,73; 233,129]) [1;4;2;6];
  Lui_raster.Tile_renderer.release renderer

exception Pixel_upload_failed

let test_window_upload_failure () =
  let renderer = Lui_raster.Tile_renderer.create () in
  let s = scene ~w:128 ~h:509 ~clear:(color 31 47 83 255) [] in
  let uploaded = ref 0 in
  (match Lui_raster.Tile_renderer.render ~workers:4 renderer s ~emit:(fun _ _ ->
      incr uploaded; if !uploaded = 2 then raise Pixel_upload_failed) with
   | () -> Alcotest.fail "pixel upload failure must propagate"
   | exception Pixel_upload_failed -> ());
  let output = Lui_raster.Image.create ~w:s.width ~h:s.height in
  let copied = ref 0 in
  Lui_raster.Tile_renderer.render ~workers:4 renderer s
    ~emit:(fun (area : irect) (tile : Lui_raster.Image.t) ->
      incr copied;
      for y=area.y0 to area.y1-1 do
        Bytes.blit tile.pix ((y-area.y0)*tile.stride) output.pix (y*output.stride) (4*s.width)
      done);
  let expected = Lui_raster.render ~workers:1 ~scene:s () in
  Lui_raster.Tile_renderer.release renderer;
  Alcotest.(check bool) "interrupted uploads retry the complete frame" true
    (!copied > 0 && Bytes.equal output.pix expected.pix)

let test_parallel_staging_retention () =
  let s = scene ~w:2880 ~h:1800 [] in
  Gc.full_major ();
  let before = (Gc.stat ()).live_words in
  let renderer = Lui_raster.Tile_renderer.create () in
  Lui_raster.Tile_renderer.render ~workers:4 renderer s ~emit:(fun _ _ -> ());
  Gc.full_major ();
  let retained = ((Gc.stat ()).live_words-before)*8 in
  Lui_raster.Tile_renderer.trim renderer;
  Alcotest.(check int) "idle trim releases background domains" 0
    (Lui_raster.Tile_renderer.background_domains renderer);
  Lui_raster.Tile_renderer.render ~workers:4 renderer s
    ~emit:(fun _ _ -> Alcotest.fail "idle trim must preserve existing damage history");
  Lui_raster.Tile_renderer.invalidate renderer;
  Lui_raster.Tile_renderer.render ~workers:4 renderer s ~emit:(fun _ _ -> ());
  Alcotest.(check int) "rendering after trim restarts background domains" 3
    (Lui_raster.Tile_renderer.background_domains renderer);
  Lui_raster.Tile_renderer.release renderer;
  Printf.printf "parallel window staging retained %d bytes\n%!" retained;
  Alcotest.(check bool) "parallel window staging stays below 5 MB" true
    (retained < 5_000_000)

let test_window_worker_limit () =
  let renderer = Lui_raster.Tile_renderer.create () in
  let s = scene ~w:16 ~h:16 [] in
  List.iter (fun workers ->
    match Lui_raster.Tile_renderer.render ~workers renderer s ~emit:(fun _ _ -> ()) with
    | () -> Alcotest.fail "invalid worker count must fail"
    | exception Invalid_argument _ -> ()) [0;-1;9];
  Lui_raster.Tile_renderer.release renderer

let test_window_worker_failure () =
  let renderer = Lui_raster.Tile_renderer.create () in
  let invalid = new_image ~w:2 ~h:2 Bytes.empty in
  List.iter (fun height ->
    let s = scene ~w:128 ~h:509
      [iimage (rect 0. 0. 128. height) invalid (rect 0. 0. 2. 2.)] in
    (match Lui_raster.Tile_renderer.render ~workers:4 renderer s ~emit:(fun _ _ -> ()) with
     | () -> Alcotest.fail "worker failure must propagate to the caller"
     | exception Invalid_argument _ -> ())) [509.;64.];
  let clean = scene ~w:128 ~h:509 [] in
  let emitted = ref 0 in
  Lui_raster.Tile_renderer.render ~workers:4 renderer clean ~emit:(fun _ _ -> incr emitted);
  Lui_raster.Tile_renderer.release renderer;
  Alcotest.(check bool) "failed workers join before the renderer is reused" true (!emitted > 0)

let test_caller_rendering_domain () =
  List.iter (fun workers ->
    let renderer=Lui_raster.Tile_renderer.create () in
    Fun.protect ~finally:(fun () -> Lui_raster.Tile_renderer.release renderer) (fun () ->
      let s=scene ~w:64 ~h:640 [ifill (rect 0. 0. 64. 640.) (color 17 31 47 255)] in
      let on_caller=ref true and bands=ref 0 in
      let caller=Domain.self () in
      let emit _ image =
        incr bands;
        if Domain.self ()<>caller then on_caller:=false;
        Alcotest.(check int) "worker pixels remain complete before upload" 47
          (Char.code (Bytes.get image.Lui_raster.Image.pix 0)) in
      for _=1 to 2 do
        Lui_raster.Tile_renderer.invalidate renderer;
        Lui_raster.Tile_renderer.render ~workers renderer s ~emit;
        Alcotest.(check int) "caller work avoids an extra resident domain" (workers-1)
          (Lui_raster.Tile_renderer.background_domains renderer)
      done;
      let rows = Lui_raster.Tile_renderer.band_height in
      let expected_bands = 2 * ((s.height + rows - 1) / rows) in
      Alcotest.(check int) "each complete band uploads exactly once" expected_bands !bands;
      Alcotest.(check bool) "uploads remain on the caller domain" true !on_caller);
    Alcotest.(check int) "release removes resident domains" 0
      (Lui_raster.Tile_renderer.background_domains renderer)
  ) [1;2;4;8]

let test_native_tile_scroll_budget ?(workers=1) path () =
  let s : Lui_scene.t = In_channel.with_open_bin path Marshal.from_channel in
  let output = Lui_raster.Image.create ~w:s.width ~h:s.height in
  let renderer = Lui_raster.Tile_renderer.create () in
  let paint s emit = Lui_raster.Tile_renderer.render ~workers renderer s ~emit in
  let release () = Lui_raster.Tile_renderer.release renderer in
  let emit (area : irect) (tile : Lui_raster.Image.t) =
    for y=area.y0 to area.y1 - 1 do
      Bytes.blit tile.pix ((y-area.y0)*tile.stride) output.pix (y*output.stride) (4*s.width)
    done in
  let glyphs = s.glyphs in
  paint s emit;
  let times = Array.init 60 (fun frame ->
    s.glyphs <- List.map (fun (g : glyph) ->
      (let copy = Lui_scene.copy_glyph g in
       copy.gbox.gy <- copy.gbox.gy -. float (1+frame mod 10);
       copy)) glyphs;
    Lui_scene.touch s;
    let started = Unix.gettimeofday () in
    paint s emit;
    (Unix.gettimeofday () -. started) *. 1000.) in
  let full = Lui_raster.render ~workers:1 ~scene:s () in
  Alcotest.(check bool) "tiled scroll pixels match whole rendering" true
    (Bytes.equal output.pix full.pix);
  release ();
  Array.sort Float.compare times;
  Printf.printf "native tiled scroll workers=%d p50=%.2fms p95=%.2fms\n%!"
    workers times.(30) times.(57);
  let budget = if workers=1 then 16.67 else 8.33 in
  Alcotest.(check bool) "native tiled redraw and pixel copy meets its frame budget" true
    (times.(57) <= budget)

let test_modal_fade_budget ?(workers = 4) () =
  let width = 2880 and height = 1864 in
  let output = Lui_raster.Image.create ~w:width ~h:height in
  let renderer = Lui_raster.Tile_renderer.create () in
  Fun.protect
    ~finally:(fun () -> Lui_raster.Tile_renderer.release renderer)
    (fun () ->
      let emit (area : irect) (tile : Lui_raster.Image.t) =
        for y = area.y0 to area.y1 - 1 do
          Bytes.blit tile.pix
            ((y - area.y0) * tile.stride)
            output.pix (y * output.stride) (4 * width)
        done
      in
      let paint alpha =
        let s =
          scene ~w:width ~h:height ~clear:(color 255 255 255 255)
            [
              ifill (rect 0. 0. 480. (float height)) (color 238 238 240 255);
              ifill
                (rect 0. 0. (float width) (float height))
                (color 0 0 0 (alpha / 2));
              ishadow ~radii:(radii 16.) ~blur:24.
                (rect 416. 360. 2048. 1144.)
                (color 0 0 0 (alpha / 5));
              ifill ~radii:(radii 16.)
                (rect 416. 360. 2048. 1144.)
                (color 255 255 255 alpha);
            ]
        in
        Lui_raster.Tile_renderer.render ~workers renderer s ~emit;
        s
      in
      ignore (paint 255);
      let times =
        Array.init 30 (fun frame ->
            let started = Unix.gettimeofday () in
            ignore (paint (250 - (frame * 7)));
            (Unix.gettimeofday () -. started) *. 1000.)
      in
      let final = paint 47 in
      let expected = Lui_raster.render ~workers:1 ~scene:final () in
      Alcotest.(check bool)
        "modal fade tiles match complete rendering" true
        (Bytes.equal expected.pix output.pix);
      Array.sort Float.compare times;
      Printf.printf "Retina modal fade p50=%.2fms p95=%.2fms\n%!" times.(15)
        times.(28);
      (* The 20 ms ceiling is calibrated to a reference machine. Shared
         CI runners are several times slower, so the timing check is
         meaningless there; the pixel comparison above still runs. *)
      if Sys.getenv_opt "GITHUB_ACTIONS" = None then
        Alcotest.(check bool)
          "Retina modal compositing p95 fits the 20 ms frame budget" true
          (times.(28) <= 20.))

let test_translucent_byte_rounding () =
  let premul channel alpha = (channel * alpha + 127) / 255 in
  let over source dest inv =
    let t = dest * inv + 128 in
    Int.min 255 (source + ((t + (t lsr 8)) lsr 8)) in
  List.iter (fun alpha -> List.iter (fun dest_alpha ->
    List.iter (fun (x,width) ->
      let s = scene ~w:33 ~h:3 ~clear:(color 217 91 13 dest_alpha)
        [ifill (rect (float x) 0. (float width) 3.) (color 37 151 243 alpha)] in
      let image = Lui_raster.render ~workers:1 ~scene:s () in
      for y=0 to 2 do
        for p=0 to 32 do
          let active = p >= x && p < x+width in
          List.iteri (fun channel (source,dest) ->
            let initial = premul dest dest_alpha in
            let expected = if active then
                over (premul source alpha) initial (255-alpha)
              else initial in
            Alcotest.(check int) "translucent byte rounding and untouched edges"
              expected (Char.code (Bytes.get image.pix (y*image.stride+4*p+channel))))
            [243,13; 151,91; 37,217; 255,255]
        done
      done) [0,1; 1,2; 2,3; 1,31; 0,33]
  ) [0;1;127;255]) [1;2;127;128;254;255]

let test_parallel_redraw_gc () =
  let renderer = Lui_raster.Tile_renderer.create () in
  Fun.protect ~finally:(fun () -> Lui_raster.Tile_renderer.release renderer) (fun () ->
    let s = scene ~w:64 ~h:256
      [ifill (rect 0. 0. 64. 256.) (color 37 151 243 255)] in
    let pixels_ok = ref true in
    let emit _ image =
      if Char.code (Bytes.get image.Lui_raster.Image.pix 0) <> 243 then pixels_ok := false in
    let frame ?(workers=4) () =
      Lui_raster.Tile_renderer.invalidate renderer;
      Lui_raster.Tile_renderer.render ~workers renderer s ~emit in
    frame ();
    Gc.full_major ();
    let before = (Gc.quick_stat ()).minor_collections in
    for _=1 to 32 do frame () done;
    let collections = (Gc.quick_stat ()).minor_collections - before in
    Printf.printf "32 low-allocation parallel redraws caused %d minor collections\n%!" collections;
    Alcotest.(check bool) "Parallel redraw preserves fill pixels" true !pixels_ok;
    Alcotest.(check bool) "Parallel redraws do not force multiple minor collections per frame" true
      (collections <= 32);
    Lui_raster.Tile_renderer.release renderer;
    List.iter (fun workers -> frame ~workers ()) [1;2;4];
    Alcotest.(check bool) "Release and worker changes preserve rendering" true !pixels_ok)

let test_translucent_span_allocation () =
  let source = new_image ~w:512 ~h:128
      (Bytes.init (512 * 128 * 4) (fun index ->
           Char.chr (if index mod 4 = 3 then 255 else (index / 4 + index mod 4 * 71) mod 256))) in
  List.iter (fun (name, background) ->
      let s = scene ~w:512 ~h:128
          (background @ [ifill (rect 0. 0. 512. 128.) (color 37 151 243 128)]) in
      let image = Lui_raster.Image.create ~w:512 ~h:128 in
      let before = Gc.allocated_bytes () in
      Lui_raster.render_into ~workers:1 ~image ~scene:s ();
      let allocated = Gc.allocated_bytes () -. before in
      Printf.printf "%s translucent span allocated %.0f bytes\n%!" name allocated;
      Alcotest.(check bool) "translucent pixel operations do not allocate per pixel" true
        (allocated < 131_072.))
    ["flat", []; "varying", [iimage (rect 0. 0. 512. 128.) source (rect 0. 0. 512. 128.)]]

let test_opaque_span_edges () =
  List.iter (fun height -> List.iter (fun width -> List.iter (fun offset ->
    let s = scene ~w:(width+5) ~h:(height+2) ~clear:(color 217 91 13 127)
      [ifill (rect (float offset) 1. (float width) (float height)) (color 37 151 243 255)] in
    let image = Lui_raster.render ~workers:1 ~scene:s () in
    let expected = Bytes.init (Bytes.length image.pix) (fun index ->
      let pixel = index / 4 in
      let x = pixel mod image.w and y = pixel / image.w in
      let active = y>=1 && y<=height && x>=offset && x<offset+width in
      let channel = index mod 4 in
      Char.chr (if active then [|243;151;37;255|].(channel)
        else [|6;45;108;127|].(channel))) in
    Alcotest.(check bool) "Opaque spans preserve odd tails, row edges and surrounding pixels"
      true (Bytes.equal expected image.pix)
  ) [0;1;3]) [0;1;2;3;4;7;8;15;16;31;32;63;64;127;128;257;2880]) [1;3;65]

let test_translucent_span_channels () =
  let source = new_image ~w:259 ~h:1 (Bytes.init (259*4) (fun index ->
    Char.chr (if index mod 4=3 then 255 else (index/4 + index mod 4*71) mod 256))) in
  for alpha=1 to 254 do
    let s = scene ~w:259 ~h:1
      [iimage (rect 0. 0. 259. 1.) source (rect 0. 0. 259. 1.);
       ifill (rect 1. 0. 257. 1.) (color 255 151 37 alpha)] in
    let image = Lui_raster.render ~workers:1 ~scene:s () in
    let expected = Bytes.init (Bytes.length image.pix) (fun index ->
      let x = index/4 and channel = index mod 4 in
      let dest = if channel=3 then 255 else (x + (2-channel)*71) mod 256 in
      let value = if x=0 || x=258 then dest else
        let src = ([|37;151;255;255|].(channel)*alpha+127)/255 in
        Int.min 255 (src + (dest*(255-alpha)+127)/255) in
      Char.chr value) in
    Alcotest.(check bool) "Translucent spans preserve every destination byte and alpha"
      true (Bytes.equal expected image.pix)
  done

let test_translucent_repeated_runs () =
  let width = 259 and height = 3 in
  let channel x y c =
    if c = 3 then 255
    else if x mod 64 < 48 then 255
    else ((x / (y + 1)) + (2 - c) * 71 + y * 17) mod 256 in
  let source = new_image ~w:width ~h:height
      (Bytes.init (width * height * 4) (fun index ->
           let pixel = index / 4 in
           Char.chr (channel (pixel mod width) (pixel / width) (index mod 4)))) in
  for alpha = 1 to 254 do
    let s = scene ~w:width ~h:height
        [ iimage (rect 0. 0. (float width) (float height)) source
            (rect 0. 0. (float width) (float height));
          ifill (rect 1. 0. 257. (float height)) (color 255 151 37 alpha) ] in
    let image = Lui_raster.render ~workers:1 ~scene:s () in
    let expected = Bytes.init (Bytes.length image.pix) (fun index ->
        let pixel = index / 4 and c = index mod 4 in
        let x = pixel mod width and y = pixel / width in
        let dest = channel x y (if c = 3 then 3 else 2 - c) in
        let value = if x = 0 || x = 258 then dest else
            let src = ([|37;151;255;255|].(c) * alpha + 127) / 255 in
            Int.min 255 (src + (dest * (255 - alpha) + 127) / 255) in
        Char.chr value) in
    Alcotest.(check bool) "Repeated and changing destination runs match scalar blending"
      true (Bytes.equal expected image.pix)
  done

let assert_pixels_close message expected actual =
  Alcotest.(check int) (message ^ " size") (Bytes.length expected) (Bytes.length actual);
  Bytes.iteri (fun i byte ->
    Alcotest.(check bool) (Printf.sprintf "%s channel %d" message i) true
      (abs (Char.code byte - Char.code (Bytes.get actual i)) <= 2)) expected

let test_empty_inset_matches_fill () =
  List.iter (fun (rc,rad,cont) -> List.iter (fun alpha ->
    List.iter (fun opacity -> List.iter (fun blur ->
      let cast=rect 3.25 2.75 71.5 39.25 in
      let tint=color 37 99 151 alpha in
      let wrap op=scene ~w:80 ~h:48 ~clear:(color 19 31 73 173)
        [iclip ~radii:(radii 5.) ~cont:true (rect 1.5 1.5 74. 43.);op;Pop_clip] in
      let shadow=wrap (ishadow ~inset:true ~cast ~radii:(radii rad)
        ~cradii:(radii rad) ~cont ~ccont:cont ~opacity ~blur rc tint) in
      let filled=wrap (ifill ~radii:(radii rad) ~cont ~opacity cast tint) in
      let expected=Lui_raster.render ~workers:1 ~scene:filled () in
      let actual=Lui_raster.render ~workers:1 ~scene:shadow () in
      assert_pixels_close "Empty inset equals a clipped fill" expected.pix actual.pix
    ) [0.;8.]) [0.;0.5]) [0;18;128;255])
    [rect 0. 0. 0. 0.,0.,false;rect 4. 3. 0. 2.,7.,false;
     rect 2. 2. 3. 0.,7.,true]

let test_image_fractional_coverage () =
  let source=new_image ~w:1 ~h:1 (Bytes.init 4 (function 0->'\037'|1->'\063'|2->'\127'|_->'\128')) in
  let rc=rect 0.25 0.75 3.25 2.5 in
  List.iter (fun opacity -> List.iter (fun gray ->
    let s=scene ~w:5 ~h:5 ~clear:transparent
      [iimage ~opacity ~gray rc source (rect 0. 0. 1. 1.)] in
    let got=Lui_raster.render ~workers:1 ~scene:s () in
    let actual=Lui_raster.Image.rgba got in
    let expected=Bytes.init 100 (fun index ->
      let x=float ((index/4) mod 5) and y=float ((index/4)/5) in
      let overlap origin length pixel =
        Float.max 0. (Float.min (origin+.length) (pixel+.1.) -. Float.max origin pixel) in
      let coverage=overlap rc.x rc.w x *. overlap rc.y rc.h y
        *. (if opacity=0. then 1. else opacity) in
      let channel=index mod 4 in
      let value=if channel=3 then 128. else if gray then 0.2126*.37.+.0.7152*.63.+.0.0722*.127.
        else float [|37;63;127|].(channel) in
      Char.chr (int_of_float (value*.coverage+.0.5))) in
    assert_pixels_close "Bilinear image fractional edge coverage" expected actual
  ) [false;true]) [0.;0.5]

let test_deferred_image_paint_order () =
  let placeholder = new_image ~w:1 ~h:1 Bytes.empty in
  let replacement = new_image ~w:1 ~h:1 (Bytes.of_string "\x40\x00\x00\x80") in
  let hidden = new_image ~w:1 ~h:1 Bytes.empty in
  let draw image = iimage (rect 0. 0. 5. 5.) image (rect 0. 0. 1. 1.) in
  let visible image =
    [ iclip (rect 1. 1. 3. 3.)
    ; draw image
    ; ifill (rect 2. 2. 2. 2.) (color 0 255 0 128)
    ; Pop_clip
    ]
  in
  let deferred = scene ~w:5 ~h:5 (visible placeholder @
    [iclip (rect 6. 6. 1. 1.); draw hidden; Pop_clip]) in
  let expected = Lui_raster.render ~scene:(scene ~w:5 ~h:5 (visible replacement)) () in
  let actual = Lui_raster.render_with_images ~scene:deferred ~resolve_image:(fun image ->
    if image == placeholder then Some replacement
    else Alcotest.fail "A fully clipped image must not be loaded") in
  assert_pixels_close "Deferred pixels keep the original clip and paint order"
    (bytes_of expected) (bytes_of actual)

let test_glyph_damage_allocation () =
  let glyphs =
    List.init 1000 (fun i ->
        glyph
          ~x:(float (i mod 40) *. 10.)
          ~y:(float (i / 40) *. 20.)
          ~w:8. ~h:16. ~u:0 ~v:0 ~uw:8 ~vh:16 black)
  in
  let mask = Atlas.create ~bpp:1 ~w:8 ~h:16 in
  Atlas.put mask ~x:0 ~y:0 ~w:8 ~h:16 ~src:(Bytes.make 128 '\128') ~stride:8;
  let color_atlas = Atlas.create ~bpp:4 ~w:8 ~h:16 in
  let scenes =
    Array.init 31 (fun n ->
        scene ~w:512 ~h:640 ~mask ~color_atlas ~glyphs
          [ iglyphs 0 1000; ifill (rect 450. 8. 20. 16.) (color n 0 0 255) ])
  in
  let damage = Lui_raster.Damage.create () in
  ignore (Lui_raster.Damage.update damage scenes.(0));
  let before = Gc.allocated_bytes () in
  for frame = 1 to 100 do
    ignore
      (Lui_raster.Damage.update damage scenes.(frame mod Array.length scenes))
  done;
  let allocated = (Gc.allocated_bytes () -. before) /. 100. in
  Printf.printf "Retained glyph damage allocated %.0f bytes/frame\n%!" allocated;
  Alcotest.(check bool)
    "Damage checks copy the same glyph snapshot repeatedly" true
    (allocated < 16_384.);
  Alcotest.(check bool)
    "A changed panel forces the whole static body to redraw" false
    (Lui_raster.Damage.whole damage)

let test_prefix_bounds_allocation () =
  let body = List.init 1000 (fun i ->
    ifill (rect (float (i mod 40) *. 10.) (float (i / 40) *. 20.) 8. 16.) black) in
  let mask, color_atlas = atlases () in
  let scenes = Array.init 31 (fun n ->
    scene ~w:512 ~h:640 ~mask ~color_atlas
      (iclip (rect 0. 0. 512. 640.) :: body @
        [ifill (rect 450. 8. 20. 16.) (color n 0 0 255); Pop_clip])) in
  let damage = Lui_raster.Damage.create () in
  ignore (Lui_raster.Damage.update damage scenes.(0));
  let before = Gc.allocated_bytes () in
  for frame = 1 to 100 do
    ignore (Lui_raster.Damage.update damage scenes.(frame mod Array.length scenes))
  done;
  let allocated = (Gc.allocated_bytes () -. before) /. 100. in
  Printf.printf "Unchanged prefix bounds allocated %.0f bytes/frame\n%!" allocated;
  Alcotest.(check bool) "Unchanged body bounds stay below 40 KiB per frame" true
    (allocated < 40_960.);
  Alcotest.(check bool) "Only the changed overlay needs repainting" false
    (Lui_raster.Damage.whole damage)

let test_prefix_bounds_pixels () =
  let mask = Atlas.create ~bpp:1 ~w:8 ~h:16 in
  let put_mask value = Atlas.put mask ~x:0 ~y:0 ~w:8 ~h:16
    ~src:(Bytes.make 128 value) ~stride:8 in
  put_mask '\128';
  let color_atlas = Atlas.create ~bpp:4 ~w:8 ~h:16 in
  let damage = Lui_raster.Damage.create () in
  let renderer = Lui_raster.Renderer.create () in
  let glyph_at x = glyph ~x ~y:12. ~w:8. ~h:16.
    ~u:0 ~v:0 ~uw:8 ~vh:16 black in
  let body = ifill (rect 2. 3. 22. 27.) (color 37 99 235 255) in
  let tail n = ifill (rect (float n) 39. 10. 8.) black in
  let frame ?(w=64) ?(clear=white) ?(x=13.) clip ops =
    scene ~w ~h:64 ~mask ~color_atlas ~clear ~glyphs:[glyph_at x]
      (iclip clip :: body :: iclip (rect 9. 8. 31. 30.) :: iglyphs 0 1 ::
        Pop_clip :: ops @ [Pop_clip]) in
  let clip = rect 1. 1. 55. 55. in
  let steps = [
    frame clip [tail 30];
    frame clip [tail 31];
    frame (rect 5. 5. 22. 39.) [tail 32];
    frame ~x:23. clip [tail 33];
    frame clip [tail 34; tail 45];
    frame clip [];
    frame ~w:72 clip [tail 35];
    frame ~w:72 ~clear:(color 19 31 73 255) clip [tail 36];
  ] in
  let verify s =
    ignore (Lui_raster.Damage.update damage s);
    let fresh = Lui_raster.Damage.create () in
    ignore (Lui_raster.Damage.update fresh s);
    Alcotest.(check bool) "Retained bounds equal a fresh clipped traversal" true
      (Lui_raster.Damage.bounds damage = Lui_raster.Damage.bounds fresh);
    ignore (Lui_raster.Renderer.render renderer s);
    let expected = Lui_raster.render ~scene:s () in
    Alcotest.(check bool) "Partial repaint equals a full render" true
      (Bytes.equal (Lui_raster.Renderer.image renderer).pix expected.pix)
  in
  List.iter verify steps;
  verify (List.hd steps);
  put_mask '\255';
  verify (List.hd steps);
  Lui_raster.Damage.invalidate damage;
  Lui_raster.Renderer.invalidate renderer;
  verify (List.hd steps)

let test_mutable_scene_snapshots () =
  let mask = Atlas.create ~bpp:1 ~w:8 ~h:16 in
  Atlas.put mask ~x:0 ~y:0 ~w:8 ~h:16 ~src:(Bytes.make 128 '\128') ~stride:8;
  let s = scene ~w:64 ~h:265 ~mask [] in
  let output = Lui_raster.Image.create ~w:64 ~h:265 in
  let paint,release = window_painter () in
  Fun.protect ~finally:release (fun () ->
    List.iteri (fun frame positions ->
      s.glyphs <- List.map (fun (x,y) ->
        glyph ~x ~y ~w:8. ~h:16. ~u:0 ~v:0 ~uw:8 ~vh:16
          (color (30*frame) 17 93 255)) positions;
      s.ops <- [iclip (rect 1. 1. 61. 263.); iglyphs 0 (List.length positions); Pop_clip;
        ifill (rect (float frame) 240. 8. 8.) black];
      if frame=2 then Atlas.put mask ~x:0 ~y:0 ~w:8 ~h:16
        ~src:(Bytes.make 128 '\255') ~stride:8;
      paint s (fun (area : irect) (tile : Lui_raster.Image.t) ->
        for y=area.y0 to area.y1-1 do
          Bytes.blit tile.pix ((y-area.y0)*tile.stride) output.pix (y*output.stride) (4*s.width)
        done);
      let expected = Lui_raster.render ~scene:s () in
      Alcotest.(check bool) "Changed scene lists and atlas pixels replace prior snapshots" true
        (Bytes.equal output.pix expected.pix))
      [[2.,120.]; [19.,128.; 40.,250.]; [7.,-4.]; []; [31.,129.]])

let test_glyph_damage_bounds () =
  let glyphs =
    List.map
      (fun (x, y, w, h) -> glyph ~x ~y ~w ~h ~u:0 ~v:0 ~uw:8 ~vh:16 black)
      [
        (-0.25, 2.75, 7.5, 9.25);
        (31.75, -0.5, 0., 0.);
        (20.125, 20.875, -3., 8.);
      ]
  in
  let damage = Lui_raster.Damage.create () in
  let s = scene ~w:64 ~h:64 ~glyphs [ iglyphs 0 3 ] in
  ignore (Lui_raster.Damage.update damage s);
  let fields r = [ r.x0; r.y0; r.x1; r.y1 ] in
  Alcotest.(check (list int))
    "Fractional, zero and empty glyph bounds" [ 0; 0; 33; 13 ]
    (fields (Lui_raster.Damage.bounds damage).(0));
  s.ops <-
    [
      iclip (rect 1.25 2.25 20.5 10.5);
      iclip (rect 5.5 5.5 8. 8.);
      iglyphs 0 3;
      Pop_clip;
      Pop_clip;
      iglyphs 0 0;
    ];
  ignore (Lui_raster.Damage.update damage s);
  Alcotest.(check (list int))
    "Glyph bounds preserve nested clip intersections" [ 4; 4; 15; 13 ]
    (fields (Lui_raster.Damage.bounds damage).(2));
  Alcotest.(check bool)
    "Empty glyph range became visible" true
    (irect_empty (Lui_raster.Damage.bounds damage).(5))

let test_glyph_atlas_damage () =
  List.iter
    (fun colored ->
      let mask = Atlas.create ~bpp:1 ~w:8 ~h:16
      and color_atlas = Atlas.create ~bpp:4 ~w:8 ~h:16 in
      let glyphs =
        [
          glyph ~colored ~x:4.25 ~y:4.75 ~w:8. ~h:16. ~u:0 ~v:0 ~uw:8 ~vh:16
            black;
        ]
      in
      let s = scene ~w:64 ~h:32 ~mask ~color_atlas ~glyphs [ iglyphs 0 1 ] in
      let renderer = Lui_raster.Renderer.create () in
      ignore (Lui_raster.Renderer.render renderer s);
      let before = Bytes.copy (Lui_raster.Renderer.image renderer).pix in
      let atlas, bpp = if colored then (color_atlas, 4) else (mask, 1) in
      let source =
        Bytes.init (128 * bpp) (fun i ->
            if bpp = 1 || i mod 4 = 3 then '\255'
            else Char.chr (17 + (i mod 3 * 31)))
      in
      Atlas.put atlas ~x:0 ~y:0 ~w:8 ~h:16 ~src:source ~stride:(8 * bpp);
      let dirty = Lui_raster.Renderer.render renderer s in
      let actual = (Lui_raster.Renderer.image renderer).pix in
      let expected = (Lui_raster.render ~scene:s ()).pix in
      Alcotest.(check bool)
        "Unchanged glyphs ignore changed atlas pixels" true (dirty <> []);
      Alcotest.(check bool)
        "Atlas changes did not repaint visible glyph pixels" false
        (Bytes.equal before actual);
      Alcotest.(check bool)
        "Atlas damage differs from a complete redraw" true
        (Bytes.equal actual expected);
      Lui_raster.Renderer.release renderer)
    [ false; true ]

let redraw_allocation scene =
  let renderer=Lui_raster.Renderer.create () in
  ignore (Lui_raster.Renderer.render ~workers:1 renderer scene);
  let before=Gc.allocated_bytes () in
  for _=1 to 10 do
    Lui_raster.Renderer.invalidate renderer;
    ignore (Lui_raster.Renderer.render ~workers:1 renderer scene)
  done;
  let allocated=(Gc.allocated_bytes ()-.before)/.10. in
  Lui_raster.Renderer.release renderer;
  allocated

let test_opaque_glyph_allocation () =
  let mask = Atlas.create ~bpp:1 ~w:1 ~h:1 in
  Atlas.put mask ~x:0 ~y:0 ~w:1 ~h:1 ~src:(Bytes.make 1 '\128') ~stride:1;
  let glyphs = List.init 1000 (fun i ->
    glyph ~x:(float (i mod 40) *. 2.) ~y:(float (i / 40) *. 2.)
      ~w:1. ~h:1. ~u:0 ~v:0 ~uw:1 ~vh:1 (color 37 99 235 255)) in
  let s = scene ~w:80 ~h:50 ~mask ~glyphs [iglyphs 0 1000] in
  let allocated = redraw_allocation s in
  Printf.printf "Opaque glyph redraw allocated %.0f bytes/frame\n%!" allocated;
  Alcotest.(check bool) "Integer mask text stays below 32 KiB per frame" true
    (allocated <= 32_768.)

let test_translucent_glyph_allocation () =
  let mask=Atlas.create ~bpp:1 ~w:1 ~h:1 in
  Atlas.put mask ~x:0 ~y:0 ~w:1 ~h:1 ~src:(Bytes.make 1 '\128') ~stride:1;
  let glyphs=List.init 1000 (fun index ->
    glyph ~x:(float (index mod 40)*.2.) ~y:(float (index/40)*.2.)
      ~w:1. ~h:1. ~u:0 ~v:0 ~uw:1 ~vh:1 (color 37 99 235 255)) in
  let s=scene ~w:80 ~h:50 ~mask ~glyphs [iglyphs ~opacity:0.5 0 1000] in
  let allocated=redraw_allocation s in
  Printf.printf "Translucent glyph redraw allocated %.0f bytes/frame\n%!" allocated;
  Alcotest.(check bool) "Faded mask text stays below 32 KiB per frame" true (allocated<=32_768.)

let test_colored_glyph_allocation () =
  let color_atlas = Atlas.create ~bpp:4 ~w:1 ~h:1 in
  Atlas.put color_atlas ~x:0 ~y:0 ~w:1 ~h:1 ~src:(Bytes.make 4 '\200') ~stride:4;
  let glyphs = List.init 1000 (fun i ->
    glyph ~colored:true ~x:(float (i mod 40) *. 2.) ~y:(float (i / 40) *. 2.)
      ~w:1. ~h:1. ~u:0 ~v:0 ~uw:1 ~vh:1 (color 37 99 235 255)) in
  let s = scene ~w:80 ~h:50 ~color_atlas ~glyphs [iglyphs 0 1000] in
  let allocated = redraw_allocation s in
  Printf.printf "Colored glyph redraw allocated %.0f bytes/frame
%!" allocated;
  Alcotest.(check bool) "Colored glyphs stay below 32 KiB per frame" true
    (allocated <= 32_768.)

let test_shared_clip_rows_allocation () =
  let mask=Atlas.create ~bpp:1 ~w:8 ~h:16 in
  Atlas.put mask ~x:0 ~y:0 ~w:8 ~h:16 ~src:(Bytes.make 128 '\128') ~stride:8;
  let glyphs=List.init 320 (fun i ->
    glyph ~x:(float (i mod 32)*.8.) ~y:(float (i/32)*.20.) ~w:8. ~h:16.
      ~u:0 ~v:0 ~uw:8 ~vh:16 (color 0 0 0 255)) in
  let s=scene ~w:256 ~h:208 ~mask ~glyphs
    [iclip (rect 0. 0. 256. 208.);iclip ~radii:(radii 8.) (rect 0. 0. 256. 208.);
     iglyphs 0 320;Pop_clip;Pop_clip] in
  let allocated=redraw_allocation s in
  Printf.printf "Shared glyph clip rows allocated %.0f bytes/frame\n%!" allocated;
  Alcotest.(check bool) "Glyphs sharing clip rows stay below 128 KB per frame" true
    (allocated <= 131_072.)

let test_clip_row_changes () =
  let renderer=Lui_raster.Renderer.create () in
  List.iter (fun (w,h) ->
    for frame=0 to 5 do
      let first=iclip ~radii:(radii (float (frame+2))) ~cont:(frame mod 2=0)
        (rect (float frame+.0.25) 1.75 (float w-.8.) (float h-.4.)) in
      let second=iclip (rect 2.5 (float frame+.3.25) (float w-.7.) (float h-.9.)) in
      let s=scene ~w ~h [first;ifill (rect 0. 0. (float w) (float h)) (color 255 0 0 128);
        second;ifill (rect 0. 0. (float w) (float h)) (color 0 255 0 128);Pop_clip;
        ifill (rect 0. 0. (float w) (float h)) (color 0 0 255 128);Pop_clip] in
      ignore (Lui_raster.Renderer.render ~workers:4 renderer s);
      let expected=Lui_raster.render ~workers:1 ~scene:s () in
      Alcotest.(check bool) "Clip changes, pop, damage, and resize preserve pixels" true
        (Bytes.equal expected.pix (Lui_raster.Renderer.image renderer).pix)
    done) [80,48;64,33;91,73];
  Lui_raster.Renderer.release renderer

let test_image_sampling_allocation () =
  let pixels=Bytes.init (8*8*4) (fun i ->
    if i mod 4=3 then '\128' else Char.chr ((i*17) mod 129)) in
  let image=new_image ~w:8 ~h:8 pixels in
  let s=scene ~w:128 ~h:96
    [iimage (rect 0. 0. 128. 96.) image (rect 1. 1. 6. 6.)] in
  let allocated=redraw_allocation s in
  Printf.printf "Bilinear image redraw allocated %.0f bytes/frame\n%!" allocated;
  Alcotest.(check bool) "Image sampling stays below 1 MB per frame" true
    (allocated <= 1_000_000.)

let test_shadow_sampling_allocation () =
  List.iter (fun (height, shadow_height) ->
    List.iter (fun inset ->
      let s = scene ~w:128 ~h:height
        [ishadow ~inset ~cast:(if inset then rect 0. 0. 128. (float height)
                             else rect 0. 0. 0. 0.)
           ~radii:(radii 24.) ~cont:true ~blur:12.
           (rect 20.25 18.75 79.5 shadow_height) (color 17 29 41 180)] in
      let allocated = redraw_allocation s in
      Printf.printf "Blurred %s shadow at height %d allocated %.0f bytes/frame\n%!"
        (if inset then "inset" else "outer") height allocated;
      Alcotest.(check bool) "Shadow integration stays below 256 KB per frame" true
        (allocated <= 262_144.)
    ) [false; true]
  ) [96,57.25;160,121.25;2048,2009.25]

let test_scanline_allocation () =
  let radii = (0., 0., 0., 0.) in
  List.iter (fun height ->
    let s = scene ~w:1024 ~h:height
      [iclip ~radii (rect 0. 0. 1024. (float height));
       ifill ~radii (rect 1. 1. 1022. (float height -. 2.)) (color 37 99 235 255);
       Pop_clip] in
    let allocated = redraw_allocation s in
    Printf.printf "Solid scanline redraw at height %d allocated %.0f bytes/frame\n%!"
      height allocated;
    Alcotest.(check bool) "Solid scanlines stay below 128 KB per frame" true
      (allocated <= 131_072.)
  ) [768; 3072]

let test_gradient_painter_allocation () =
  List.iter
    (fun (label, paint) ->
      let gradient =
        scene ~w:512 ~h:256
          [ ifill ~paint ~c2:(color 250 204 21 255) ~g:(0., 0., 512., 128.)
              (rect 0. 0. 512. 256.) (color 37 99 235 255) ]
      in
      let allocated = redraw_allocation gradient in
      Printf.printf "%s gradient redraw allocated %.0f bytes/frame\n%!" label allocated;
      Alcotest.(check bool) (label ^ " gradient fill does not allocate per pixel") true
        (allocated <= 65_536.))
    [ "linear", Linear; "oklab", Oklab ]

let test_empty_inset_allocation () =
  let s=scene ~w:512 ~h:128
    [ishadow ~inset:true ~cast:(rect 0. 0. 512. 128.) ~blur:8.
       (rect 0. 0. 0. 0.) (color 0 0 0 18)] in
  let allocated=redraw_allocation s in
  Printf.printf "Empty inset redraw allocated %.0f bytes/frame\n%!" allocated;
  Alcotest.(check bool) "An empty inset hole does not allocate per interior pixel" true
    (allocated <= 262_144.)

let test_continuous_border_allocation () =
  let s = scene ~w:512 ~h:256
    [ifill ~radii:(radii 40.) ~cont:true ~bw:(uniform 12.)
       ~bc:(color 19 31 73 180) (rect 0.25 0.75 510.5 254.)
       (color 37 99 235 128)] in
  let allocated = redraw_allocation s in
  Printf.printf "Continuous border redraw allocated %.0f bytes/frame\n%!" allocated;
  Alcotest.(check bool) "Continuous border coverage stays below 1 MB per frame" true
    (allocated <= 1_000_000.)

let test_clipped_inset_allocation () =
  let s = scene ~w:512 ~h:256
    [iclip (rect 0.25 0.75 511. 254.);
     iclip ~radii:(radii 16.) ~cont:true (rect 0.5 0.25 510.5 255.);
     ishadow ~inset:true ~cast:(rect 0.25 0.5 511. 255.)
       ~radii:(radii 20.) ~cradii:(radii 24.) ~cont:true ~ccont:true ~blur:0.
       (rect 8.25 7.5 496.5 240.75) (color 19 31 73 128);
     Pop_clip; Pop_clip] in
  let allocated = redraw_allocation s in
  Printf.printf "Clipped sharp inset redraw allocated %.0f bytes/frame\n%!" allocated;
  Alcotest.(check bool) "Clipped inset coverage stays below 1 MB per frame" true
    (allocated <= 1_000_000.)

let test_renderer_snapshot_allocation () =
  let body = List.init 1000 (fun i ->
    ifill (rect (float (i mod 40) *. 10.) (float (i / 40) *. 20.) 8. 16.) black) in
  let mask, color_atlas = atlases () in
  let scenes = Array.init 31 (fun n ->
    scene ~w:512 ~h:640 ~mask ~color_atlas
      (iclip (rect 0. 0. 512. 640.) :: body @
        [ifill (rect 450. 8. 20. 16.) (color n 0 0 255); Pop_clip])) in
  let renderer = Lui_raster.Renderer.create () in
  ignore (Lui_raster.Renderer.render ~workers:1 renderer scenes.(0));
  ignore (Lui_raster.Renderer.render ~workers:1 renderer scenes.(1));
  Gc.full_major ();
  let before = Gc.allocated_bytes () in
  for frame = 1 to 100 do
    ignore
      (Lui_raster.Renderer.render ~workers:1 renderer
         scenes.(frame mod Array.length scenes))
  done;
  let allocated = (Gc.allocated_bytes () -. before) /. 100. in
  Printf.printf "Retained renderer snapshot allocated %.0f bytes/frame
%!" allocated;
  Alcotest.(check bool) "Damage and drawing share one scene snapshot" true
    (allocated < 30_000.)

let () =
  Alcotest.run "lui_raster"
    [ ( "goldens", [ Alcotest.test_case "reference scenes" `Slow test_golden ] );
      ( "semantics",
        [ Alcotest.test_case "pixel checks" `Quick test_pixel_checks;
          Alcotest.test_case "bands draw as one" `Slow test_bands;
          Alcotest.test_case "shadow outside cast" `Quick
            test_shadow_outside_cast;
          Alcotest.test_case "shadow formula" `Quick test_shadow_formula;
          Alcotest.test_case "inset shadow pixels" `Quick
            test_inset_shadow_pixels;
          Alcotest.test_case "thin line coverage" `Quick
            test_thin_line_coverage;
          Alcotest.test_case "vector spans" `Quick test_vector_pixels;
          Alcotest.test_case "opaque mask coverage" `Quick
            test_opaque_mask_coverage;
          Alcotest.test_case "oklab gradient" `Quick test_oklab_gradient;
          Alcotest.test_case "empty inset fill" `Quick test_empty_inset_matches_fill;
          Alcotest.test_case "fractional image coverage" `Quick test_image_fractional_coverage;
          Alcotest.test_case "deferred image paint order" `Quick test_deferred_image_paint_order;
          Alcotest.test_case "clip row changes" `Quick test_clip_row_changes ] );
      ( "damage",
        [ Alcotest.test_case "redraws what changed" `Slow test_damage_redraws_plain;
          Alcotest.test_case "redraws effects" `Slow test_damage_redraws_effects;
          Alcotest.test_case "skips unchanged" `Quick test_damage_skips;
          Alcotest.test_case "merge cap" `Quick test_damage_merge;
          Alcotest.test_case "damage bands" `Slow test_damage_bands;
          Alcotest.test_case "glyph allocation" `Quick test_glyph_damage_allocation;
          Alcotest.test_case "prefix bounds allocation" `Quick test_prefix_bounds_allocation;
          Alcotest.test_case "renderer snapshot allocation" `Quick test_renderer_snapshot_allocation;
          Alcotest.test_case "prefix bounds pixels" `Quick test_prefix_bounds_pixels;
          Alcotest.test_case "mutable scene snapshots" `Quick test_mutable_scene_snapshots;
          Alcotest.test_case "glyph bounds" `Quick test_glyph_damage_bounds;
          Alcotest.test_case "glyph atlas updates" `Quick test_glyph_atlas_damage ] )
      ; ("window pixels", [
          Alcotest.test_case "staging retention" `Slow test_window_pixel_retention;
          Alcotest.test_case "bands and resize" `Slow test_window_tiles_match_whole;
          Alcotest.test_case "unchanged skips" `Quick test_window_unchanged_skips;
          Alcotest.test_case "reference pixels" `Slow test_window_golden_pixels;
          Alcotest.test_case "parallel pixels" `Slow test_parallel_window_pixels;
          Alcotest.test_case "upload failure" `Quick test_window_upload_failure;
          Alcotest.test_case "parallel staging retention" `Slow test_parallel_staging_retention;
          Alcotest.test_case "worker limit" `Quick test_window_worker_limit;
          Alcotest.test_case "worker failure" `Quick test_window_worker_failure;
          Alcotest.test_case "caller rendering domain" `Quick test_caller_rendering_domain;
          Alcotest.test_case "parallel redraw GC" `Quick test_parallel_redraw_gc])
      ; ("compositing", [
          Alcotest.test_case "translucent rounding" `Slow test_translucent_byte_rounding;
          Alcotest.test_case "span allocation" `Quick test_translucent_span_allocation;
          Alcotest.test_case "modal fade budget" `Slow test_modal_fade_budget;
          Alcotest.test_case "translucent repeated runs" `Quick test_translucent_repeated_runs;
          Alcotest.test_case "opaque span edges" `Quick test_opaque_span_edges;
          Alcotest.test_case "opaque glyph allocation" `Quick test_opaque_glyph_allocation;
          Alcotest.test_case "translucent glyph allocation" `Quick test_translucent_glyph_allocation;
          Alcotest.test_case "colored glyph allocation" `Quick test_colored_glyph_allocation;
          Alcotest.test_case "glyph run opacity" `Quick test_glyph_run_opacity;
          Alcotest.test_case "translucent span channels" `Quick test_translucent_span_channels;
          Alcotest.test_case "image sampling allocation" `Quick test_image_sampling_allocation;
          Alcotest.test_case "empty inset allocation" `Quick test_empty_inset_allocation;
          Alcotest.test_case "shared clip rows allocation" `Quick test_shared_clip_rows_allocation;
          Alcotest.test_case "shadow sampling allocation" `Quick test_shadow_sampling_allocation;
          Alcotest.test_case "scanline allocation" `Quick test_scanline_allocation;
          Alcotest.test_case "gradient painter allocation" `Quick test_gradient_painter_allocation;
          Alcotest.test_case "continuous border allocation" `Quick test_continuous_border_allocation;
          Alcotest.test_case "clipped inset allocation" `Quick test_clipped_inset_allocation])
      ; ("native replay", match Sys.getenv_opt "LUI_RASTER_SCROLL_SCENE" with
          | None -> []
          | Some path -> [Alcotest.test_case "scroll work budget" `Slow
                           (test_native_scroll_budget path);
                         Alcotest.test_case "tiled scroll work budget" `Slow
                           (test_native_tile_scroll_budget path);
                         Alcotest.test_case "parallel tiled scroll work budget" `Slow
                           (test_native_tile_scroll_budget ~workers:4 path)]) ]
