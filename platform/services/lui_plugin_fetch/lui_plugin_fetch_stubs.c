/* HTTP transport for lui_plugin_fetch over libcurl or Windows WinHTTP.

   libcurl is resolved at runtime with dlopen/dlsym — the same pattern
   as the other native stubs — so this file links and runs on machines
   without curl development headers. The declarations needed are
   self-contained below; the easy interface is ABI-stable.

   The OCaml call carries a flat argument list and receives a flat
   5-tuple back (ok, status, error, raw_headers, body); all JSON
   semantics live on the OCaml side. */

#if defined(__APPLE__) || defined(__linux__)

#include <string.h>
#include <stdlib.h>
#include <dlfcn.h>
#include <pthread.h>

#include <caml/mlvalues.h>
#include <caml/alloc.h>
#include <caml/memory.h>
#include <caml/fail.h>
#include <caml/threads.h>

/* ---- Minimal libcurl declarations (no headers required) ---- */

typedef void CURL;
typedef int CURLcode;
struct curl_slist {
  char *data;
  struct curl_slist *next;
};

/* CURLOPT encoding: (type << 0) style constants, stable ABI. */
#define LUI_CURLOPT_WRITEDATA      10001
#define LUI_CURLOPT_URL            10002
#define LUI_CURLOPT_ERRORBUFFER    10010
#define LUI_CURLOPT_WRITEFUNCTION  20011
#define LUI_CURLOPT_USERAGENT      10018
#define LUI_CURLOPT_HTTPHEADER     10023
#define LUI_CURLOPT_HEADERDATA     10029
#define LUI_CURLOPT_HEADERFUNCTION 20079
#define LUI_CURLOPT_CUSTOMREQUEST  10036
#define LUI_CURLOPT_FOLLOWLOCATION 52
#define LUI_CURLOPT_POSTFIELDSIZE  60
#define LUI_CURLOPT_MAXREDIRS      68
#define LUI_CURLOPT_NOSIGNAL       99
#define LUI_CURLOPT_TIMEOUT_MS     155
#define LUI_CURLOPT_CONNECTTIMEOUT_MS 156
#define LUI_CURLOPT_COPYPOSTFIELDS 10165

/* CURLINFO_LONG | 2 */
#define LUI_CURLINFO_RESPONSE_CODE 0x200002

static CURL *(*p_curl_easy_init)(void) = 0;
static CURLcode (*p_curl_easy_setopt)(CURL *, int, ...) = 0;
static CURLcode (*p_curl_easy_perform)(CURL *) = 0;
static CURLcode (*p_curl_easy_getinfo)(CURL *, int, ...) = 0;
static const char *(*p_curl_easy_strerror)(CURLcode) = 0;
static void (*p_curl_easy_cleanup)(CURL *) = 0;
static struct curl_slist *(*p_curl_slist_append)(struct curl_slist *,
                                                const char *) = 0;
static void (*p_curl_slist_free_all)(struct curl_slist *) = 0;

static pthread_once_t curl_once = PTHREAD_ONCE_INIT;
static int curl_ready = 0;

static int sym(void *h, const char *name, void **out)
{
  *out = dlsym(h, name);
  return *out != 0;
}

static void curl_load_once(void)
{
  static const char *names[] = {
#if defined(__APPLE__)
    "libcurl.4.dylib", "libcurl.dylib", "/usr/lib/libcurl.dylib",
#else
    "libcurl.so.4", "libcurl.so",
#endif
    0
  };
  void *h = 0;
  for (int i = 0; names[i] && !h; i++)
    h = dlopen(names[i], RTLD_NOW | RTLD_LOCAL);
  if (!h) return;
  int ok = 1;
  ok &= sym(h, "curl_easy_init", (void **)&p_curl_easy_init);
  ok &= sym(h, "curl_easy_setopt", (void **)&p_curl_easy_setopt);
  ok &= sym(h, "curl_easy_perform", (void **)&p_curl_easy_perform);
  ok &= sym(h, "curl_easy_getinfo", (void **)&p_curl_easy_getinfo);
  ok &= sym(h, "curl_easy_strerror", (void **)&p_curl_easy_strerror);
  ok &= sym(h, "curl_easy_cleanup", (void **)&p_curl_easy_cleanup);
  ok &= sym(h, "curl_slist_append", (void **)&p_curl_slist_append);
  ok &= sym(h, "curl_slist_free_all", (void **)&p_curl_slist_free_all);
  curl_ready = ok;
}

