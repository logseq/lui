/* Desktop shell transport for lui_shell_linux on Linux.

   The OCaml side owns all semantics; this file only carries values to
   and from the platform. Platform libraries are resolved at runtime
   with dlopen/dlsym so the stub links and runs without dev headers:

     libdbus-1                session bus — notifications, the launcher
                              entry, org.freedesktop.portal.OpenURI,
                              org.freedesktop.Application open-url
     libglib-2.0/libgobject   main-context iteration, signal connect
     libgio-2.0               g_app_info_launch_default_for_uri fallback
     libgdk-3/libgtk-3        clipboard, file dialogs, tray menus
     libayatana-appindicator3 StatusNotifier status items
     (libappindicator3)       (older name, tried second)

   Probing is lazy and cached: lui_shx_probe returns a capability
   bitmask — 1 session bus connected, 2 GTK bound with a display, 4
   indicator library bound. Anything a capability does not cover
   degrades to false/NULL/-1 instead of failing.

   Shell events queue (kind, iarg, sarg) triples and lui_shx_pump drains
   them; the OCaml side translates and dispatches. GTK callbacks and the
   D-Bus object vtable run on the calling thread. The file dialog can also
   invoke the caller's cancellation predicate from its nested GTK loop. */

#if defined(__linux__)

#include <string.h>
#include <stdlib.h>
#include <stdio.h>
#include <stdint.h>
#include <limits.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <poll.h>
#include <time.h>
#include <dlfcn.h>
#include <dirent.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>

#include <caml/mlvalues.h>
#include <caml/alloc.h>
#include <caml/memory.h>
#include <caml/fail.h>
#include <caml/custom.h>
#include <caml/callback.h>
#include <caml/misc.h>
#include <caml/threads.h>

/* ---- Minimal libdbus declarations (no headers required) ---- */

typedef struct DBusConnection DBusConnection;
typedef struct DBusMessage DBusMessage;
typedef struct DBusMessageIter DBusMessageIter;

typedef struct {
  const char *name;
  const char *message;
  unsigned int dummy1 : 1;
  unsigned int dummy2 : 1;
  unsigned int dummy3 : 1;
  unsigned int dummy4 : 1;
  unsigned int dummy5 : 1;
  unsigned int padding1 : 1;
  void *padding2;
} DBusError;

struct DBusMessageIter {
  void *dummy1;
  void *dummy2;
  unsigned int dummy3;
  int dummy4;
  int dummy5;
  int dummy6;
  int dummy7;
  int dummy8;
  int dummy9;
  int dummy10;
  int dummy11;
  int pad1;
  int pad2;
  void *pad3;
};

#define DBUS_TYPE_INVALID      0
#define DBUS_TYPE_BOOLEAN      ((int) 'b')
#define DBUS_TYPE_INT32        ((int) 'i')
#define DBUS_TYPE_UINT32       ((int) 'u')
#define DBUS_TYPE_DOUBLE       ((int) 'd')
#define DBUS_TYPE_STRING       ((int) 's')
#define DBUS_TYPE_OBJECT_PATH  ((int) 'o')
#define DBUS_TYPE_SIGNATURE    ((int) 'g')
#define DBUS_TYPE_ARRAY        ((int) 'a')
#define DBUS_TYPE_VARIANT      ((int) 'v')
#define DBUS_TYPE_STRUCT       ((int) 'r')
#define DBUS_TYPE_DICT_ENTRY   ((int) 'e')
#define DBUS_TYPE_UNIX_FD      ((int) 'h')

#define DBUS_MESSAGE_TYPE_METHOD_CALL   1
#define DBUS_MESSAGE_TYPE_METHOD_RETURN 2
#define DBUS_MESSAGE_TYPE_ERROR         3
#define DBUS_MESSAGE_TYPE_SIGNAL        4

#define DBUS_HANDLER_RESULT_HANDLED         0
#define DBUS_HANDLER_RESULT_NOT_YET_HANDLED 1
#define DBUS_HANDLER_RESULT_NEED_MEMORY     2

#define DBUS_DISPATCH_DATA_REMAINS          0

typedef int dbus_bool_t;
typedef unsigned int dbus_uint32_t;
typedef int dbus_int32_t;
typedef unsigned char dbus_bool_wire_t;

typedef int (*DBusObjectPathMessageFunction)(DBusConnection *,
                                             DBusMessage *, void *);
typedef void (*DBusObjectPathUnregisterFunction)(DBusConnection *,
                                                 void *);

typedef struct {
  DBusObjectPathUnregisterFunction unregister_function;
  DBusObjectPathMessageFunction message_function;
  void (*internal_pad1)(void *);
  void (*internal_pad2)(void *);
  void (*internal_pad3)(void *);
  void (*internal_pad4)(void *);
  void *pad1;
  void *pad2;
  void *pad3;
  void *pad4;
} DBusObjectPathVTable;

static DBusConnection *(*p_dbus_connection_open)(const char *,
                                                 DBusError *) = 0;
static dbus_bool_t (*p_dbus_bus_register)(DBusConnection *,
                                          DBusError *) = 0;
static DBusConnection *(*p_dbus_connection_ref)(DBusConnection *) = 0;
static void (*p_dbus_connection_unref)(DBusConnection *) = 0;
static void (*p_dbus_connection_set_exit_on_disconnect)(DBusConnection *,
                                                      dbus_bool_t) = 0;
static dbus_bool_t (*p_dbus_connection_send)(DBusConnection *,
                                             DBusMessage *,
                                             dbus_uint32_t *) = 0;
static dbus_bool_t (*p_dbus_connection_add_filter)(
    DBusConnection *, DBusObjectPathMessageFunction, void *, void (*)(void *)) = 0;
static void (*p_dbus_connection_remove_filter)(
    DBusConnection *, DBusObjectPathMessageFunction, void *) = 0;
static dbus_bool_t (*p_dbus_message_has_path)(DBusMessage *, const char *) = 0;
static dbus_bool_t (*p_dbus_message_is_method_call)(
    DBusMessage *, const char *, const char *) = 0;
static const char *(*p_dbus_message_get_sender)(DBusMessage *) = 0;
static const char *(*p_dbus_message_get_path)(DBusMessage *) = 0;
static void (*p_dbus_connection_flush)(DBusConnection *) = 0;
static dbus_bool_t (*p_dbus_connection_read_write)(
    DBusConnection *, int) = 0;
static int (*p_dbus_connection_dispatch)(DBusConnection *) = 0;
static dbus_bool_t (*p_dbus_connection_get_is_connected)(
    DBusConnection *) = 0;
static const char *(*p_dbus_bus_get_unique_name)(
    DBusConnection *) = 0;
static DBusMessage *(*p_dbus_connection_send_with_reply_and_block)(
    DBusConnection *, DBusMessage *, int, DBusError *) = 0;
static dbus_bool_t (*p_dbus_connection_get_unix_fd)(
    DBusConnection *, int *) = 0;
static dbus_bool_t (*p_dbus_connection_can_send_type)(
    DBusConnection *, int) = 0;
static dbus_bool_t (*p_dbus_connection_register_object_path)(
    DBusConnection *, const char *, const DBusObjectPathVTable *,
    void *) = 0;
static void (*p_dbus_connection_unregister_object_path)(
    DBusConnection *, const char *) = 0;
static dbus_bool_t (*p_dbus_bus_add_match)(DBusConnection *,
                                           const char *, DBusError *) = 0;
static dbus_uint32_t (*p_dbus_bus_request_name)(DBusConnection *,
                                                const char *,
                                                unsigned int,
                                                DBusError *) = 0;
static DBusMessage *(*p_dbus_message_new_method_call)(const char *,
                                                    const char *,
                                                    const char *,
                                                    const char *) = 0;
static DBusMessage *(*p_dbus_message_new_signal)(const char *,
                                               const char *,
                                               const char *) = 0;
static DBusMessage *(*p_dbus_message_new_method_return)(
    DBusMessage *) = 0;
static void (*p_dbus_message_unref)(DBusMessage *) = 0;
static int (*p_dbus_message_get_type)(DBusMessage *) = 0;
static const char *(*p_dbus_message_get_interface)(DBusMessage *) = 0;
static const char *(*p_dbus_message_get_member)(DBusMessage *) = 0;
static dbus_bool_t (*p_dbus_message_iter_init)(DBusMessage *,
                                             DBusMessageIter *) = 0;
static int (*p_dbus_message_iter_get_arg_type)(
    DBusMessageIter *) = 0;
static void (*p_dbus_message_iter_get_basic)(DBusMessageIter *,
                                             void *) = 0;
static dbus_bool_t (*p_dbus_message_iter_next)(DBusMessageIter *) = 0;
static void (*p_dbus_message_iter_recurse)(DBusMessageIter *,
                                           DBusMessageIter *) = 0;
static void (*p_dbus_message_iter_init_append)(DBusMessage *,
                                              DBusMessageIter *) = 0;
static dbus_bool_t (*p_dbus_message_iter_append_basic)(
    DBusMessageIter *, int, const void *) = 0;
static dbus_bool_t (*p_dbus_message_iter_open_container)(
    DBusMessageIter *, int, const char *, DBusMessageIter *) = 0;
static dbus_bool_t (*p_dbus_message_iter_close_container)(
    DBusMessageIter *, DBusMessageIter *) = 0;
static void (*p_dbus_error_init)(DBusError *) = 0;
static void (*p_dbus_error_free)(DBusError *) = 0;
static dbus_bool_t (*p_dbus_error_is_set)(const DBusError *) = 0;

/* ---- Minimal glib/gobject/gio declarations ---- */

typedef struct _GSList { void *data; struct _GSList *next; } GSList;
typedef struct { int domain; int code; char *message; } GError;

static void (*p_g_free)(void *) = 0;
static int (*p_g_utf8_validate)(const char *, intptr_t, const char **) = 0;
static void (*p_g_slist_free)(GSList *) = 0;
static int (*p_g_main_context_iteration)(void *, int) = 0;
static unsigned int (*p_g_timeout_add)(unsigned int, int (*)(void *),
                                       void *) = 0;
static int (*p_g_source_remove)(unsigned int) = 0;
static void (*p_g_object_unref)(void *) = 0;
static void *(*p_g_object_ref)(void *) = 0;
static void *(*p_g_object_ref_sink)(void *) = 0;
static unsigned long (*p_g_signal_connect_data)(void *, const char *,
                                                void *, void *, void *,
                                                int) = 0;
typedef struct _GValue GValue;
typedef struct _GSignalInvocationHint GSignalInvocationHint;
typedef int (*GSignalEmissionHook)(GSignalInvocationHint *, unsigned int,
                                   const GValue *, void *);
static unsigned int (*p_g_signal_lookup)(const char *, size_t) = 0;
static unsigned long (*p_g_signal_add_emission_hook)(
    unsigned int, unsigned int, GSignalEmissionHook, void *, void (*)(void *)) = 0;
static void (*p_g_signal_remove_emission_hook)(unsigned int, unsigned long) = 0;
static void *(*p_g_value_get_object)(const GValue *) = 0;
static int (*p_g_type_check_instance_is_a)(void *, size_t) = 0;
static void (*p_g_error_free)(GError *) = 0;
static int (*p_g_app_info_launch_default_for_uri)(const char *, void *,
                                                  GError **) = 0;

/* ---- Minimal gtk/gdk declarations ---- */

typedef struct {
  char *target;
  unsigned int flags;
  unsigned int info;
} GtkTargetEntry;

static int (*p_gtk_init_check)(int *, char ***) = 0;
static int (*p_atk_bridge_adaptor_init)(int *, char ***) = 0;
static void (*p_atk_bridge_adaptor_cleanup)(void) = 0;
static void (*p_spi_atk_add_client)(const char *) = 0;
static DBusConnection *(*p_atspi_get_a11y_bus)(void) = 0;
static size_t (*p_gtk_widget_get_type)(void) = 0;
static size_t (*p_gtk_file_chooser_dialog_get_type)(void) = 0;
static size_t (*p_gtk_message_dialog_get_type)(void) = 0;
static void *(*p_gtk_window_get_transient_for)(void *) = 0;
static void (*p_gtk_widget_hide)(void *) = 0;
static void *(*p_gdk_atom_intern)(const char *, int) = 0;
static void *(*p_gtk_clipboard_get)(void *) = 0;
static int (*p_gtk_clipboard_set_with_data)(void *, const GtkTargetEntry *,
    unsigned int, void (*)(void *, void *, unsigned int, void *),
    void (*)(void *, void *), void *) = 0;
static void (*p_gtk_clipboard_set_can_store)(void *, const GtkTargetEntry *,
                                            int) = 0;
static int (*p_gtk_selection_data_set_text)(void *, const char *, int) = 0;
static void *(*p_gtk_selection_data_get_target)(void *) = 0;
static void (*p_gtk_selection_data_set)(void *, void *, int,
                                        const void *, int) = 0;
static const void *(*p_gtk_selection_data_get_data)(void *) = 0;
static int (*p_gtk_selection_data_get_length)(void *) = 0;
static void (*p_gtk_selection_data_free)(void *) = 0;
static void *(*p_gtk_clipboard_wait_for_contents)(void *, void *) = 0;
static int (*p_gtk_clipboard_wait_is_target_available)(void *, void *) = 0;
static void *(*p_gtk_target_list_new)(const GtkTargetEntry *, unsigned int) = 0;
static void (*p_gtk_target_list_add_text_targets)(void *, unsigned int) = 0;
static GtkTargetEntry *(*p_gtk_target_table_new_from_list)(void *, int *) = 0;
static void (*p_gtk_target_list_unref)(void *) = 0;
static void (*p_gtk_target_table_free)(GtkTargetEntry *, int) = 0;
static char *(*p_gtk_clipboard_wait_for_text)(void *) = 0;
static void (*p_gtk_clipboard_clear)(void *) = 0;
static void (*p_gtk_clipboard_store)(void *) = 0;
static void *(*p_gtk_file_chooser_native_new)(const char *, void *,
                                              int, const char *,
                                              const char *) = 0;
