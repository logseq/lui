/* Platform text engine for lui_text_pango: the system's own text stack
   finds fonts, falls back for glyphs a font lacks, shapes paragraphs into
   positioned glyph runs, and rasterizes glyphs into coverage masks or
   color bitmaps.

   The stack on Linux: Fontconfig finds fonts and the generic-family
   fallbacks, Pango itemizes and shapes paragraphs (through HarfBuzz) and
   breaks lines, and cairo rasterizes glyphs into image surfaces. */

#if defined(__linux__)

#include <pango/pangocairo.h>
#include <pango/pangofc-font.h>
#include <fontconfig/fontconfig.h>
#include <cairo.h>

#include <caml/mlvalues.h>
#include <caml/alloc.h>
#include <caml/custom.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <string.h>
#include <math.h>
#include <ctype.h>
#include <stdlib.h>

/* ---------------------------------------------------------------- fonts */

static cairo_antialias_t lui_cairo_antialias(void)
{
  const char *v = getenv("LUI_TEXT_ANTIALIAS");
  if (v != NULL) {
    if (strcmp(v, "gray") == 0) return CAIRO_ANTIALIAS_GRAY;
    if (strcmp(v, "none") == 0) return CAIRO_ANTIALIAS_NONE;
  }
  return CAIRO_ANTIALIAS_SUBPIXEL;
}

static int lui_font_has_flag(PangoFont *font, const char *flag)
{
  if (!PANGO_IS_FC_FONT(font)) return 0;
  FcPattern *pat = pango_fc_font_get_pattern(PANGO_FC_FONT(font));
  FcBool b = FcFalse;
  return pat != NULL &&
    FcPatternGetBool(pat, flag, 0, &b) == FcResultMatch &&
    b == FcTrue;
}


/* A font handle keeps the resolved PangoFont plus the font description
   to shape with: the description's family may be a list (requested
   fallbacks before the system's own), which the resolved font alone
   does not carry. [id] identifies the resolved font so equal fonts
   wrap-compare equal; [fam] is its best-effort family name; [size] is
   its size in points. */
struct lui_font {
  PangoFont *font;
  PangoFontDescription *desc;
  char *id;
  char *fam;
  double size;
};

#define Lui_font_val(v) (*(struct lui_font **)Data_custom_val(v))

static void lui_font_finalize(value v)
{
  struct lui_font *h = Lui_font_val(v);
  if (h == NULL) return;
  if (h->font != NULL) g_object_unref(h->font);
  if (h->desc != NULL) pango_font_description_free(h->desc);
  g_free(h->id);
  g_free(h->fam);
  free(h);
}

static int lui_font_compare(value a, value b)
{
  struct lui_font *ha = Lui_font_val(a);
  struct lui_font *hb = Lui_font_val(b);
  if (ha == hb) return 0;
  if (ha == NULL || ha->id == NULL) return -1;
  if (hb == NULL || hb->id == NULL) return 1;
  return strcmp(ha->id, hb->id);
}

static int lui_font_compare_ext(value a, value b)
{
  return lui_font_compare(a, b);
}

static intnat lui_font_hash(value v)
{
  struct lui_font *hf = Lui_font_val(v);
  const char *s = hf != NULL && hf->id != NULL ? hf->id : "";
  uint64_t h = 1469598103934665603ULL;
  for (; *s != '\0'; s++) {
    h = (h ^ (unsigned char)*s) * 1099511628211ULL;
  }
  return (intnat)h;
}

static struct custom_operations lui_font_ops = {
  "lui_text_pango.font",
  lui_font_finalize,
  lui_font_compare,
  lui_font_hash,
  custom_serialize_default,
  custom_deserialize_default,
  lui_font_compare_ext,
  custom_fixed_length_default
};

/* Wrap a resolved font. Takes ownership of [font] (a full reference)
   and of [shape_desc] when given; without one the font's own absolute
   description becomes the shaping description. */
static value lui_font_wrap(PangoFont *font, PangoFontDescription *shape_desc)
{
  value v = caml_alloc_custom(&lui_font_ops, sizeof(struct lui_font *),
                              0, 1);
  Lui_font_val(v) = NULL;
  struct lui_font *h = calloc(1, sizeof(*h));
  if (h == NULL) caml_failwith("lui_text_pango: out of memory");
  h->font = font;
  if (shape_desc != NULL) {
    h->desc = shape_desc;
  } else {
    h->desc = pango_font_describe_with_absolute_size(font);
  }
  {
    /* Font identity and family name come from the resolved font, not
       the request description. */
    PangoFontDescription *rd =
      pango_font_describe_with_absolute_size(font);
    h->id = pango_font_description_to_string(rd);
    const char *fam = pango_font_description_get_family(rd);
    h->fam = g_strdup(fam != NULL ? fam : "");
    h->size =
      (double)pango_font_description_get_size(rd) / PANGO_SCALE;
    pango_font_description_free(rd);
  }
  Lui_font_val(v) = h;
  return v;
}

/* The stack's shared font map and context. The font map is our own:
   font lookups and itemization must agree on one cache for run fonts to
   compare equal to the fonts they were shaped from. */
static PangoFontMap *lui_map = NULL;
static PangoContext *lui_ctx = NULL;

/* The engine's underline style rides through itemization as a custom
   attribute: its values (0 none, 1 single, 2 thick, 9 double) are not
   PangoUnderline values, and Pango validates underline attributes
   while laying out. A registered type keeps the int opaque, splits
   items at underline boundaries like any other attribute, and reports
   it back through item extra_attrs. */
typedef struct {
  PangoAttribute attr;
  int value;
} LuiIntAttr;

static PangoAttrClass lui_under_klass;

static PangoAttribute *lui_int_attr_copy(const PangoAttribute *a)
{
  LuiIntAttr *n = g_new(LuiIntAttr, 1);
  *n = *(const LuiIntAttr *)a;
  return (PangoAttribute *)n;
}

static void lui_int_attr_destroy(PangoAttribute *a)
{
  g_free(a);
}

static gboolean lui_int_attr_equal(const PangoAttribute *a,
                                   const PangoAttribute *b)
{
  return ((const LuiIntAttr *)a)->value == ((const LuiIntAttr *)b)->value;
}

static void lui_under_klass_init(void)
{
  if (lui_under_klass.type != 0) return;
  lui_under_klass.type = pango_attr_type_register("lui-underline");
  lui_under_klass.copy = lui_int_attr_copy;
  lui_under_klass.destroy = lui_int_attr_destroy;
  lui_under_klass.equal = lui_int_attr_equal;
}

static PangoAttribute *lui_under_new(int value, guint start, guint end)
{
  LuiIntAttr *a = g_new(LuiIntAttr, 1);
  a->attr.klass = &lui_under_klass;
  a->attr.start_index = start;
  a->attr.end_index = end;
  a->value = value;
  return (PangoAttribute *)a;
}

static void lui_ensure(void)
{
  if (lui_ctx != NULL) return;
  FcInit();
  lui_map = pango_cairo_font_map_new();
  if (lui_map == NULL)
    caml_failwith("lui_text_pango: cannot create a font map");
  lui_ctx = pango_font_map_create_context(lui_map);
  if (lui_ctx == NULL)
    caml_failwith("lui_text_pango: cannot create a context");
  lui_under_klass_init();
  /* Match browser text on ordinary RGB LCDs unless the embedder asks
     for grayscale; metrics are hinted to whole pixels, and glyph
     positions stay fractional so shaping and rasterizing can place pens
     inside a pixel. */
  cairo_font_options_t *o = cairo_font_options_create();
  cairo_font_options_set_antialias(o, lui_cairo_antialias());
  cairo_font_options_set_subpixel_order(o, CAIRO_SUBPIXEL_ORDER_RGB);
  cairo_font_options_set_hint_metrics(o, CAIRO_HINT_METRICS_ON);
  cairo_font_options_set_hint_style(o, CAIRO_HINT_STYLE_MEDIUM);
  pango_cairo_context_set_font_options(lui_ctx, o);
  cairo_font_options_destroy(o);
  pango_context_set_round_glyph_positions(lui_ctx, FALSE);
}

