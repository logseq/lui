/* UI Automation text providers for the active custom editor.
 *
 * Range endpoints are UTF-16 offsets. Every range retains its node and
 * belongs to one revision of the projected text. Presentation and
 * selection changes preserve ranges; text changes and withdrawal retire
 * old ranges so they cannot select offsets in a different document.
 */

typedef struct {
  ITextRangeProvider iface;
  LONG ref;
  axw_node *node;
  unsigned revision;
  int start, end;
} axw_text_range;

static ITextRangeProviderVtbl g_text_range_vtbl;

static HRESULT text_enter(axw_node *n)
{
  return provider_enter(n, PAT_TEXT);
}

static HRESULT range_enter(axw_text_range *r)
{
  HRESULT hr = text_enter(r->node);
  if (SUCCEEDED(hr) && r->revision != r->node->text_revision) {
    LeaveCriticalSection(&r->node->bridge->lock);
    return UIA_E_ELEMENTNOTAVAILABLE;
  }
  return hr;
}

static axw_text_range *as_text_range(ITextRangeProvider *iface)
{
  /* A foreign provider can pass a range. Only our own object has this
   * vtable and therefore this layout. */
  return iface && iface->lpVtbl == &g_text_range_vtbl ? (axw_text_range *)iface : NULL;
}

static HRESULT new_text_range(axw_node *n, int start, int end, ITextRangeProvider **out)
{
  axw_text_range *r;
  *out = NULL;
  r = malloc(sizeof(*r));
  if (!r) return E_OUTOFMEMORY;
  *r = (axw_text_range){{&g_text_range_vtbl}, 1, n, n->text_revision, start, end};
  axw_addref(n);
  *out = &r->iface;
  return S_OK;
}

static ULONG STDMETHODCALLTYPE text_range_add_ref(ITextRangeProvider *iface)
{
  return InterlockedIncrement(&((axw_text_range *)iface)->ref);
}

static ULONG STDMETHODCALLTYPE text_range_release(ITextRangeProvider *iface)
{
  axw_text_range *r = (axw_text_range *)iface;
  LONG refs = InterlockedDecrement(&r->ref);
  if (!refs) {
    axw_release(r->node);
    free(r);
  }
  return refs;
}

static HRESULT STDMETHODCALLTYPE text_range_qi(ITextRangeProvider *iface, REFIID iid,
                                                void **out)
{
  if (!out) return E_POINTER;
  *out = NULL;
  if (!IsEqualIID(iid, &IID_IUnknown) && !IsEqualIID(iid, &IID_ITextRangeProvider))
    return E_NOINTERFACE;
  text_range_add_ref(iface);
  *out = iface;
  return S_OK;
}

/* SAFEARRAYs of interface pointers own their own references. */
static HRESULT put_text_range(SAFEARRAY *array, LONG index, axw_node *n, int start, int end)
{
  ITextRangeProvider *range;
  HRESULT hr = new_text_range(n, start, end, &range);
  if (SUCCEEDED(hr)) {
    hr = SafeArrayPutElement(array, &index, range);
    text_range_release(range);
  }
  return hr;
}

static int text_length(const axw_node *n)
{
  return (int)SysStringLen(n->value_str);
}

static int next_scalar(const WCHAR *s, int len, int i)
{
  if (i >= len) return len;
  if (i + 1 < len && s[i] >= 0xd800 && s[i] <= 0xdbff &&
      s[i + 1] >= 0xdc00 && s[i + 1] <= 0xdfff)
    return i + 2;
  return i + 1;
}

static BOOL regional_indicator(const WCHAR *s, int len, int i)
{
  return i + 1 < len && s[i] == 0xd83c && s[i + 1] >= 0xdde6 && s[i + 1] <= 0xddff;
}