static int (*p_gtk_native_dialog_run)(void *) = 0;
static void (*p_gtk_native_dialog_show)(void *) = 0;
static void (*p_gtk_native_dialog_hide)(void *) = 0;
static void (*p_gtk_native_dialog_destroy)(void *) = 0;
static void (*p_gtk_file_chooser_set_select_multiple)(void *, int) = 0;
static void (*p_gtk_file_chooser_set_current_name)(void *,
                                                   const char *) = 0;
static void (*p_gtk_file_chooser_set_do_overwrite_confirmation)(void *,
                                                                int) = 0;
static void (*p_gtk_file_chooser_add_filter)(void *, void *) = 0;
static char *(*p_gtk_file_chooser_get_filename)(void *) = 0;
static GSList *(*p_gtk_file_chooser_get_filenames)(void *) = 0;
static void *(*p_gtk_file_filter_new)(void) = 0;
static void (*p_gtk_file_filter_set_name)(void *, const char *) = 0;
static void (*p_gtk_file_filter_add_pattern)(void *, const char *) = 0;
static void *(*p_gtk_menu_new)(void) = 0;
static void *(*p_gtk_menu_item_new_with_label)(const char *) = 0;
static void *(*p_gtk_check_menu_item_new_with_label)(const char *) = 0;
static void *(*p_gtk_separator_menu_item_new)(void) = 0;
static void (*p_gtk_menu_item_set_submenu)(void *, void *) = 0;
static void (*p_gtk_menu_shell_append)(void *, void *) = 0;
static void (*p_gtk_widget_set_sensitive)(void *, int) = 0;
static void (*p_gtk_check_menu_item_set_active)(void *, int) = 0;
static void (*p_gtk_widget_show_all)(void *) = 0;

/* ---- Minimal appindicator declarations ---- */

static void *(*p_app_indicator_new)(const char *, const char *,
                                    int) = 0;
static void (*p_app_indicator_set_status)(void *, int) = 0;
static void (*p_app_indicator_set_menu)(void *, void *) = 0;
static void (*p_app_indicator_set_icon_full)(void *, const char *,
                                             const char *) = 0;
static void (*p_app_indicator_set_icon_theme_path)(void *,
                                                   const char *) = 0;
static void (*p_app_indicator_set_title)(void *, const char *) = 0;
static void (*p_app_indicator_set_label)(void *, const char *,
                                         const char *) = 0;
static void (*p_app_indicator_set_secondary_activate_target)(void *,
                                                             void *) = 0;

/* ---- dlopen plumbing ---- */

static int sym(void *h, const char *name, void **out)
{
  *out = dlsym(h, name);
  return *out != 0;
}

static int cap_bits = 0;   /* 1 session bus, 2 gui, 4 indicator lib */
static int did_probe = 0;
static DBusConnection *session = 0;
static int gtk_ready = 0;
static int gtk_a11y_dialogs_only = 0;
static int clip_watch = 0;
static long clip_generation = 0;
static char openurl_path[256];

/* ---- Event queue: (kind, iarg, sarg) drained by lui_shx_pump ---- */

#define EV_NOTIFY_INVOKED 0
#define EV_NOTIFY_CLOSED  1
#define EV_OPEN_URL       2
#define EV_MENU_SELECT    3
#define EV_STATUS_CLICK   4
#define EV_OPEN_DIALOG_RESULT 5

#define EV_MAX 256

typedef struct {
  int kind;
  int iarg;
  char *sarg;
} ev_t;

static ev_t ev_queue[EV_MAX];
static int ev_head = 0, ev_len = 0;

typedef struct pending_ev {
  ev_t event;
  struct pending_ev *next;
} pending_ev_t;

static pending_ev_t *ev_pending_head = 0, *ev_pending_tail = 0;
static int ev_pending_len = 0;

static int ev_move_pending(ev_t *e)
{
  pending_ev_t *pending = (pending_ev_t *) malloc(sizeof(*pending));
  if (pending == 0) return 0;
  pending->event = *e;
  pending->next = 0;
  if (ev_pending_tail != 0)
    ev_pending_tail->next = pending;
  else
    ev_pending_head = pending;
  ev_pending_tail = pending;
  ev_pending_len++;
  e->sarg = 0;
  return 1;
}

static void ev_push(int kind, int iarg, const char *sarg)
{
  ev_t *e;
  if (ev_len == EV_MAX) {
    ev_t *oldest = &ev_queue[ev_head];
    if (oldest->kind == EV_OPEN_DIALOG_RESULT) {
      if (!ev_move_pending(oldest)) return;
    } else {
      /* Queue full: drop the oldest so newer events still land. */
      free(oldest->sarg);
    }
    oldest->sarg = 0;
    ev_head = (ev_head + 1) % EV_MAX;
    ev_len--;
  }
  e = &ev_queue[(ev_head + ev_len) % EV_MAX];
  e->kind = kind;
  e->iarg = iarg;
  e->sarg = sarg != NULL ? strdup(sarg) : NULL;
  ev_len++;
}

/* ---- D-Bus helpers ---- */

/* Append a {sv} dictionary entry (key -> variant-of-basic) to an
   array iterator opened on a{sv}. */
static void dict_add_sv(DBusMessageIter *arr, const char *key, int ty,
                        const void *val)
{
  DBusMessageIter ent, var;
  p_dbus_message_iter_open_container(arr, DBUS_TYPE_DICT_ENTRY, 0,
                                     &ent);
  p_dbus_message_iter_append_basic(&ent, DBUS_TYPE_STRING, &key);
  {
    char sig[2] = { (char) ty, 0 };
    p_dbus_message_iter_open_container(&ent, DBUS_TYPE_VARIANT, sig,
                                       &var);
    p_dbus_message_iter_append_basic(&var, ty, val);
    p_dbus_message_iter_close_container(&ent, &var);
  }
  p_dbus_message_iter_close_container(arr, &ent);
}

/* A blocking call that returns the reply message or NULL. */
static DBusMessage *bus_call_timeout(DBusMessage *call, int timeout_ms,
                                     DBusError *err)
{
  DBusMessage *rep;
  if (session == 0 || call == 0) return 0;
  p_dbus_error_init(err);
  caml_release_runtime_system();
  rep = p_dbus_connection_send_with_reply_and_block(session, call,
                                                    timeout_ms, err);
  caml_acquire_runtime_system();
  p_dbus_message_unref(call);
  return rep;
}

static DBusMessage *bus_call(DBusMessage *call, DBusError *err)
{
  return bus_call_timeout(call, 3000, err);
}

/* org.freedesktop.Application handler: Open forwards every URI to the
   open-url event; Activate/ActivateAction just answer. Runs inside
   read_write_dispatch on the calling thread. */
static int lui_app_path_call(DBusConnection *conn, DBusMessage *msg,
                             void *data)
{
  const char *member = p_dbus_message_get_member(msg);
  DBusMessage *reply;
  (void) data;
  if (member != 0 && strcmp(member, "Open") == 0) {
    DBusMessageIter it, sub;
    if (p_dbus_message_iter_init(msg, &it)
        && p_dbus_message_iter_get_arg_type(&it) == DBUS_TYPE_ARRAY) {
      p_dbus_message_iter_recurse(&it, &sub);
      do {
        if (p_dbus_message_iter_get_arg_type(&sub)
            == DBUS_TYPE_STRING) {
          const char *uri = "";
          p_dbus_message_iter_get_basic(&sub, &uri);
          ev_push(EV_OPEN_URL, 0, uri);
        }
      } while (p_dbus_message_iter_next(&sub));
    }
    reply = p_dbus_message_new_method_return(msg);
    if (reply != 0) {
      p_dbus_connection_send(conn, reply, 0);
      p_dbus_message_unref(reply);
      p_dbus_connection_flush(conn);
    }
    return DBUS_HANDLER_RESULT_HANDLED;
  }
  if (member != 0 && (strcmp(member, "Activate") == 0
                      || strcmp(member, "ActivateAction") == 0)) {
    reply = p_dbus_message_new_method_return(msg);
    if (reply != 0) {
      p_dbus_connection_send(conn, reply, 0);
      p_dbus_message_unref(reply);
      p_dbus_connection_flush(conn);
    }
    return DBUS_HANDLER_RESULT_HANDLED;
  }
  return DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
}

static DBusObjectPathVTable lui_app_vtable = {
  0, lui_app_path_call, 0, 0, 0, 0, 0, 0, 0, 0
};

/* ---- OpenURI portal pending request tracking ---- */

#define OPENURI_PENDING_MAX         64
#define PORTAL_OPEN_URI_TIMEOUT_MS  1500
#define PORTAL_OPEN_URI_GRACE_MS    150

enum {
  OPENURI_STATE_PENDING = 0,
  OPENURI_STATE_SUCCEEDED = 1,
  OPENURI_STATE_CANCELLED = 2,
  OPENURI_STATE_FAILED = 3,
  OPENURI_STATE_DEFERRED_FALLBACK = 4
};

enum {
  OPENURI_CALL_FALLBACK = 0,
  OPENURI_CALL_OK = 1,
  OPENURI_CALL_CANCELLED = 2
};

typedef struct {
  int in_use;
  int state;
  int is_sync_wait;
  unsigned long seq;
  char *expected_path;
  char *actual_path;
  char *sender;
  char *url;
} openuri_req_t;

static openuri_req_t openuri_pending[OPENURI_PENDING_MAX];
static unsigned long openuri_seq = 0;
static int openuri_matches_ready = 0;
static int session_filter_installed = 0;

static void openuri_req_clear(openuri_req_t *r)
{
  if (r == 0) return;
  free(r->expected_path);
  free(r->actual_path);
  free(r->sender);
  free(r->url);
  memset(r, 0, sizeof(*r));
}

static openuri_req_t *openuri_req_alloc(const char *expected_path,
                                        const char *url,
                                        unsigned long seq)
{
  openuri_req_t *slot = 0;
  int i;
  for (i = 0; i < OPENURI_PENDING_MAX; i++) {
    if (!openuri_pending[i].in_use) {
      slot = &openuri_pending[i];
      break;
    }
  }
  if (slot == 0) {
    /* Evict the oldest async-tracked entry if the table saturates. */
    for (i = 0; i < OPENURI_PENDING_MAX; i++) {
      if (openuri_pending[i].in_use && !openuri_pending[i].is_sync_wait
          && (slot == 0 || openuri_pending[i].seq < slot->seq))
        slot = &openuri_pending[i];
    }
    if (slot == 0) return 0;
    openuri_req_clear(slot);
  }
  slot->in_use = 1;
  slot->state = OPENURI_STATE_PENDING;
  slot->is_sync_wait = 1;
  slot->seq = seq;
  slot->expected_path = strdup(expected_path);
  slot->url = strdup(url);
  if (slot->expected_path == 0 || slot->url == 0) {
    openuri_req_clear(slot);
    return 0;
  }
  return slot;
}

static int openuri_path_matches(const openuri_req_t *r, const char *path)
{
  if (path == 0) return 0;
  if (r->actual_path != 0) return strcmp(r->actual_path, path) == 0;
  return r->expected_path != 0 && strcmp(r->expected_path, path) == 0;
}

static int openuri_on_response(const char *path, const char *msg_sender,
                               dbus_uint32_t code)
{
  int i;
  for (i = 0; i < OPENURI_PENDING_MAX; i++) {
    openuri_req_t *r = &openuri_pending[i];
    if (!r->in_use || r->state != OPENURI_STATE_PENDING) continue;
    if (!openuri_path_matches(r, path)) continue;
    if (r->sender != 0
        && (msg_sender == 0 || strcmp(r->sender, msg_sender) != 0))
      continue;
    if (code == 0) {
      if (r->is_sync_wait) r->state = OPENURI_STATE_SUCCEEDED;
      else openuri_req_clear(r);
    } else if (code == 1) {
      if (r->is_sync_wait) r->state = OPENURI_STATE_CANCELLED;
      else openuri_req_clear(r);
    } else {
      if (r->is_sync_wait) r->state = OPENURI_STATE_FAILED;
      else r->state = OPENURI_STATE_DEFERRED_FALLBACK;
    }
    return 1;
  }
  return 0;
}

static void openuri_on_owner_lost(const char *old_owner)
{
  int i;
  if (old_owner == 0 || old_owner[0] == 0) return;
  for (i = 0; i < OPENURI_PENDING_MAX; i++) {
    openuri_req_t *r = &openuri_pending[i];
    if (!r->in_use || r->state != OPENURI_STATE_PENDING) continue;
    if (r->sender == 0 || strcmp(r->sender, old_owner) != 0) continue;
    if (r->is_sync_wait) r->state = OPENURI_STATE_FAILED;
    else r->state = OPENURI_STATE_DEFERRED_FALLBACK;
  }
}

static void openuri_on_disconnected(void)
{
  int i;
  openuri_matches_ready = 0;
  for (i = 0; i < OPENURI_PENDING_MAX; i++) {
    openuri_req_t *r = &openuri_pending[i];
    if (!r->in_use || r->state != OPENURI_STATE_PENDING) continue;
    if (r->is_sync_wait) r->state = OPENURI_STATE_FAILED;
    else r->state = OPENURI_STATE_DEFERRED_FALLBACK;
  }
}