static PangoFontDescription *lui_desc(const char *family, double size,
                                      int weight, int italic)
{
  PangoFontDescription *d = pango_font_description_new();
  pango_font_description_set_family(d, family);
  pango_font_description_set_weight(d, (PangoWeight)weight);
  pango_font_description_set_style(
    d, italic ? PANGO_STYLE_ITALIC : PANGO_STYLE_NORMAL);
  pango_font_description_set_absolute_size(d, size * PANGO_SCALE);
  return d;
}

/* Normalized family-name equality: case and separators do not count. */
static int lui_family_eq(const char *a, const char *b)
{
  for (;;) {
    while (*a == ' ' || *a == '-' || *a == '_') a++;
    while (*b == ' ' || *b == '-' || *b == '_') b++;
    if (*a == '\0' && *b == '\0') return 1;
    if (tolower((unsigned char)*a) != tolower((unsigned char)*b))
      return 0;
    a++;
    b++;
  }
}

static int lui_is_generic(const char *name)
{
  static const char *const generics[] = {
    "sans", "sans-serif", "serif", "monospace", "system-ui",
    "cursive", "fantasy", "emoji", "math", "fangsong",
    "ui-sans-serif", "ui-serif", "ui-monospace", "ui-rounded", NULL
  };
  for (int i = 0; generics[i] != NULL; i++) {
    if (lui_family_eq(name, generics[i])) return 1;
  }
  return 0;
}

/* Whether Fontconfig has a family of this name. Generic names resolve
   through the configuration's aliases; a real family must come back as
   one of the matched pattern's own families, or the request silently
   fell back to the default font. */
static int lui_family_installed(const char *name)
{
  int found = 0;
  FcPattern *pat = FcPatternCreate();
  FcPattern *match = NULL;
  if (pat == NULL) return 0;
  FcPatternAddString(pat, FC_FAMILY, (const FcChar8 *)name);
  FcConfigSubstitute(NULL, pat, FcMatchPattern);
  FcDefaultSubstitute(pat);
  {
    FcResult res = FcResultNoMatch;
    match = FcFontMatch(FcConfigGetCurrent(), pat, &res);
  }
  if (match != NULL) {
    if (lui_is_generic(name)) {
      found = 1;
    } else {
      FcChar8 *fam = NULL;
      for (int i = 0;
           FcPatternGetString(match, FC_FAMILY, i, &fam) == FcResultMatch;
           i++) {
        if (lui_family_eq((const char *)fam, name)) {
          found = 1;
          break;
        }
      }
    }
    FcPatternDestroy(match);
  }
  FcPatternDestroy(pat);
  return found;
}

/* named : family -> size -> weight -> italic -> font option
   The face of [family] best matching weight and italics, or None when
   the family is not installed. */
CAMLprim value lui_pango_named(value vname, value vsize, value vweight,
                               value vitalic)
{
  CAMLparam4(vname, vsize, vweight, vitalic);
  CAMLlocal2(vopt, vfont);
  lui_ensure();
  const char *name = String_val(vname);
  if (!lui_family_installed(name)) CAMLreturn(Val_int(0));
  PangoFontDescription *d =
    lui_desc(name, Double_val(vsize), (int)lround(Double_val(vweight)),
             Bool_val(vitalic));
  PangoFont *font =
    pango_font_map_load_font(lui_map, lui_ctx, d);
  if (font == NULL) {
    pango_font_description_free(d);
    CAMLreturn(Val_int(0));
  }
  vfont = lui_font_wrap(font, d);
  vopt = caml_alloc(1, 0);
  Store_field(vopt, 0, vfont);
  CAMLreturn(vopt);
}

/* cascade : font -> string array -> weight -> italic -> font
   [font] with the named families (the installed ones) put before the
   system's own fallbacks for glyphs it lacks: the shaping description's
   family becomes a list, which itemization walks in order. */
CAMLprim value lui_pango_cascade(value vfont, value vnames,
                                 value vweight, value vitalic)
{
  CAMLparam4(vfont, vnames, vweight, vitalic);
  CAMLlocal1(vout);
  mlsize_t n = Wosize_val(vnames);
  struct lui_font *base = Lui_font_val(vfont);
  const char *base_fam =
    pango_font_description_get_family(base->desc);
  GString *joined = g_string_new(base_fam != NULL ? base_fam : "");
  int added = 0;
  for (mlsize_t i = 0; i < n; i++) {
    const char *name = String_val(Field(vnames, i));
    if (lui_family_installed(name)) {
      g_string_append(joined, ",");
      g_string_append(joined, name);
      added = 1;
    }
  }
  /* With no installed cascade families the font stays itself. */
  PangoFontDescription *d = pango_font_description_copy(base->desc);
  if (added) pango_font_description_set_family(d, joined->str);
  g_string_free(joined, TRUE);
  PangoFont *font = pango_font_map_load_font(lui_map, lui_ctx, d);
  if (font == NULL) {
    g_object_ref(base->font);
    font = base->font;
  }
  vout = lui_font_wrap(font, d);
  CAMLreturn(vout);
}

/* system : size -> weight -> italic -> monospace -> font */
CAMLprim value lui_pango_system(value vsize, value vweight,
                                value vitalic, value vmono)
{
  CAMLparam4(vsize, vweight, vitalic, vmono);
  CAMLlocal1(vfont);
  lui_ensure();
  PangoFontDescription *d =
    lui_desc(Bool_val(vmono) ? "monospace" : "sans-serif",
             Double_val(vsize), (int)lround(Double_val(vweight)),
             Bool_val(vitalic));
  PangoFont *font = pango_font_map_load_font(lui_map, lui_ctx, d);
  if (font == NULL) {
    pango_font_description_free(d);
    caml_failwith("lui_text_pango: no system font");
  }
  vfont = lui_font_wrap(font, d);
  CAMLreturn(vfont);
}

/* fallback : font -> string -> font option
   The font the system picks to cover the characters of the string the
   font lacks; the first itemized run whose font differs, else the
   string's own run font. None when nothing can render it. */
CAMLprim value lui_pango_fallback(value vfont, value vstr)
{
  CAMLparam2(vfont, vstr);
  CAMLlocal3(vopt, vres, vtmp);
  lui_ensure();
  struct lui_font *base = Lui_font_val(vfont);
  const char *text = (const char *)Bytes_val(vstr);
  int len = (int)caml_string_length(vstr);
  if (len == 0) CAMLreturn(Val_int(0));

  PangoAttrList *attrs = pango_attr_list_new();
  pango_attr_list_insert(attrs, pango_attr_font_desc_new(base->desc));
  GList *items =
    pango_itemize(lui_ctx, text, 0, len, attrs, NULL);
  pango_attr_list_unref(attrs);
  if (items == NULL) CAMLreturn(Val_int(0));

  PangoFont *pick = NULL;
  PangoFont *first = NULL;
  for (GList *l = items; l != NULL; l = l->next) {
    PangoItem *item = (PangoItem *)l->data;
    PangoFont *f = item->analysis.font;
    if (f == NULL) continue;
    if (first == NULL) first = f;
    if (pick == NULL && f != base->font) {
      PangoFontDescription *fd =
        pango_font_describe_with_absolute_size(f);
      char *fid = fd != NULL ? pango_font_description_to_string(fd) : NULL;
      if (fid == NULL || strcmp(fid, base->id) != 0) pick = f;
      g_free(fid);
      if (fd != NULL) pango_font_description_free(fd);
    }
  }
  if (pick == NULL) pick = first;
  if (pick == NULL) {
    g_list_free_full(items, (GDestroyNotify)pango_item_free);
    CAMLreturn(Val_int(0));
  }
  g_object_ref(pick);
  vres = lui_font_wrap(pick, NULL);
  g_list_free_full(items, (GDestroyNotify)pango_item_free);
  vopt = caml_alloc(1, 0);
  Store_field(vopt, 0, vres);
  CAMLreturn(vopt);
}