static int curl_resolve(void)
{
  pthread_once(&curl_once, curl_load_once);
  return curl_ready;
}

CAMLprim value lui_fetch_available(value unit)
{
  CAMLparam1(unit);
  CAMLreturn(Val_bool(curl_resolve()));
}

/* ---- Response accumulators ---- */

/* Hard cap on response body / header accumulators (32 MiB). */
#define LUI_FETCH_MAX_BODY (32u * 1024u * 1024u)

struct buf {
  char *p;
  size_t len;
  size_t cap;
  size_t max; /* refuse to grow past this */
  int oom;
  int too_big;
};

static size_t buf_cb(char *ptr, size_t size, size_t nmemb, void *ud)
{
  struct buf *b = (struct buf *)ud;
  size_t n = size * nmemb;
  if (b->oom || b->too_big) return 0;
  if (b->max && b->len + n > b->max) {
    b->too_big = 1;
    return 0; /* aborts the transfer with CURLE_WRITE_ERROR */
  }
  if (b->len + n > b->cap) {
    size_t cap = b->cap ? b->cap : 8192;
    while (cap < b->len + n) cap *= 2;
    if (b->max && cap > b->max) cap = b->max;
    char *q = (char *)realloc(b->p, cap);
    if (!q) {
      b->oom = 1;
      return 0; /* aborts the transfer with CURLE_WRITE_ERROR */
    }
    b->p = q;
    b->cap = cap;
  }
  memcpy(b->p + b->len, ptr, n);
  b->len += n;
  return n;
}

static value take_buf(struct buf *b)
{
  value v = caml_alloc_initialized_string((mlsize_t)b->len, b->p ? b->p : "");
  free(b->p);
  b->p = 0;
  b->len = b->cap = 0;
  return v;
}

/* lui_fetch_perform url method headers body follow maxredirs timeout_ms
   -> (ok, status, error, raw_headers, body) */