static int openuri_has_deferred_fallbacks(void)
{
  int i;
  for (i = 0; i < OPENURI_PENDING_MAX; i++) {
    if (openuri_pending[i].in_use
        && openuri_pending[i].state == OPENURI_STATE_DEFERRED_FALLBACK)
      return 1;
  }
  return 0;
}

static void session_dispatch_all(void)
{
  if (session == 0) return;
  while (p_dbus_connection_dispatch(session) == DBUS_DISPATCH_DATA_REMAINS) {
  }
}

/* Session-bus signal filter: captures Notifications signals,
   org.freedesktop.portal.Request.Response for pending OpenURI calls,
   portal owner loss, and bus disconnect. Unmatched messages pass
   through to other filters and registered object paths. */
static int session_bus_filter(DBusConnection *conn, DBusMessage *msg,
                              void *data)
{
  const char *iface, *member;
  (void) conn; (void) data;
  if (p_dbus_message_get_type(msg) != DBUS_MESSAGE_TYPE_SIGNAL)
    return DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
  iface = p_dbus_message_get_interface(msg);
  member = p_dbus_message_get_member(msg);
  if (iface == 0 || member == 0)
    return DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
  if (strcmp(iface, "org.freedesktop.Notifications") == 0) {
    DBusMessageIter it;
    dbus_uint32_t id = 0;
    if (p_dbus_message_iter_init(msg, &it)
        && p_dbus_message_iter_get_arg_type(&it) == DBUS_TYPE_UINT32)
      p_dbus_message_iter_get_basic(&it, &id);
    if (strcmp(member, "ActionInvoked") == 0) {
      ev_push(EV_NOTIFY_INVOKED, (int) id, "");
      return DBUS_HANDLER_RESULT_HANDLED;
    }
    if (strcmp(member, "NotificationClosed") == 0) {
      ev_push(EV_NOTIFY_CLOSED, (int) id, "");
      return DBUS_HANDLER_RESULT_HANDLED;
    }
    return DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
  }
  if (strcmp(iface, "org.freedesktop.portal.Request") == 0
      && strcmp(member, "Response") == 0) {
    DBusMessageIter it;
    dbus_uint32_t code = 2;
    const char *path = p_dbus_message_get_path(msg);
    const char *sender = p_dbus_message_get_sender(msg);
    if (p_dbus_message_iter_init(msg, &it)
        && p_dbus_message_iter_get_arg_type(&it) == DBUS_TYPE_UINT32)
      p_dbus_message_iter_get_basic(&it, &code);
    if (openuri_on_response(path, sender, code))
      return DBUS_HANDLER_RESULT_HANDLED;
    return DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
  }
  if (strcmp(iface, "org.freedesktop.DBus") == 0
      && strcmp(member, "NameOwnerChanged") == 0) {
    const char *sender = p_dbus_message_get_sender(msg);
    if (sender != 0 && strcmp(sender, "org.freedesktop.DBus") == 0) {
      DBusMessageIter it;
      const char *name = 0, *old_owner = 0, *new_owner = 0;
      if (p_dbus_message_iter_init(msg, &it)
          && p_dbus_message_iter_get_arg_type(&it) == DBUS_TYPE_STRING) {
        p_dbus_message_iter_get_basic(&it, &name);
        if (p_dbus_message_iter_next(&it)
            && p_dbus_message_iter_get_arg_type(&it) == DBUS_TYPE_STRING) {
          p_dbus_message_iter_get_basic(&it, &old_owner);
          if (p_dbus_message_iter_next(&it)
              && p_dbus_message_iter_get_arg_type(&it) == DBUS_TYPE_STRING) {
            p_dbus_message_iter_get_basic(&it, &new_owner);
            if (name != 0
                && strcmp(name, "org.freedesktop.portal.Desktop") == 0
                && old_owner != 0 && old_owner[0] != 0
                && (new_owner == 0 || strcmp(old_owner, new_owner) != 0))
              openuri_on_owner_lost(old_owner);
          }
        }
      }
    }
    return DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
  }
  if (strcmp(iface, "org.freedesktop.DBus.Local") == 0
      && strcmp(member, "Disconnected") == 0) {
    openuri_on_disconnected();
    return DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
  }
  return DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
}

/* ---- GTK helpers ---- */

static void on_clip_owner_change(void *board, void *event, void *data)
{
  (void) board; (void) event; (void) data;
  clip_generation++;
}

static void on_menu_activate(void *item, void *data)
{
  (void) item;
  ev_push(EV_MENU_SELECT, (int) (intptr_t) data, "");
}

static void on_status_click(void *item, void *data)
{
  (void) item;
  ev_push(EV_STATUS_CLICK, (int) (intptr_t) data, "");
}

static void *clip_board(void)
{
  static void *atom = 0;
  void *board;
  if (!gtk_ready) return 0;
  if (atom == 0) atom = p_gdk_atom_intern("CLIPBOARD", 0);
  board = p_gtk_clipboard_get(atom);
  if (board != 0 && !clip_watch) {
    clip_watch = 1;
    p_g_signal_connect_data(board, "owner-change",
                            (void *) on_clip_owner_change, 0, 0, 0);
  }
  return board;
}

/* Rows from the OCaml side: (depth, kind, label, id, enabled, checked)
   with kind 0 item, 1 separator, 2 submenu; a submenu's children
   follow it at depth+1. Returns a GtkMenu the caller sinks. */
static void *lui_menu_build(value rows)
{
  void *root = p_gtk_menu_new();
  void *stack[32];
  int top = 0;
  mlsize_t n = Wosize_val(rows);
  mlsize_t i;
  stack[0] = root;
  for (i = 0; i < n; i++) {
    value row = Field(rows, i);
    int depth = Int_val(Field(row, 0));
    int kind = Int_val(Field(row, 1));
    int ident = Int_val(Field(row, 3));
    int enabled = Int_val(Field(row, 4));
    int checked = Int_val(Field(row, 5));
    void *parent;
    if (depth < 0 || depth >= 31) continue;
    while (top > depth) top--;
    if (top != depth) continue;
    parent = stack[top];
    if (kind == 1) {
      p_gtk_menu_shell_append(parent,
                              p_gtk_separator_menu_item_new());
    } else if (kind == 2) {
      char *label = caml_stat_strdup(String_val(Field(row, 2)));
      void *sub = p_gtk_menu_new();
      void *mi = p_gtk_menu_item_new_with_label(label);
      caml_stat_free(label);
      p_gtk_widget_set_sensitive(mi, enabled);
      p_gtk_menu_item_set_submenu(mi, sub);
      p_gtk_menu_shell_append(parent, mi);
      stack[++top] = sub;
    } else {
      char *label = caml_stat_strdup(String_val(Field(row, 2)));
      void *mi = checked
        ? p_gtk_check_menu_item_new_with_label(label)
        : p_gtk_menu_item_new_with_label(label);
      caml_stat_free(label);
      p_gtk_widget_set_sensitive(mi, enabled);
      if (checked) p_gtk_check_menu_item_set_active(mi, 1);
      p_g_signal_connect_data(mi, "activate",
                              (void *) on_menu_activate,
                              (void *) (intptr_t) ident, 0, 0);
      p_gtk_menu_shell_append(parent, mi);
    }
  }
  return root;
}

/* ---- Status item custom block ---- */

typedef struct {
  void *ind;          /* AppIndicator*, NULL when inert */
  void *menu;         /* GtkMenu* (our ref) or NULL */
  void *click_item;   /* GtkMenuItem* for secondary activate */
  int tag;
} si_t;

#define Lui_si_val(v) (*(si_t **)Data_custom_val(v))

static void si_drop_menu(si_t *s)
{
  if (s == 0) return;
  if (s->menu != 0) {
    p_g_object_unref(s->menu);
    s->menu = 0;
  }
  if (s->click_item != 0) {
    p_g_object_unref(s->click_item);
    s->click_item = 0;
  }
}

static void lui_si_finalize(value v)
{
  si_t *s = Lui_si_val(v);
  if (s == 0) return;
  if (s->ind != 0 && gtk_ready) {
    p_app_indicator_set_status(s->ind, 0); /* PASSIVE */
    p_g_object_unref(s->ind);
  }
  si_drop_menu(s);
  free(s);
  Lui_si_val(v) = 0;
}

static struct custom_operations lui_si_ops = {
  "lui_shell_linux.status_item",
  lui_si_finalize,
  custom_compare_default,
  custom_hash_default,
  custom_serialize_default,
  custom_deserialize_default,
  custom_compare_ext_default,
  custom_fixed_length_default
};

/* Per-app icon dir the theme-path lookups read from. */
static const char *icon_dir(void)
{
  static char dir[512];
  const char *base;
  if (dir[0] != 0) return dir;
  base = getenv("XDG_CACHE_HOME");
  if (base == 0 || base[0] == 0) {
    const char *home = getenv("HOME");
    if (home == 0) home = "/tmp";
    snprintf(dir, sizeof(dir), "%s/.cache", home);
  } else {
    snprintf(dir, sizeof(dir), "%s", base);
  }
  mkdir(dir, 0755);
  {
    char sub[600];
    snprintf(sub, sizeof(sub), "%s/lui-icons-%d", dir,
             (int) getpid());
    memcpy(dir, sub, strlen(sub) + 1);
  }
  mkdir(dir, 0755);
  return dir;
}

/* ---- Probe ---- */

static int probe_dbus(void)
{
  void *h = dlopen("libdbus-1.so.3", RTLD_NOW | RTLD_GLOBAL);
  int ok = 1;
  if (h == 0) return 0;
  ok &= sym(h, "dbus_connection_open",
            (void **) &p_dbus_connection_open);
  ok &= sym(h, "dbus_bus_register", (void **) &p_dbus_bus_register);
  ok &= sym(h, "dbus_connection_unref",
            (void **) &p_dbus_connection_unref);
  ok &= sym(h, "dbus_connection_set_exit_on_disconnect",
            (void **) &p_dbus_connection_set_exit_on_disconnect);
  ok &= sym(h, "dbus_connection_send",
            (void **) &p_dbus_connection_send);
  ok &= sym(h, "dbus_connection_add_filter",
            (void **) &p_dbus_connection_add_filter);
  ok &= sym(h, "dbus_connection_remove_filter",
            (void **) &p_dbus_connection_remove_filter);
  ok &= sym(h, "dbus_message_get_sender",
            (void **) &p_dbus_message_get_sender);
  ok &= sym(h, "dbus_message_get_path",
            (void **) &p_dbus_message_get_path);
  if (gtk_a11y_dialogs_only) {
    sym(h, "dbus_connection_ref", (void **) &p_dbus_connection_ref);
    sym(h, "dbus_message_has_path", (void **) &p_dbus_message_has_path);
    sym(h, "dbus_message_is_method_call", (void **) &p_dbus_message_is_method_call);
  }
  ok &= sym(h, "dbus_connection_flush",
            (void **) &p_dbus_connection_flush);
  ok &= sym(h, "dbus_connection_read_write",
            (void **) &p_dbus_connection_read_write);
  ok &= sym(h, "dbus_connection_dispatch",
            (void **) &p_dbus_connection_dispatch);
  ok &= sym(h, "dbus_connection_get_is_connected",
            (void **) &p_dbus_connection_get_is_connected);
  ok &= sym(h, "dbus_bus_get_unique_name",
            (void **) &p_dbus_bus_get_unique_name);
  ok &= sym(h, "dbus_connection_send_with_reply_and_block",
            (void **) &p_dbus_connection_send_with_reply_and_block);
  ok &= sym(h, "dbus_connection_get_unix_fd",
            (void **) &p_dbus_connection_get_unix_fd);
  sym(h, "dbus_connection_can_send_type",
      (void **) &p_dbus_connection_can_send_type);
  ok &= sym(h, "dbus_connection_register_object_path",
            (void **) &p_dbus_connection_register_object_path);
  ok &= sym(h, "dbus_connection_unregister_object_path",
            (void **) &p_dbus_connection_unregister_object_path);
  ok &= sym(h, "dbus_bus_add_match",
            (void **) &p_dbus_bus_add_match);
  ok &= sym(h, "dbus_bus_request_name",
            (void **) &p_dbus_bus_request_name);
  ok &= sym(h, "dbus_message_new_method_call",
            (void **) &p_dbus_message_new_method_call);
  ok &= sym(h, "dbus_message_new_signal",
            (void **) &p_dbus_message_new_signal);
  ok &= sym(h, "dbus_message_new_method_return",
            (void **) &p_dbus_message_new_method_return);
  ok &= sym(h, "dbus_message_unref", (void **) &p_dbus_message_unref);
  ok &= sym(h, "dbus_message_get_type",
            (void **) &p_dbus_message_get_type);
  ok &= sym(h, "dbus_message_get_interface",
            (void **) &p_dbus_message_get_interface);
  ok &= sym(h, "dbus_message_get_member",
            (void **) &p_dbus_message_get_member);
  ok &= sym(h, "dbus_message_iter_init",
            (void **) &p_dbus_message_iter_init);
  ok &= sym(h, "dbus_message_iter_get_arg_type",
            (void **) &p_dbus_message_iter_get_arg_type);
  ok &= sym(h, "dbus_message_iter_get_basic",
            (void **) &p_dbus_message_iter_get_basic);
  ok &= sym(h, "dbus_message_iter_next",
            (void **) &p_dbus_message_iter_next);
  ok &= sym(h, "dbus_message_iter_recurse",
            (void **) &p_dbus_message_iter_recurse);
  ok &= sym(h, "dbus_message_iter_init_append",
            (void **) &p_dbus_message_iter_init_append);
  ok &= sym(h, "dbus_message_iter_append_basic",
            (void **) &p_dbus_message_iter_append_basic);
  ok &= sym(h, "dbus_message_iter_open_container",
            (void **) &p_dbus_message_iter_open_container);
  ok &= sym(h, "dbus_message_iter_close_container",
            (void **) &p_dbus_message_iter_close_container);
  ok &= sym(h, "dbus_error_init", (void **) &p_dbus_error_init);
  ok &= sym(h, "dbus_error_free", (void **) &p_dbus_error_free);
  ok &= sym(h, "dbus_error_is_set", (void **) &p_dbus_error_is_set);
  return ok;
}