CAMLprim value lui_pango_size(value vfont)
{
  struct lui_font *h = Lui_font_val(vfont);
  return caml_copy_double(h->size);
}

/* metrics : font -> (size, ascent, descent, leading)
   A float tuple is a tag-0 block of boxed doubles. */
CAMLprim value lui_pango_metrics(value vfont)
{
  CAMLparam1(vfont);
  CAMLlocal1(vm);
  struct lui_font *h = Lui_font_val(vfont);
  double ascent = 0., descent = 0., leading = 0.;
  PangoFontMetrics *m = pango_font_get_metrics(h->font, NULL);
  if (m != NULL) {
    ascent = (double)pango_font_metrics_get_ascent(m) / PANGO_SCALE;
    descent = (double)pango_font_metrics_get_descent(m) / PANGO_SCALE;
    double height =
      (double)pango_font_metrics_get_height(m) / PANGO_SCALE;
    leading = height - ascent - descent;
    if (leading < 0.) leading = 0.;
    pango_font_metrics_unref(m);
  }
  vm = caml_alloc(4, 0);
  Store_field(vm, 0, caml_copy_double(h->size));
  Store_field(vm, 1, caml_copy_double(ascent));
  Store_field(vm, 2, caml_copy_double(descent));
  Store_field(vm, 3, caml_copy_double(leading));
  CAMLreturn(vm);
}

CAMLprim value lui_pango_is_color(value vfont)
{
  CAMLparam1(vfont);
  struct lui_font *h = Lui_font_val(vfont);
  int color = 0;
  if (PANGO_IS_FC_FONT(h->font)) {
    FcPattern *pat =
      pango_fc_font_get_pattern(PANGO_FC_FONT(h->font));
    FcBool b = FcFalse;
    if (pat != NULL &&
        FcPatternGetBool(pat, FC_COLOR, 0, &b) == FcResultMatch) {
      color = (b == FcTrue);
    }
  }
  CAMLreturn(Val_bool(color));
}

/* family : font -> string (best-effort installed family name) */
CAMLprim value lui_pango_family(value vfont)
{
  CAMLparam1(vfont);
  CAMLlocal1(vs);
  struct lui_font *h = Lui_font_val(vfont);
  /* The resolved family may be a comma-separated list; the first entry
     is the name that answers "which family is this". */
  char buf[512];
  const char *comma = strchr(h->fam, ',');
  size_t n = comma != NULL ? (size_t)(comma - h->fam) : strlen(h->fam);
  if (n >= sizeof(buf)) n = sizeof(buf) - 1;
  memcpy(buf, h->fam, n);
  buf[n] = '\0';
  vs = caml_copy_string(buf);
  CAMLreturn(vs);
}

/* --------------------------------------------------------------- shape */

/* One shaped run: font, direction and positioned glyphs. The returned
   value is a record/block:
   (font, start_byte, stop_byte, rtl, glyph array, color option, under)
   where a glyph is (id, x, y_from_baseline, advance, cluster_byte).

   [ell_cluster] is the byte offset the ellipsis token's glyphs report:
   -1 outside truncation. Span styling (color, underline) surfaces from
   the item's extra_attrs — itemization splits items at every attribute
   boundary, so one run carries exactly one effective value of each. */
static value lui_shape_run(PangoGlyphItem *gi, int base, gint *pen,
                           int ell_cluster)
{
  CAMLparam0();
  CAMLlocal5(vrun, vglyphs, vg, vfont, tmp);
  CAMLlocal1(vcolor);
  PangoItem *item = gi->item;
  PangoGlyphString *gs = gi->glyphs;
  int ng = gs->num_glyphs;
  int ellipsis =
    (item->analysis.flags & PANGO_ANALYSIS_FLAG_IS_ELLIPSIS) != 0;

  g_object_ref(item->analysis.font);
  vfont = lui_font_wrap(item->analysis.font, NULL);

  vglyphs = caml_alloc((mlsize_t)ng, 0);
  for (int j = 0; j < ng; j++) {
    PangoGlyphInfo *g = &gs->glyphs[j];
    int cluster = item->offset + gs->log_clusters[j] + base;
    if (ellipsis && ell_cluster >= 0) cluster = ell_cluster;
    vg = caml_alloc(5, 0);
    Store_field(vg, 0, Val_int(g->glyph));
    /* The pen runs over the line's runs in visual order; offsets are
       the shaping offsets inside it. */
    Store_field(vg, 1,
                caml_copy_double((*pen + g->geometry.x_offset)
                                 / (double)PANGO_SCALE));
    Store_field(vg, 2,
                caml_copy_double(g->geometry.y_offset
                                 / (double)PANGO_SCALE));
    Store_field(vg, 3,
                caml_copy_double(g->geometry.width
                                 / (double)PANGO_SCALE));
    Store_field(vg, 4, Val_int(cluster));
    Store_field(vglyphs, j, vg);
    *pen += g->geometry.width;
  }

  /* Per-range ink color and underline, when a span set them: the run's
     item carries the attributes of its range in extra_attrs. The
     color packs back to 0xRRGGBBAA; Pango channels are the 8-bit
     value replicated across 16 bits, so the top byte is the channel. */
  vcolor = Val_int(0);
  int under = 0, inline_object = 0;
  int r = -1, g = 0, b = 0, a = 255;
  for (GSList *l = item->analysis.extra_attrs; l != NULL; l = l->next) {
    PangoAttribute *at = (PangoAttribute *)l->data;
    if (at->klass->type == PANGO_ATTR_FOREGROUND) {
      PangoAttrColor *c = (PangoAttrColor *)at;
      r = c->color.red >> 8;
      g = c->color.green >> 8;
      b = c->color.blue >> 8;
    } else if (at->klass->type == PANGO_ATTR_FOREGROUND_ALPHA) {
      a = ((PangoAttrInt *)at)->value >> 8;
    } else if (at->klass == &lui_under_klass) {
      under = ((LuiIntAttr *)at)->value;
    } else if (at->klass->type == PANGO_ATTR_SHAPE) {
      inline_object = 1;
    }
  }
  if (r >= 0) {
    intnat packed = ((intnat)r << 24) | ((intnat)g << 16)
                    | ((intnat)b << 8) | (intnat)a;
    vcolor = caml_alloc(1, 0);
    Store_field(vcolor, 0, Val_int(packed));
  }

  vrun = caml_alloc(8, 0);
  Store_field(vrun, 0, vfont);
  Store_field(vrun, 1, Val_int(item->offset + base));
  Store_field(vrun, 2, Val_int(item->offset + item->length + base));
  Store_field(vrun, 3, Val_bool((item->analysis.level & 1) != 0));
  Store_field(vrun, 4, vglyphs);
  Store_field(vrun, 5, vcolor);
  Store_field(vrun, 6, Val_int(under));
  Store_field(vrun, 7, Val_bool(inline_object));
  tmp = vrun;
  CAMLreturn(tmp);
}

/* Line ascent/descent: the most each run's font reaches above and below
   the baseline, like the line's typographic bounds. */