static int next_character(const WCHAR *s, int len, int i)
{
  int end = next_scalar(s, len, i);
  if (end < len && s[i] == L'\r' && s[end] == L'\n') return end + 1;
  if (regional_indicator(s, len, i) && regional_indicator(s, len, end)) end += 2;
  while (end < len) {
    WCHAR c = s[end];
    WORD type = 0;
    if (c == 0x200d && end + 1 < len) {
      end = next_scalar(s, len, end + 1);
      continue;
    }
    GetStringTypeW(CT_CTYPE3, s + end, 1, &type);
    if (!(type & (C3_NONSPACING | C3_VOWELMARK)) && !(c >= 0xfe00 && c <= 0xfe0f) &&
        !(c == 0xd83c && end + 1 < len && s[end + 1] >= 0xdffb && s[end + 1] <= 0xdfff))
      break;
    end = next_scalar(s, len, end);
  }
  return end;
}

enum word_kind { WORD_BREAK, WORD_SPACE, WORD_TEXT, WORD_PUNCT };

static enum word_kind word_kind_at(const WCHAR *s, int i)
{
  WORD type = 0;
  if (s[i] == L'\r' || s[i] == L'\n') return WORD_BREAK;
  GetStringTypeW(CT_CTYPE1, s + i, 1, &type);
  if (type & C1_SPACE) return WORD_SPACE;
  if (s[i] != L'_' && (type & C1_PUNCT)) return WORD_PUNCT;
  return WORD_TEXT;
}

static int next_word(const WCHAR *s, int len, int i)
{
  if (i >= len) return len;
  enum word_kind kind = word_kind_at(s, i);
  i = next_character(s, len, i);
  if (kind == WORD_BREAK) return i;
  if (kind == WORD_TEXT)
    while (i < len && word_kind_at(s, i) == WORD_TEXT) i = next_character(s, len, i);
  while (i < len && word_kind_at(s, i) == WORD_SPACE) i = next_character(s, len, i);
  return i;
}

static int text_line_bound(const axw_node *n, int position, BOOL next)
{
  int lo = 0, hi = n->text_line_count;
  while (lo < hi) {
    int mid = lo + (hi - lo) / 2;
    if (n->text_lines[mid] <= position) lo = mid + 1;
    else hi = mid;
  }
  if (next) return lo < n->text_line_count ? n->text_lines[lo] : text_length(n);
  return lo ? n->text_lines[lo - 1] : 0;
}

static enum TextUnit supported_unit(enum TextUnit unit)
{
  if (unit == TextUnit_Format) return TextUnit_Word;
  if (unit == TextUnit_Page) return TextUnit_Document;
  return unit;
}

static BOOL valid_unit(enum TextUnit unit)
{
  return unit >= TextUnit_Character && unit <= TextUnit_Document;
}

static BOOL valid_endpoint(enum TextPatternRangeEndpoint endpoint)
{
  return endpoint == TextPatternRangeEndpoint_Start || endpoint == TextPatternRangeEndpoint_End;
}

static int unit_next(const axw_node *n, enum TextUnit unit, int from)
{
  const WCHAR *s = n->value_str;
  int len = text_length(n);
  switch (unit) {
  case TextUnit_Character: return next_character(s, len, from);
  case TextUnit_Word: return next_word(s, len, from);
  case TextUnit_Line: return text_line_bound(n, from, TRUE);
  case TextUnit_Paragraph:
    while (from < len && s[from] != L'\n' && s[from] != L'\r') from++;
    if (from < len && s[from++] == L'\r' && from < len && s[from] == L'\n') from++;
    return from;
  default: return len;
  }
}

static int unit_floor(const axw_node *n, enum TextUnit unit, int position)
{
  int len = text_length(n);
  if (unit == TextUnit_Document) return 0;
  if (unit == TextUnit_Line) return text_line_bound(n, position, FALSE);
  if (position == len) return len;
  /* Hard-line starts are also character, word and paragraph boundaries.
   * Skip complete paragraphs without rescanning the whole editor. */
  while (position > 0 && n->value_str[position - 1] != L'\n') position--;
  return position;
}