static int probe_glib(void)
{
  void *h;
  int ok = 1;
  h = dlopen("libglib-2.0.so.0", RTLD_NOW | RTLD_GLOBAL);
  if (h == 0) return 0;
  ok &= sym(h, "g_free", (void **) &p_g_free);
  ok &= sym(h, "g_utf8_validate", (void **) &p_g_utf8_validate);
  ok &= sym(h, "g_slist_free", (void **) &p_g_slist_free);
  ok &= sym(h, "g_main_context_iteration",
            (void **) &p_g_main_context_iteration);
  ok &= sym(h, "g_timeout_add", (void **) &p_g_timeout_add);
  ok &= sym(h, "g_source_remove", (void **) &p_g_source_remove);
  ok &= sym(h, "g_error_free", (void **) &p_g_error_free);
  if (!ok) return 0;
  h = dlopen("libgobject-2.0.so.0", RTLD_NOW | RTLD_GLOBAL);
  if (h == 0) return 0;
  ok &= sym(h, "g_object_unref", (void **) &p_g_object_unref);
  ok &= sym(h, "g_object_ref", (void **) &p_g_object_ref);
  ok &= sym(h, "g_object_ref_sink", (void **) &p_g_object_ref_sink);
  ok &= sym(h, "g_signal_connect_data",
            (void **) &p_g_signal_connect_data);
  ok &= sym(h, "g_signal_lookup", (void **) &p_g_signal_lookup);
  ok &= sym(h, "g_signal_add_emission_hook",
            (void **) &p_g_signal_add_emission_hook);
  ok &= sym(h, "g_signal_remove_emission_hook",
            (void **) &p_g_signal_remove_emission_hook);
  ok &= sym(h, "g_value_get_object", (void **) &p_g_value_get_object);
  ok &= sym(h, "g_type_check_instance_is_a", (void **) &p_g_type_check_instance_is_a);
  if (!ok) return 0;
  h = dlopen("libgio-2.0.so.0", RTLD_NOW | RTLD_GLOBAL);
  if (h != 0)
    sym(h, "g_app_info_launch_default_for_uri",
        (void **) &p_g_app_info_launch_default_for_uri);
  return 1;
}

static int probe_gtk(void)
{
  void *h;
  int ok = 1;
  h = dlopen("libgdk-3.so.0", RTLD_NOW | RTLD_GLOBAL);
  if (h == 0) return 0;
  ok &= sym(h, "gdk_atom_intern", (void **) &p_gdk_atom_intern);
  h = dlopen("libgtk-3.so.0", RTLD_NOW | RTLD_GLOBAL);
  if (h == 0) return 0;
  if (gtk_a11y_dialogs_only) {
    /* Use the adaptor already loaded by GTK, if this build has one. */
    sym(h, "atk_bridge_adaptor_init", (void **) &p_atk_bridge_adaptor_init);
    sym(h, "atk_bridge_adaptor_cleanup", (void **) &p_atk_bridge_adaptor_cleanup);
    sym(h, "spi_atk_add_client", (void **) &p_spi_atk_add_client);
    sym(h, "atspi_get_a11y_bus", (void **) &p_atspi_get_a11y_bus);
  }
  ok &= sym(h, "gtk_widget_get_type", (void **) &p_gtk_widget_get_type);
  ok &= sym(h, "gtk_file_chooser_dialog_get_type",
            (void **) &p_gtk_file_chooser_dialog_get_type);
  ok &= sym(h, "gtk_message_dialog_get_type",
            (void **) &p_gtk_message_dialog_get_type);
  ok &= sym(h, "gtk_window_get_transient_for",
            (void **) &p_gtk_window_get_transient_for);
  ok &= sym(h, "gtk_widget_hide", (void **) &p_gtk_widget_hide);
  ok &= sym(h, "gtk_init_check", (void **) &p_gtk_init_check);
  ok &= sym(h, "gtk_clipboard_get", (void **) &p_gtk_clipboard_get);
  ok &= sym(h, "gtk_clipboard_set_with_data",
            (void **) &p_gtk_clipboard_set_with_data);
  ok &= sym(h, "gtk_clipboard_set_can_store",
            (void **) &p_gtk_clipboard_set_can_store);
  ok &= sym(h, "gtk_selection_data_set_text",
            (void **) &p_gtk_selection_data_set_text);
  ok &= sym(h, "gtk_selection_data_get_target",
            (void **) &p_gtk_selection_data_get_target);
  ok &= sym(h, "gtk_selection_data_set",
            (void **) &p_gtk_selection_data_set);
  ok &= sym(h, "gtk_selection_data_get_data",
            (void **) &p_gtk_selection_data_get_data);
  ok &= sym(h, "gtk_selection_data_get_length",
            (void **) &p_gtk_selection_data_get_length);
  ok &= sym(h, "gtk_selection_data_free",
            (void **) &p_gtk_selection_data_free);
  ok &= sym(h, "gtk_clipboard_wait_for_contents",
            (void **) &p_gtk_clipboard_wait_for_contents);
  ok &= sym(h, "gtk_clipboard_wait_is_target_available",
            (void **) &p_gtk_clipboard_wait_is_target_available);
  ok &= sym(h, "gtk_target_list_new", (void **) &p_gtk_target_list_new);
  ok &= sym(h, "gtk_target_list_add_text_targets",
            (void **) &p_gtk_target_list_add_text_targets);
  ok &= sym(h, "gtk_target_table_new_from_list",
            (void **) &p_gtk_target_table_new_from_list);
  ok &= sym(h, "gtk_target_list_unref", (void **) &p_gtk_target_list_unref);
  ok &= sym(h, "gtk_target_table_free", (void **) &p_gtk_target_table_free);
  ok &= sym(h, "gtk_clipboard_wait_for_text",
            (void **) &p_gtk_clipboard_wait_for_text);
  ok &= sym(h, "gtk_clipboard_clear",
            (void **) &p_gtk_clipboard_clear);
  ok &= sym(h, "gtk_clipboard_store",
            (void **) &p_gtk_clipboard_store);
  ok &= sym(h, "gtk_file_chooser_native_new",
            (void **) &p_gtk_file_chooser_native_new);
  ok &= sym(h, "gtk_native_dialog_run",
            (void **) &p_gtk_native_dialog_run);
  ok &= sym(h, "gtk_native_dialog_show",
            (void **) &p_gtk_native_dialog_show);
  ok &= sym(h, "gtk_native_dialog_hide",
            (void **) &p_gtk_native_dialog_hide);
  ok &= sym(h, "gtk_native_dialog_destroy",
            (void **) &p_gtk_native_dialog_destroy);
  ok &= sym(h, "gtk_file_chooser_set_select_multiple",
            (void **) &p_gtk_file_chooser_set_select_multiple);
  ok &= sym(h, "gtk_file_chooser_set_current_name",
            (void **) &p_gtk_file_chooser_set_current_name);
  ok &= sym(h, "gtk_file_chooser_set_do_overwrite_confirmation",
            (void **) &p_gtk_file_chooser_set_do_overwrite_confirmation);
  ok &= sym(h, "gtk_file_chooser_add_filter",
            (void **) &p_gtk_file_chooser_add_filter);
  ok &= sym(h, "gtk_file_chooser_get_filename",
            (void **) &p_gtk_file_chooser_get_filename);
  ok &= sym(h, "gtk_file_chooser_get_filenames",
            (void **) &p_gtk_file_chooser_get_filenames);
  ok &= sym(h, "gtk_file_filter_new",
            (void **) &p_gtk_file_filter_new);
  ok &= sym(h, "gtk_file_filter_set_name",
            (void **) &p_gtk_file_filter_set_name);
  ok &= sym(h, "gtk_file_filter_add_pattern",
            (void **) &p_gtk_file_filter_add_pattern);
  ok &= sym(h, "gtk_menu_new", (void **) &p_gtk_menu_new);
  ok &= sym(h, "gtk_menu_item_new_with_label",
            (void **) &p_gtk_menu_item_new_with_label);
  ok &= sym(h, "gtk_check_menu_item_new_with_label",
            (void **) &p_gtk_check_menu_item_new_with_label);
  ok &= sym(h, "gtk_separator_menu_item_new",
            (void **) &p_gtk_separator_menu_item_new);
  ok &= sym(h, "gtk_menu_item_set_submenu",
            (void **) &p_gtk_menu_item_set_submenu);
  ok &= sym(h, "gtk_menu_shell_append",
            (void **) &p_gtk_menu_shell_append);
  ok &= sym(h, "gtk_widget_set_sensitive",
            (void **) &p_gtk_widget_set_sensitive);
  ok &= sym(h, "gtk_check_menu_item_set_active",
            (void **) &p_gtk_check_menu_item_set_active);
  ok &= sym(h, "gtk_widget_show_all",
            (void **) &p_gtk_widget_show_all);
  return ok;
}

static int probe_indicator(void)
{
  void *h = dlopen("libayatana-appindicator3.so.1",
                   RTLD_NOW | RTLD_GLOBAL);
  int ok = 1;
  if (h == 0)
    h = dlopen("libappindicator3.so.1", RTLD_NOW | RTLD_GLOBAL);
  if (h == 0) return 0;
  ok &= sym(h, "app_indicator_new", (void **) &p_app_indicator_new);
  ok &= sym(h, "app_indicator_set_status",
            (void **) &p_app_indicator_set_status);
  ok &= sym(h, "app_indicator_set_menu",
            (void **) &p_app_indicator_set_menu);
  ok &= sym(h, "app_indicator_set_icon_full",
            (void **) &p_app_indicator_set_icon_full);
  ok &= sym(h, "app_indicator_set_icon_theme_path",
            (void **) &p_app_indicator_set_icon_theme_path);
  ok &= sym(h, "app_indicator_set_title",
            (void **) &p_app_indicator_set_title);
  ok &= sym(h, "app_indicator_set_label",
            (void **) &p_app_indicator_set_label);
  ok &= sym(h, "app_indicator_set_secondary_activate_target",
            (void **) &p_app_indicator_set_secondary_activate_target);
  return ok;
}

static void do_probe(const char *bus_addr)
{
  if (did_probe) return;
  did_probe = 1;
  if (probe_dbus()) {
    DBusError err;
    p_dbus_error_init(&err);
    if (bus_addr != 0 && bus_addr[0] != 0) {
      session = p_dbus_connection_open(bus_addr, &err);
      if (session != 0 && !p_dbus_error_is_set(&err)
          && p_dbus_bus_register(session, &err)
          && !p_dbus_error_is_set(&err)) {
        p_dbus_connection_set_exit_on_disconnect(session, 0);
        session_filter_installed =
          p_dbus_connection_add_filter(session, session_bus_filter, 0, 0)
            ? 1
            : 0;
        cap_bits |= 1;
        /* One rule covers the whole Notifications interface. */
        p_dbus_bus_add_match(
            session,
            "type='signal',sender='org.freedesktop.Notifications'",
            &err);
      } else {
        if (session != 0) {
          p_dbus_connection_unref(session);
          session = 0;
        }
      }
    }
    if (p_dbus_error_is_set(&err)) p_dbus_error_free(&err);
  }
  if (probe_glib() && probe_gtk() && p_gtk_init_check(0, 0)) {
    gtk_ready = 1;
    cap_bits |= 2;
    if (p_atk_bridge_adaptor_init && p_atk_bridge_adaptor_cleanup)
      p_atk_bridge_adaptor_cleanup();
  }
  if (probe_indicator()) cap_bits |= 4;
}

CAMLprim value lui_shx_probe(value vaddr)
{
  CAMLparam1(vaddr);
  do_probe(String_val(vaddr));
  CAMLreturn(Val_int(cap_bits));
}

CAMLprim value lui_shx_scope_gtk_accessibility_to_dialogs(value unit)
{
  CAMLparam1(unit);
  if (did_probe) CAMLreturn(Val_false);
  gtk_a11y_dialogs_only = 1;
  CAMLreturn(Val_true);
}

CAMLprim value lui_shx_gui(value unit)
{
  CAMLparam1(unit);
  CAMLreturn(Val_bool(gtk_ready));
}

CAMLprim value lui_shx_indicator(value unit)
{
  CAMLparam1(unit);
  CAMLreturn(Val_bool((cap_bits & 4) != 0));
}

/* ---- Launcher entry (dock badge / attention) ---- */