static value perform_impl(value v_url, value v_method, value v_headers,
                          value v_body, value v_follow, value v_maxredirs,
                          value v_timeout)
{
  CAMLparam5(v_url, v_method, v_headers, v_body, v_follow);
  CAMLxparam2(v_maxredirs, v_timeout);
  CAMLlocal4(v_err, v_hraw, v_resp, v_body_out);

  if (!curl_resolve())
    caml_failwith("lui_plugin_fetch: libcurl not available");

  CURL *c = p_curl_easy_init();
  if (!c) caml_failwith("lui_plugin_fetch: curl_easy_init failed");

  char errbuf[256];
  errbuf[0] = '\0';
  struct buf body = {0, 0, 0, LUI_FETCH_MAX_BODY, 0, 0};
  struct buf heads = {0, 0, 0, LUI_FETCH_MAX_BODY, 0, 0};

  p_curl_easy_setopt(c, LUI_CURLOPT_ERRORBUFFER, errbuf);
  p_curl_easy_setopt(c, LUI_CURLOPT_URL, String_val(v_url));
  p_curl_easy_setopt(c, LUI_CURLOPT_CUSTOMREQUEST, String_val(v_method));
  p_curl_easy_setopt(c, LUI_CURLOPT_WRITEFUNCTION, buf_cb);
  p_curl_easy_setopt(c, LUI_CURLOPT_WRITEDATA, &body);
  p_curl_easy_setopt(c, LUI_CURLOPT_HEADERFUNCTION, buf_cb);
  p_curl_easy_setopt(c, LUI_CURLOPT_HEADERDATA, &heads);
  p_curl_easy_setopt(c, LUI_CURLOPT_NOSIGNAL, 1L);
  p_curl_easy_setopt(c, LUI_CURLOPT_USERAGENT, "lui-plugin-fetch/1");
  p_curl_easy_setopt(c, LUI_CURLOPT_FOLLOWLOCATION,
                     Long_val(v_follow) ? 1L : 0L);
  p_curl_easy_setopt(c, LUI_CURLOPT_MAXREDIRS, Long_val(v_maxredirs));
  long timeout_ms = Int64_val(v_timeout);
  if (timeout_ms > 0) {
    p_curl_easy_setopt(c, LUI_CURLOPT_TIMEOUT_MS, timeout_ms);
    p_curl_easy_setopt(c, LUI_CURLOPT_CONNECTTIMEOUT_MS, timeout_ms);
  }
  CURLcode rc = 0;
  mlsize_t blen = caml_string_length(v_body);
  if (blen > 0) {
    /* Set the byte length first so libcurl copies the entire binary body.
       The OCaml string can move once the runtime lock is released. */
    rc = p_curl_easy_setopt(c, LUI_CURLOPT_POSTFIELDSIZE, (long)blen);
    if (rc == 0)
      rc = p_curl_easy_setopt(c, LUI_CURLOPT_COPYPOSTFIELDS, String_val(v_body));
  }
  mlsize_t nh = Wosize_val(v_headers);
  struct curl_slist *hl = 0;
  for (mlsize_t i = 0; i < nh; i++)
    hl = p_curl_slist_append(hl, String_val(Field(v_headers, i)));
  if (hl) p_curl_easy_setopt(c, LUI_CURLOPT_HTTPHEADER, hl);

  if (rc == 0) {
    caml_release_runtime_system();
    rc = p_curl_easy_perform(c);
    caml_acquire_runtime_system();
  }

  long status = 0;
  p_curl_easy_getinfo(c, LUI_CURLINFO_RESPONSE_CODE, &status);
  p_curl_easy_cleanup(c);
  if (hl) p_curl_slist_free_all(hl);

  int ok = (rc == 0 && !body.oom && !heads.oom && !body.too_big && !heads.too_big);
  if (body.oom || heads.oom) {
    v_err = caml_copy_string("lui_plugin_fetch: out of memory");
  } else if (body.too_big || heads.too_big) {
    v_err = caml_copy_string("lui_plugin_fetch: response exceeds 32 MiB cap");
  } else if (rc != 0) {
    const char *m = errbuf[0] ? errbuf : p_curl_easy_strerror(rc);
    v_err = caml_copy_string(m);
  } else {
    v_err = caml_copy_string("");
  }
  v_hraw = take_buf(&heads);

  /* Body ownership moves into the tuple on success only.
     v_body_out is a CAMLlocal so the subsequent caml_alloc_tuple
     cannot leave it unrooted across a GC. */
  v_body_out = take_buf(&body);

  v_resp = caml_alloc_tuple(5);
  Store_field(v_resp, 0, Val_bool(ok));
  Store_field(v_resp, 1, Val_long(status));
  Store_field(v_resp, 2, v_err);
  Store_field(v_resp, 3, v_hraw);
  Store_field(v_resp, 4, v_body_out);
  CAMLreturn(v_resp);
}

CAMLprim value lui_fetch_perform(value v_url, value v_method,
                                 value v_headers, value v_body,
                                 value v_follow, value v_maxredirs,
                                 value v_timeout)
{
  return perform_impl(v_url, v_method, v_headers, v_body, v_follow,
                      v_maxredirs, v_timeout);
}

CAMLprim value lui_fetch_perform_bc(value *argv, int argn)
{
  (void)argn;
  return perform_impl(argv[0], argv[1], argv[2], argv[3], argv[4],
                      argv[5], argv[6]);
}