static int unit_start(const axw_node *n, enum TextUnit unit, int position)
{
  int from = unit_floor(n, unit, position);
  while (from < position) {
    int next = unit_next(n, unit, from);
    if (next > position || next <= from) break;
    from = next;
  }
  return from;
}

static int previous_unit(const axw_node *n, enum TextUnit unit, int position)
{
  return position > 0 ? unit_start(n, unit, position - 1) : 0;
}

static void range_set_endpoint(axw_text_range *r, enum TextPatternRangeEndpoint endpoint,
                               int position)
{
  if (endpoint == TextPatternRangeEndpoint_Start) {
    r->start = position;
    if (r->end < position) r->end = position;
  } else {
    r->end = position;
    if (r->start > position) r->start = position;
  }
}

static HRESULT STDMETHODCALLTYPE text_range_clone(ITextRangeProvider *iface,
                                                   ITextRangeProvider **out)
{
  axw_text_range *r = (axw_text_range *)iface;
  if (!out) return E_POINTER;
  *out = NULL;
  HRESULT hr = range_enter(r);
  if (FAILED(hr)) return hr;
  hr = new_text_range(r->node, r->start, r->end, out);
  LeaveCriticalSection(&r->node->bridge->lock);
  return hr;
}

static HRESULT STDMETHODCALLTYPE text_range_compare(ITextRangeProvider *iface,
                                                     ITextRangeProvider *other, WINBOOL *out)
{
  axw_text_range *r = (axw_text_range *)iface, *target = as_text_range(other);
  if (!out) return E_POINTER;
  *out = FALSE;
  HRESULT hr = range_enter(r);
  if (FAILED(hr)) return hr;
  if (target && target->node == r->node && target->revision == r->revision)
    *out = target->start == r->start && target->end == r->end;
  LeaveCriticalSection(&r->node->bridge->lock);
  return S_OK;
}

static HRESULT STDMETHODCALLTYPE text_range_compare_endpoints(
    ITextRangeProvider *iface, enum TextPatternRangeEndpoint endpoint,
    ITextRangeProvider *other, enum TextPatternRangeEndpoint target_endpoint, int *out)
{
  axw_text_range *r = (axw_text_range *)iface, *target = as_text_range(other);
  if (!out) return E_POINTER;
  *out = 0;
  if (!target || target->node != r->node || !valid_endpoint(endpoint) ||
      !valid_endpoint(target_endpoint)) return E_INVALIDARG;
  HRESULT hr = range_enter(r);
  if (FAILED(hr)) return hr;
  if (target->revision != r->revision) hr = UIA_E_ELEMENTNOTAVAILABLE;
  else {
    int a = endpoint == TextPatternRangeEndpoint_Start ? r->start : r->end;
    int b = target_endpoint == TextPatternRangeEndpoint_Start ? target->start : target->end;
    *out = (a > b) - (a < b);
  }
  LeaveCriticalSection(&r->node->bridge->lock);
  return hr;
}

static HRESULT STDMETHODCALLTYPE text_range_expand(ITextRangeProvider *iface, enum TextUnit unit)
{
  axw_text_range *r = (axw_text_range *)iface;
  if (!valid_unit(unit)) return E_INVALIDARG;
  HRESULT hr = range_enter(r);
  if (FAILED(hr)) return hr;
  unit = supported_unit(unit);
  int length = text_length(r->node);
  int anchor = r->start;
  if (anchor == length && length > 0 &&
      !(unit == TextUnit_Line && unit_start(r->node, unit, anchor) == anchor))
    anchor--;
  int start = unit_start(r->node, unit, anchor);
  if (r->start == r->end || start != r->start ||
      (r->end != length && unit_start(r->node, unit, r->end) != r->end)) {
    r->start = start;
    r->end = unit_next(r->node, unit, start);
  }
  LeaveCriticalSection(&r->node->bridge->lock);
  return S_OK;
}