static void lui_line_height(PangoLayoutLine *ll, struct lui_font *base,
                            double *asc, double *desc)
{
  double a = 0., d = 0.;
  int any = 0;
  for (GSList *r = ll->runs; r != NULL; r = r->next) {
    PangoGlyphItem *gi = (PangoGlyphItem *)r->data;
    PangoFont *f = gi->item->analysis.font;
    PangoFontMetrics *m = pango_font_get_metrics(f, NULL);
    if (m == NULL) continue;
    any = 1;
    double fa = (double)pango_font_metrics_get_ascent(m) / PANGO_SCALE;
    double fd = (double)pango_font_metrics_get_descent(m) / PANGO_SCALE;
    for (GSList *at = gi->item->analysis.extra_attrs; at != NULL; at = at->next) {
      PangoAttribute *attribute = (PangoAttribute *)at->data;
      if (attribute->klass->type == PANGO_ATTR_SHAPE) {
        PangoRectangle r = ((PangoAttrShape *)attribute)->logical_rect;
        fa = fmax(fa, -r.y / (double)PANGO_SCALE);
        fd = fmax(fd, (r.y + r.height) / (double)PANGO_SCALE);
      }
    }
    if (fa > a) a = fa;
    if (fd > d) d = fd;
    pango_font_metrics_unref(m);
  }
  if (!any) {
    PangoFontMetrics *m = pango_font_get_metrics(base->font, NULL);
    if (m != NULL) {
      a = (double)pango_font_metrics_get_ascent(m) / PANGO_SCALE;
      d = (double)pango_font_metrics_get_descent(m) / PANGO_SCALE;
      pango_font_metrics_unref(m);
    }
  }
  *asc = a;
  *desc = d;
}

/* Emit the line records for every line of a laid-out paragraph:
   (start_byte, stop_byte, width, ascent, descent, leading, run array).
   Offsets are bytes into the OCaml string: Pango indexes UTF-8 by
   bytes too, so no code-unit mapping is needed. [ell_cluster] is the
   byte offset the ellipsis token's glyphs report, -1 outside
   truncation. */
static value lui_emit_lines(PangoLayout *layout, int base,
                            int ell_cluster, struct lui_font *basef)
{
  CAMLparam0();
  CAMLlocal5(vlines, vline, vruns, vcons, vempty);
  int nlines = 0;

  vlines = Val_int(0); /* boxed list of finished lines, last first */

  int n = pango_layout_get_line_count(layout);
  for (int i = 0; i < n; i++) {
    PangoLayoutLine *ll = pango_layout_get_line_readonly(layout, i);
    if (ll == NULL) continue;

    PangoRectangle logical;
    pango_layout_line_get_extents(ll, NULL, &logical);
    gint height = 0;
    pango_layout_line_get_height(ll, &height);
    double asc, desc;
    lui_line_height(ll, basef, &asc, &desc);
    double leading =
      (double)height / PANGO_SCALE - asc - desc;
    if (leading < 0.) leading = 0.;

    gint pen = 0;
    int nr = 0;
    for (GSList *r = ll->runs; r != NULL; r = r->next) nr++;
    vruns = caml_alloc((mlsize_t)nr, 0);
    int ri = 0;
    for (GSList *r = ll->runs; r != NULL; r = r->next) {
      Store_field(vruns, ri,
                  lui_shape_run((PangoGlyphItem *)r->data, base, &pen,
                                ell_cluster));
      ri++;
    }

    vline = caml_alloc(7, 0);
    Store_field(vline, 0, Val_int(ll->start_index + base));
    Store_field(vline, 1,
                Val_int(ll->start_index + ll->length + base));
    Store_field(vline, 2,
                caml_copy_double((double)logical.width / PANGO_SCALE));
    Store_field(vline, 3, caml_copy_double(asc));
    Store_field(vline, 4, caml_copy_double(desc));
    Store_field(vline, 5, caml_copy_double(leading));
    Store_field(vline, 6, vruns);
    vcons = caml_alloc(2, 0);
    Store_field(vcons, 0, vline);
    Store_field(vcons, 1, vlines);
    vlines = vcons;
    nlines++;
  }

  /* The list is reversed (last line first); unpack it in order. The
     cells stay rooted through vlines while the array fills. */
  vempty = caml_alloc((mlsize_t)nlines, 0);
  {
    value cur = vlines;
    for (int i = nlines - 1; i >= 0; i--) {
      Store_field(vempty, i, Field(cur, 0));
      cur = Field(cur, 1);
    }
  }
  CAMLreturn(vempty);
}

static int lui_is_cjk(const char *p)
{
  if ((unsigned char)*p < 0x80) return 0;
  gunichar ch = g_utf8_get_char(p);
  /* The Japanese prolonged sound mark has Unicode Script=Common. */
  if (ch == 0x30fc) return 1;
  switch (g_unichar_get_script(ch)) {
    case G_UNICODE_SCRIPT_BOPOMOFO:
    case G_UNICODE_SCRIPT_HAN:
    case G_UNICODE_SCRIPT_HANGUL:
    case G_UNICODE_SCRIPT_HIRAGANA:
    case G_UNICODE_SCRIPT_KATAKANA:
      return 1;
    default:
      return 0;
  }
}

/* Pango may give an ordinary space to an adjacent CJK fallback run.
   Keep U+0020 in its styled face, like browser text. Other whitespace
   and spaces outside CJK runs keep Pango's normal itemization. */
static PangoAttrList *lui_cjk_space_attrs(PangoAttrList *attrs,
                                         const char *text, int len,
                                         guint start, guint end,
                                         gboolean fallback)
{
  const char *p = text + start;
  const char *stop = text + end;
  while (p < stop && (p = memchr(p, ' ', (size_t)(stop - p))) != NULL) {
    const char *first = p;
    while (first > text && first[-1] == ' ') first--;
    const char *last = p + 1;
    while (last < text + len && *last == ' ') last++;
    const char *before = g_utf8_find_prev_char(text, first);
    if ((before != NULL && lui_is_cjk(before)) ||
        (last < text + len && lui_is_cjk(last))) {
      if (attrs == NULL) attrs = pango_attr_list_new();
      PangoAttribute *attr = pango_attr_fallback_new(fallback);
      attr->start_index = (guint)(p - text);
      attr->end_index = (guint)(MIN(last, stop) - text);
      pango_attr_list_change(attrs, attr);
    }
    p = last;
  }
  return attrs;
}

/* A layout for [text] in the base font's direction at [width] (0 means
   no wrapping): the setup every shaping entry point shares. */
static PangoLayout *lui_layout_of(struct lui_font *h, const char *text,
                                  int len, double width, int rtl)
{
  pango_context_set_base_dir(
    lui_ctx, rtl ? PANGO_DIRECTION_RTL : PANGO_DIRECTION_LTR);
  PangoLayout *layout = pango_layout_new(lui_ctx);
  if (layout == NULL) caml_failwith("lui_text_pango: no layout");
  pango_layout_set_auto_dir(layout, FALSE);
  pango_layout_set_font_description(layout, h->desc);
  pango_layout_set_text(layout, text, len);
  if (pango_font_has_char(h->font, ' ')) {
    PangoAttrList *attrs = lui_cjk_space_attrs(NULL, text, len, 0, len, FALSE);
    if (attrs != NULL) {
      pango_layout_set_attributes(layout, attrs);
      pango_attr_list_unref(attrs);
    }
  }
  if (width > 0.) {
    /* Round up to whole Pango units: truncating can make the box a
       thousandth of a point narrower than the text measured within
       it. */
    double w = ceil(width * PANGO_SCALE);
    if (w > (double)G_MAXINT) w = (double)G_MAXINT;
    pango_layout_set_width(layout, (int)w);
    pango_layout_set_wrap(layout, PANGO_WRAP_WORD_CHAR);
  }
  return layout;
}

