(* Scene to instance compiler: one instanced quad per op, in batches
   sharing a scissor rectangle and an image, for the shader in
   shader.glsl (exposed as [shader_source]).

   Pure OCaml, no GL calls: a renderer consumes [build]'s batches and
   uploads [to_float32_array]'s layout to the instance buffer.

   An effect draws with a pipeline of its own in a batch of its own. One
   reading its backdrop has [backdrop] set on its batch: the renderer
   reads the backdrop's area of what it drew so far, averages it over
   squares (the down pass), blurs along rows then columns (the blur
   passes), keeping 8 bits a channel, and binds it as the backdrop
   texture — the same image the CPU evaluator computes.

   The shader writes a second color for blending, the source's alpha for
   each channel: the alpha of the color for everything but subpixel
   glyphs, whose subpixels cover each channel by its own. Renderers
   blend with dual-source blending: the destination times one minus the
   second color, plus the first.

   A hole is an opaque fill in a batch of its own, which renderers blend
   with none of the source: the destination times one minus the second
   color, its coverage, which leaves it transparent. *)

open Lui_scene

(* A vec4 in the instance layout. *)
type f4 = float * float * float * float

(* Instance: the data of one quad, in device pixels, as the shader reads
   it: eleven float4s.

   Rect is x, y, width, height; Radii the corners' radii (top-left,
   top-right, bottom-right, bottom-left), negative for continuous
   corners, or a glyph's gamma ratios; Inner those of a border's inner
   edge, of the box casting a shadow, or a glyph's contrast and thin
   boost in [inner0] and [inner1].

   Color and Color2 (a gradient's end) and Border are straight RGBA.

   Grad holds a gradient's start and end points, or the stripes' unit
   vector across them, width and period; UV the texture rectangle,
   normalized, a fill's border widths (top, right, bottom, left), or
   the box casting a shadow, which shows only outside it (none when
   empty).

   An effect has its parameters (effect_op.eparams) in Inner, Color,
   Color2, Border and Grad, and in UV where its backdrop's area starts
   in the frame and its size in texels.

   Clip and Clip_radii are the innermost clip; Clip2 and Clip3 the two
   containing it, the everything rectangle where the stack is
   shallower; the shader multiplies their coverages. Deeper clips cut
   by their scissor bounds only.

   Params is the kind (0 fill, 1 shadow, 2 mask glyph, 3 color glyph,
   4 image, 5 subpixel glyph, 6 effect); 1 for a dashed border, a
   grayscale image or an inner shadow, whose box is in Rect and Radii
   and the hole it leaves in UV and Inner (none when empty); the
   shadow's sigma (0 for none), the paint code or the size of the
   squares an effect's backdrop averages; and the opacity. *)
type mf4 = {
  mutable m0 : float;
  mutable m1 : float;
  mutable m2 : float;
  mutable m3 : float;
}

let mf4_of_tuple (x, y, z, w) = { m0 = x; m1 = y; m2 = z; m3 = w }

type instance = {
  mutable rect : mf4;
  radii : f4;
  inner : f4;
  color : f4;
  color2 : f4;
  border : f4;
  grad : f4;
  uv : f4;
  mutable clip : f4;
  mutable clip_radii : f4;
  params : f4;
  mutable clip2 : f4;
  mutable clip2_radii : f4;
  mutable clip3 : f4;
  mutable clip3_radii : f4;
}

let instance_rect i = (i.rect.m0, i.rect.m1, i.rect.m2, i.rect.m3)

(* The clip fields of an instance stamped later: the everything
   rectangle, zero radii, which covers every pixel. *)
let no_clip = (-1e6, -1e6, 2e6, 2e6)

let no_clip_radii = (0., 0., 0., 0.)

(* Instance kinds, selected by [params0]. *)
let kind_fill = 0.
let kind_shadow = 1.
let kind_mask_glyph = 2.
let kind_color_glyph = 3.
let kind_image = 4.
let kind_subpixel_glyph = 5.
let kind_effect = 6.

(* Floats in the packed layout of one instance. *)
let instance_floats = 60

(* Scissor: a scissor rectangle in device pixels. *)
type scissor = { left : int; top : int; right : int; bottom : int }

let scissor_empty s = s.right <= s.left || s.bottom <= s.top

(* Batch: a run of instances that draw with the same scissor rectangle
   and image.

   [fx] is the effect of the batch's one instance, drawn with a
   pipeline of its own. [backdrop] is the backdrop the renderer
   computes (down pass + blur passes) and binds before drawing the
   batch, when the effect reads one.

   [hole] marks instances that make their shapes transparent: renderers
   blend them with a source factor of zero. *)
type batch = {
  scissor : scissor;
  image : image option;
  fx : fx option;
  backdrop : backdrop option;
  hole : bool;
  instances : instance array;
  instance_count : int;
}

(* Pass: what a pass computing a backdrop reads: down reads the area
   from origin to limit, frame pixels, at their place less shift in its
   source, and averages squares of down pixels a side; blur reads
   texels up to limit, radius of them each way along dir, weighted by a
   Gaussian of standard deviation sigma. pad keeps the layout a whole
   float4. *)
type pass = {
  origin : int * int;
  limit : int * int;
  shift : int * int;
  dir : int * int;
  down : int;
  radius : int;
  sigma : float;
  pad : float;
}

(* The pass averaging the squares of b's area, whose frame pixel
   (x, y) is at (x, y) less shift in the texture it reads. *)
let down_pass (b : backdrop) ~shift =
  { origin = (b.barea.x0, b.barea.y0);
    limit = (b.barea.x1 - 1, b.barea.y1 - 1);
    shift; dir = (0, 0); down = b.bdown; radius = 0; sigma = 0.; pad = 0. }

(* The pass blurring b's texels along rows (dir 1, 0) or columns
   (0, 1). *)
let blur_pass (b : backdrop) dir =
  let w, h = backdrop_size b in
  { origin = (0, 0); limit = (w - 1, h - 1); shift = (0, 0); dir;
    down = 0; radius = b.bradius; sigma = b.bsigma; pad = 0. }

(* How large the textures of the backdrops of batches must be, in
   texels: as the largest. *)
let backdrop_size batches =
  List.fold_left
    (fun (w, h) b ->
      match b.backdrop with
      | None -> (w, h)
      | Some bk ->
        let bw, bh = Lui_scene.backdrop_size bk in
        (max w bw, max h bh))
    (0, 0) batches

let f4_of_rect (r : rect) : f4 = (r.x, r.y, r.w, r.h)

let straight (c : color) : f4 =
  (float c.r /. 255., float c.g /. 255., float c.b /. 255., float c.a /. 255.)

let opacity o = if o = 0. then 1. else o

let paint_code = function Solid -> 0. | Linear -> 1. | Oklab -> 2. | Stripes -> 3.

(* Round half away from zero, for glyph origins. *)
let round f = if f >= 0. then Float.floor (f +. 0.5) else Float.ceil (f -. 0.5)

let shadow_sigma blur =
  let sigma = blur /. 2. in
  if sigma < 0.5 then 0. else sigma

(* One clip of the clip stack: the three innermost clips' rectangles
   and fitted radii go to the shader's clip fields; the intersection
   of all the stack's clip rectangles, bounds, becomes the scissor
   rectangle. *)
type clip_frame = {
  cf_rect : rect;
  cf_radii : f4;
  cf_bounds : rect;
  cf_scissor : scissor;
}

let scissor_of_bounds (b : rect) : scissor =
  if rect_empty b then { left = 0; top = 0; right = 0; bottom = 0 }
  else
    { left = int_of_float (Float.floor b.x);
      top = int_of_float (Float.floor b.y);
      right = int_of_float (Float.ceil (b.x +. b.w));
      bottom = int_of_float (Float.ceil (b.y +. b.h)) }

(* A batch under construction; instances accumulate in reverse. *)
type work_batch = {
  w_scissor : scissor;
  mutable w_image : image option;
  w_fx : fx option;
  w_backdrop : backdrop option;
  w_hole : bool;
  mutable w_insts : instance array;
  mutable w_count : int;
}

let zero4 = (0., 0., 0., 0.)

let empty_instance =
  { rect = mf4_of_tuple zero4; radii = zero4; inner = zero4; color = zero4;
    color2 = zero4; border = zero4; grad = zero4; uv = zero4;
    clip = zero4; clip_radii = zero4; params = zero4;
    clip2 = zero4; clip2_radii = zero4; clip3 = zero4;
    clip3_radii = zero4 }

let work_batch scissor image fx backdrop hole =
  { w_scissor = scissor; w_image = image; w_fx = fx;
    w_backdrop = backdrop; w_hole = hole;
    w_insts = Array.make 16 empty_instance; w_count = 0 }

let work_add wb inst =
  if wb.w_count = Array.length wb.w_insts then begin
    let next = Array.make (wb.w_count * 2) empty_instance in
    Array.blit wb.w_insts 0 next 0 wb.w_count;
    wb.w_insts <- next
  end;
  wb.w_insts.(wb.w_count) <- inst;
  wb.w_count <- wb.w_count + 1

(* Glyph positions change wholesale for scrolling and outliner row
   insertion while the shaped atlas bitmap, colors and coverage mode stay
   identical. Key the compile cache by everything except position, and
   store the position the cached instance was compiled at: a translated
   row then reuses the instance template and only shifts its rect. Only
   the current compiled frame owns entries. *)
type glyph_key =
  float * float * int * int * int * int * color * int * bool * bool * bool

let glyph_key (g : glyph) : glyph_key =
  ( g.gw, g.gh, g.gu, g.gv, g.guw, g.gvh, g.gcolor, g.gwide
  , g.gcolored, g.gsubpixel, g.gthin )

module Glyph_key_instances = Hashtbl.Make (struct
  type t = glyph_key
  let equal a b = a = b
  let hash = Hashtbl.hash
end)

module Glyph_identity_instances = Hashtbl.Make (struct
  type t = int
  let equal a b = a = b
  let hash x = x
end)


type glyph_context = {
  gc_text : text_params;
  gc_mask_size : int * int;
  gc_color_size : int * int;
  gc_paint : paint;
  gc_colors : f4 * f4;
  gc_gradient : f4;
  gc_opacity : float;
  gc_clips : (f4 * f4) * (f4 * f4) * (f4 * f4);
}

type cached_glyph_geometry = {
  mutable cgg_x : float;
  mutable cgg_y : float;
  mutable cgg_gx : float;
  mutable cgg_gy : float;
}

type cached_glyph = {
  context : glyph_context;
  wide_color : f4 option;
  instance : instance;
  geometry : cached_glyph_geometry;
  mutable seen : int;
}

let shifted_instance (inst : instance) ~base_x ~base_y (gl : glyph) =
  let x = round gl.gx and y = round gl.gy in
  let w = inst.rect.m2 and h = inst.rect.m3 in
  let rect =
    if x = base_x && y = base_y then inst.rect
    else mf4_of_tuple (x, y, w, h)
  in
  { inst with rect }

module Fill_instances = Hashtbl.Make (struct
  type t = fill_op
  let equal (a : fill_op) b = a = b
  let hash = Hashtbl.hash
end)

type cached_fill = {
  fill_clips : (f4 * f4) * (f4 * f4) * (f4 * f4);
  fill_wide : wide_colors option;
  fill_instance : instance;
  mutable fill_seen : int;
}

type glyph_instance_cache = {
  fills : cached_fill Fill_instances.t;
  by_identity : cached_glyph Glyph_identity_instances.t;
  by_key : cached_glyph Glyph_key_instances.t;
  mutable identity_replacements : int;
  mutable key_replacements : int;
  mutable stat_identity_hits : int;
  mutable stat_key_hits : int;
  mutable stat_misses : int;
  mutable glyph_scratch : glyph array;
  mutable glyph_scratch_live : int;
}

let same_glyph_context a b =
  a.gc_text=b.gc_text && a.gc_mask_size=b.gc_mask_size && a.gc_color_size=b.gc_color_size
  && a.gc_paint=b.gc_paint && a.gc_colors=b.gc_colors && a.gc_gradient=b.gc_gradient
  && a.gc_opacity=b.gc_opacity && a.gc_clips=b.gc_clips

let usable_cached_glyph context wide_color previous =
  same_glyph_context previous.context context
  && previous.wide_color = wide_color

let scratch_empty_glyph =
  { gid = 0; gx = 0.; gy = 0.; gw = 0.; gh = 0.; gu = 0; gv = 0;
    guw = 0; gvh = 0; gcolor = { r = 0; g = 0; b = 0; a = 0 };
    gwide = 0; gcolored = false; gsubpixel = false; gthin = false }

let build_with_cache ?(wide = false) ?glyph_cache (s : t) : batch list =
  let glyphs =
    match glyph_cache with
    | Some (cache, _) ->
      let needed = List.length s.glyphs in
      if needed > 0 then (
        let first = List.hd s.glyphs in
        if Array.length cache.glyph_scratch < needed then
          cache.glyph_scratch <- Array.make (needed + (needed / 2)) first;
        let rec fill i = function
          | [] -> ()
          | g :: rest ->
            cache.glyph_scratch.(i) <- g;
            fill (i + 1) rest
        in
        fill 0 s.glyphs);
      for i = needed to min cache.glyph_scratch_live (Array.length cache.glyph_scratch) - 1 do
        cache.glyph_scratch.(i) <- scratch_empty_glyph
      done;
      cache.glyph_scratch_live <- needed;
      if needed = 0 then [||] else cache.glyph_scratch
    | None -> Array.of_list s.glyphs
  in
  let effects = Array.of_list s.effects in
  let wides = Array.of_list s.wide in
  let everything = { x = -1e6; y = -1e6; w = 2e6; h = 2e6 } in
  let stack =
    ref
      [ { cf_rect = everything;
          cf_radii = (0., 0., 0., 0.);
          cf_bounds = { x = 0.; y = 0.; w = float s.width; h = float s.height };
          cf_scissor = { left = 0; top = 0; right = s.width; bottom = s.height } } ]
  in
  let open_batch = ref None and done_ = ref [] in
  let close () =
    (match !open_batch with
     | None -> ()
     | Some wb ->
       done_ :=
         { scissor = wb.w_scissor; image = wb.w_image; fx = wb.w_fx;
           backdrop = wb.w_backdrop; hole = wb.w_hole;
           instances = wb.w_insts; instance_count = wb.w_count }
         :: !done_);
    open_batch := None
  in
  (* Start a fresh batch; the current one, if any, is sealed first. *)
  let start wb = close (); open_batch := Some wb; wb in
  let top () = List.hd !stack in
  let wide_of i =
    if wide && i > 0 && i <= Array.length wides then Some wides.(i - 1) else None
  in
  let wide_col w bit c =
    match w with
    | Some wc when wc.wset land bit <> 0 ->
      if bit = Lui_scene.wide_color then wc.wcolor
      else if bit = Lui_scene.wide_color2 then wc.wcolor2
      else wc.wborder
    | _ -> straight c
  in
  (* with_clip stamps an instance with the innermost three clips of
     the stack: the shader multiplies their coverages, as the CPU
     renderer multiplies all of its clips'; deeper clips, when any,
     cut by their scissor bounds only. *)
  let pad = (f4_of_rect everything, (0., 0., 0., 0.)) in
  let clips = ref (pad, pad, pad) in
  let refresh_clips () =
    let of_frame cf = (f4_of_rect cf.cf_rect, cf.cf_radii) in
    clips := (match !stack with
      | a :: b :: c :: _ -> (of_frame a, of_frame b, of_frame c)
      | [a; b] -> (of_frame a, of_frame b, pad)
      | [a] -> (of_frame a, pad, pad)
      | [] -> assert false)
  in
  refresh_clips ();
  let with_clip inst =
    let (c1, r1), (c2, r2), (c3, r3) = !clips in
    inst.clip <- c1;
    inst.clip_radii <- r1;
    inst.clip2 <- c2;
    inst.clip2_radii <- r2;
    inst.clip3 <- c3;
    inst.clip3_radii <- r3;
    inst
  in
  (* add appends an instance within the current clip, starting a batch
     when the scissor rectangle or the image changes, or after an
     effect's or a hole batch. *)
  let add ?(clipped=false) inst img =
    let cur = top () in
    let kind, _, paint, opacity = inst.params in
    let _, _, _, alpha = inst.color in
    let _, _, _, alpha2 = inst.color2 in
    let _, _, _, border_alpha = inst.border in
    let visible = kind <> kind_fill ||
      (opacity > 0. && (alpha > 0. || (paint <> 0. && alpha2 > 0.) ||
        (inst.uv <> (0., 0., 0., 0.) && border_alpha > 0.))) in
    if visible && not (scissor_empty cur.cf_scissor) then (
      let inst = if clipped then inst else with_clip inst in
      let wb =
        match !open_batch with
        | None -> start (work_batch cur.cf_scissor img None None false)
        | Some wb ->
          let same_image =
            match img, wb.w_image with
            | Some a, Some b -> a.iid = b.iid
            | _ -> true
          in
          if wb.w_scissor = cur.cf_scissor && wb.w_fx = None
             && not wb.w_hole && same_image
          then (
            (match img with Some _ -> wb.w_image <- img | None -> ());
            wb)
          else start (work_batch cur.cf_scissor img None None false)
      in
      work_add wb inst)
  in
  (* add_effect appends an effect within the current clip, in a batch
     of its own, which reads its backdrop first when it reads one. *)
  let add_effect ed eff =
    let cur = top () in
    if not (scissor_empty cur.cf_scissor) then
      (* A backdrop-reading effect draws nothing where its backdrop is
         empty. *)
      let bk =
        if eff.ee.ebackdrop then
          let b = backdrop_of ed.edrect eff.eblur s.width s.height in
          if irect_empty b.barea then None else Some b
        else None
      in
      match eff.ee.ebackdrop && bk = None with
      | true -> ()
      | false ->
        let p = eff.eparams in
        let uv, down, backdrop =
          match bk with
          | Some b ->
            let tw, th = Lui_scene.backdrop_size b in
            ( (float b.barea.x0, float b.barea.y0, float tw, float th),
              float b.bdown, Some b )
          | None -> ((0., 0., 0., 0.), 1., None)
        in
        let inst =
          { rect = mf4_of_tuple (f4_of_rect ed.edrect);
            radii = corners ed.edrect ed.edradii ed.edcontinuous;
            inner = p.(0); color = p.(1); color2 = p.(2); border = p.(3);
            grad = p.(4); uv;
            clip = no_clip; clip_radii = no_clip_radii;
            params = (kind_effect, 0., down, opacity ed.edopacity);
            clip2 = no_clip; clip2_radii = no_clip_radii;
            clip3 = no_clip; clip3_radii = no_clip_radii }
        in
        let inst = with_clip inst in
        let wb = start (work_batch cur.cf_scissor None (Some eff.ee) backdrop false) in
        work_add wb inst
  in
  (* add_hole appends a hole within the current clip, in a batch of
     holes: an opaque fill whose coverage the renderers take away. *)
  let add_hole ho =
    let cur = top () in
    if not (scissor_empty cur.cf_scissor) then
      let inst =
        with_clip
          { rect = mf4_of_tuple (f4_of_rect ho.hrect);
            radii = corners ho.hrect ho.hradii ho.hcontinuous;
            inner = (0., 0., 0., 0.); color = (0., 0., 0., 1.);
            color2 = (0., 0., 0., 0.); border = (0., 0., 0., 0.);
            grad = (0., 0., 0., 0.); uv = (0., 0., 0., 0.);
            clip = no_clip; clip_radii = no_clip_radii;
            params = (kind_fill, 0., paint_code Solid, opacity ho.hopacity);
            clip2 = no_clip; clip2_radii = no_clip_radii;
            clip3 = no_clip; clip3_radii = no_clip_radii }
      in
      let wb =
        match !open_batch with
        | Some wb when wb.w_hole && wb.w_scissor = cur.cf_scissor -> wb
        | _ ->
          start (work_batch cur.cf_scissor None None None true)
      in
      work_add wb inst
  in
  List.iter
    (fun op ->
      match op with
      | Push_clip c ->
        let tp = top () in
        let bounds = rect_intersect tp.cf_bounds c.crect in
        stack :=
          { cf_rect = c.crect;
            cf_radii = corners c.crect c.cradii c.ccontinuous;
            cf_bounds = bounds; cf_scissor = scissor_of_bounds bounds }
          :: !stack;
        refresh_clips ()
      | Pop_clip -> (
        match !stack with
        | _ :: (_ :: _ as tl) -> stack := tl; refresh_clips ()
        | _ -> ())
      | Fill f ->
        if not (rect_empty f.frect) then (
          let bw =
            if f.fborder_color.a = 0 then (0., 0., 0., 0.) else f.fborder
          in
          let w = wide_of f.fwide in
          let compile_fill () =
            let radii = corners f.frect f.fradii f.fcontinuous in
            let inner =
              if has_border bw then snd (inner_radii f.frect radii bw)
              else (0., 0., 0., 0.)
            in
            with_clip
              { rect = mf4_of_tuple (f4_of_rect f.frect); radii; inner;
                color = wide_col w Lui_scene.wide_color f.fcolor;
                color2 = wide_col w Lui_scene.wide_color2 f.fcolor2;
                border = wide_col w Lui_scene.wide_border f.fborder_color;
                grad = f.fgradient; uv = bw;
                clip = no_clip; clip_radii = no_clip_radii;
                params =
                  (kind_fill, (if f.fdashed then 1. else 0.),
                   paint_code f.fpaint, opacity f.fopacity);
                clip2 = no_clip; clip2_radii = no_clip_radii;
                clip3 = no_clip; clip3_radii = no_clip_radii }
          in
          let inst =
            match glyph_cache with
            | None -> compile_fill ()
            | Some (cache, generation) ->
              (try
                 let previous = Fill_instances.find cache.fills f in
                 if previous.fill_clips <> !clips || previous.fill_wide <> w then
                   raise_notrace Not_found;
                 previous.fill_seen <- generation;
                 previous.fill_instance
               with Not_found ->
                 let inst = compile_fill () in
                 Fill_instances.replace cache.fills f
                   { fill_clips = !clips; fill_wide = w; fill_instance = inst;
                     fill_seen = generation };
                 inst)
          in
          add ~clipped:true inst None)
      | Shadow sh -> (
        if sh.sinset then (
          (* The box in Rect, the hole in UV and Inner, which an inner
             shadow's 1 in params1 tells. *)
          if not (rect_empty sh.scast) then (
            let inst =
              { rect = mf4_of_tuple (f4_of_rect sh.scast);
                radii = corners sh.scast sh.scast_radii sh.scast_continuous;
                inner = (0., 0., 0., 0.);
                color = wide_col (wide_of sh.swide) Lui_scene.wide_color sh.scolor;
                color2 = (0., 0., 0., 0.); border = (0., 0., 0., 0.);
                grad = (0., 0., 0., 0.); uv = (0., 0., 0., 0.);
                clip = no_clip; clip_radii = no_clip_radii;
                params =
                  (kind_shadow, 1., shadow_sigma sh.sblur, opacity sh.sopacity);
                clip2 = no_clip; clip2_radii = no_clip_radii;
                clip3 = no_clip; clip3_radii = no_clip_radii }
            in
            let inst =
              if rect_empty sh.srect then inst
              else
                { inst with uv = f4_of_rect sh.srect;
                            inner = corners sh.srect sh.sradii sh.scontinuous }
            in
            add inst None))
        else if not (rect_empty sh.srect) then (
          let inst =
            { rect = mf4_of_tuple (f4_of_rect sh.srect);
              radii = corners sh.srect sh.sradii sh.scontinuous;
              inner = (0., 0., 0., 0.);
              color = wide_col (wide_of sh.swide) Lui_scene.wide_color sh.scolor;
              color2 = (0., 0., 0., 0.); border = (0., 0., 0., 0.);
              grad = (0., 0., 0., 0.); uv = (0., 0., 0., 0.);
              clip = no_clip; clip_radii = no_clip_radii;
              params =
                (kind_shadow, 0., shadow_sigma sh.sblur, opacity sh.sopacity);
              clip2 = no_clip; clip2_radii = no_clip_radii;
              clip3 = no_clip; clip3_radii = no_clip_radii }
          in
          let inst =
            if rect_empty sh.scast then inst
            else
              { inst with uv = f4_of_rect sh.scast;
                          inner = corners sh.scast sh.scast_radii sh.scast_continuous }
          in
          add inst None))
      | Glyphs g when g.gopacity = 0. -> ()
      | Glyphs g ->
        let gradients = g.gpaint = Linear || g.gpaint = Oklab in
        let c1, c2 =
          if gradients then
            let w = wide_of g.gwide2 in
            ( wide_col w Lui_scene.wide_color g.gcolor,
              wide_col w Lui_scene.wide_color2 g.gcolor2 )
          else ((0., 0., 0., 0.), (0., 0., 0., 0.))
        in
        let context = {gc_text=s.text;
          gc_mask_size=(s.mask_atlas.w,s.mask_atlas.h);
          gc_color_size=(s.color_atlas.w,s.color_atlas.h);
          gc_paint=g.gpaint;gc_colors=(c1,c2);gc_gradient=g.ggradient;
          gc_opacity=g.gopacity;gc_clips= !clips} in
        let compile (gl : glyph) wide_color =
          let atlas, kind, contrast =
            if gl.gcolored then (s.color_atlas, kind_color_glyph, s.text.contrast)
            else if gl.gsubpixel then
              (s.color_atlas, kind_subpixel_glyph, s.text.subpixel_contrast)
            else (s.mask_atlas, kind_mask_glyph, s.text.contrast)
          in
          let boost = if gl.gthin then thin_boost else 0. in
          let aw = float atlas.w and ah = float atlas.h in
          let inst =
            { rect = mf4_of_tuple (round gl.gx, round gl.gy, float gl.guw, float gl.gvh);
              radii = s.text.gamma_ratios;
              inner = (contrast, boost, 0., 0.);
              color = straight gl.gcolor; color2 = (0., 0., 0., 0.);
              border = (0., 0., 0., 0.); grad = (0., 0., 0., 0.);
              uv = (float gl.gu /. aw, float gl.gv /. ah,
                    float (gl.gu + gl.guw) /. aw, float (gl.gv + gl.gvh) /. ah);
              clip = no_clip; clip_radii = no_clip_radii;
              params = (kind, 0., 0., g.gopacity);
              clip2 = no_clip; clip2_radii = no_clip_radii;
              clip3 = no_clip; clip3_radii = no_clip_radii }
          in
          let inst =
            match wide_color with
            | Some color -> { inst with color }
            | None -> inst
          in
          let inst =
            if gradients && not gl.gcolored then
              { inst with color = c1; color2 = c2; grad = g.ggradient;
                          params =
                            (kind, 0., paint_code g.gpaint, g.gopacity) }
            else inst
          in
          with_clip inst in
        let g0 = max 0 g.gstart and g1 = min (Array.length glyphs) g.gend in
        for i = g0 to g1 - 1 do
          let gl = glyphs.(i) in
          let wide_color = Option.map (fun w -> w.wcolor) (wide_of gl.gwide) in
          let inst = match glyph_cache with
            | None -> compile gl wide_color
            | Some (cache, generation) ->
              (try
                 let previous = Glyph_identity_instances.find cache.by_identity gl.gid in
                 (* A retained motion snapshot can carry the same logical glyph
                    as the live text in one frame. The identity cache owns one
                    mutable instance per frame, so a repeated id must compile a
                    second instance instead of moving the first one. *)
                 if previous.seen = generation
                 || not (usable_cached_glyph context wide_color previous) then
                   raise_notrace Not_found;
                 cache.stat_identity_hits <- cache.stat_identity_hits + 1;
                 previous.seen <- generation;
                 if previous.geometry.cgg_gx = gl.gx && previous.geometry.cgg_gy = gl.gy then
                   previous.instance
                 else begin
                   let x =
                     if gl.gx >= 0. then Float.floor (gl.gx +. 0.5)
                     else Float.ceil (gl.gx -. 0.5)
                   and y =
                     if gl.gy >= 0. then Float.floor (gl.gy +. 0.5)
                     else Float.ceil (gl.gy -. 0.5)
                   in
                   let inst = previous.instance in
                   inst.rect.m0 <- x;
                   inst.rect.m1 <- y;
                   previous.geometry.cgg_x <- x;
                   previous.geometry.cgg_y <- y;
                   previous.geometry.cgg_gx <- gl.gx;
                   previous.geometry.cgg_gy <- gl.gy;
                   inst
                 end
               with Not_found ->
                 let key = glyph_key gl in
                 let base_x = round gl.gx and base_y = round gl.gy in
                 try
                   let template = Glyph_key_instances.find cache.by_key key in
                   if not (usable_cached_glyph context wide_color template) then
                     raise_notrace Not_found;
                   cache.stat_key_hits <- cache.stat_key_hits + 1;
                   template.seen <- generation;
                   let inst = shifted_instance template.instance
                     ~base_x:template.geometry.cgg_x ~base_y:template.geometry.cgg_y gl in
                   let entry =
                     { context; wide_color; instance = inst;
                       geometry = { cgg_x = base_x; cgg_y = base_y; cgg_gx = gl.gx; cgg_gy = gl.gy };
                       seen = generation }
                   in
                   cache.identity_replacements <- cache.identity_replacements + 1;
                   Glyph_identity_instances.replace cache.by_identity gl.gid entry;
                   inst
                 with Not_found ->
                   cache.stat_misses <- cache.stat_misses + 1;
                   let inst = compile gl wide_color in
                   let entry =
                     { context; wide_color; instance = inst;
                       geometry = { cgg_x = base_x; cgg_y = base_y; cgg_gx = gl.gx; cgg_gy = gl.gy };
                       seen = generation }
                   in
                   cache.identity_replacements <- cache.identity_replacements + 1;
                   Glyph_identity_instances.replace cache.by_identity gl.gid entry;
                   cache.key_replacements <- cache.key_replacements + 1;
                   Glyph_key_instances.replace cache.by_key key entry;
                   inst) in
          add ~clipped:true inst None
        done
      | Image io ->
        let img = io.iimage in
        if not (rect_empty io.irect2 || rect_empty io.isrc) && img.iw > 0
           && img.ih > 0
        then (
          let iw = float img.iw and ih = float img.ih in
          (* The texels bilinear taps may read, as the CPU renderer
             clamps them: the source rectangle's, inside the image. *)
          let inner =
            ( float (int_of_float io.isrc.x),
              float (int_of_float io.isrc.y),
              float (min (int_of_float (Float.ceil (io.isrc.x +. io.isrc.w)) - 1)
                       (img.iw - 1)),
              float (min (int_of_float (Float.ceil (io.isrc.y +. io.isrc.h)) - 1)
                       (img.ih - 1)) )
          in
          add
            { rect = mf4_of_tuple (f4_of_rect io.irect2);
              radii = corners io.irect2 io.iradii io.icontinuous;
              inner; color = (0., 0., 0., 0.);
              color2 = (0., 0., 0., 0.); border = (0., 0., 0., 0.);
              grad = (0., 0., 0., 0.);
              uv = (io.isrc.x /. iw, io.isrc.y /. ih,
                    (io.isrc.x +. io.isrc.w) /. iw,
                    (io.isrc.y +. io.isrc.h) /. ih);
              clip = no_clip; clip_radii = no_clip_radii;
              params =
                (kind_image, (if io.igrayscale then 1. else 0.), 0.,
                 opacity io.iopacity);
              clip2 = no_clip; clip2_radii = no_clip_radii;
              clip3 = no_clip; clip3_radii = no_clip_radii }
            (Some img))
      | Vector v ->
        if not (rect_empty v.vbounds) then
          Array.iter
            (fun span ->
              if span.vsalpha > 0. && not (rect_empty span.vsrect) then begin
                let cr, cg, cb, ca = straight v.vcolor in
                add
                  { rect = mf4_of_tuple (f4_of_rect span.vsrect);
                    radii = (0., 0., 0., 0.); inner = (0., 0., 0., 0.);
                    color = (cr, cg, cb, ca *. span.vsalpha);
                    color2 = (0., 0., 0., 0.); border = (0., 0., 0., 0.);
                    grad = (0., 0., 0., 0.); uv = (0., 0., 0., 0.);
                    clip = no_clip; clip_radii = no_clip_radii;
                    params = (kind_fill, 0., paint_code Solid, opacity v.vopacity);
                    clip2 = no_clip; clip2_radii = no_clip_radii;
                    clip3 = no_clip; clip3_radii = no_clip_radii }
                  None
              end)
            v.vspans
      | Effect ed ->
        if not (rect_empty ed.edrect) && ed.edindex >= 0
           && ed.edindex < Array.length effects
        then add_effect ed effects.(ed.edindex)
      | Hole ho -> if not (rect_empty ho.hrect) then add_hole ho)
    s.ops;
  close ();
  List.rev !done_

let build ?wide s = build_with_cache ?wide s

(* The packed layout of one instance for the instance buffer: rect,
   radii, inner, color, color2, border, grad, uv, clip, clip_radii,
   params, clip2, clip2_radii, clip3, clip3_radii, rounded to float32.
   Writes straight into the caller's destination — the renderers own
   one big instance buffer, so the field list lives here exactly once
   with no staging array. *)
let put_float4 dst ofs (x, y, z, w) =
  Bigarray.Array1.unsafe_set dst ofs x;
  Bigarray.Array1.unsafe_set dst (ofs + 1) y;
  Bigarray.Array1.unsafe_set dst (ofs + 2) z;
  Bigarray.Array1.unsafe_set dst (ofs + 3) w

let pack_instance (i : instance)
    (dst :
      (float, Bigarray.float32_elt, Bigarray.c_layout)
      Bigarray.Array1.t) ~ofs =
  Bigarray.Array1.unsafe_set dst ofs i.rect.m0;
  Bigarray.Array1.unsafe_set dst (ofs + 1) i.rect.m1;
  Bigarray.Array1.unsafe_set dst (ofs + 2) i.rect.m2;
  Bigarray.Array1.unsafe_set dst (ofs + 3) i.rect.m3;
  put_float4 dst (ofs + 4) i.radii;
  put_float4 dst (ofs + 8) i.inner;
  put_float4 dst (ofs + 12) i.color;
  put_float4 dst (ofs + 16) i.color2;
  put_float4 dst (ofs + 20) i.border;
  put_float4 dst (ofs + 24) i.grad;
  put_float4 dst (ofs + 28) i.uv;
  put_float4 dst (ofs + 32) i.clip;
  put_float4 dst (ofs + 36) i.clip_radii;
  put_float4 dst (ofs + 40) i.params;
  put_float4 dst (ofs + 44) i.clip2;
  put_float4 dst (ofs + 48) i.clip2_radii;
  put_float4 dst (ofs + 52) i.clip3;
  put_float4 dst (ofs + 56) i.clip3_radii

let to_float32_array (i : instance) : float array =
  let b = Bigarray.(Array1.create float32 c_layout instance_floats) in
  pack_instance i b ~ofs:0;
  Array.init instance_floats (fun j -> Bigarray.Array1.get b j)

(* {1 Scene batch cache}

   A renderer compiles a scene to a batch list and a packed instance
   buffer every frame, even when the display list did not move — the
   retained paint pass already reports that: an unchanged scene keeps
   its revision. The cache memoizes both artifacts under a key of what
   [build] folds into instances, so a clean frame reuses the batch
   structure, the CPU staging buffer and the GPU-side contents it was
   uploaded to — renderers skip the re-upload on a hit. *)

type f32_ba =
  (float, Bigarray.float32_elt, Bigarray.c_layout) Bigarray.Array1.t

(* The buffer a renderer uploads: [data] is the grow-only staging,
   [floats] the live prefix, [spans] each batch's (first, count) in
   instances. *)
type pack = { data : f32_ba; floats : int; spans : (int * int) array }

(* The inputs [build] folds into instances besides the display list:
   the revision identifying it, [wide] selecting the gamut, the frame
   size (the root scissor), the text coverage params, and the atlas
   dimensions glyph UVs divide by. A change to any recompiles. *)
type key =
  int * bool * int * int * text_params * (int * int) * (int * int)

type batch_cache = {
  mutable c_scene : t option;
  mutable c_key : key option;
  mutable c_batches : batch list;
  mutable c_pack : pack;
  mutable c_rebuilds : int;
  mutable c_reuses : int;
  c_glyphs : glyph_instance_cache;
}

let batch_cache () =
  { c_scene = None; c_key = None; c_batches = [];
    c_pack =
      { data = Bigarray.(Array1.create float32 c_layout 0);
        floats = 0; spans = [||] };
    c_rebuilds = 0; c_reuses = 0;
    c_glyphs =
      { fills = Fill_instances.create 256;
        by_identity = Glyph_identity_instances.create 1024;
        by_key = Glyph_key_instances.create 1024;
        identity_replacements = 0;
        key_replacements = 0;
        stat_identity_hits = 0;
        stat_key_hits = 0; stat_misses = 0; glyph_scratch = [||];
        glyph_scratch_live = 0 } }

let stat_rebuilds c = c.c_rebuilds
let stat_reuses c = c.c_reuses

(* Snapshot the key; the text params are copied so a later in-place
   edit cannot mutate the stored key along with them. *)
let key_of ~wide (s : t) : key =
  ( s.rev, wide, s.width, s.height,
    { gamma_ratios = s.text.gamma_ratios;
      contrast = s.text.contrast;
      subpixel_contrast = s.text.subpixel_contrast },
    (s.mask_atlas.w, s.mask_atlas.h),
    (s.color_atlas.w, s.color_atlas.h) )

let pack_into (batches : batch list) (data : f32_ba) =
  let spans = Array.make (List.length batches) (0, 0) in
  let ofs = ref 0 in
  List.iteri
    (fun bi b ->
      let start = !ofs / instance_floats in
      for ii = 0 to b.instance_count - 1 do
        pack_instance b.instances.(ii) data ~ofs:!ofs;
        ofs := !ofs + instance_floats
      done;
      spans.(bi) <- (start, b.instance_count))
    batches;
  spans

(* The one-shot packer: an exact-size buffer, for callers without a
   cache to grow into (tests). *)
let pack_batches (batches : batch list) : pack =
  let total =
    List.fold_left (fun n b -> n + b.instance_count) 0 batches
  in
  let floats = total * instance_floats in
  let data = Bigarray.(Array1.create float32 c_layout floats) in
  { data; floats; spans = pack_into batches data }

let has_unseen generation table =
  let stale = ref false in
  Glyph_identity_instances.iter (fun _ entry -> if entry.seen <> generation then stale := true) table;
  !stale

let has_unseen_key generation table =
  let stale = ref false in
  Glyph_key_instances.iter (fun _ entry -> if entry.seen <> generation then stale := true) table;
  !stale

let rebuild c ~wide s =
  let generation = c.c_rebuilds + 1 in
  let batches = build_with_cache ~wide ~glyph_cache:(c.c_glyphs,generation) s in
  let keep _ entry =
    if entry.seen = generation then Some entry else None
  in
  if has_unseen generation c.c_glyphs.by_identity then
    Glyph_identity_instances.filter_map_inplace keep c.c_glyphs.by_identity;
  if has_unseen_key generation c.c_glyphs.by_key then
    Glyph_key_instances.filter_map_inplace keep c.c_glyphs.by_key;
  let stale_fill = ref false in
  Fill_instances.iter
    (fun _ entry -> if entry.fill_seen <> generation then stale_fill := true)
    c.c_glyphs.fills;
  if !stale_fill then
    Fill_instances.filter_map_inplace
      (fun _ entry -> if entry.fill_seen = generation then Some entry else None)
      c.c_glyphs.fills;
  let total =
    List.fold_left (fun n b -> n + b.instance_count) 0 batches
  in
  let floats = total * instance_floats in
  let data =
    if Bigarray.Array1.dim c.c_pack.data >= floats then c.c_pack.data
    else
      Bigarray.(Array1.create float32 c_layout (floats + floats / 2))
  in
  let spans = pack_into batches data in
  c.c_scene <- Some s;
  c.c_key <- Some (key_of ~wide s);
  c.c_batches <- batches;
  c.c_pack <- { data; floats; spans };
  c.c_rebuilds <- c.c_rebuilds + 1

(* The scene's compiled batches and packed buffer, rebuilt only when
   the key moved; [rebuilt] tells the renderer whether the GPU-side
   buffer contents are stale. *)
let frame ?(wide = false) c (s : t) : batch list * pack * bool =
  match (c.c_scene, c.c_key) with
  | Some sc, Some k when sc == s && k = key_of ~wide s ->
    c.c_reuses <- c.c_reuses + 1;
    (c.c_batches, c.c_pack, false)
  | _ ->
    rebuild c ~wide s;
    (c.c_batches, c.c_pack, true)

let shader_source = Shader_source.source