#define AXW_TEXT_READ_ONLY_ATTRIBUTE 40015

static HRESULT STDMETHODCALLTYPE text_range_find_attribute(
    ITextRangeProvider *iface, TEXTATTRIBUTEID attribute, VARIANT value,
    WINBOOL backward, ITextRangeProvider **out)
{
  axw_text_range *r = (axw_text_range *)iface;
  (void)backward;
  if (!out) return E_POINTER;
  *out = NULL;
  HRESULT hr = range_enter(r);
  if (FAILED(hr)) return hr;
  if (attribute == AXW_TEXT_READ_ONLY_ATTRIBUTE && V_VT(&value) == VT_BOOL &&
      (V_BOOL(&value) != VARIANT_FALSE) == (r->node->read_only || !r->node->enabled))
    hr = new_text_range(r->node, r->start, r->end, out);
  LeaveCriticalSection(&r->node->bridge->lock);
  return hr;
}

static HRESULT STDMETHODCALLTYPE text_range_find_text(
    ITextRangeProvider *iface, BSTR text, WINBOOL backward, WINBOOL ignore_case,
    ITextRangeProvider **out)
{
  axw_text_range *r = (axw_text_range *)iface;
  if (!out) return E_POINTER;
  *out = NULL;
  int len = (int)SysStringLen(text);
  if (!len) return E_INVALIDARG;
  HRESULT hr = range_enter(r);
  if (FAILED(hr)) return hr;
  if (len <= r->end - r->start) {
    int last = r->end - len, i = backward ? last : r->start;
    for (; i >= r->start && i <= last; i += backward ? -1 : 1) {
      if (CompareStringOrdinal(r->node->value_str + i, len, text, len, ignore_case) == CSTR_EQUAL) {
        hr = new_text_range(r->node, i, i + len, out);
        break;
      }
    }
  }
  LeaveCriticalSection(&r->node->bridge->lock);
  return hr;
}

static HRESULT STDMETHODCALLTYPE text_range_get_attribute(
    ITextRangeProvider *iface, TEXTATTRIBUTEID attribute, VARIANT *out)
{
  axw_text_range *r = (axw_text_range *)iface;
  if (!out) return E_POINTER;
  VariantInit(out);
  HRESULT hr = range_enter(r);
  if (FAILED(hr)) return hr;
  if (attribute == AXW_TEXT_READ_ONLY_ATTRIBUTE) {
    v_bool(out, r->node->read_only || !r->node->enabled);
  } else {
    IUnknown *unsupported = NULL;
    hr = UiaGetReservedNotSupportedValue(&unsupported);
    if (SUCCEEDED(hr)) {
      V_VT(out) = VT_UNKNOWN;
      V_UNKNOWN(out) = unsupported;
    }
  }
  LeaveCriticalSection(&r->node->bridge->lock);
  return hr;
}

static HRESULT STDMETHODCALLTYPE text_range_bounds(ITextRangeProvider *iface, SAFEARRAY **out)
{
  axw_text_range *r = (axw_text_range *)iface;
  axw_node *n = r->node;
  if (!out) return E_POINTER;
  *out = NULL;
  HRESULT hr = range_enter(r);
  if (FAILED(hr)) return hr;
  RECT *rects = NULL;
  int count = 0;
  if (r->start < r->end && n->text_box_count) {
    rects = malloc((size_t)n->text_box_count * sizeof(*rects));
    if (!rects) {
      LeaveCriticalSection(&n->bridge->lock);
      return E_OUTOFMEMORY;
    }
    for (int i = 0; i < n->text_box_count; i++) {
      axw_text_box *box = &n->text_boxes[i];
      if (box->start >= r->end || box->end <= r->start) continue;
      if (count && rects[count - 1].top == box->rect.top &&
          rects[count - 1].bottom == box->rect.bottom &&
          rects[count - 1].right >= box->rect.left && rects[count - 1].left <= box->rect.right) {
        RECT *rect = &rects[count - 1];
        rect->left = min(rect->left, box->rect.left);
        rect->right = max(rect->right, box->rect.right);
      } else {
        rects[count++] = box->rect;
      }
    }
  }
  *out = SafeArrayCreateVector(VT_R8, 0, (ULONG)count * 4);
  if (*out) {
    LONG index = 0;
    for (int i = 0; i < count; i++) {
      double coords[4];
      client_rect_to_screen(n->bridge, &rects[i], &coords[0], &coords[1], &coords[2], &coords[3]);
      for (int j = 0; j < 4; j++, index++) SafeArrayPutElement(*out, &index, &coords[j]);
    }
  } else hr = E_OUTOFMEMORY;
  free(rects);
  LeaveCriticalSection(&n->bridge->lock);
  return hr;
}