static value lui_shape_range(struct lui_font *h, const char *text, int len,
                             double width, int rtl, int base)
{
  if (len == 0) return caml_alloc(0, 0);
  lui_ensure();
  PangoLayout *layout = lui_layout_of(h, text, len, width, rtl);
  value lines = lui_emit_lines(layout, base, -1, h);
  g_object_unref(layout);
  return lines;
}

/* shape : font -> utf8 -> width -> rtl -> base -> line array */
CAMLprim value lui_pango_shape(value vfont, value vstr, value vwidth,
                               value vrtl, value vbase)
{
  CAMLparam5(vfont, vstr, vwidth, vrtl, vbase);
  struct lui_font *h = Lui_font_val(vfont);
  const char *text = (const char *)Bytes_val(vstr);
  int len = (int)caml_string_length(vstr);
  CAMLreturn(lui_shape_range(h, text, len, Double_val(vwidth),
                             Bool_val(vrtl), Int_val(vbase)));
}

/* shape_sub : font -> utf8 -> start byte -> stop byte -> width -> rtl
   -> line array. The byte range is shaped in place; returned offsets are
   relative to the original string because the segment base is its start. */
CAMLprim value lui_pango_shape_sub(value vfont, value vstr, value vstart,
                                   value vstop, value vwidth, value vrtl)
{
  CAMLparam5(vfont, vstr, vstart, vstop, vwidth);
  CAMLxparam1(vrtl);
  struct lui_font *h = Lui_font_val(vfont);
  const char *text = (const char *)Bytes_val(vstr);
  int len = (int)caml_string_length(vstr);
  int start = Int_val(vstart);
  int stop = Int_val(vstop);
  if (start < 0 || stop < start || stop > len)
    caml_invalid_argument("Lui_text_pango.shape_sub");
  CAMLreturn(lui_shape_range(h, text + start, stop - start,
                             Double_val(vwidth), Bool_val(vrtl), start));
}

CAMLprim value lui_pango_shape_sub_byte(value *argv, int argn)
{
  (void)argn;
  return lui_pango_shape_sub(argv[0], argv[1], argv[2], argv[3], argv[4],
                             argv[5]);
}

/* The line walk shared by the measure entry points: the same layout
   as [shape], without allocating OCaml run and glyph records that
   measurement-only callers immediately discard. */
static void lui_measure_range(struct lui_font *h, const char *text,
                              int len, double width, int rtl,
                              double *max_width, double *height)
{
  lui_ensure();
  PangoLayout *layout = lui_layout_of(h, text, len, width, rtl);
  int n = pango_layout_get_line_count(layout);
  for (int i = 0; i < n; i++) {
    PangoLayoutLine *ll = pango_layout_get_line_readonly(layout, i);
    if (ll == NULL) continue;

    PangoRectangle logical;
    pango_layout_line_get_extents(ll, NULL, &logical);
    gint line_height = 0;
    pango_layout_line_get_height(ll, &line_height);
    double asc, desc;
    lui_line_height(ll, h, &asc, &desc);
    double leading =
      (double)line_height / PANGO_SCALE - asc - desc;
    if (leading < 0.) leading = 0.;
    double line_width = (double)logical.width / PANGO_SCALE;
    if (line_width > *max_width) *max_width = line_width;
    *height += asc + desc + leading;
  }
  g_object_unref(layout);
}

static value lui_measure_result(double max_width, double height)
{
  CAMLparam0();
  CAMLlocal1(out);
  out = caml_alloc_tuple(2);
  Store_field(out, 0, caml_copy_double(max_width));
  Store_field(out, 1, caml_copy_double(height));
  CAMLreturn(out);
}

/* measure : font -> utf8 -> width -> rtl -> (width, height) */
CAMLprim value lui_pango_measure(value vfont, value vstr, value vwidth,
                                 value vrtl)
{
  CAMLparam4(vfont, vstr, vwidth, vrtl);
  struct lui_font *h = Lui_font_val(vfont);
  const char *text = (const char *)Bytes_val(vstr);
  int len = (int)caml_string_length(vstr);
  double max_width = 0., height = 0.;
  lui_measure_range(h, text, len, Double_val(vwidth), Bool_val(vrtl),
                    &max_width, &height);
  CAMLreturn(lui_measure_result(max_width, height));
}

static double lui_empty_line_height(struct lui_font *h)
{
  double ascent = 0., descent = 0., leading = 0.;
  PangoFontMetrics *m = pango_font_get_metrics(h->font, NULL);
  if (m != NULL) {
    ascent = (double)pango_font_metrics_get_ascent(m) / PANGO_SCALE;
    descent = (double)pango_font_metrics_get_descent(m) / PANGO_SCALE;
    double total = (double)pango_font_metrics_get_height(m) / PANGO_SCALE;
    leading = total - ascent - descent;
    if (leading < 0.) leading = 0.;
    pango_font_metrics_unref(m);
  }
  return ascent + descent + leading;
}

/* measure_multiline : font -> utf8 -> width -> rtl -> (width, height).
   Newlines split paragraphs exactly like the OCaml caller did, but the
   paragraph walk stays in C: measuring each range through an OCaml tuple
   and accumulator allocates once per line of input. */
CAMLprim value lui_pango_measure_multiline(value vfont, value vstr,
                                           value vwidth, value vrtl)
{
  CAMLparam4(vfont, vstr, vwidth, vrtl);
  struct lui_font *h = Lui_font_val(vfont);
  const char *text = (const char *)Bytes_val(vstr);
  int len = (int)caml_string_length(vstr);
  double width = Double_val(vwidth);
  int rtl = Bool_val(vrtl);
  double max_width = 0., height = 0.;
  double empty_height = 0.;
  int start = 0;

  lui_ensure();
  for (int i = 0; i <= len; i++) {
    if (i == len || text[i] == '\n') {
      int stop = i;
      if (stop == start) {
        if (empty_height == 0.) empty_height = lui_empty_line_height(h);
        height += empty_height;
      } else {
        lui_measure_range(h, text + start, stop - start, width, rtl,
                          &max_width, &height);
      }
      start = i + 1;
    }
  }
  CAMLreturn(lui_measure_result(max_width, height));
}