CAMLprim value lui_shx_launcher(value vpath, value vapp, value vcount,
                                value vvis, value vurgent)
{
  CAMLparam5(vpath, vapp, vcount, vvis, vurgent);
  int ok = 0;
  if (session != 0) {
    DBusMessage *sig =
      p_dbus_message_new_signal(String_val(vpath),
                                "com.canonical.Unity.LauncherEntry",
                                "Update");
    if (sig != 0) {
      DBusMessageIter it, arr;
      const char *app = String_val(vapp);
      dbus_int32_t count = Int_val(vcount);
      dbus_int32_t cv = Bool_val(vvis) ? 1 : 0;
      dbus_int32_t ur = Bool_val(vurgent) ? 1 : 0;
      int ready = 0;
      p_dbus_message_iter_init_append(sig, &it);
      if (p_dbus_message_iter_append_basic(&it, DBUS_TYPE_STRING,
                                           &app)
          && p_dbus_message_iter_open_container(&it, DBUS_TYPE_ARRAY,
                                                "{sv}", &arr)) {
        dict_add_sv(&arr, "count", 'x', &count);
        dict_add_sv(&arr, "count-visible", 'b', &cv);
        dict_add_sv(&arr, "urgent", 'b', &ur);
        ready = p_dbus_message_iter_close_container(&it, &arr);
      }
      if (ready && p_dbus_connection_send(session, sig, 0)) {
        p_dbus_connection_flush(session);
        ok = 1;
      }
      p_dbus_message_unref(sig);
    }
  }
  CAMLreturn(Val_bool(ok));
}

/* ---- Notifications ---- */

CAMLprim value lui_shx_notify(value vapp, value vtitle, value vbody)
{
  CAMLparam3(vapp, vtitle, vbody);
  CAMLlocal2(vres, vdetail);
  DBusMessage *call, *rep = 0;
  DBusError err;
  int err_live = 0;
  const char *detail = "unavailable";
  dbus_uint32_t nid = 0;
  if (session == 0) {
    detail = "no session bus";
    goto done;
  }
  call = p_dbus_message_new_method_call(
      "org.freedesktop.Notifications",
      "/org/freedesktop/Notifications",
      "org.freedesktop.Notifications", "Notify");
  if (call == 0) {
    detail = "no message";
    goto done;
  }
  {
    DBusMessageIter it, arr;
    const char *app = String_val(vapp);
    const char *title = String_val(vtitle);
    const char *body = String_val(vbody);
    const char *icon = "";
    const char *action = "default";
    dbus_uint32_t replaces = 0;
    dbus_int32_t timeout = -1;
    p_dbus_message_iter_init_append(call, &it);
    p_dbus_message_iter_append_basic(&it, DBUS_TYPE_STRING, &app);
    p_dbus_message_iter_append_basic(&it, DBUS_TYPE_UINT32, &replaces);
    p_dbus_message_iter_append_basic(&it, DBUS_TYPE_STRING, &icon);
    p_dbus_message_iter_append_basic(&it, DBUS_TYPE_STRING, &title);
    p_dbus_message_iter_append_basic(&it, DBUS_TYPE_STRING, &body);
    if (p_dbus_message_iter_open_container(&it, DBUS_TYPE_ARRAY,
                                           "s", &arr)) {
      p_dbus_message_iter_append_basic(&arr, DBUS_TYPE_STRING,
                                       &action);
      p_dbus_message_iter_append_basic(&arr, DBUS_TYPE_STRING,
                                       &action);
      p_dbus_message_iter_close_container(&it, &arr);
    }
    if (p_dbus_message_iter_open_container(&it, DBUS_TYPE_ARRAY,
                                           "{sv}", &arr)) {
      p_dbus_message_iter_close_container(&it, &arr);
    }
    p_dbus_message_iter_append_basic(&it, DBUS_TYPE_INT32, &timeout);
  }
  rep = bus_call(call, &err);
  err_live = 1;
  if (rep == 0 || p_dbus_error_is_set(&err)) {
    detail = err.message != 0 ? err.message : "call failed";
    if (err.name != 0 && err.name[0] != 0) detail = err.name;
    goto done;
  }
  {
    DBusMessageIter it;
    if (p_dbus_message_iter_init(rep, &it)
        && p_dbus_message_iter_get_arg_type(&it) == DBUS_TYPE_UINT32) {
      p_dbus_message_iter_get_basic(&it, &nid);
      detail = "freedesktop-notifications";
    } else {
      detail = "bad reply";
    }
    p_dbus_message_unref(rep);
  }
done:
  /* Copy out first: dbus_error_free releases name/message storage. */
  vdetail = caml_copy_string(detail);
  if (err_live && p_dbus_error_is_set(&err)) p_dbus_error_free(&err);
  vres = caml_alloc(2, 0);
  Store_field(vres, 0, Val_int((int) nid));
  Store_field(vres, 1, vdetail);
  CAMLreturn(vres);
}

/* ---- Status item ---- */

CAMLprim value lui_shx_status_create(value vtag)
{
  CAMLparam1(vtag);
  CAMLlocal1(v);
  si_t *s = (si_t *) calloc(1, sizeof(si_t));
  s->tag = Int_val(vtag);
  if (gtk_ready && (cap_bits & 4)) {
    char name[64];
    snprintf(name, sizeof(name), "lui-%d-%d", (int) getpid(),
             Int_val(vtag));
    s->ind = p_app_indicator_new(name, "application-x-executable", 0);
    if (s->ind != 0)
      p_app_indicator_set_status(s->ind, 1); /* ACTIVE */
  }
  v = caml_alloc_custom(&lui_si_ops, sizeof(si_t *), 0, 1);
  Lui_si_val(v) = s;
  CAMLreturn(v);
}

CAMLprim value lui_shx_status_remove(value v)
{
  CAMLparam1(v);
  si_t *s = Lui_si_val(v);
  if (s != 0) {
    if (s->ind != 0 && gtk_ready) {
      p_app_indicator_set_status(s->ind, 0);
      p_g_object_unref(s->ind);
      s->ind = 0;
    }
    si_drop_menu(s);
  }
  CAMLreturn(Val_unit);
}

CAMLprim value lui_shx_status_live(value v)
{
  CAMLparam1(v);
  si_t *s = Lui_si_val(v);
  CAMLreturn(Val_bool(s != 0 && s->ind != 0));
}

CAMLprim value lui_shx_status_set_title(value v, value vtitle)
{
  CAMLparam2(v, vtitle);
  si_t *s = Lui_si_val(v);
  if (s != 0 && s->ind != 0) {
    char *title = caml_stat_strdup(String_val(vtitle));
    if (p_app_indicator_set_label != 0)
      p_app_indicator_set_label(s->ind, title, title);
    if (p_app_indicator_set_title != 0)
      p_app_indicator_set_title(s->ind, title);
    caml_stat_free(title);
  }
  CAMLreturn(Val_unit);
}

CAMLprim value lui_shx_status_set_image(value v, value vseq,
                                        value vpng)
{
  CAMLparam3(v, vseq, vpng);
  si_t *s = Lui_si_val(v);
  if (s != 0 && s->ind != 0) {
    int seq = Int_val(vseq);
    if (seq < 0) {
      /* Restore the fallback icon. */
      p_app_indicator_set_icon_full(s->ind,
                                    "application-x-executable", "");
    } else {
      char name[64], path[600];
      FILE *f;
      const char *dir = icon_dir();
      snprintf(name, sizeof(name), "lui-icon-%d", seq);
      snprintf(path, sizeof(path), "%s/%s.png", dir, name);
      f = fopen(path, "wb");
      if (f != 0) {
        fwrite(Bytes_val(vpng), 1, caml_string_length(vpng), f);
        fclose(f);
        p_app_indicator_set_icon_theme_path(s->ind, dir);
        p_app_indicator_set_icon_full(s->ind, name, "");
      }
    }
  }
  CAMLreturn(Val_unit);
}

CAMLprim value lui_shx_status_set_menu(value v, value vtitle,
                                       value vrows_opt)
{
  CAMLparam3(v, vtitle, vrows_opt);
  si_t *s = Lui_si_val(v);
  if (s != 0 && s->ind != 0) {
    (void) vtitle;
    if (s->menu != 0) {
      p_app_indicator_set_menu(s->ind, 0);
      p_g_object_unref(s->menu);
      s->menu = 0;
    }
    if (Is_block(vrows_opt)) {
      void *menu = lui_menu_build(Field(vrows_opt, 0));
      s->menu = p_g_object_ref_sink(menu);
      p_gtk_widget_show_all(menu);
      p_app_indicator_set_menu(s->ind, s->menu);
    }
  }
  CAMLreturn(Val_unit);
}

CAMLprim value lui_shx_status_set_on_click(value v, value von)
{
  CAMLparam2(v, von);
  si_t *s = Lui_si_val(v);
  if (s != 0 && s->ind != 0
      && p_app_indicator_set_secondary_activate_target != 0) {
    if (Bool_val(von)) {
      if (s->click_item == 0) {
        s->click_item = p_gtk_menu_item_new_with_label("");
        s->click_item = p_g_object_ref_sink(s->click_item);
        p_g_signal_connect_data(s->click_item, "activate",
                                (void *) on_status_click,
                                (void *) (intptr_t) s->tag, 0, 0);
      }
      p_app_indicator_set_secondary_activate_target(s->ind,
                                                    s->click_item);
    } else {
      p_app_indicator_set_secondary_activate_target(s->ind, 0);
    }
  }
  CAMLreturn(Val_unit);
}

/* ---- Clipboard ---- */

typedef struct {
  int length;
  char text[];
} clip_text_t;

static void clip_get_text(void *board, void *selection,
                          unsigned int info, void *data)
{
  clip_text_t *text = data;
  (void) board; (void) info;
  p_gtk_selection_data_set_text(selection, text->text, text->length);
}

static void clip_clear_text(void *board, void *data)
{
  (void) board;
  free(data);
}

CAMLprim value lui_shx_clip_write(value vstr)
{
  CAMLparam1(vstr);
  mlsize_t length = caml_string_length(vstr);
  void *board = clip_board();
  clip_text_t *text;
  void *list;
  GtkTargetEntry *targets;
  int n_targets, ok;
  if (board == 0 || length >= INT_MAX
      || memchr(String_val(vstr), '\0', length) != 0
      || !p_g_utf8_validate(String_val(vstr), (intptr_t) length, 0))
    CAMLreturn(Val_false);

  text = malloc(sizeof(*text) + length + 1);
  if (text == 0) CAMLreturn(Val_false);
  text->length = (int) length;
  memcpy(text->text, String_val(vstr), length);
  text->text[length] = '\0';

  list = p_gtk_target_list_new(0, 0);
  p_gtk_target_list_add_text_targets(list, 0);
  targets = p_gtk_target_table_new_from_list(list, &n_targets);
  p_gtk_target_list_unref(list);
  ok = p_gtk_clipboard_set_with_data(board, targets,
      (unsigned int) n_targets, clip_get_text, clip_clear_text, text);
  p_gtk_target_table_free(targets, n_targets);
  /* GTK ignores both callbacks on failure; otherwise clear owns the copy. */
  if (ok) {
    p_gtk_clipboard_set_can_store(board, 0, 0);
    clip_generation++;
  } else {
    free(text);
  }
  CAMLreturn(Val_bool(ok));
}


typedef struct {
  int count;
  clip_text_t **items;
} clip_formats_t;

static void clip_formats_free(clip_formats_t *formats)
{
  int i;
  if (formats == 0) return;
  for (i = 0; i < formats->count; i++) free(formats->items[i]);
  free(formats->items);
  free(formats);
}

static void clip_get_format(void *board, void *selection,
                            unsigned int info, void *data)
{
  clip_formats_t *formats = data;
  clip_text_t *text;
  (void) board;
  if (info >= (unsigned int) formats->count) return;
  text = formats->items[info];
  p_gtk_selection_data_set(selection,
      p_gtk_selection_data_get_target(selection), 8,
      text->text, text->length);
}

static void clip_clear_formats(void *board, void *data)
{
  (void) board;
  clip_formats_free(data);
}

static int clip_valid_text(const char *text, mlsize_t length)
{
  (void) text;
  return length < INT_MAX;
}

/* OCaml passes a flat string array: mime, text, mime, text...  GTK owns
   the copies only after set_with_data accepts ownership. */
CAMLprim value lui_shx_clip_write_formats(value vitems)
{
  CAMLparam1(vitems);
  mlsize_t entries = Wosize_val(vitems);
  int count, target_count = 0, plain = -1, ok = 0;
  int i;
  void *board = clip_board();
  clip_formats_t *formats = 0;
  GtkTargetEntry *targets = 0;
  if ((entries & 1) != 0 || entries == 0 || entries / 2 > INT_MAX)
    CAMLreturn(Val_false);
  count = (int) (entries / 2);
  if (board != 0) {
    formats = calloc(1, sizeof(*formats));
    if (formats != 0) {
      formats->count = count;
      formats->items = calloc((size_t) count, sizeof(*formats->items));
      if (formats->items == 0) {
        free(formats);
        formats = 0;
      }
    }
  }
  if (formats == 0) CAMLreturn(Val_false);
  for (i = 0; i < count; i++) {
    value vname = Field(vitems, i * 2);
    value vtext = Field(vitems, i * 2 + 1);
    mlsize_t name_len = caml_string_length(vname);
    mlsize_t text_len = caml_string_length(vtext);
    clip_text_t *copy;
    if (name_len == 0 || name_len >= 256
        || memchr(String_val(vname), '\0', name_len) != 0
        || !clip_valid_text(String_val(vtext), text_len)
        || (strcmp(String_val(vname), "text/plain") == 0
            && memchr(String_val(vtext), '\0', text_len) != 0))
      goto done;
    copy = malloc(sizeof(*copy) + text_len + 1);
    if (copy == 0) goto done;
    copy->length = (int) text_len;
    memcpy(copy->text, String_val(vtext), text_len);
    copy->text[text_len] = '\0';
    formats->items[i] = copy;
    if (strcmp(String_val(vname), "text/plain") == 0) plain = i;
  }
  target_count = count + (plain >= 0 ? 1 : 0);
  targets = calloc((size_t) target_count, sizeof(*targets));
  if (targets == 0) goto done;
  for (i = 0; i < count; i++) {
    targets[i].target = (char *) String_val(Field(vitems, i * 2));
    targets[i].flags = 0;
    targets[i].info = (unsigned int) i;
  }
  if (plain >= 0) {
    targets[count].target = "UTF8_STRING";
    targets[count].flags = 0;
    targets[count].info = (unsigned int) plain;
  }
  ok = p_gtk_clipboard_set_with_data(board, targets,
      (unsigned int) target_count, clip_get_format, clip_clear_formats,
      formats);
  if (ok) {
    p_gtk_clipboard_set_can_store(board, 0, 0);
    clip_generation++;
    formats = 0;
  }

done:
  free(targets);
  clip_formats_free(formats);
  CAMLreturn(Val_bool(ok));
}