static HRESULT STDMETHODCALLTYPE text_range_enclosing(ITextRangeProvider *iface,
                                                       IRawElementProviderSimple **out)
{
  axw_text_range *r = (axw_text_range *)iface;
  if (!out) return E_POINTER;
  *out = NULL;
  HRESULT hr = range_enter(r);
  if (FAILED(hr)) return hr;
  axw_addref(r->node);
  *out = &r->node->i_simple;
  LeaveCriticalSection(&r->node->bridge->lock);
  return S_OK;
}

static HRESULT STDMETHODCALLTYPE text_range_get_text(ITextRangeProvider *iface, int max_length,
                                                       BSTR *out)
{
  axw_text_range *r = (axw_text_range *)iface;
  if (!out) return E_POINTER;
  *out = NULL;
  if (max_length < -1) return E_INVALIDARG;
  HRESULT hr = range_enter(r);
  if (FAILED(hr)) return hr;
  int length = r->end - r->start;
  if (max_length >= 0 && max_length < length) {
    length = max_length;
    if (length > 0 && r->node->value_str[r->start + length - 1] >= 0xd800 &&
        r->node->value_str[r->start + length - 1] <= 0xdbff)
      length--;
  }
  *out = SysAllocStringLen(length ? r->node->value_str + r->start : L"", length);
  LeaveCriticalSection(&r->node->bridge->lock);
  return *out ? S_OK : E_OUTOFMEMORY;
}

static int move_position(const axw_node *n, enum TextUnit unit, int *position, int count,
                         BOOL stay_in_unit)
{
  int moved = 0, length = text_length(n);
  int forward = count > 0 && *position < length ? unit_start(n, unit, *position) : *position;
  while (count != 0) {
    int next;
    if (count > 0) {
      next = unit_next(n, unit, forward);
      if (stay_in_unit && next == length) break;
      forward = next;
    } else {
      next = previous_unit(n, unit, *position);
    }
    if (next == *position) break;
    *position = next;
    if (count > 0) { moved++; count--; }
    else { moved--; count++; }
  }
  return moved;
}

static HRESULT STDMETHODCALLTYPE text_range_move(ITextRangeProvider *iface, enum TextUnit unit,
                                                   int count, int *out)
{
  axw_text_range *r = (axw_text_range *)iface;
  if (!out) return E_POINTER;
  *out = 0;
  if (!valid_unit(unit)) return E_INVALIDARG;
  HRESULT hr = range_enter(r);
  if (FAILED(hr)) return hr;
  if (count) {
    unit = supported_unit(unit);
    BOOL degenerate = r->start == r->end;
    int position = degenerate ? r->start : unit_start(r->node, unit, r->start);
    *out = move_position(r->node, unit, &position, count, !degenerate);
    if (*out) {
      r->start = position;
      r->end = degenerate ? position : unit_next(r->node, unit, position);
    }
  }
  LeaveCriticalSection(&r->node->bridge->lock);
  return S_OK;
}