static value lui_shape_spans_range(struct lui_font *h, const char *text,
                                   int len, double width, int rtl, int base,
                                   value vspans)
{
  if (len == 0) return caml_alloc(0, 0);
  lui_ensure();

  PangoLayout *layout = lui_layout_of(h, text, len, width, rtl);

  /* Span ranges are absolute UTF-8 byte offsets in the whole input.
     Clip them to this newline-delimited segment, then shift them into
     the segment-relative coordinates Pango attributes consume. Keeping
     clipping here lets the OCaml side reuse one attribute table for every
     paragraph instead of copying it per line. */
  intnat segment_stop = (intnat)base + len;
  PangoAttrList *layout_attrs = pango_layout_get_attributes(layout);
  PangoAttrList *attrs = layout_attrs != NULL
    ? pango_attr_list_copy(layout_attrs) : pango_attr_list_new();
  mlsize_t nspans = Wosize_val(vspans);
  for (mlsize_t i = 0; i < nspans; i++) {
    value vspan = Field(vspans, i);
    intnat absolute_a = Long_val(Field(vspan, 0));
    intnat absolute_b = Long_val(Field(vspan, 1));
    intnat clipped_a = absolute_a < base ? base : absolute_a;
    intnat clipped_b = absolute_b > segment_stop ? segment_stop : absolute_b;
    if (clipped_b <= clipped_a) continue;
    guint a = (guint)(clipped_a - base);
    guint b = (guint)(clipped_b - base);

    value vf = Field(vspan, 2);
    if (vf != Val_int(0)) {
      struct lui_font *sf = Lui_font_val(Field(vf, 0));
      PangoAttribute *at = pango_attr_font_desc_new(sf->desc);
      at->start_index = a;
      at->end_index = b;
      pango_attr_list_insert(attrs, at);
      lui_cjk_space_attrs(attrs, text, len, a, b,
                          !pango_font_has_char(sf->font, ' '));
    }
    value vc = Field(vspan, 3);
    if (vc != Val_int(0)) {
      intnat c = Long_val(Field(vc, 0));
      /* Pango color channels carry the 8-bit value in the top byte
         of a 16-bit channel. Alpha is its own attribute. */
      PangoAttribute *at = pango_attr_foreground_new(
        (guint16)(((c >> 24) & 0xFF) * 257),
        (guint16)(((c >> 16) & 0xFF) * 257),
        (guint16)(((c >> 8) & 0xFF) * 257));
      at->start_index = a;
      at->end_index = b;
      pango_attr_list_insert(attrs, at);
      PangoAttribute *aa = pango_attr_foreground_alpha_new(
        (guint16)((c & 0xFF) * 257));
      aa->start_index = a;
      aa->end_index = b;
      pango_attr_list_insert(attrs, aa);
    }
    double kern = Double_val(Field(vspan, 4));
    if (kern != 0.) {
      PangoAttribute *at = pango_attr_letter_spacing_new(
        (int)lround(kern * PANGO_SCALE));
      at->start_index = a;
      at->end_index = b;
      pango_attr_list_insert(attrs, at);
    }
    int under = (int)Long_val(Field(vspan, 5));
    if (under != 0) {
      pango_attr_list_insert(attrs, lui_under_new(under, a, b));
    }
    value vo = Field(vspan, 6);
    if (vo != Val_int(0)) {
      value metrics = Field(vo, 0);
      double w = Double_field(metrics, 0) * PANGO_SCALE;
      double ascent = Double_field(metrics, 1) * PANGO_SCALE;
      double descent = Double_field(metrics, 2) * PANGO_SCALE;
      if (w > G_MAXINT || ascent + descent > G_MAXINT)
        caml_invalid_argument("Inline object exceeds Pango coordinate range");
      PangoRectangle logical = {0, -(int)lround(ascent), (int)lround(w),
                                (int)lround(ascent + descent)};
      PangoAttribute *at = pango_attr_shape_new(&logical, &logical);
      at->start_index = a;
      at->end_index = b;
      pango_attr_list_insert(attrs, at);
    }
  }
  pango_layout_set_attributes(layout, attrs);
  pango_attr_list_unref(attrs);

  value lines = lui_emit_lines(layout, base, -1, h);
  g_object_unref(layout);
  return lines;
}

/* shape_spans : font -> utf8 -> width -> rtl -> base -> span_attr array
   -> line array. A span_attr is
   (start_byte, stop_byte, font option, color option, kern, under, object option);
   ranges are byte offsets into the segment string. The layout's own
   font description is the base; each span's attributes go on its
   range in the attr list. */
CAMLprim value lui_pango_shape_spans(value vfont, value vstr,
                                     value vwidth, value vrtl,
                                     value vbase, value vspans)
{
  CAMLparam5(vfont, vstr, vwidth, vrtl, vbase);
  CAMLxparam1(vspans);
  struct lui_font *h = Lui_font_val(vfont);
  const char *text = (const char *)Bytes_val(vstr);
  int len = (int)caml_string_length(vstr);
  CAMLreturn(lui_shape_spans_range(h, text, len, Double_val(vwidth),
                                   Bool_val(vrtl), Int_val(vbase), vspans));
}

/* shape_spans_sub : font -> utf8 -> start byte -> stop byte -> width ->
   rtl -> span_attr array -> line array. Span byte ranges stay relative
   to the whole string and are clipped to [start, stop). */
CAMLprim value lui_pango_shape_spans_sub(value vfont, value vstr,
                                         value vstart, value vstop,
                                         value vwidth, value vrtl,
                                         value vspans)
{
  CAMLparam5(vfont, vstr, vstart, vstop, vwidth);
  CAMLxparam2(vrtl, vspans);
  struct lui_font *h = Lui_font_val(vfont);
  const char *text = (const char *)Bytes_val(vstr);
  int len = (int)caml_string_length(vstr);
  int start = Int_val(vstart);
  int stop = Int_val(vstop);
  if (start < 0 || stop < start || stop > len)
    caml_invalid_argument("Lui_text_pango.shape_spans_sub");
  CAMLreturn(lui_shape_spans_range(h, text + start, stop - start,
                                   Double_val(vwidth), Bool_val(vrtl), start,
                                   vspans));
}

CAMLprim value lui_pango_shape_spans_sub_byte(value *argv, int argn)
{
  (void)argn;
  return lui_pango_shape_spans_sub(argv[0], argv[1], argv[2], argv[3],
                                   argv[4], argv[5], argv[6]);
}

CAMLprim value lui_pango_shape_spans_byte(value *argv, int argn)
{
  (void)argn;
  return lui_pango_shape_spans(argv[0], argv[1], argv[2], argv[3],
                               argv[4], argv[5]);
}

/* graphemes : string -> int array — the byte offsets where grapheme
   clusters start or end, ending at the string's length. Pango's log
   attrs flag exactly the grapheme-cluster boundaries
   (is_cursor_position): combining marks, emoji ZWJ chains, regional
   indicator pairs and Hangul syllables stay whole. */
CAMLprim value lui_pango_graphemes(value vstr)
{
  CAMLparam1(vstr);
  CAMLlocal1(vbounds);
  const char *text = (const char *)Bytes_val(vstr);
  int len = (int)caml_string_length(vstr);
  lui_ensure();

  /* Buffer one attr per byte: at most that many characters decode,
     and pango_get_log_attrs writes one attr per character plus a
     sentinel. */
  PangoLogAttr *attrs =
    g_new0(PangoLogAttr, (gsize)len + 1);
  if (attrs == NULL) caml_failwith("lui_text_pango: out of memory");
  int nch = (int)g_utf8_strlen(text, (gssize)len);
  if (nch < 0 || nch > len) nch = len;
  pango_get_log_attrs(text, len, -1, NULL, attrs, nch + 1);

  /* Char i's is_cursor_position marks a boundary before it, so the
     positions are the byte offsets of flagged chars plus [len] — the
     trailing entry flags the boundary at the string's end. */
  int *bounds = malloc(sizeof(int) * ((size_t)nch + 1));
  if (bounds == NULL) {
    g_free(attrs);
    caml_failwith("lui_text_pango: out of memory");
  }
  int k = 0;
  const char *p = text;
  for (int i = 0; i <= nch; i++) {
    if (attrs[i].is_cursor_position)
      bounds[k++] = (int)(p - text);
    if (i < nch) p = g_utf8_next_char(p);
  }
  g_free(attrs);

  vbounds = caml_alloc((mlsize_t)k, 0);
  for (int i = 0; i < k; i++)
    Store_field(vbounds, i, Val_int(bounds[i]));
  free(bounds);
  CAMLreturn(vbounds);
}

/* truncate : font -> utf8 -> width -> mode -> rtl -> line array
   mode 0 end, 1 start, 2 middle; the ellipsis token's glyphs report a
   cluster clamped to the string's end. */