CAMLprim value lui_shx_clip_read_format(value vname)
{
  CAMLparam1(vname);
  CAMLlocal2(vopt, vs);
  void *board = clip_board();
  void *selection = 0;
  mlsize_t name_len = caml_string_length(vname);
  vopt = Val_int(0);
  if (board != 0 && name_len > 0 && name_len < 256
      && memchr(String_val(vname), '\0', name_len) == 0) {
    void *atom = p_gdk_atom_intern(String_val(vname), 0);
    if (atom != 0 && p_gtk_clipboard_wait_is_target_available(board, atom))
      selection = p_gtk_clipboard_wait_for_contents(board, atom);
  }
  if (selection != 0) {
    int length = p_gtk_selection_data_get_length(selection);
    const void *bytes = p_gtk_selection_data_get_data(selection);
    if (length >= 0 && bytes != 0) {
      vs = caml_alloc_initialized_string(length, bytes);
      vopt = caml_alloc(1, 0);
      Store_field(vopt, 0, vs);
    }
    p_gtk_selection_data_free(selection);
  }
  CAMLreturn(vopt);
}

CAMLprim value lui_shx_clip_read(value unit)
{
  CAMLparam1(unit);
  CAMLlocal2(vopt, vs);
  void *board = clip_board();
  char *text = 0;
  vopt = Val_int(0);
  if (board != 0) text = p_gtk_clipboard_wait_for_text(board);
  if (text != 0) {
    vs = caml_copy_string(text);
    p_g_free(text);
    vopt = caml_alloc(1, 0);
    Store_field(vopt, 0, vs);
  }
  CAMLreturn(vopt);
}


CAMLprim value lui_shx_clip_store(value unit)
{
  CAMLparam1(unit);
  void *board = clip_board();
  if (board != 0) p_gtk_clipboard_store(board);
  CAMLreturn(Val_unit);
}

CAMLprim value lui_shx_clip_clear(value unit)
{
  CAMLparam1(unit);
  void *board = clip_board();
  if (board != 0) {
    p_gtk_clipboard_clear(board);
    clip_generation++;
  }
  CAMLreturn(Val_int(board != 0 ? clip_generation : -1));
}

CAMLprim value lui_shx_clip_count(value unit)
{
  CAMLparam1(unit);
  CAMLreturn(Val_int(clip_board() != 0 ? clip_generation : -1));
}

/* ---- Dialogs ---- */

/* An empty address directs clients to the regular AT-SPI bus.
   Some ATK adaptors leave their optional peer listener open on cleanup. */
static int chooser_bus_address(DBusConnection *bus, DBusMessage *msg, void *data)
{
  (void) data;
  if (!p_dbus_message_is_method_call(msg, "org.a11y.atspi.Application",
                                     "GetApplicationBusAddress")
      || !p_dbus_message_has_path(msg, "/org/a11y/atspi/accessible/root"))
    return DBUS_HANDLER_RESULT_NOT_YET_HANDLED;

  DBusMessage *reply = p_dbus_message_new_method_return(msg);
  if (!reply) return DBUS_HANDLER_RESULT_NEED_MEMORY;
  /* Keep the bridge's cache and event initialization for clients that
     discover the chooser without subscribing to registry events. */
  if (p_spi_atk_add_client && p_dbus_message_get_sender) {
    const char *sender = p_dbus_message_get_sender(msg);
    if (sender) p_spi_atk_add_client(sender);
  }
  DBusMessageIter it;
  const char *address = "";
  p_dbus_message_iter_init_append(reply, &it);
  int sent = p_dbus_message_iter_append_basic(&it, DBUS_TYPE_STRING, &address)
             && p_dbus_connection_send(bus, reply, 0);
  p_dbus_message_unref(reply);
  return sent ? DBUS_HANDLER_RESULT_HANDLED : DBUS_HANDLER_RESULT_NEED_MEMORY;
}

static unsigned int file_dialog_bridge_users = 0;

struct file_dialog {
  void *native;
  void *chooser;
  void *prompt;
  value *predicate;
  value *exception;
  int cancel_requested;
  int bridge_enabled;
  DBusConnection *bridge_bus;
};

static int file_dialog_mapped(GSignalInvocationHint *hint, unsigned int count,
                               const GValue *values, void *data)
{
  struct file_dialog *dialog = data;
  (void) hint;
  if (count == 0) return 1;
  void *widget = p_g_value_get_object(values);
  if (dialog->chooser
      && p_g_type_check_instance_is_a(widget, p_gtk_message_dialog_get_type())
      && p_gtk_window_get_transient_for(widget) == dialog->chooser) {
    if (dialog->prompt) p_g_object_unref(dialog->prompt);
    dialog->prompt = p_g_object_ref(widget);
    return 1;
  }
  if (!p_g_type_check_instance_is_a(widget, p_gtk_file_chooser_dialog_get_type()))
    return 1;
  if (!dialog->chooser && dialog->predicate && Is_block(*dialog->predicate))
    dialog->chooser = p_g_object_ref(widget);
  if (!dialog->bridge_enabled || dialog->bridge_bus) return 1;

  const char *no_bridge = getenv("NO_AT_BRIDGE");
  if (no_bridge && atoi(no_bridge) == 1) return 1;

  DBusConnection *bus = p_atspi_get_a11y_bus();
  if (bus) {
    if (file_dialog_bridge_users > 0) {
      p_dbus_connection_ref(bus);
      dialog->bridge_bus = bus;
      file_dialog_bridge_users++;
    } else if (p_dbus_connection_add_filter(bus, chooser_bus_address, 0, 0)) {
      p_dbus_connection_ref(bus);
      if (p_atk_bridge_adaptor_init(0, 0) == 0) {
        dialog->bridge_bus = bus;
        file_dialog_bridge_users = 1;
      } else {
        p_dbus_connection_remove_filter(bus, chooser_bus_address, 0);
        p_dbus_connection_unref(bus);
      }
    }
  }
  return 1;
}

static void file_dialog_release_bridge(struct file_dialog *dialog)
{
  if (!dialog->bridge_bus) return;
  if (file_dialog_bridge_users > 0)
    file_dialog_bridge_users--;
  if (file_dialog_bridge_users == 0) {
    p_dbus_connection_remove_filter(dialog->bridge_bus, chooser_bus_address, 0);
    p_atk_bridge_adaptor_cleanup();
  }
  p_dbus_connection_unref(dialog->bridge_bus);
  dialog->bridge_bus = 0;
}

static int check_dialog_cancel(void *data)
{
  struct file_dialog *dialog = data;
  if (dialog->cancel_requested) return 1;
  value result = caml_callback_exn(Field(*dialog->predicate, 0), Val_unit);
  if (Is_exception_result(result)) {
    *dialog->exception = Extract_exception(result);
  } else if (!Bool_val(result)) {
    return 1;
  }
  dialog->cancel_requested = 1;
  /* GTK runs another modal loop for overwrite and error prompts.
     Unmap the transient prompt to let that loop unwind too. */
  if (dialog->prompt) p_gtk_widget_hide(dialog->prompt);
  p_gtk_native_dialog_hide(dialog->native);
  return 1;
}


/* Asynchronous open panels use the same GTK native dialog, but return to
   the host event loop immediately. The response is serialized into the
   ordinary shell event queue and dispatched by pump. */
struct async_open_dialog {
  struct file_dialog dialog;
  int id;
  unsigned int map_signal;
  unsigned long hook;
  struct async_open_dialog *next;
};

static struct async_open_dialog *async_open_dialogs = 0;

static void async_open_cleanup(struct async_open_dialog *asyncd)
{
  struct file_dialog *dialog = &asyncd->dialog;
  if (asyncd->hook)
    p_g_signal_remove_emission_hook(asyncd->map_signal, asyncd->hook);
  if (dialog->prompt) p_g_object_unref(dialog->prompt);
  if (dialog->chooser) p_g_object_unref(dialog->chooser);
  file_dialog_release_bridge(dialog);
}

static void async_open_unlink(struct async_open_dialog *asyncd)
{
  struct async_open_dialog **link = &async_open_dialogs;
  while (*link) {
    if (*link == asyncd) {
      *link = asyncd->next;
      return;
    }
    link = &(*link)->next;
  }
}

static char *encode_async_paths(GSList *paths)
{
  size_t needed = 2;
  GSList *node;
  for (node = paths; node != 0; node = node->next)
    needed += strlen((const char *) node->data) + 32;
  char *out = (char *) malloc(needed);
  if (out == 0) return strdup("C");
  char *at = out;
  *at++ = 'S';
  for (node = paths; node != 0; node = node->next) {
    const char *path = (const char *) node->data;
    size_t len = strlen(path);
    int n = snprintf(at, (size_t) (out + needed - at), "%lu:", (unsigned long) len);
    if (n < 0) break;
    at += n;
    memcpy(at, path, len);
    at += len;
  }
  *at = 0;
  return out;
}

static void async_open_response(void *native, int response, void *data)
{
  (void) native;
  struct async_open_dialog *asyncd = (struct async_open_dialog *) data;
  char *payload = 0;
  if (response == -3 || response == -5) {
    GSList *paths = p_gtk_file_chooser_get_filenames(asyncd->dialog.native);
    payload = encode_async_paths(paths);
    GSList *node;
    for (node = paths; node != 0; node = node->next) p_g_free(node->data);
    p_g_slist_free(paths);
  } else {
    payload = strdup("C");
  }
  ev_push(EV_OPEN_DIALOG_RESULT, asyncd->id, payload != 0 ? payload : "C");
  free(payload);
  async_open_unlink(asyncd);
  async_open_cleanup(asyncd);
  p_gtk_native_dialog_destroy(asyncd->dialog.native);
  p_g_object_unref(asyncd->dialog.native);
  free(asyncd);
}

static int run_file_dialog(void *native, value *predicate, value *error)
{
  struct file_dialog dialog = { .native = native, .predicate = predicate,
                                .exception = error };
  unsigned int map_signal = 0;
  unsigned long hook = 0;
  dialog.bridge_enabled = p_atk_bridge_adaptor_init && p_atk_bridge_adaptor_cleanup
      && p_atspi_get_a11y_bus
      && p_dbus_connection_add_filter && p_dbus_connection_remove_filter
      && p_dbus_connection_ref && p_dbus_connection_unref
      && p_dbus_message_is_method_call && p_dbus_message_has_path
      && p_dbus_message_new_method_return && p_dbus_message_iter_init_append
      && p_dbus_message_iter_append_basic && p_dbus_connection_send
      && p_dbus_message_unref;
  if (dialog.bridge_enabled || Is_block(*predicate)) {
    /* Only GTK's in-process chooser maps a GtkFileChooserDialog. */
    map_signal = p_g_signal_lookup("map", p_gtk_widget_get_type());
    if (map_signal)
      hook = p_g_signal_add_emission_hook(map_signal, 0, file_dialog_mapped,
                                          &dialog, 0);
  }
  unsigned int timer = Is_block(*predicate)
    ? p_g_timeout_add(16, check_dialog_cancel, &dialog) : 0;
  int response = p_gtk_native_dialog_run(native);
  if (timer) p_g_source_remove(timer);
  if (hook) p_g_signal_remove_emission_hook(map_signal, hook);
  if (dialog.prompt) p_g_object_unref(dialog.prompt);
  if (dialog.chooser) p_g_object_unref(dialog.chooser);
  file_dialog_release_bridge(&dialog);
  return response;
}

CAMLprim value lui_shx_can_present(value unit)
{
  CAMLparam1(unit);
  CAMLreturn(Val_bool(gtk_ready));
}