static HRESULT STDMETHODCALLTYPE text_range_move_endpoint(
    ITextRangeProvider *iface, enum TextPatternRangeEndpoint endpoint, enum TextUnit unit,
    int count, int *out)
{
  axw_text_range *r = (axw_text_range *)iface;
  if (!out) return E_POINTER;
  *out = 0;
  if (!valid_endpoint(endpoint) || !valid_unit(unit)) return E_INVALIDARG;
  HRESULT hr = range_enter(r);
  if (FAILED(hr)) return hr;
  if (count) {
    unit = supported_unit(unit);
    int position = endpoint == TextPatternRangeEndpoint_Start ? r->start : r->end;
    *out = move_position(r->node, unit, &position, count, FALSE);
    range_set_endpoint(r, endpoint, position);
  }
  LeaveCriticalSection(&r->node->bridge->lock);
  return S_OK;
}

static HRESULT STDMETHODCALLTYPE text_range_move_endpoint_to(
    ITextRangeProvider *iface, enum TextPatternRangeEndpoint endpoint,
    ITextRangeProvider *other, enum TextPatternRangeEndpoint target_endpoint)
{
  axw_text_range *r = (axw_text_range *)iface, *target = as_text_range(other);
  if (!valid_endpoint(endpoint) || !valid_endpoint(target_endpoint) ||
      !target || target->node != r->node) return E_INVALIDARG;
  HRESULT hr = range_enter(r);
  if (FAILED(hr)) return hr;
  if (target->revision != r->revision) hr = UIA_E_ELEMENTNOTAVAILABLE;
  else range_set_endpoint(r, endpoint,
    target_endpoint == TextPatternRangeEndpoint_Start ? target->start : target->end);
  LeaveCriticalSection(&r->node->bridge->lock);
  return hr;
}

static HRESULT STDMETHODCALLTYPE text_range_select(ITextRangeProvider *iface)
{
  axw_text_range *r = (axw_text_range *)iface;
  axw_node *n = r->node;
  HRESULT hr = range_enter(r);
  if (FAILED(hr)) return hr;
  if (!n->enabled || n->read_only) hr = UIA_E_ELEMENTNOTENABLED;
  else {
    int length = text_length(n);
    int bytes = length ? WideCharToMultiByte(CP_UTF8, 0, n->value_str, length, NULL, 0, NULL, NULL) : 0;
    char *source = bytes ? malloc((size_t)bytes) : NULL;
    if (length && !bytes) hr = E_FAIL;
    else if (bytes && !source) hr = E_OUTOFMEMORY;
    else {
      if (bytes) WideCharToMultiByte(CP_UTF8, 0, n->value_str, length, source, bytes, NULL, NULL);
      queue_action(n->bridge, (axw_action){.code = ACT_SET_SELECTION, .node_id = n->id,
        .text = source, .text_size = bytes, .location = r->start, .length = r->end - r->start,
        .text_revision = r->revision});
    }
  }
  LeaveCriticalSection(&n->bridge->lock);
  return hr;
}

static HRESULT STDMETHODCALLTYPE text_range_change_multiple(ITextRangeProvider *iface)
{
  axw_text_range *r = (axw_text_range *)iface;
  HRESULT hr = range_enter(r);
  if (FAILED(hr)) return hr;
  LeaveCriticalSection(&r->node->bridge->lock);
  return UIA_E_INVALIDOPERATION;
}

static HRESULT STDMETHODCALLTYPE text_range_scroll(ITextRangeProvider *iface, WINBOOL align_top)
{
  axw_text_range *r = (axw_text_range *)iface;
  (void)align_top;
  HRESULT hr = range_enter(r);
  if (FAILED(hr)) return hr;
  LeaveCriticalSection(&r->node->bridge->lock);
  /* The host exposes element scrolling through ScrollItem. It needs a
   * separate action to align a particular text range. */
  return E_NOTIMPL;
}

