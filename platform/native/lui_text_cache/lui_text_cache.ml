(* Native layout keys include the full fractional spacing, inline object
   metrics and backend font identity. Byte ranges index the UTF-8 source. *)
type ('font_key, 'object_metrics) span_key = {
  start_byte : int;
  end_byte : int;
  font : 'font_key option;
  color : int option;
  kern : float;
  underline : int;
  object_metrics : 'object_metrics option;
}

module Make (B : sig
  type font
  type font_key
  type span
  type inline_object
  type layout

  val font_key : font -> font_key
  val span_text : span list -> string
  val span_key : span -> (font_key, inline_object) span_key
  val dimensions : layout -> float * float
  val layout :
    ?width:float -> ?rtl:bool -> ?breaks:int array -> ?line_height:float ->
    ?caret_units:bool -> font -> string -> layout
  val layout_spans :
    ?width:float -> ?rtl:bool -> ?breaks:int array -> ?line_height:float ->
    ?caret_units:bool -> font -> span list -> layout
  val clamp_spans :
    max_lines:int -> width:float -> rtl:bool -> ?line_height:float ->
    caret_units:bool -> font -> span list -> layout -> layout
end) = struct
  open B

  type span_sig = (font_key, inline_object) span_key list

  type key =
    | K_sentinel
    | K of string * float * bool * float option * font_key * span_sig * int option * bool

  (* Intrusive doubly-linked list behind the table: head.next is the
     hottest entry, head.prev the eviction candidate. *)
  type node = {
    nkey : key;
    nlay : layout option;  (* None only on the sentinel *)
    nbytes : int;
    mutable nprev : node;
    mutable nnext : node;
  }

  type t = {
    cap : int;
    maxb : int;
    maxt : int;
    maxlayout : int option;
    tbl : (key, node) Hashtbl.t;
    head : node;
    mutable total : int;
    mutable hits : int;
    mutable misses : int;
    mutable ver : int;
  }

  let create ?(max_bytes = 65536) ?(max_total_bytes = 65536) ?max_total_layout_bytes cap =
    let rec head =
      { nkey = K_sentinel; nlay = None; nbytes = 0; nprev = head; nnext = head }
    in
    { cap = max 1 cap; maxb = max_bytes; maxt = max_total_bytes;
      maxlayout = max_total_layout_bytes;
      tbl = Hashtbl.create 64; head; total = 0; hits = 0; misses = 0; ver = 0 }

  let detach n =
    n.nprev.nnext <- n.nnext;
    n.nnext.nprev <- n.nprev

  let push_front t n =
    n.nprev <- t.head;
    n.nnext <- t.head.nnext;
    t.head.nnext.nprev <- n;
    t.head.nnext <- n

  let clear t =
    Hashtbl.reset t.tbl;
    t.head.nnext <- t.head;
    t.head.nprev <- t.head;
    t.total <- 0

  (* Glyph identities inside a layout reference the atlas implicitly:
      when the atlas version bumps the entries must not survive. *)
  let set_version t v =
    if v <> t.ver then begin
      clear t;
      t.ver <- v
    end

  let version t = t.ver
  let stats t = (t.hits, t.misses)
  let length t = Hashtbl.length t.tbl

  let entry_cost_bytes key layout =
    Obj.reachable_words (Obj.repr (key, layout)) * (Sys.word_size / 8)

  let get t ~key ~text_len build =
    match Hashtbl.find_opt t.tbl key with
    | Some n ->
      detach n;
      push_front t n;
      t.hits <- t.hits + 1;
      Option.get n.nlay
    | None ->
      t.misses <- t.misses + 1;
      let v = build () in
      let nbytes, total_budget =
        match t.maxlayout with
        | Some budget -> entry_cost_bytes key v, budget
        | None -> text_len, t.maxt
      in
      let source_allowed =
        match t.maxlayout with
        | Some _ -> true
        | None -> text_len <= t.maxb
      in
      if source_allowed && nbytes <= total_budget then begin
        let evict_lru () =
          let lru = t.head.nprev in
          if lru != t.head then begin
            detach lru;
            Hashtbl.remove t.tbl lru.nkey;
            t.total <- t.total - lru.nbytes
          end
        in
        while t.total + nbytes > total_budget && t.head.nprev != t.head do
          evict_lru ()
        done;
        if t.total + nbytes <= total_budget then begin
          let n =
            { nkey = key; nlay = Some v; nbytes; nprev = t.head; nnext = t.head }
          in
          push_front t n;
          Hashtbl.replace t.tbl key n;
          t.total <- t.total + nbytes;
          if Hashtbl.length t.tbl > t.cap then evict_lru ()
        end
      end;
      v

  let layout t ?(rtl = false) ?(width = 0.) ?line_height
      ?(caret_units = true) f s =
    get t ~key:(K (s, width, rtl, line_height, font_key f, [], None, caret_units))
      ~text_len:(String.length s)
      (fun () -> layout ~width ~rtl ?line_height ~caret_units f s)

  let measure t ?(rtl = false) ?(width = 0.) ?line_height
      ?(caret_units = true) f s =
    let l = layout t ~rtl ~width ?line_height ~caret_units f s in
    dimensions l

  let layout_spans t ?(rtl = false) ?(width = 0.) ?line_height ?max_lines
      ?(caret_units = true) f spans =
    let s = span_text spans in
    let keys = List.map span_key spans in
    get t ~key:(K (s, width, rtl, line_height, font_key f, keys, max_lines, caret_units))
      ~text_len:(String.length s)
      (fun () ->
        let layout = layout_spans ~width ~rtl ?line_height ~caret_units f spans in
        match max_lines with
        | None -> layout
        | Some max_lines -> clamp_spans ~max_lines ~width ~rtl ?line_height ~caret_units f spans layout)
end