#elif defined(_WIN32)

#include <windows.h>
#include <winhttp.h>
#include <shlwapi.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

#include <caml/mlvalues.h>
#include <caml/alloc.h>
#include <caml/memory.h>
#include <caml/threads.h>

#define LUI_FETCH_MAX_BODY (32u * 1024u * 1024u)

/* Resolve the system DLLs from System32, independent of the host's cwd. */
#define HTTP_FUNCTIONS(X) \
  X(WinHttpOpen) X(WinHttpCrackUrl) X(WinHttpSetTimeouts) \
  X(WinHttpConnect) X(WinHttpOpenRequest) X(WinHttpSetOption) \
  X(WinHttpSendRequest) X(WinHttpReceiveResponse) X(WinHttpQueryHeaders) \
  X(WinHttpSetStatusCallback) X(WinHttpReadData) X(WinHttpCloseHandle)
#define DECLARE(name) static __typeof__(name) *p_##name;
HTTP_FUNCTIONS(DECLARE)
DECLARE(UrlCombineW)
#undef DECLARE

static INIT_ONCE fetch_init = INIT_ONCE_STATIC_INIT;
static BOOL fetch_ready;

static BOOL CALLBACK init_fetch(PINIT_ONCE once, PVOID parameter, PVOID *context)
{
  (void)once; (void)parameter; (void)context;
  HMODULE http = LoadLibraryExW(L"winhttp.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
  HMODULE url = LoadLibraryExW(L"shlwapi.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (http && url) {
    fetch_ready = TRUE;
#define LOAD(name) \
    p_##name = (__typeof__(name) *)(void *)GetProcAddress(http, #name); \
    fetch_ready = fetch_ready && p_##name != NULL;
    HTTP_FUNCTIONS(LOAD)
#undef LOAD
    p_UrlCombineW = (__typeof__(UrlCombineW) *)(void *)GetProcAddress(url, "UrlCombineW");
    fetch_ready = fetch_ready && p_UrlCombineW != NULL;
  }
  if (!fetch_ready) {
    if (url) FreeLibrary(url);
    if (http) FreeLibrary(http);
  }
  return TRUE;
}

static BOOL winhttp_available(void)
{
  return InitOnceExecuteOnce(&fetch_init, init_fetch, NULL, NULL) && fetch_ready;
}

CAMLprim value lui_fetch_available(value unit)
{
  (void)unit;
  return Val_bool(winhttp_available());
}

CAMLprim value lui_fetch_ticks_ms(value unit)
{
  (void)unit;
  return caml_copy_int64(GetTickCount64());
}

static WCHAR *wide_string(value str)
{
  const char *text = String_val(str);
  if (strlen(text) != caml_string_length(str)) return NULL;
  int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, -1, NULL, 0);
  if (!size) return NULL;
  WCHAR *wide = malloc((size_t)size * sizeof(*wide));
  if (wide && !MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, -1, wide, size)) {
    free(wide);
    wide = NULL;
  }
  return wide;
}

static char *utf8_string(const WCHAR *wide)
{
  int size = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, wide, -1, NULL, 0, NULL, NULL);
  if (!size) return NULL;
  char *text = malloc((size_t)size);
  if (text && !WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, wide, -1, text, size, NULL, NULL)) {
    free(text);
    text = NULL;
  }
  return text;
}

static BOOL crack_http_url(const WCHAR *url, URL_COMPONENTS *parts)
{
  parts->dwStructSize = sizeof(*parts);
  parts->dwHostNameLength = parts->dwUrlPathLength = parts->dwExtraInfoLength = (DWORD)-1;
  if (!p_WinHttpCrackUrl(url, 0, ICU_REJECT_USERPWD, parts)) return FALSE;
  if (!parts->dwHostNameLength ||
      (parts->nScheme != INTERNET_SCHEME_HTTP && parts->nScheme != INTERNET_SCHEME_HTTPS)) {
    SetLastError(ERROR_WINHTTP_UNRECOGNIZED_SCHEME);
    return FALSE;
  }
  return TRUE;
}