static HRESULT STDMETHODCALLTYPE text_range_children(ITextRangeProvider *iface, SAFEARRAY **out)
{
  axw_text_range *r = (axw_text_range *)iface;
  if (!out) return E_POINTER;
  *out = NULL;
  HRESULT hr = range_enter(r);
  if (FAILED(hr)) return hr;
  *out = SafeArrayCreateVector(VT_UNKNOWN, 0, 0);
  LeaveCriticalSection(&r->node->bridge->lock);
  return *out ? S_OK : E_OUTOFMEMORY;
}

static ITextRangeProviderVtbl g_text_range_vtbl = {
  text_range_qi, text_range_add_ref, text_range_release,
  text_range_clone, text_range_compare, text_range_compare_endpoints, text_range_expand,
  text_range_find_attribute, text_range_find_text, text_range_get_attribute, text_range_bounds,
  text_range_enclosing, text_range_get_text, text_range_move, text_range_move_endpoint,
  text_range_move_endpoint_to, text_range_select, text_range_change_multiple,
  text_range_change_multiple, text_range_scroll, text_range_children,
};

static HRESULT STDMETHODCALLTYPE text_selection(ITextProvider2 *iface, SAFEARRAY **out)
{
  axw_node *n = NODE_OF(iface, i_text);
  if (!out) return E_POINTER;
  *out = NULL;
  HRESULT hr = text_enter(n);
  if (FAILED(hr)) return hr;
  if (n->enabled && !n->read_only) {
    SAFEARRAY *ranges = SafeArrayCreateVector(VT_UNKNOWN, 0, 1);
    if (!ranges) hr = E_OUTOFMEMORY;
    else {
      hr = put_text_range(ranges, 0, n, min(n->text_anchor, n->text_caret),
                          max(n->text_anchor, n->text_caret));
      if (SUCCEEDED(hr)) *out = ranges;
      else SafeArrayDestroy(ranges);
    }
  }
  LeaveCriticalSection(&n->bridge->lock);
  return hr;
}

/* Join unpainted line separators between visible rows, but preserve gaps
 * in source text such as concealed markup or clipped columns. */
static BOOL visible_spans_touch(axw_node *n, int end, int next)
{
  for (int i = end; i < next; i++)
    if (n->value_str[i] != L'\n' && n->value_str[i] != L'\r') return FALSE;
  return TRUE;
}

static HRESULT STDMETHODCALLTYPE text_visible_ranges(ITextProvider2 *iface, SAFEARRAY **out)
{
  axw_node *n = NODE_OF(iface, i_text);
  if (!out) return E_POINTER;
  *out = NULL;
  HRESULT hr = text_enter(n);
  if (FAILED(hr)) return hr;
  typedef struct { int start, end; } span;
  span *spans = n->text_box_count ? malloc((size_t)n->text_box_count * sizeof(*spans)) : NULL;
  if (n->text_box_count && !spans) {
    LeaveCriticalSection(&n->bridge->lock);
    return E_OUTOFMEMORY;
  }
  int count = 0;
  for (int i = 0; i < n->text_box_count; i++) {
    axw_text_box *box = &n->text_boxes[i];
    if (box->start == box->end) continue;
    if (count && visible_spans_touch(n, spans[count - 1].end, box->start))
      spans[count - 1].end = max(spans[count - 1].end, box->end);
    else spans[count++] = (span){box->start, box->end};
  }
  if (!count && n->text_box_count && !text_length(n))
    spans[count++] = (span){0, 0};
  SAFEARRAY *ranges = SafeArrayCreateVector(VT_UNKNOWN, 0, count);
  if (!ranges) hr = E_OUTOFMEMORY;
  for (int i = 0; i < count && SUCCEEDED(hr); i++)
    hr = put_text_range(ranges, i, n, spans[i].start, spans[i].end);
  if (SUCCEEDED(hr)) *out = ranges;
  else if (ranges) SafeArrayDestroy(ranges);
  free(spans);
  LeaveCriticalSection(&n->bridge->lock);
  return hr;
}