CAMLprim value lui_shx_open_panel(value vfiles, value vdirs,
                                  value vmulti, value vfilters, value vcancel)
{
  CAMLparam5(vfiles, vdirs, vmulti, vfilters, vcancel);
  CAMLlocal5(vopt, varr, vs, vtmp, verror);
  void *dlg = 0;
  int response = -1;
  vopt = Val_int(0);
  if (gtk_ready) {
    /* GTK3 choosers cannot mix files and folders in one mode:
       folders win. */
    int action = Bool_val(vdirs) ? 2 /* SELECT_FOLDER */ : 0 /* OPEN */;
    dlg = p_gtk_file_chooser_native_new("Open", 0, action, "_Open",
                                        "_Cancel");
    if (dlg != 0) {
      mlsize_t nf = Wosize_val(vfilters);
      (void) vfiles;
      if (Bool_val(vmulti))
        p_gtk_file_chooser_set_select_multiple(dlg, 1);
      if (nf > 0) {
        void *filter = p_gtk_file_filter_new();
        mlsize_t i;
        p_gtk_file_filter_set_name(filter, "Files");
        for (i = 0; i < nf; i++) {
          char pat[300];
          const char *ext = String_val(Field(vfilters, i));
          snprintf(pat, sizeof(pat), "*.%s", ext);
          p_gtk_file_filter_add_pattern(filter, pat);
        }
        p_gtk_file_chooser_add_filter(dlg, filter);
      }
      response = run_file_dialog(dlg, &vcancel, &verror);
      if (response == -3 || response == -5) {
        GSList *list = p_gtk_file_chooser_get_filenames(dlg);
        GSList *node;
        int n = 0, k = 0;
        for (node = list; node != 0; node = node->next) n++;
        varr = caml_alloc((mlsize_t) n, 0);
        for (node = list; node != 0; node = node->next) {
          vs = caml_copy_string((const char *) node->data);
          Store_field(varr, k++, vs);
          p_g_free(node->data);
        }
        p_g_slist_free(list);
        vtmp = varr;
        vopt = caml_alloc(1, 0);
        Store_field(vopt, 0, vtmp);
      }
      p_gtk_native_dialog_destroy(dlg);
      p_g_object_unref(dlg);
      if (verror != Val_unit) caml_raise(verror);
    }
  }
  CAMLreturn(vopt);
}

CAMLprim value lui_shx_open_panel_async(value vfiles, value vdirs,
                                        value vmulti, value vfilters, value vid)
{
  CAMLparam5(vfiles, vdirs, vmulti, vfilters, vid);
  void *dlg = 0;
  struct async_open_dialog *asyncd = 0;
  int ok = 0;
  if (gtk_ready) {
    int action = Bool_val(vdirs) ? 2 /* SELECT_FOLDER */ : 0 /* OPEN */;
    dlg = p_gtk_file_chooser_native_new("Open", 0, action, "_Open",
                                        "_Cancel");
    if (dlg != 0) {
      mlsize_t nf = Wosize_val(vfilters);
      (void) vfiles;
      if (Bool_val(vmulti))
        p_gtk_file_chooser_set_select_multiple(dlg, 1);
      if (nf > 0) {
        void *filter = p_gtk_file_filter_new();
        mlsize_t i;
        p_gtk_file_filter_set_name(filter, "Files");
        for (i = 0; i < nf; i++) {
          char pat[300];
          const char *ext = String_val(Field(vfilters, i));
          snprintf(pat, sizeof(pat), "*.%s", ext);
          p_gtk_file_filter_add_pattern(filter, pat);
        }
        p_gtk_file_chooser_add_filter(dlg, filter);
      }
      asyncd = (struct async_open_dialog *) calloc(1, sizeof(*asyncd));
      if (asyncd != 0) {
        asyncd->dialog.native = dlg;
        asyncd->id = Int_val(vid);
        asyncd->dialog.bridge_enabled =
          p_atk_bridge_adaptor_init && p_atk_bridge_adaptor_cleanup
          && p_atspi_get_a11y_bus
          && p_dbus_connection_add_filter && p_dbus_connection_remove_filter
          && p_dbus_connection_ref && p_dbus_connection_unref
          && p_dbus_message_is_method_call && p_dbus_message_has_path
          && p_dbus_message_new_method_return && p_dbus_message_iter_init_append
          && p_dbus_message_iter_append_basic && p_dbus_connection_send
          && p_dbus_message_unref;
        if (asyncd->dialog.bridge_enabled) {
          asyncd->map_signal = p_g_signal_lookup("map", p_gtk_widget_get_type());
          if (asyncd->map_signal)
            asyncd->hook = p_g_signal_add_emission_hook(
              asyncd->map_signal, 0, file_dialog_mapped, &asyncd->dialog, 0);
        }
        if (p_g_signal_connect_data(dlg, "response",
                                    (void *) async_open_response, asyncd, 0, 0)) {
          asyncd->next = async_open_dialogs;
          async_open_dialogs = asyncd;
          p_gtk_native_dialog_show(dlg);
          ok = 1;
        }
      }
      if (!ok) {
        if (asyncd != 0) {
          async_open_cleanup(asyncd);
          free(asyncd);
        }
        p_gtk_native_dialog_destroy(dlg);
        p_g_object_unref(dlg);
      }
    }
  }
  CAMLreturn(Val_bool(ok));
}

CAMLprim value lui_shx_save_panel(value vname, value vcancel)
{
  CAMLparam2(vname, vcancel);
  CAMLlocal3(vopt, vs, verror);
  void *dlg = 0;
  int response = -1;
  vopt = Val_int(0);
  if (gtk_ready) {
    dlg = p_gtk_file_chooser_native_new("Save", 0, 1 /* SAVE */,
                                        "_Save", "_Cancel");
    if (dlg != 0) {
      if (caml_string_length(vname) > 0)
        p_gtk_file_chooser_set_current_name(dlg,
                                            String_val(vname));
      p_gtk_file_chooser_set_do_overwrite_confirmation(dlg, 1);
      response = run_file_dialog(dlg, &vcancel, &verror);
      if (response == -3 || response == -5) {
        char *path = p_gtk_file_chooser_get_filename(dlg);
        if (path != 0) {
          vs = caml_copy_string(path);
          p_g_free(path);
          vopt = caml_alloc(1, 0);
          Store_field(vopt, 0, vs);
        }
      }
      p_gtk_native_dialog_destroy(dlg);
      p_g_object_unref(dlg);
      if (verror != Val_unit) caml_raise(verror);
    }
  }
  CAMLreturn(vopt);
}

/* ---- Open-url ---- */

#define OPEN_URL_FALLBACK_ONLY 0
#define OPEN_URL_PORTAL_URI    1
#define OPEN_URL_PORTAL_FILE   2

static int64_t monotonic_ms(void)
{
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0;
  return (int64_t) ts.tv_sec * 1000 + (int64_t) (ts.tv_nsec / 1000000);
}

/* Fallback when portal and gio cannot launch: spawn xdg-open detached. */
static int spawn_xdg_open(const char *url)
{
  pid_t pid = fork();
  if (pid == 0) {
    pid_t p2 = fork();
    if (p2 == 0) {
      execlp("xdg-open", "xdg-open", url, (char *) 0);
      _exit(127);
    }
    _exit(p2 > 0 ? 0 : 127);
  }
  if (pid > 0) {
    int st;
    waitpid(pid, &st, 0);
    return WIFEXITED(st) && WEXITSTATUS(st) == 0;
  }
  return 0;
}

static int open_url_fallback(const char *url)
{
  int ok = 0;
  if (p_g_app_info_launch_default_for_uri != 0) {
    GError *err = 0;
    ok = p_g_app_info_launch_default_for_uri(url, 0, &err);
    if (err != 0) p_g_error_free(err);
  }
  if (!ok) ok = spawn_xdg_open(url);
  return ok;
}

static void openuri_run_deferred_fallbacks(void)
{
  int i;
  for (i = 0; i < OPENURI_PENDING_MAX; i++) {
    openuri_req_t *r = &openuri_pending[i];
    if (r->in_use && r->state == OPENURI_STATE_DEFERRED_FALLBACK) {
      char *url = r->url;
      r->url = 0;
      openuri_req_clear(r);
      if (url != 0) {
        (void) open_url_fallback(url);
        free(url);
      }
    }
  }
}

static int dict_add_sv_str(DBusMessageIter *arr, const char *key,
                           const char *val)
{
  DBusMessageIter ent, var;
  if (!p_dbus_message_iter_open_container(arr, DBUS_TYPE_DICT_ENTRY, 0, &ent))
    return 0;
  if (!p_dbus_message_iter_append_basic(&ent, DBUS_TYPE_STRING, &key)
      || !p_dbus_message_iter_open_container(&ent, DBUS_TYPE_VARIANT,
                                             "s", &var))
    return 0;
  if (!p_dbus_message_iter_append_basic(&var, DBUS_TYPE_STRING, &val)
      || !p_dbus_message_iter_close_container(&ent, &var))
    return 0;
  return p_dbus_message_iter_close_container(arr, &ent);
}

static int portal_reply_handle(DBusMessage *rep, const char **out_handle)
{
  DBusMessageIter it;
  const char *handle = 0;
  if (rep == 0) return 0;
  if (p_dbus_message_get_type(rep) != DBUS_MESSAGE_TYPE_METHOD_RETURN)
    return 0;
  if (!p_dbus_message_iter_init(rep, &it)) return 0;
  if (p_dbus_message_iter_get_arg_type(&it) != DBUS_TYPE_OBJECT_PATH)
    return 0;
  p_dbus_message_iter_get_basic(&it, &handle);
  if (handle == 0 || handle[0] != '/') return 0;
  *out_handle = handle;
  return 1;
}

static int openuri_ensure_matches(void)
{
  DBusError err;
  if (session == 0 || !session_filter_installed
      || !p_dbus_connection_get_is_connected(session))
    return 0;
  if (openuri_matches_ready) return 1;
  p_dbus_error_init(&err);
  caml_release_runtime_system();
  p_dbus_bus_add_match(
      session,
      "type='signal',interface='org.freedesktop.portal.Request',"
      "member='Response'",
      &err);
  if (!p_dbus_error_is_set(&err)) {
    p_dbus_bus_add_match(
        session,
        "type='signal',sender='org.freedesktop.DBus',"
        "interface='org.freedesktop.DBus',member='NameOwnerChanged',"
        "arg0='org.freedesktop.portal.Desktop'",
        &err);
  }
  caml_acquire_runtime_system();
  if (p_dbus_error_is_set(&err)) {
    p_dbus_error_free(&err);
    return 0;
  }
  openuri_matches_ready = 1;
  return 1;
}

static int openuri_build_handle(char *token, size_t token_sz,
                                char *expected_path, size_t path_sz,
                                unsigned long *out_seq)
{
  const char *unique = p_dbus_bus_get_unique_name(session);
  char sender_buf[128];
  size_t j = 0;
  unsigned long seq;
  int n;
  if (unique == 0 || unique[0] == 0) return 0;
  if (unique[0] == ':') unique++;
  for (; *unique != 0 && j + 1 < sizeof(sender_buf); unique++) {
    char c = *unique;
    if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
        || (c >= '0' && c <= '9') || c == '_')
      sender_buf[j++] = c;
    else
      sender_buf[j++] = '_';
  }
  sender_buf[j] = 0;
  if (j == 0) return 0;
  seq = ++openuri_seq;
  n = snprintf(token, token_sz, "lui_ou_%lu_%lu",
               (unsigned long) getpid(), seq);
  if (n <= 0 || (size_t) n >= token_sz) return 0;
  n = snprintf(expected_path, path_sz,
               "/org/freedesktop/portal/desktop/request/%s/%s",
               sender_buf, token);
  if (n <= 0 || (size_t) n >= path_sz) return 0;
  *out_seq = seq;
  return 1;
}

/* Send an OpenURI or OpenFile call, track its Request handle, wait
   briefly for an immediate Request.Response (so validation/launch
   failures fall back synchronously and cancellations do not), and leave
   long-lived interactive dialogs tracked for pump(). */
static int openuri_finish_portal_call(DBusMessage *call,
                                      const char *expected_path,
                                      const char *url,
                                      unsigned long seq)
{
  DBusMessage *rep;
  DBusError err;
  const char *handle = 0;
  const char *sender = 0;
  openuri_req_t *req;
  int bus_fd = -1;
  int64_t deadline;
  int result = OPENURI_CALL_FALLBACK;

  req = openuri_req_alloc(expected_path, url, seq);
  if (req == 0) {
    p_dbus_message_unref(call);
    return OPENURI_CALL_FALLBACK;
  }

  rep = bus_call_timeout(call, PORTAL_OPEN_URI_TIMEOUT_MS, &err);
  if (p_dbus_error_is_set(&err) || !portal_reply_handle(rep, &handle)) {
    if (rep != 0) p_dbus_message_unref(rep);
    if (p_dbus_error_is_set(&err)) p_dbus_error_free(&err);
    openuri_req_clear(req);
    return OPENURI_CALL_FALLBACK;
  }

  sender = p_dbus_message_get_sender(rep);
  req->actual_path = strdup(handle);
  if (sender != 0 && sender[0] != 0) {
    req->sender = strdup(sender);
    if (req->sender == 0) {
      p_dbus_message_unref(rep);
      openuri_req_clear(req);
      return OPENURI_CALL_FALLBACK;
    }
  }
  p_dbus_message_unref(rep);
  if (req->actual_path == 0) {
    openuri_req_clear(req);
    return OPENURI_CALL_FALLBACK;
  }

  /* Process any signals already buffered before or alongside the reply. */
  p_dbus_connection_read_write(session, 0);
  session_dispatch_all();

  if (req->state == OPENURI_STATE_PENDING
      && p_dbus_connection_get_unix_fd(session, &bus_fd)
      && bus_fd >= 0) {
    deadline = monotonic_ms() + PORTAL_OPEN_URI_GRACE_MS;
    while (req->state == OPENURI_STATE_PENDING) {
      int64_t now;
      int remaining;
      struct pollfd pfd;
      int pr;
      if (!p_dbus_connection_get_is_connected(session)) {
        req->state = OPENURI_STATE_FAILED;
        break;
      }
      now = monotonic_ms();
      if (now >= deadline) break;
      remaining = (int) (deadline - now);
      pfd.fd = bus_fd;
      pfd.events = POLLIN;
      pfd.revents = 0;
      caml_release_runtime_system();
      pr = poll(&pfd, 1, remaining);
      caml_acquire_runtime_system();
      if (pr < 0) {
        if (errno == EINTR) continue;
        break;
      }
      if (pr == 0) break;
      p_dbus_connection_read_write(session, 0);
      session_dispatch_all();
    }
  }

  if (req->state == OPENURI_STATE_SUCCEEDED) {
    openuri_req_clear(req);
    result = OPENURI_CALL_OK;
  } else if (req->state == OPENURI_STATE_CANCELLED) {
    openuri_req_clear(req);
    result = OPENURI_CALL_CANCELLED;
  } else if (req->state == OPENURI_STATE_FAILED) {
    openuri_req_clear(req);
    result = OPENURI_CALL_FALLBACK;
  } else {
    req->is_sync_wait = 0;
    result = OPENURI_CALL_OK;
  }

  openuri_run_deferred_fallbacks();
  return result;
}