CAMLprim value lui_fetch_same_origin(value left_v, value right_v)
{
  if (!winhttp_available()) return Val_false;
  WCHAR *left_url = wide_string(left_v);
  WCHAR *right_url = wide_string(right_v);
  URL_COMPONENTS left = {0}, right = {0};
  BOOL match = left_url && right_url &&
      crack_http_url(left_url, &left) && crack_http_url(right_url, &right) &&
      left.nScheme == right.nScheme && left.nPort == right.nPort &&
      CompareStringOrdinal(left.lpszHostName, left.dwHostNameLength,
          right.lpszHostName, right.dwHostNameLength, TRUE) == CSTR_EQUAL;
  free(right_url);
  free(left_url);
  return Val_bool(match);
}

static WCHAR *wide_headers(value headers)
{
  size_t length = 0;
  WCHAR *result = NULL;
  for (mlsize_t i = 0; i < Wosize_val(headers); i++) {
    WCHAR *line = wide_string(Field(headers, i));
    if (!line || wcspbrk(line, L"\r\n")) {
      free(line);
      free(result);
      return NULL;
    }
    size_t line_length = wcslen(line);
    if (line_length >= LUI_FETCH_MAX_BODY - length - 2) {
      free(line);
      free(result);
      return NULL;
    }
    WCHAR *larger = realloc(result, (length + line_length + 3) * sizeof(*result));
    if (!larger) {
      free(line);
      free(result);
      return NULL;
    }
    result = larger;
    wmemcpy(result + length, line, line_length);
    free(line);
    length += line_length;
    wmemcpy(result + length, L"\r\n", 3);
    length += 2;
  }
  return result;
}

CAMLprim value lui_fetch_resolve_redirect(value base_v, value location_v)
{
  CAMLparam2(base_v, location_v);
  CAMLlocal1(text_v);
  if (!winhttp_available()) CAMLreturn(Val_none);
  WCHAR *base = wide_string(base_v);
  WCHAR *location = wide_string(location_v);
  DWORD length = 32768;
  WCHAR *combined = malloc(length * sizeof(*combined));
  char *text = NULL;
  if (base && location && combined &&
      SUCCEEDED(p_UrlCombineW(base, location, combined, &length, URL_DONT_ESCAPE_EXTRA_INFO)))
    text = utf8_string(combined);
  free(combined);
  free(location);
  free(base);
  if (!text) CAMLreturn(Val_none);
  text_v = caml_copy_string(text);
  free(text);
  CAMLreturn(caml_alloc_some(text_v));
}

struct win_response {
  DWORD status;
  char *headers;
  char *body;
  size_t length;
};

struct win_request {
  LONG references;
  HANDLE completed;
  char *body;
  WCHAR *headers;
  DWORD error;
  DWORD received;
  char buffer[16384];
};

static void release_request(struct win_request *state)
{
  if (InterlockedDecrement(&state->references) == 0) {
    if (state->completed) CloseHandle(state->completed);
    free(state->body);
    free(state->headers);
    free(state);
  }
}

static void CALLBACK request_status(HINTERNET handle, DWORD_PTR context,
    DWORD status, LPVOID information, DWORD size)
{
  (void)handle;
  struct win_request *state = (struct win_request *)context;
  if (!state) return;
  switch (status) {
    case WINHTTP_CALLBACK_STATUS_HANDLE_CLOSING:
      release_request(state);
      return;
    case WINHTTP_CALLBACK_STATUS_REQUEST_ERROR:
      state->error = ((WINHTTP_ASYNC_RESULT *)information)->dwError;
      break;
    case WINHTTP_CALLBACK_STATUS_READ_COMPLETE:
      state->received = size;
      break;
    case WINHTTP_CALLBACK_STATUS_SENDREQUEST_COMPLETE:
    case WINHTTP_CALLBACK_STATUS_HEADERS_AVAILABLE:
      break;
    default:
      return;
  }
  SetEvent(state->completed);
}