static HRESULT STDMETHODCALLTYPE text_no_child(ITextProvider2 *iface,
                                                IRawElementProviderSimple *element,
                                                ITextRangeProvider **out)
{
  axw_node *n = NODE_OF(iface, i_text);
  (void)element;
  if (!out) return E_POINTER;
  *out = NULL;
  HRESULT hr = text_enter(n);
  if (FAILED(hr)) return hr;
  LeaveCriticalSection(&n->bridge->lock);
  return S_OK;
}

static HRESULT STDMETHODCALLTYPE text_from_point(ITextProvider2 *iface, struct UiaPoint point,
                                                  ITextRangeProvider **out)
{
  axw_node *n = NODE_OF(iface, i_text);
  if (!out) return E_POINTER;
  *out = NULL;
  HRESULT hr = text_enter(n);
  if (FAILED(hr)) return hr;
  POINT origin = {0, 0};
  ClientToScreen(n->bridge->hwnd, &origin);
  double x = point.x - origin.x, y = point.y - origin.y;
  double best = HUGE_VAL;
  double best_edge = HUGE_VAL;
  int position = n->text_caret;
  for (int i = 0; i < n->text_box_count; i++) {
    axw_text_box *box = &n->text_boxes[i];
    RECT rect = box->rect;
    double dy = y < rect.top ? rect.top - y : y > rect.bottom ? y - rect.bottom : 0;
    double dx = x < rect.left ? rect.left - x : x > rect.right ? x - rect.right : 0;
    double distance = dx * dx + dy * dy;
    double dl = fabs(x - rect.left), dr = fabs(x - rect.right);
    double edge = min(dl, dr);
    /* A containing box has zero distance. Use the insertion edges for
       ties (including overlapping boxes) and to choose the endpoint. */
    if (distance < best || (distance == best && edge < best_edge)) {
      best = distance;
      best_edge = edge;
      BOOL near_left = dl <= dr;
      position = near_left != box->rtl ? box->start : box->end;
    }
  }
  hr = new_text_range(n, position, position, out);
  LeaveCriticalSection(&n->bridge->lock);
  return hr;
}

static HRESULT STDMETHODCALLTYPE text_document_range(ITextProvider2 *iface, ITextRangeProvider **out)
{
  axw_node *n = NODE_OF(iface, i_text);
  if (!out) return E_POINTER;
  *out = NULL;
  HRESULT hr = text_enter(n);
  if (FAILED(hr)) return hr;
  hr = new_text_range(n, 0, text_length(n), out);
  LeaveCriticalSection(&n->bridge->lock);
  return hr;
}

static HRESULT STDMETHODCALLTYPE text_selection_kind(ITextProvider2 *iface,
                                                     enum SupportedTextSelection *out)
{
  axw_node *n = NODE_OF(iface, i_text);
  if (!out) return E_POINTER;
  *out = SupportedTextSelection_None;
  HRESULT hr = text_enter(n);
  if (FAILED(hr)) return hr;
  if (n->enabled && !n->read_only) *out = SupportedTextSelection_Single;
  LeaveCriticalSection(&n->bridge->lock);
  return S_OK;
}

static HRESULT STDMETHODCALLTYPE text_caret_range(ITextProvider2 *iface, WINBOOL *active,
                                                    ITextRangeProvider **out)
{
  axw_node *n = NODE_OF(iface, i_text);
  if (!active || !out) return E_POINTER;
  *active = FALSE;
  *out = NULL;
  HRESULT hr = text_enter(n);
  if (FAILED(hr)) return hr;
  *active = n->focused && GetForegroundWindow() == n->bridge->hwnd;
  hr = new_text_range(n, n->text_caret, n->text_caret, out);
  LeaveCriticalSection(&n->bridge->lock);
  return hr;
}

static ITextProvider2Vtbl g_text_vtbl = {
  i_text_QI, i_text_AddRef, i_text_Release,
  text_selection, text_visible_ranges, text_no_child, text_from_point,
  text_document_range, text_selection_kind, text_no_child, text_caret_range,
};