/* Open a non-file URI through org.freedesktop.portal.OpenURI.OpenURI. */
static int portal_open_uri(const char *uri)
{
  DBusMessage *call;
  DBusMessageIter it, opts;
  char token[64];
  char expected_path[256];
  unsigned long seq = 0;
  const char *parent = "";
  int ready = 0;
  if (session == 0 || uri == 0 || uri[0] == 0)
    return OPENURI_CALL_FALLBACK;
  if (!openuri_ensure_matches())
    return OPENURI_CALL_FALLBACK;
  if (!openuri_build_handle(token, sizeof(token),
                            expected_path, sizeof(expected_path), &seq))
    return OPENURI_CALL_FALLBACK;
  call = p_dbus_message_new_method_call(
      "org.freedesktop.portal.Desktop",
      "/org/freedesktop/portal/desktop",
      "org.freedesktop.portal.OpenURI",
      "OpenURI");
  if (call == 0) return OPENURI_CALL_FALLBACK;
  p_dbus_message_iter_init_append(call, &it);
  if (p_dbus_message_iter_append_basic(&it, DBUS_TYPE_STRING, &parent)
      && p_dbus_message_iter_append_basic(&it, DBUS_TYPE_STRING, &uri)
      && p_dbus_message_iter_open_container(&it, DBUS_TYPE_ARRAY,
                                            "{sv}", &opts)) {
    if (dict_add_sv_str(&opts, "handle_token", token))
      ready = p_dbus_message_iter_close_container(&it, &opts);
  }
  if (!ready) {
    p_dbus_message_unref(call);
    return OPENURI_CALL_FALLBACK;
  }
  return openuri_finish_portal_call(call, expected_path, uri, seq);
}

/* Open a local file or directory through org.freedesktop.portal.OpenURI.OpenFile
   using a file descriptor. Uses O_NONBLOCK | O_NOCTTY and fstat so special
   files such as FIFOs never block the caller. */
static int portal_open_file(const char *path, const char *orig_url)
{
  DBusMessage *call;
  DBusMessageIter it, opts;
  struct stat st;
  char token[64];
  char expected_path[256];
  unsigned long seq = 0;
  const char *parent = "";
  dbus_int32_t dfd;
  int fd, flags;
  int ready = 0;
  if (session == 0 || path == 0 || path[0] == 0)
    return OPENURI_CALL_FALLBACK;
  if (p_dbus_connection_can_send_type == 0
      || !p_dbus_connection_can_send_type(session, DBUS_TYPE_UNIX_FD))
    return OPENURI_CALL_FALLBACK;
  fd = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOCTTY);
  if (fd < 0) return OPENURI_CALL_FALLBACK;
  if (fstat(fd, &st) != 0 || (!S_ISREG(st.st_mode) && !S_ISDIR(st.st_mode))) {
    close(fd);
    return OPENURI_CALL_FALLBACK;
  }
  flags = fcntl(fd, F_GETFL);
  if (flags >= 0 && (flags & O_NONBLOCK) != 0)
    (void) fcntl(fd, F_SETFL, flags & ~O_NONBLOCK);
  if (!openuri_ensure_matches()
      || !openuri_build_handle(token, sizeof(token),
                               expected_path, sizeof(expected_path), &seq)) {
    close(fd);
    return OPENURI_CALL_FALLBACK;
  }
  call = p_dbus_message_new_method_call(
      "org.freedesktop.portal.Desktop",
      "/org/freedesktop/portal/desktop",
      "org.freedesktop.portal.OpenURI",
      "OpenFile");
  if (call == 0) {
    close(fd);
    return OPENURI_CALL_FALLBACK;
  }
  dfd = (dbus_int32_t) fd;
  p_dbus_message_iter_init_append(call, &it);
  if (p_dbus_message_iter_append_basic(&it, DBUS_TYPE_STRING, &parent)
      && p_dbus_message_iter_append_basic(&it, DBUS_TYPE_UNIX_FD, &dfd)
      && p_dbus_message_iter_open_container(&it, DBUS_TYPE_ARRAY,
                                            "{sv}", &opts)) {
    if (dict_add_sv_str(&opts, "handle_token", token))
      ready = p_dbus_message_iter_close_container(&it, &opts);
  }
  close(fd);
  if (!ready) {
    p_dbus_message_unref(call);
    return OPENURI_CALL_FALLBACK;
  }
  return openuri_finish_portal_call(call, expected_path, orig_url, seq);
}

CAMLprim value lui_shx_open_url(value vurl, value vmode, value vlocal_path)
{
  CAMLparam3(vurl, vmode, vlocal_path);
  char *url = caml_stat_strdup(String_val(vurl));
  char *local_path = 0;
  int mode = Int_val(vmode);
  int portal_status = OPENURI_CALL_FALLBACK;
  int ok = 0;
  if (mode == OPEN_URL_PORTAL_URI)
    portal_status = portal_open_uri(url);
  else if (mode == OPEN_URL_PORTAL_FILE) {
    local_path = caml_stat_strdup(String_val(vlocal_path));
    portal_status = portal_open_file(local_path, url);
    caml_stat_free(local_path);
  }
  if (portal_status == OPENURI_CALL_OK)
    ok = 1;
  else if (portal_status == OPENURI_CALL_CANCELLED)
    ok = 0;
  else
    ok = open_url_fallback(url);
  caml_stat_free(url);
  CAMLreturn(Val_bool(ok));
}

CAMLprim value lui_shx_openurl_bus(value vname, value vpath)
{
  CAMLparam2(vname, vpath);
  int ok = 0;
  if (session != 0) {
    DBusError err;
    dbus_uint32_t r;
    p_dbus_error_init(&err);
    r = p_dbus_bus_request_name(session, String_val(vname), 0, &err);
    if (!p_dbus_error_is_set(&err) && (r == 1 || r == 2 || r == 4)) {
      /* PRIMARY_OWNER=1, IN_QUEUE=2, ALREADY_OWNER=4: all mean the
         name is claimable or owned. Only PRIMARY_OWNER serves. */
      if (r == 1 || r == 4) {
        snprintf(openurl_path, sizeof(openurl_path), "%s",
                 String_val(vpath));
        ok = p_dbus_connection_register_object_path(
            session, openurl_path, &lui_app_vtable, 0);
      }
    }
    if (p_dbus_error_is_set(&err)) p_dbus_error_free(&err);
  }
  CAMLreturn(Val_bool(ok));
}

CAMLprim value lui_shx_test_push_event(value vkind, value viarg, value vsarg)
{
  CAMLparam3(vkind, viarg, vsarg);
  ev_push(Int_val(vkind), Int_val(viarg), String_val(vsarg));
  CAMLreturn(Val_unit);
}

/* ---- Pump ---- */

CAMLprim value lui_shx_unix_fd(value unit)
{
  CAMLparam1(unit);
  int fd = -1;
  if (session == 0 || p_dbus_connection_get_unix_fd == 0
      || !p_dbus_connection_get_unix_fd(session, &fd))
    CAMLreturn(Val_int(-1));
  CAMLreturn(Val_int(fd));
}

CAMLprim value lui_shx_pump(value vtimeout)
{
  CAMLparam1(vtimeout);
  CAMLlocal3(vout, vev, vs);
  int n = 0, i, ring_len;
  if (session != 0) {
    int wait_ms;
    session_dispatch_all();
    wait_ms = (ev_len > 0 || ev_pending_len > 0
               || openuri_has_deferred_fallbacks())
              ? 0
              : Int_val(vtimeout);
    if (wait_ms > 0) {
      caml_release_runtime_system();
      p_dbus_connection_read_write(session, wait_ms);
      caml_acquire_runtime_system();
    } else {
      p_dbus_connection_read_write(session, 0);
    }
    session_dispatch_all();
    openuri_run_deferred_fallbacks();
  }
  if (gtk_ready) {
    int spins = 0;
    while (spins++ < 64
           && p_g_main_context_iteration(0, 0)) {
    }
  }
  ring_len = ev_len;
  n = ev_pending_len + ring_len;
  vout = caml_alloc((mlsize_t) n, 0);
  pending_ev_t *pending = ev_pending_head;
  for (i = 0; i < n; i++) {
    ev_t *e;
    if (pending != 0) {
      e = &pending->event;
      pending = pending->next;
    } else {
      e = &ev_queue[(ev_head + i - ev_pending_len) % EV_MAX];
    }
    vs = caml_copy_string(e->sarg != 0 ? e->sarg : "");
    vev = caml_alloc(3, 0);
    Store_field(vev, 0, Val_int(e->kind));
    Store_field(vev, 1, Val_int(e->iarg));
    Store_field(vev, 2, vs);
    Store_field(vout, i, vev);
  }
  /* Drop everything returned. */
  while (ev_pending_head != 0) {
    pending_ev_t *pending = ev_pending_head;
    ev_pending_head = pending->next;
    free(pending->event.sarg);
    free(pending);
  }
  ev_pending_tail = 0;
  ev_pending_len = 0;
  for (i = 0; i < ring_len; i++) {
    ev_t *e = &ev_queue[ev_head];
    free(e->sarg);
    e->sarg = 0;
    ev_head = (ev_head + 1) % EV_MAX;
    ev_len--;
  }
  CAMLreturn(vout);
}

#else /* !__linux__ */

/* The library stays buildable on every platform so cross-platform
   consumers and platform-gated tests resolve cleanly; any call on an
   unsupported platform fails immediately. */
#include <caml/mlvalues.h>
#include <caml/fail.h>

static value unsupported(void)
{
  caml_failwith("lui_shell_linux: this backend requires Linux");
  return Val_unit;
}

CAMLprim value lui_shx_probe(value a) {
  (void)a; return unsupported(); }
CAMLprim value lui_shx_gui(value a) {
  (void)a; return unsupported(); }
CAMLprim value lui_shx_scope_gtk_accessibility_to_dialogs(value a) {
  (void)a; return unsupported(); }
CAMLprim value lui_shx_indicator(value a) {
  (void)a; return unsupported(); }
CAMLprim value lui_shx_launcher(value a, value b, value c, value d,
                                value e) {
  (void)a; (void)b; (void)c; (void)d; (void)e; return unsupported(); }
CAMLprim value lui_shx_notify(value a, value b, value c) {
  (void)a; (void)b; (void)c; return unsupported(); }
CAMLprim value lui_shx_status_create(value a) {
  (void)a; return unsupported(); }
CAMLprim value lui_shx_status_remove(value a) {
  (void)a; return unsupported(); }
CAMLprim value lui_shx_status_live(value a) {
  (void)a; return unsupported(); }
CAMLprim value lui_shx_status_set_title(value a, value b) {
  (void)a; (void)b; return unsupported(); }
CAMLprim value lui_shx_status_set_image(value a, value b, value c) {
  (void)a; (void)b; (void)c; return unsupported(); }
CAMLprim value lui_shx_status_set_menu(value a, value b, value c) {
  (void)a; (void)b; (void)c; return unsupported(); }
CAMLprim value lui_shx_status_set_on_click(value a, value b) {
  (void)a; (void)b; return unsupported(); }
CAMLprim value lui_shx_clip_write(value a) {
  (void)a; return unsupported(); }
CAMLprim value lui_shx_clip_write_formats(value a) {
  (void)a; return unsupported(); }
CAMLprim value lui_shx_clip_store(value a) {
  (void)a; return Val_unit; }
CAMLprim value lui_shx_clip_read_format(value a) {
  (void)a; return unsupported(); }
CAMLprim value lui_shx_clip_read(value a) {
  (void)a; return unsupported(); }
CAMLprim value lui_shx_clip_clear(value a) {
  (void)a; return unsupported(); }
CAMLprim value lui_shx_clip_count(value a) {
  (void)a; return unsupported(); }
CAMLprim value lui_shx_can_present(value a) {
  (void)a; return unsupported(); }
CAMLprim value lui_shx_open_panel(value a, value b, value c, value d, value e) {
  (void)a; (void)b; (void)c; (void)d; (void)e; return unsupported(); }
CAMLprim value lui_shx_open_panel_async(value a, value b, value c, value d, value e) {
  (void)a; (void)b; (void)c; (void)d; (void)e; return unsupported(); }
CAMLprim value lui_shx_save_panel(value a, value b) {
  (void)a; (void)b; return unsupported(); }
CAMLprim value lui_shx_open_url(value a, value b, value c) {
  (void)a; (void)b; (void)c; return unsupported(); }
CAMLprim value lui_shx_openurl_bus(value a, value b) {
  (void)a; (void)b; return unsupported(); }
CAMLprim value lui_shx_unix_fd(value a) {
  (void)a; return Val_int(-1); }
CAMLprim value lui_shx_test_push_event(value a, value b, value c) {
  (void)a; (void)b; (void)c; return unsupported(); }
CAMLprim value lui_shx_pump(value a) {
  (void)a; return unsupported(); }

#endif /* __linux__ */