static DWORD wait_for_request(BOOL started, struct win_request *state, ULONGLONG deadline)
{
  if (!started) return GetLastError();
  for (;;) {
    DWORD delay = INFINITE;
    if (deadline) {
      ULONGLONG now = GetTickCount64();
      if (now >= deadline) return ERROR_WINHTTP_TIMEOUT;
      ULONGLONG remaining = deadline - now;
      delay = remaining >= INFINITE ? INFINITE - 1 : (DWORD)remaining;
    }
    DWORD result = WaitForSingleObject(state->completed, delay);
    if (result == WAIT_TIMEOUT) continue;
    if (result != WAIT_OBJECT_0) return GetLastError();
    if (deadline && GetTickCount64() >= deadline) return ERROR_WINHTTP_TIMEOUT;
    return state->error;
  }
}

static DWORD read_response(HINTERNET request, struct win_request *state,
                           ULONGLONG deadline, struct win_response *response)
{
  DWORD size = sizeof(response->status);
  if (!p_WinHttpQueryHeaders(request, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                            NULL, &response->status, &size, NULL)) return GetLastError();
  size = 0;
  if (p_WinHttpQueryHeaders(request, WINHTTP_QUERY_RAW_HEADERS_CRLF, NULL, NULL, &size, NULL))
    return ERROR_INVALID_DATA;
  if (GetLastError() != ERROR_INSUFFICIENT_BUFFER) return GetLastError();
  if (size > LUI_FETCH_MAX_BODY) return ERROR_FILE_TOO_LARGE;
  WCHAR *wide = malloc(size);
  if (!wide) return ERROR_OUTOFMEMORY;
  if (p_WinHttpQueryHeaders(request, WINHTTP_QUERY_RAW_HEADERS_CRLF, NULL, wide, &size, NULL))
    response->headers = utf8_string(wide);
  DWORD error = response->headers ? ERROR_SUCCESS : ERROR_INVALID_DATA;
  free(wide);
  if (error) return error;

  size_t capacity = 0;
  for (;;) {
    error = wait_for_request(p_WinHttpReadData(request, state->buffer,
          sizeof(state->buffer), NULL), state, deadline);
    if (error) return error;
    DWORD received = state->received;
    if (!received) return ERROR_SUCCESS;
    if (received > LUI_FETCH_MAX_BODY - response->length) return ERROR_FILE_TOO_LARGE;
    size_t needed = response->length + received;
    if (needed > capacity) {
      capacity = capacity ? capacity * 2 : 8192;
      if (capacity < needed) capacity = needed;
      if (capacity > LUI_FETCH_MAX_BODY) capacity = LUI_FETCH_MAX_BODY;
      char *larger = realloc(response->body, capacity);
      if (!larger) return ERROR_OUTOFMEMORY;
      response->body = larger;
    }
    memcpy(response->body + response->length, state->buffer, received);
    response->length += received;
  }
}