CAMLprim value lui_pango_truncate(value vfont, value vstr, value vwidth,
                                  value vmode, value vrtl)
{
  CAMLparam5(vfont, vstr, vwidth, vmode, vrtl);
  CAMLlocal1(vout);
  struct lui_font *h = Lui_font_val(vfont);
  int len = (int)caml_string_length(vstr);
  const char *text = (const char *)Bytes_val(vstr);
  double width = Double_val(vwidth);
  int mode = (int)Long_val(vmode);
  int rtl = Bool_val(vrtl);

  lui_ensure();

  PangoLayout *layout = lui_layout_of(h, text, len, width, rtl);
  PangoEllipsizeMode em = PANGO_ELLIPSIZE_END;
  if (mode == 1) em = PANGO_ELLIPSIZE_START;
  else if (mode == 2) em = PANGO_ELLIPSIZE_MIDDLE;
  pango_layout_set_ellipsize(layout, em);

  vout = lui_emit_lines(layout, 0, len, h);
  g_object_unref(layout);
  CAMLreturn(vout);
}

/* ---------------------------------------------------------- rasterize */

static int lui_draw_gray_outline(cairo_surface_t *surface,
                                cairo_scaled_font_t *font,
                                const cairo_glyph_t *glyph)
{
  cairo_t *cr = cairo_create(surface);
  cairo_set_scaled_font(cr, font);
  cairo_set_antialias(cr, CAIRO_ANTIALIAS_GRAY);
  cairo_glyph_path(cr, glyph, 1);
  /* An outline font can still contain individual bitmap-only glyphs. */
  double left, top, right, bottom;
  cairo_path_extents(cr, &left, &top, &right, &bottom);
  int has_outline = cairo_status(cr) == CAIRO_STATUS_SUCCESS &&
    right > left && bottom > top;
  if (has_outline) {
    cairo_set_source_rgba(cr, 1., 1., 1., 1.);
    cairo_fill(cr);
  }
  cairo_destroy(cr);
  return has_outline;
}

/* Unicode Default_Ignorable_Code_Point: characters that should remain
   invisible when no font supports them (soft hyphen, join controls,
   variation selectors, shorthand controls, tags, and similar). Visible
   format signs such as U+0600 and U+06DD deliberately are not in this
   set. */
static int lui_default_ignorable(gunichar ch)
{
  return ch == 0x00AD || ch == 0x034F || ch == 0x061C
    || (ch >= 0x115F && ch <= 0x1160)
    || (ch >= 0x17B4 && ch <= 0x17B5)
    || (ch >= 0x180B && ch <= 0x180F)
    || (ch >= 0x200B && ch <= 0x200F)
    || (ch >= 0x202A && ch <= 0x202E)
    || (ch >= 0x2060 && ch <= 0x206F)
    || ch == 0x3164
    || (ch >= 0xFE00 && ch <= 0xFE0F)
    || ch == 0xFEFF || ch == 0xFFA0
    || (ch >= 0xFFF0 && ch <= 0xFFF8)
    || (ch >= 0x1BCA0 && ch <= 0x1BCA3)
    || (ch >= 0x1D173 && ch <= 0x1D17A)
    || (ch >= 0xE0000 && ch <= 0xE0FFF);
}

/* rasterize : font -> glyph id -> scale -> dx -> shade -> bitmap option
   A bitmap is (left, top, w, h, color, bytes): the pixel box relative to
   the glyph's origin, and coverage (1 byte per pixel) or premultiplied
   BGRA (4 bytes per pixel) rows, top first. */
CAMLprim value lui_pango_rasterize(value vfont, value vid, value vscale,
                                   value vdx, value vshade)
{
  CAMLparam5(vfont, vid, vscale, vdx, vshade);
  CAMLlocal3(vres, vbytes, vtup);
  struct lui_font *h = Lui_font_val(vfont);
  uint32_t id = (uint32_t)Int_val(vid);
  double s = Double_val(vscale);
  double dx = Double_val(vdx);
  /* [shade] would thicken masks by fill luminance on stacks that do
     that; this one draws glyphs as they are. */
  (void)vshade;

  /* The invisible glyph Pango emits (e.g. the space ending a wrapped
     line) is not a font glyph. Missing glyphs are virtual ids carrying
     their character; characters whose Unicode role is invisible keep
     that role instead of gaining a fallback box. */
  if (id == PANGO_GLYPH_EMPTY) CAMLreturn(Val_int(0));
  int missing = (id & PANGO_GLYPH_UNKNOWN_FLAG) != 0;
  if (missing) {
    gunichar ch = id & ~PANGO_GLYPH_UNKNOWN_FLAG;
    GUnicodeType type = g_unichar_type(ch);
    if (lui_default_ignorable(ch) || type == G_UNICODE_CONTROL ||
        type == G_UNICODE_LINE_SEPARATOR ||
        type == G_UNICODE_PARAGRAPH_SEPARATOR ||
        type == G_UNICODE_SPACE_SEPARATOR) {
      CAMLreturn(Val_int(0));
    }
  }
  if (!PANGO_IS_CAIRO_FONT(h->font)) CAMLreturn(Val_int(0));

  cairo_scaled_font_t *src =
    pango_cairo_font_get_scaled_font(PANGO_CAIRO_FONT(h->font));
  if (src == NULL) CAMLreturn(Val_int(0));

  /* Draw at [scale] device pixels per point: the font's own matrix
     times the scale, in a user space of device pixels. */
  cairo_matrix_t m;
  cairo_scaled_font_get_font_matrix(src, &m);
  m.xx *= s;
  m.yx *= s;
  m.xy *= s;
  m.yy *= s;
  cairo_matrix_t identity;
  cairo_matrix_init_identity(&identity);
  cairo_font_options_t *opts = cairo_font_options_create();
  cairo_scaled_font_get_font_options(src, opts);
  cairo_antialias_t aa = lui_cairo_antialias();
  int color_font = lui_font_has_flag(h->font, FC_COLOR);
  int gray_outline = aa == CAIRO_ANTIALIAS_GRAY && !color_font &&
    lui_font_has_flag(h->font, FC_OUTLINE);
  cairo_font_options_set_antialias(opts, aa);
  cairo_font_options_set_subpixel_order(opts, CAIRO_SUBPIXEL_ORDER_RGB);
  /* Pango shapes with fractional advances. Slight hinting reduces
     horizontal distortion while keeping the glyph aligned vertically. */
  if (gray_outline)
    cairo_font_options_set_hint_style(opts, CAIRO_HINT_STYLE_SLIGHT);
  cairo_scaled_font_t *sf =
    cairo_scaled_font_create(cairo_scaled_font_get_font_face(src),
                             &m, &identity, opts);
  cairo_font_options_destroy(opts);
  if (sf == NULL || cairo_scaled_font_status(sf) != CAIRO_STATUS_SUCCESS) {
    if (sf != NULL) cairo_scaled_font_destroy(sf);
    CAMLreturn(Val_int(0));
  }

  cairo_glyph_t g = { .index = id, .x = 0, .y = 0 };
  cairo_text_extents_t ext;
  if (missing) {
    /* A missing glyph is not necessarily present as a visible .notdef
       outline in the resolved face. Draw a simple fallback box instead:
       visible on every font and close to the browser's missing-glyph
       affordance. [h->size] is in points and [s] is device pixels per
       point, so these extents are already in device units. */
    double em = h->size * s;
    ext.width = fmax(4.0, em * 0.55);
    ext.height = fmax(6.0, em * 0.78);
    ext.x_bearing = 0.;
    ext.y_bearing = -ext.height;
    ext.x_advance = ext.width;
    ext.y_advance = 0.;
  } else {
    cairo_scaled_font_glyph_extents(sf, &g, 1, &ext);
    if (ext.width <= 0 || ext.height <= 0) {
      cairo_scaled_font_destroy(sf);
      CAMLreturn(Val_int(0));
    }
  }

  int subpixel = aa == CAIRO_ANTIALIAS_SUBPIXEL && !color_font;
  int pad = subpixel ? 2 : 1;
  int left = (int)floor(ext.x_bearing + dx) - pad;
  int top = (int)floor(ext.y_bearing) - pad;
  int right = (int)ceil(ext.x_bearing + ext.width + dx) + pad;
  int bottom = (int)ceil(ext.y_bearing + ext.height) + pad;
  int w = right - left;
  int hgt = bottom - top;
  if (w <= 0 || hgt <= 0 || w > 2048 || hgt > 2048) {
    cairo_scaled_font_destroy(sf);
    CAMLreturn(Val_int(0));
  }

  cairo_surface_t *surface =
    cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, hgt);
  g.x = dx - (double)left;
  g.y = -(double)top;
  if (missing) {
    cairo_t *cr = cairo_create(surface);
    double line_width = fmax(1.0, fmin(ext.width, ext.height) / 10.0);
    cairo_set_source_rgba(cr, 1., 1., 1., 1.);
    cairo_set_antialias(cr, aa);
    cairo_set_line_width(cr, line_width);
    cairo_rectangle(cr,
                    g.x + ext.x_bearing + line_width / 2.0,
                    g.y + ext.y_bearing + line_width / 2.0,
                    ext.width - line_width,
                    ext.height - line_width);
    cairo_stroke(cr);
    cairo_destroy(cr);
  } else if (!(gray_outline && lui_draw_gray_outline(surface, sf, &g))) {
    /* Cairo's cached grayscale masks snap to integer x coordinates.
       Filling the outline preserves the atlas slot's fractional x. */
    cairo_t *cr = cairo_create(surface);
    cairo_set_scaled_font(cr, sf);
    cairo_set_source_rgba(cr, 1., 1., 1., 1.);
    cairo_show_glyphs(cr, &g, 1);
    cairo_destroy(cr);
  }
  cairo_surface_flush(surface);
  cairo_scaled_font_destroy(sf);

  unsigned char *data = cairo_image_surface_get_data(surface);
  int stride = cairo_image_surface_get_stride(surface);
  if (data == NULL) {
    cairo_surface_destroy(surface);
    CAMLreturn(Val_int(0));
  }

  /* Subpixel masks are per-channel coverage and therefore need the
     color atlas even though the font is monochrome. Otherwise white on
     transparent blends a plain font's glyph to equal channel values
     (the alpha is the coverage); anything else is colored. */
  int color = subpixel;
  for (int y = 0; y < hgt && !color; y++) {
    unsigned char *row = data + y * stride;
    for (int x = 0; x < w; x++) {
      unsigned char a = row[4 * x + 3];
      if (row[4 * x] != a || row[4 * x + 1] != a ||
          row[4 * x + 2] != a) {
        color = 1;
        break;
      }
    }
  }

  vbytes = caml_alloc_string((mlsize_t)(w * hgt * (color ? 4 : 1)));
  if (color) {
    /* ARGB32 little-endian is premultiplied BGRA in memory; scene
       atlases use RGBA bytes. */
    unsigned char *dst = Bytes_val(vbytes);
    for (int y = 0; y < hgt; y++) {
      unsigned char *row = data + y * stride;
      for (int x = 0; x < w; x++) {
        unsigned char *q = row + 4 * x;
        unsigned char *d = dst + (size_t)(y * w + x) * 4;
        d[0] = q[2];
        d[1] = q[1];
        d[2] = q[0];
        d[3] = q[3];
      }
    }
  } else {
    unsigned char *dst = Bytes_val(vbytes);
    for (int y = 0; y < hgt; y++) {
      unsigned char *row = data + y * stride;
      for (int x = 0; x < w; x++) {
        dst[y * w + x] = row[4 * x + 3];
      }
    }
  }
  cairo_surface_destroy(surface);

  vtup = caml_alloc(6, 0);
  Store_field(vtup, 0, Val_int(left));
  Store_field(vtup, 1, Val_int(top));
  Store_field(vtup, 2, Val_int(w));
  Store_field(vtup, 3, Val_int(hgt));
  Store_field(vtup, 4, Val_bool(color));
  Store_field(vtup, 5, vbytes);
  vres = caml_alloc(1, 0);
  Store_field(vres, 0, vtup);
  CAMLreturn(vres);
}