static DWORD winhttp_request(WCHAR *url, const WCHAR *method, WCHAR **headers,
                             char **body, DWORD length, ULONGLONG deadline,
                             struct win_response *response)
{
  if (deadline && GetTickCount64() >= deadline) return ERROR_WINHTTP_TIMEOUT;
  URL_COMPONENTS parts = {0};
  if (!crack_http_url(url, &parts)) return GetLastError();
  WCHAR *host = malloc(((size_t)parts.dwHostNameLength + 1) * sizeof(*host));
  WCHAR *path = malloc(((size_t)parts.dwUrlPathLength + parts.dwExtraInfoLength + 2) * sizeof(*path));
  HINTERNET session = NULL, connection = NULL, request = NULL;
  struct win_request *state = calloc(1, sizeof(*state));
  DWORD error = ERROR_OUTOFMEMORY;
  if (state) state->references = 1;
  if (!host || !path || !state) goto done;
  state->completed = CreateEventW(NULL, FALSE, FALSE, NULL);
  if (!state->completed) goto winhttp_error;
  wmemcpy(host, parts.lpszHostName, parts.dwHostNameLength);
  host[parts.dwHostNameLength] = L'\0';
  DWORD path_length = parts.dwUrlPathLength;
  if (path_length) wmemcpy(path, parts.lpszUrlPath, path_length);
  else path[path_length++] = L'/';
  if (parts.dwExtraInfoLength)
    wmemcpy(path + path_length, parts.lpszExtraInfo, parts.dwExtraInfoLength);
  path[path_length + parts.dwExtraInfoLength] = L'\0';
  WCHAR *fragment = wcschr(path, L'#');
  if (fragment) *fragment = L'\0';

  session = p_WinHttpOpen(L"lui-plugin-fetch/1", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY,
                          WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, WINHTTP_FLAG_ASYNC);
  if (!session || !p_WinHttpSetTimeouts(session, 0, 0, 0, 0))
    goto winhttp_error;
  connection = p_WinHttpConnect(session, host, parts.nPort, 0);
  if (!connection) goto winhttp_error;
  DWORD flags = parts.nScheme == INTERNET_SCHEME_HTTPS ? WINHTTP_FLAG_SECURE : 0;
  request = p_WinHttpOpenRequest(connection, method, path, NULL, WINHTTP_NO_REFERER,
                                WINHTTP_DEFAULT_ACCEPT_TYPES, flags);
  if (!request) goto winhttp_error;
  DWORD disabled = WINHTTP_DISABLE_REDIRECTS | WINHTTP_DISABLE_COOKIES;
  DWORD autologon = WINHTTP_AUTOLOGON_SECURITY_LEVEL_HIGH;
  DWORD_PTR context = (DWORD_PTR)state;
  DWORD notifications = WINHTTP_CALLBACK_FLAG_SENDREQUEST_COMPLETE |
      WINHTTP_CALLBACK_FLAG_HEADERS_AVAILABLE | WINHTTP_CALLBACK_FLAG_READ_COMPLETE |
      WINHTTP_CALLBACK_FLAG_REQUEST_ERROR | WINHTTP_CALLBACK_FLAG_HANDLES;
  if (!p_WinHttpSetOption(request, WINHTTP_OPTION_DISABLE_FEATURE, &disabled, sizeof(disabled)) ||
      !p_WinHttpSetOption(request, WINHTTP_OPTION_AUTOLOGON_POLICY, &autologon, sizeof(autologon)) ||
      !p_WinHttpSetOption(request, WINHTTP_OPTION_CONTEXT_VALUE, &context, sizeof(context)) ||
      p_WinHttpSetStatusCallback(request, request_status, notifications, 0) == WINHTTP_INVALID_STATUS_CALLBACK)
    goto winhttp_error;
  /* The closing callback owns the buffers until WinHTTP
     finishes cancellation or completes the request normally. */
  InterlockedIncrement(&state->references);
  state->body = *body;
  state->headers = *headers;
  *body = NULL;
  *headers = NULL;
  if (deadline && GetTickCount64() >= deadline) {
    error = ERROR_WINHTTP_TIMEOUT;
    goto done;
  }
  error = wait_for_request(p_WinHttpSendRequest(request, state->headers, state->headers ? (DWORD)-1 : 0,
        state->body, length, length, context), state, deadline);
  if (!error)
    error = wait_for_request(p_WinHttpReceiveResponse(request, NULL), state, deadline);
  if (!error) error = read_response(request, state, deadline, response);
  goto done;

winhttp_error:
  error = GetLastError();
done:
  if (request) p_WinHttpCloseHandle(request);
  if (connection) p_WinHttpCloseHandle(connection);
  if (session) p_WinHttpCloseHandle(session);
  if (state) release_request(state);
  free(path);
  free(host);
  return error;
}

CAMLprim value lui_fetch_perform(value url_v, value method_v, value headers_v,
                                 value body_v, value follow_v, value maxredirs_v,
                                 value timeout_v)
{
  CAMLparam5(url_v, method_v, headers_v, body_v, follow_v);
  CAMLxparam2(maxredirs_v, timeout_v);
  CAMLlocal4(error_v, raw_v, received_v, result_v);
  /* The OCaml caller checks each redirect before opening the next request. */
  WCHAR *url = wide_string(url_v);
  WCHAR *method = wide_string(method_v);
  WCHAR *headers = wide_headers(headers_v);
  size_t length = caml_string_length(body_v);
  char *body = length && length <= MAXDWORD ? malloc(length) : NULL;
  if (body) memcpy(body, String_val(body_v), length);
  ULONGLONG deadline = (ULONGLONG)Int64_val(timeout_v);
  struct win_response response = {0};
  DWORD error = ERROR_INVALID_PARAMETER;
  if (url && method && (headers || Wosize_val(headers_v) == 0)
      && (body || length == 0) && winhttp_available()) {
    caml_enter_blocking_section();
    error = winhttp_request(url, method, &headers, &body, (DWORD)length, deadline, &response);
    caml_leave_blocking_section();
  }
  free(body);
  free(headers);
  free(method);
  free(url);

  char message[128] = "";
  if (error == ERROR_FILE_TOO_LARGE)
    strcpy(message, "lui_plugin_fetch: response exceeds 32 MiB cap");
  else if (error == ERROR_WINHTTP_TIMEOUT)
    strcpy(message, "lui_plugin_fetch: request timed out");
  else if (error)
    snprintf(message, sizeof(message), "lui_plugin_fetch: Windows HTTP error %lu", (unsigned long)error);
  error_v = caml_copy_string(message);
  raw_v = caml_copy_string(response.headers ? response.headers : "");
  free(response.headers);
  received_v = caml_alloc_initialized_string(error ? 0 : response.length,
                                             response.body ? response.body : "");
  free(response.body);
  result_v = caml_alloc_tuple(5);
  Store_field(result_v, 0, Val_bool(error == ERROR_SUCCESS));
  Store_field(result_v, 1, Val_long(response.status));
  Store_field(result_v, 2, error_v);
  Store_field(result_v, 3, raw_v);
  Store_field(result_v, 4, received_v);
  CAMLreturn(result_v);
}

CAMLprim value lui_fetch_perform_bc(value *argv, int argn)
{
  (void)argn;
  return lui_fetch_perform(argv[0], argv[1], argv[2], argv[3], argv[4], argv[5], argv[6]);
}

#else

#include <caml/mlvalues.h>
#include <caml/fail.h>
#include <caml/alloc.h>

static value fetch_fail(void)
{
  caml_failwith("lui_plugin_fetch: not supported on this platform");
  return Val_unit;
}

CAMLprim value lui_fetch_available(value a)
{
  (void)a;
  return Val_bool(0);
}

CAMLprim value lui_fetch_perform(value a, value b, value c, value d,
                                 value e, value f, value g)
{
  (void)a; (void)b; (void)c; (void)d; (void)e; (void)f; (void)g;
  return fetch_fail();
}

CAMLprim value lui_fetch_perform_bc(value *argv, int argn)
{
  (void)argv; (void)argn;
  return fetch_fail();
}

#endif

#if !defined(_WIN32)
CAMLprim value lui_fetch_ticks_ms(value unit)
{
  (void)unit;
  return caml_copy_int64(0);
}

CAMLprim value lui_fetch_same_origin(value left_v, value right_v)
{
  (void)left_v; (void)right_v;
  return Val_false;
}

CAMLprim value lui_fetch_resolve_redirect(value base_v, value location_v)
{
  (void)base_v; (void)location_v;
  return Val_none;
}
#endif