#else /* !__linux__ */

/* The library stays buildable on every platform so cross-platform
   consumers and platform-gated tests resolve cleanly; any call on an
   unsupported platform fails immediately. */
#include <caml/mlvalues.h>
#include <caml/fail.h>

static value unsupported(void) {
  caml_failwith("lui_text_pango: this backend requires Linux");
  return Val_unit;
}

CAMLprim value lui_pango_named(value a, value b, value c, value d) {
  (void)a; (void)b; (void)c; (void)d; return unsupported(); }
CAMLprim value lui_pango_system(value a, value b, value c, value d) {
  (void)a; (void)b; (void)c; (void)d; return unsupported(); }
CAMLprim value lui_pango_cascade(value a, value b, value c, value d) {
  (void)a; (void)b; (void)c; (void)d; return unsupported(); }
CAMLprim value lui_pango_fallback(value a, value b) {
  (void)a; (void)b; return unsupported(); }
CAMLprim value lui_pango_metrics(value a) {
  (void)a; return unsupported(); }
CAMLprim value lui_pango_size(value a) {
  (void)a; return unsupported(); }
CAMLprim value lui_pango_is_color(value a) {
  (void)a; return unsupported(); }
CAMLprim value lui_pango_family(value a) {
  (void)a; return unsupported(); }
CAMLprim value lui_pango_shape(value a, value b, value c, value d, value e) {
  (void)a; (void)b; (void)c; (void)d; (void)e; return unsupported(); }
CAMLprim value lui_pango_shape_sub(value a, value b, value c, value d,
                                   value e, value f) {
  (void)a; (void)b; (void)c; (void)d; (void)e; (void)f;
  return unsupported(); }
CAMLprim value lui_pango_shape_sub_byte(value *argv, int argn) {
  (void)argv; (void)argn; return unsupported(); }
CAMLprim value lui_pango_measure(value a, value b, value c, value d) {
  (void)a; (void)b; (void)c; (void)d; return unsupported(); }
CAMLprim value lui_pango_measure_multiline(value a, value b, value c,
                                           value d) {
  (void)a; (void)b; (void)c; (void)d; return unsupported(); }
CAMLprim value lui_pango_rasterize(value a, value b, value c, value d,
                                   value e) {
  (void)a; (void)b; (void)c; (void)d; (void)e; return unsupported(); }
CAMLprim value lui_pango_shape_spans(value a, value b, value c,
                                     value d, value e, value f) {
  (void)a; (void)b; (void)c; (void)d; (void)e; (void)f;
  return unsupported(); }
CAMLprim value lui_pango_shape_spans_byte(value *argv, int argn) {
  (void)argv; (void)argn; return unsupported(); }
CAMLprim value lui_pango_shape_spans_sub(value a, value b, value c,
                                       value d, value e, value f, value g) {
  (void)a; (void)b; (void)c; (void)d; (void)e; (void)f; (void)g;
  return unsupported(); }
CAMLprim value lui_pango_shape_spans_sub_byte(value *argv, int argn) {
  (void)argv; (void)argn; return unsupported(); }
CAMLprim value lui_pango_graphemes(value a) {
  (void)a; return unsupported(); }
CAMLprim value lui_pango_truncate(value a, value b, value c, value d,
                                  value e) {
  (void)a; (void)b; (void)c; (void)d; (void)e; return unsupported(); }

#endif /* __linux__ */
