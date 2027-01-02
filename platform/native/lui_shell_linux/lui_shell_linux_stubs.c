/* Desktop shell transport for lui_shell_linux on Linux.

   The OCaml side owns all semantics; this file only carries values to
   and from the platform. Platform libraries are resolved at runtime
   with dlopen/dlsym so the stub links and runs without dev headers:

     libdbus-1                session bus — notifications, the launcher
                              entry, org.freedesktop.Application open-url,
                              org.freedesktop.portal.FileChooser dialogs
     libglib-2.0/libgobject   main-context iteration, signal connect
     libgio-2.0               g_app_info_launch_default_for_uri
     libgdk-3/libgtk-3        clipboard, fallback file dialogs, tray menus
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

#define DBUS_MESSAGE_TYPE_METHOD_CALL   1
#define DBUS_MESSAGE_TYPE_METHOD_RETURN 2
#define DBUS_MESSAGE_TYPE_ERROR         3
#define DBUS_MESSAGE_TYPE_SIGNAL        4

#define DBUS_HANDLER_RESULT_HANDLED         0
#define DBUS_HANDLER_RESULT_NOT_YET_HANDLED 1
#define DBUS_HANDLER_RESULT_NEED_MEMORY     2

#define DBUS_DISPATCH_DATA_REMAINS 0
#define DBUS_DISPATCH_COMPLETE     1
#define DBUS_DISPATCH_NEED_MEMORY  2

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
static dbus_bool_t (*p_dbus_connection_get_is_connected)(
    DBusConnection *) = 0;
static const char *(*p_dbus_message_get_path)(DBusMessage *) = 0;
static dbus_bool_t (*p_dbus_message_has_path)(DBusMessage *, const char *) = 0;
static dbus_bool_t (*p_dbus_message_is_method_call)(
    DBusMessage *, const char *, const char *) = 0;
static dbus_bool_t (*p_dbus_message_is_signal)(
    DBusMessage *, const char *, const char *) = 0;
static const char *(*p_dbus_message_get_sender)(DBusMessage *) = 0;
static void (*p_dbus_connection_flush)(DBusConnection *) = 0;
static dbus_bool_t (*p_dbus_connection_read_write)(
    DBusConnection *, int) = 0;
static int (*p_dbus_connection_dispatch)(DBusConnection *) = 0;
static dbus_bool_t (*p_dbus_connection_read_write_dispatch)(
    DBusConnection *, int) = 0;
static DBusMessage *(*p_dbus_connection_pop_message)(
    DBusConnection *) = 0;
static DBusMessage *(*p_dbus_connection_send_with_reply_and_block)(
    DBusConnection *, DBusMessage *, int, DBusError *) = 0;
static dbus_bool_t (*p_dbus_connection_get_unix_fd)(
    DBusConnection *, int *) = 0;
static dbus_bool_t (*p_dbus_connection_register_object_path)(
    DBusConnection *, const char *, const DBusObjectPathVTable *,
    void *) = 0;
static void (*p_dbus_connection_unregister_object_path)(
    DBusConnection *, const char *) = 0;
static const char *(*p_dbus_bus_get_unique_name)(DBusConnection *) = 0;
static dbus_bool_t (*p_dbus_bus_add_match)(DBusConnection *,
                                           const char *, DBusError *) = 0;
static void (*p_dbus_bus_remove_match)(DBusConnection *,
                                       const char *, DBusError *) = 0;
static dbus_bool_t (*p_dbus_bus_name_has_owner)(DBusConnection *,
                                                const char *,
                                                DBusError *) = 0;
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
static DBusMessage *bus_call(DBusMessage *call, DBusError *err)
{
  DBusMessage *rep;
  if (session == 0 || call == 0) return 0;
  p_dbus_error_init(err);
  caml_release_runtime_system();
  rep = p_dbus_connection_send_with_reply_and_block(session, call,
                                                    3000, err);
  caml_acquire_runtime_system();
  p_dbus_message_unref(call);
  return rep;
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

/* Drain queued signal messages the bus delivered; method calls on the
   registered object path already ran inside read_write_dispatch. */
static int handle_notification_signal(DBusMessage *m)
{
  const char *iface = p_dbus_message_get_interface(m);
  const char *member = p_dbus_message_get_member(m);
  if (p_dbus_message_get_type(m) == DBUS_MESSAGE_TYPE_SIGNAL
      && iface != 0
      && strcmp(iface, "org.freedesktop.Notifications") == 0
      && member != 0) {
    DBusMessageIter it;
    dbus_uint32_t id = 0;
    if (p_dbus_message_iter_init(m, &it)
        && p_dbus_message_iter_get_arg_type(&it) == DBUS_TYPE_UINT32)
      p_dbus_message_iter_get_basic(&it, &id);
    if (strcmp(member, "ActionInvoked") == 0) {
      ev_push(EV_NOTIFY_INVOKED, (int) id, "");
      return 1;
    }
    if (strcmp(member, "NotificationClosed") == 0) {
      ev_push(EV_NOTIFY_CLOSED, (int) id, "");
      return 1;
    }
  }
  return 0;
}

static int portal_handle_response_msg(DBusMessage *m);
static void portal_handle_name_owner_changed(DBusMessage *m);
static void portal_handle_disconnect(void);

static int session_dbus_filter(DBusConnection *conn, DBusMessage *msg,
                               void *data)
{
  (void) conn;
  (void) data;
  if (p_dbus_message_get_type(msg) != DBUS_MESSAGE_TYPE_SIGNAL)
    return DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
  if (p_dbus_message_is_signal != 0
      && p_dbus_message_is_signal(msg, "org.freedesktop.DBus.Local",
                                  "Disconnected")) {
    portal_handle_disconnect();
    return DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
  }
  if (p_dbus_message_is_signal != 0
      && p_dbus_message_is_signal(msg, "org.freedesktop.DBus",
                                  "NameOwnerChanged")) {
    portal_handle_name_owner_changed(msg);
    return DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
  }
  if (portal_handle_response_msg(msg))
    return DBUS_HANDLER_RESULT_HANDLED;
  if (handle_notification_signal(msg))
    return DBUS_HANDLER_RESULT_HANDLED;
  return DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
}

static int portal_filter_installed = 0;

static void drain_signals(void)
{
  DBusMessage *m;
  if (session == 0) return;
  while ((m = p_dbus_connection_pop_message(session)) != 0) {
    if (p_dbus_message_is_signal != 0
        && p_dbus_message_is_signal(m, "org.freedesktop.DBus.Local",
                                    "Disconnected")) {
      portal_handle_disconnect();
    } else if (p_dbus_message_is_signal != 0
               && p_dbus_message_is_signal(m, "org.freedesktop.DBus",
                                           "NameOwnerChanged")) {
      portal_handle_name_owner_changed(m);
    } else if (!portal_handle_response_msg(m)) {
      handle_notification_signal(m);
    }
    p_dbus_message_unref(m);
  }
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
  sym(h, "dbus_connection_ref", (void **) &p_dbus_connection_ref);
  sym(h, "dbus_connection_add_filter", (void **) &p_dbus_connection_add_filter);
  sym(h, "dbus_connection_remove_filter",
      (void **) &p_dbus_connection_remove_filter);
  sym(h, "dbus_connection_get_is_connected",
      (void **) &p_dbus_connection_get_is_connected);
  sym(h, "dbus_connection_read_write", (void **) &p_dbus_connection_read_write);
  sym(h, "dbus_connection_dispatch", (void **) &p_dbus_connection_dispatch);
  sym(h, "dbus_bus_get_unique_name", (void **) &p_dbus_bus_get_unique_name);
  sym(h, "dbus_bus_remove_match", (void **) &p_dbus_bus_remove_match);
  sym(h, "dbus_bus_name_has_owner", (void **) &p_dbus_bus_name_has_owner);
  sym(h, "dbus_message_get_path", (void **) &p_dbus_message_get_path);
  sym(h, "dbus_message_has_path", (void **) &p_dbus_message_has_path);
  sym(h, "dbus_message_is_method_call",
      (void **) &p_dbus_message_is_method_call);
  sym(h, "dbus_message_is_signal", (void **) &p_dbus_message_is_signal);
  sym(h, "dbus_message_get_sender", (void **) &p_dbus_message_get_sender);
  ok &= sym(h, "dbus_connection_flush",
            (void **) &p_dbus_connection_flush);
  ok &= sym(h, "dbus_connection_read_write_dispatch",
            (void **) &p_dbus_connection_read_write_dispatch);
  ok &= sym(h, "dbus_connection_pop_message",
            (void **) &p_dbus_connection_pop_message);
  ok &= sym(h, "dbus_connection_send_with_reply_and_block",
            (void **) &p_dbus_connection_send_with_reply_and_block);
  ok &= sym(h, "dbus_connection_get_unix_fd",
            (void **) &p_dbus_connection_get_unix_fd);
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
        cap_bits |= 1;
        if (p_dbus_connection_add_filter != 0
            && p_dbus_connection_add_filter(session, session_dbus_filter, 0, 0))
          portal_filter_installed = 1;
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

static char *encode_async_strv(char tag, char *const *items, size_t count)
{
  size_t needed = 2;
  size_t i;
  for (i = 0; i < count; i++)
    needed += strlen(items[i]) + 32;
  char *out = (char *) malloc(needed);
  if (out == 0) return strdup("C");
  char *at = out;
  *at++ = tag;
  for (i = 0; i < count; i++) {
    const char *item = items[i];
    size_t len = strlen(item);
    int n = snprintf(at, (size_t) (out + needed - at), "%lu:",
                     (unsigned long) len);
    if (n < 0) break;
    at += n;
    memcpy(at, item, len);
    at += len;
  }
  *at = 0;
  return out;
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

/* ---- XDG Desktop Portal FileChooser over libdbus-1 ---- */

#define PORTAL_SERVICE   "org.freedesktop.portal.Desktop"
#define PORTAL_PATH      "/org/freedesktop/portal/desktop"
#define PORTAL_FC_IFACE  "org.freedesktop.portal.FileChooser"
#define PORTAL_REQ_IFACE "org.freedesktop.portal.Request"
#define PORTAL_OWNER_MATCH_RULE \
  "type='signal',sender='org.freedesktop.DBus',path='/org/freedesktop/DBus'," \
  "interface='org.freedesktop.DBus',member='NameOwnerChanged',arg0='" PORTAL_SERVICE "'"

enum portal_result {
  PORTAL_UNAVAILABLE = 0,
  PORTAL_CANCELED = 1,
  PORTAL_OK = 2
};

typedef struct portal_request {
  char *expected_path;
  char *actual_path;
  char *expected_match;
  char *actual_match;
  char *portal_sender;
  int is_async;
  int async_id;
  int completed;
  dbus_uint32_t response;
  char **uris;
  size_t uri_count;
  struct portal_request *next;
} portal_request_t;

static portal_request_t *portal_requests = 0;
static unsigned long portal_req_seq = 0;
static int portal_owner_match_installed = 0;

static int portal_symbols_ready(void)
{
  return session != 0
      && portal_filter_installed
      && p_dbus_connection_get_is_connected != 0
      && p_dbus_connection_read_write != 0
      && p_dbus_connection_dispatch != 0
      && p_dbus_bus_get_unique_name != 0
      && p_dbus_bus_add_match != 0
      && p_dbus_bus_remove_match != 0
      && p_dbus_bus_name_has_owner != 0
      && p_dbus_message_get_path != 0
      && p_dbus_message_get_sender != 0
      && p_dbus_message_is_signal != 0;
}

static void portal_remove_match(const char *rule)
{
  if (rule == 0 || session == 0 || p_dbus_bus_remove_match == 0) return;
  if (p_dbus_connection_get_is_connected != 0
      && !p_dbus_connection_get_is_connected(session))
    return;
  p_dbus_bus_remove_match(session, rule, 0);
  p_dbus_connection_flush(session);
}

static void portal_request_free_uris(portal_request_t *req)
{
  size_t i;
  if (req->uris == 0) return;
  for (i = 0; i < req->uri_count; i++) free(req->uris[i]);
  free(req->uris);
  req->uris = 0;
  req->uri_count = 0;
}

static void portal_request_unlink(portal_request_t *req)
{
  portal_request_t **link = &portal_requests;
  while (*link != 0) {
    if (*link == req) {
      *link = req->next;
      req->next = 0;
      return;
    }
    link = &(*link)->next;
  }
}

static void portal_request_destroy(portal_request_t *req)
{
  if (req == 0) return;
  portal_request_unlink(req);
  portal_remove_match(req->expected_match);
  portal_remove_match(req->actual_match);
  free(req->expected_path);
  free(req->actual_path);
  free(req->expected_match);
  free(req->actual_match);
  free(req->portal_sender);
  portal_request_free_uris(req);
  free(req);
}

static void portal_cancel_request(portal_request_t *req)
{
  if (req->is_async) {
    ev_push(EV_OPEN_DIALOG_RESULT, req->async_id, "C");
    portal_request_destroy(req);
  } else {
    req->completed = 1;
    req->response = 2;
  }
}

static void portal_cancel_for_owner(const char *owner)
{
  portal_request_t *cur = portal_requests;
  if (owner == 0 || owner[0] == 0) return;
  while (cur != 0) {
    portal_request_t *next = cur->next;
    if (!cur->completed && cur->portal_sender != 0
        && strcmp(cur->portal_sender, owner) == 0)
      portal_cancel_request(cur);
    cur = next;
  }
}

static void portal_handle_name_owner_changed(DBusMessage *msg)
{
  DBusMessageIter it;
  const char *sender = 0;
  const char *name = 0;
  const char *old_owner = 0;
  const char *new_owner = 0;
  if (p_dbus_message_is_signal == 0) return;
  if (!p_dbus_message_is_signal(msg, "org.freedesktop.DBus",
                                "NameOwnerChanged"))
    return;
  if (p_dbus_message_get_sender != 0) {
    sender = p_dbus_message_get_sender(msg);
    if (sender == 0 || strcmp(sender, "org.freedesktop.DBus") != 0)
      return;
  }
  if (!p_dbus_message_iter_init(msg, &it)
      || p_dbus_message_iter_get_arg_type(&it) != DBUS_TYPE_STRING)
    return;
  p_dbus_message_iter_get_basic(&it, &name);
  if (!p_dbus_message_iter_next(&it)
      || p_dbus_message_iter_get_arg_type(&it) != DBUS_TYPE_STRING)
    return;
  p_dbus_message_iter_get_basic(&it, &old_owner);
  if (!p_dbus_message_iter_next(&it)
      || p_dbus_message_iter_get_arg_type(&it) != DBUS_TYPE_STRING)
    return;
  p_dbus_message_iter_get_basic(&it, &new_owner);
  if (name == 0 || old_owner == 0 || old_owner[0] == 0) return;
  if (strcmp(name, PORTAL_SERVICE) == 0
      && (new_owner == 0 || strcmp(old_owner, new_owner) != 0)) {
    portal_cancel_for_owner(old_owner);
  } else if (strcmp(name, old_owner) == 0
             && (new_owner == 0 || new_owner[0] == 0)) {
    portal_cancel_for_owner(old_owner);
  }
}

static void portal_handle_disconnect(void)
{
  portal_request_t *cur = portal_requests;
  portal_owner_match_installed = 0;
  while (cur != 0) {
    portal_request_t *next = cur->next;
    portal_cancel_request(cur);
    cur = next;
  }
}

static int portal_parse_response(DBusMessage *msg, dbus_uint32_t *out_response,
                                 char ***out_uris, size_t *out_count)
{
  DBusMessageIter it;
  dbus_uint32_t resp = 2;
  char **uris = 0;
  size_t count = 0, cap = 0;
  *out_response = 2;
  *out_uris = 0;
  *out_count = 0;

  if (!p_dbus_message_iter_init(msg, &it)
      || p_dbus_message_iter_get_arg_type(&it) != DBUS_TYPE_UINT32)
    return 0;
  p_dbus_message_iter_get_basic(&it, &resp);
  *out_response = resp;

  if (resp != 0) return 1;
  if (!p_dbus_message_iter_next(&it)
      || p_dbus_message_iter_get_arg_type(&it) != DBUS_TYPE_ARRAY)
    return 1;

  DBusMessageIter dict;
  p_dbus_message_iter_recurse(&it, &dict);
  while (p_dbus_message_iter_get_arg_type(&dict) == DBUS_TYPE_DICT_ENTRY) {
    DBusMessageIter ent;
    p_dbus_message_iter_recurse(&dict, &ent);
    if (p_dbus_message_iter_get_arg_type(&ent) == DBUS_TYPE_STRING) {
      const char *key = 0;
      p_dbus_message_iter_get_basic(&ent, &key);
      if (key != 0 && strcmp(key, "uris") == 0
          && p_dbus_message_iter_next(&ent)
          && p_dbus_message_iter_get_arg_type(&ent) == DBUS_TYPE_VARIANT) {
        DBusMessageIter var;
        p_dbus_message_iter_recurse(&ent, &var);
        if (p_dbus_message_iter_get_arg_type(&var) == DBUS_TYPE_ARRAY) {
          DBusMessageIter arr;
          p_dbus_message_iter_recurse(&var, &arr);
          while (p_dbus_message_iter_get_arg_type(&arr) == DBUS_TYPE_STRING) {
            const char *uri = 0;
            p_dbus_message_iter_get_basic(&arr, &uri);
            if (uri != 0) {
              if (count == cap) {
                size_t ncap = cap == 0 ? 4 : cap * 2;
                char **nuris = (char **) realloc(uris, ncap * sizeof(*nuris));
                if (nuris == 0) {
                  size_t j;
                  for (j = 0; j < count; j++) free(uris[j]);
                  free(uris);
                  return 0;
                }
                uris = nuris;
                cap = ncap;
              }
              uris[count] = strdup(uri);
              if (uris[count] == 0) {
                size_t j;
                for (j = 0; j < count; j++) free(uris[j]);
                free(uris);
                return 0;
              }
              count++;
            }
            p_dbus_message_iter_next(&arr);
          }
        }
        break;
      }
    }
    p_dbus_message_iter_next(&dict);
  }
  *out_uris = uris;
  *out_count = count;
  return 1;
}

static int portal_handle_response_msg(DBusMessage *msg)
{
  const char *path;
  const char *sender = 0;
  portal_request_t *req;
  if (p_dbus_message_is_signal == 0 || p_dbus_message_get_path == 0)
    return 0;
  if (!p_dbus_message_is_signal(msg, PORTAL_REQ_IFACE, "Response"))
    return 0;
  path = p_dbus_message_get_path(msg);
  if (path == 0) return 0;
  if (p_dbus_message_get_sender != 0)
    sender = p_dbus_message_get_sender(msg);

  for (req = portal_requests; req != 0; req = req->next) {
    int path_match = (req->expected_path != 0
                      && strcmp(path, req->expected_path) == 0)
                  || (req->actual_path != 0
                      && strcmp(path, req->actual_path) == 0);
    if (req->completed || !path_match) continue;
    if (req->portal_sender != 0 && sender != 0
        && strcmp(sender, req->portal_sender) != 0)
      continue;

    dbus_uint32_t response = 2;
    char **uris = 0;
    size_t uri_count = 0;
    portal_parse_response(msg, &response, &uris, &uri_count);
    req->completed = 1;
    req->response = response;
    req->uris = uris;
    req->uri_count = uri_count;
    if (req->is_async) {
      char *payload = 0;
      if (response == 0)
        payload = encode_async_strv('U', req->uris, req->uri_count);
      else
        payload = strdup("C");
      ev_push(EV_OPEN_DIALOG_RESULT, req->async_id,
              payload != 0 ? payload : "C");
      free(payload);
      portal_request_destroy(req);
    }
    return 1;
  }
  return 0;
}

static int portal_has_graphical_or_sandbox_session(void)
{
  const char *d = getenv("DISPLAY");
  const char *w = getenv("WAYLAND_DISPLAY");
  return (d != 0 && d[0] != 0)
      || (w != 0 && w[0] != 0)
      || access("/.flatpak-info", F_OK) == 0;
}

static int portal_name_activatable(void)
{
  DBusMessage *call, *rep;
  DBusError err;
  int found = 0;
  call = p_dbus_message_new_method_call(
      "org.freedesktop.DBus", "/org/freedesktop/DBus",
      "org.freedesktop.DBus", "ListActivatableNames");
  if (call == 0) return 0;
  rep = bus_call(call, &err);
  if (rep != 0 && !p_dbus_error_is_set(&err)) {
    DBusMessageIter it, arr;
    if (p_dbus_message_iter_init(rep, &it)
        && p_dbus_message_iter_get_arg_type(&it) == DBUS_TYPE_ARRAY) {
      p_dbus_message_iter_recurse(&it, &arr);
      while (p_dbus_message_iter_get_arg_type(&arr) == DBUS_TYPE_STRING) {
        const char *name = 0;
        p_dbus_message_iter_get_basic(&arr, &name);
        if (name != 0 && strcmp(name, PORTAL_SERVICE) == 0) {
          found = 1;
          break;
        }
        p_dbus_message_iter_next(&arr);
      }
    }
  }
  if (rep != 0) p_dbus_message_unref(rep);
  if (p_dbus_error_is_set(&err)) p_dbus_error_free(&err);
  return found;
}

static dbus_uint32_t portal_file_chooser_version(void)
{
  DBusError err;
  DBusMessage *call, *rep;
  dbus_bool_t owned = 0;
  dbus_uint32_t version = 0;
  const char *iface = PORTAL_FC_IFACE;
  const char *prop = "version";
  if (!portal_symbols_ready()) return 0;
  if (!p_dbus_connection_get_is_connected(session)) return 0;
  p_dbus_error_init(&err);
  caml_release_runtime_system();
  owned = p_dbus_bus_name_has_owner(session, PORTAL_SERVICE, &err);
  caml_acquire_runtime_system();
  if (p_dbus_error_is_set(&err)) {
    p_dbus_error_free(&err);
    owned = 0;
  }
  if (!owned
      && !(portal_has_graphical_or_sandbox_session() && portal_name_activatable()))
    return 0;

  call = p_dbus_message_new_method_call(
      PORTAL_SERVICE, PORTAL_PATH,
      "org.freedesktop.DBus.Properties", "Get");
  if (call == 0) return 0;
  {
    DBusMessageIter it;
    p_dbus_message_iter_init_append(call, &it);
    if (!p_dbus_message_iter_append_basic(&it, DBUS_TYPE_STRING, &iface)
        || !p_dbus_message_iter_append_basic(&it, DBUS_TYPE_STRING, &prop)) {
      p_dbus_message_unref(call);
      return 0;
    }
  }
  rep = bus_call(call, &err);
  if (rep != 0 && !p_dbus_error_is_set(&err)
      && p_dbus_message_get_type(rep) == DBUS_MESSAGE_TYPE_METHOD_RETURN) {
    DBusMessageIter it, var;
    if (p_dbus_message_iter_init(rep, &it)
        && p_dbus_message_iter_get_arg_type(&it) == DBUS_TYPE_VARIANT) {
      p_dbus_message_iter_recurse(&it, &var);
      if (p_dbus_message_iter_get_arg_type(&var) == DBUS_TYPE_UINT32)
        p_dbus_message_iter_get_basic(&var, &version);
    }
  }
  if (rep != 0) p_dbus_message_unref(rep);
  if (p_dbus_error_is_set(&err)) p_dbus_error_free(&err);
  return version;
}

static int portal_file_chooser_available(void)
{
  return portal_file_chooser_version() >= 1;
}

static int portal_dict_add_string(DBusMessageIter *arr, const char *key,
                                  const char *val)
{
  DBusMessageIter ent, var;
  return p_dbus_message_iter_open_container(arr, DBUS_TYPE_DICT_ENTRY, 0, &ent)
      && p_dbus_message_iter_append_basic(&ent, DBUS_TYPE_STRING, &key)
      && p_dbus_message_iter_open_container(&ent, DBUS_TYPE_VARIANT, "s", &var)
      && p_dbus_message_iter_append_basic(&var, DBUS_TYPE_STRING, &val)
      && p_dbus_message_iter_close_container(&ent, &var)
      && p_dbus_message_iter_close_container(arr, &ent);
}

static int portal_dict_add_bool(DBusMessageIter *arr, const char *key,
                                dbus_bool_t val)
{
  DBusMessageIter ent, var;
  return p_dbus_message_iter_open_container(arr, DBUS_TYPE_DICT_ENTRY, 0, &ent)
      && p_dbus_message_iter_append_basic(&ent, DBUS_TYPE_STRING, &key)
      && p_dbus_message_iter_open_container(&ent, DBUS_TYPE_VARIANT, "b", &var)
      && p_dbus_message_iter_append_basic(&var, DBUS_TYPE_BOOLEAN, &val)
      && p_dbus_message_iter_close_container(&ent, &var)
      && p_dbus_message_iter_close_container(arr, &ent);
}

static int portal_dict_add_filters(DBusMessageIter *arr, value vfilters)
{
  mlsize_t nf = Wosize_val(vfilters);
  mlsize_t i;
  const char *key = "filters";
  const char *label = "Files";
  DBusMessageIter ent, var, filters_arr, filter_st, rules_arr;
  if (nf == 0) return 1;
  if (!p_dbus_message_iter_open_container(arr, DBUS_TYPE_DICT_ENTRY, 0, &ent))
    return 0;
  if (!p_dbus_message_iter_append_basic(&ent, DBUS_TYPE_STRING, &key)
      || !p_dbus_message_iter_open_container(&ent, DBUS_TYPE_VARIANT,
                                             "a(sa(us))", &var)
      || !p_dbus_message_iter_open_container(&var, DBUS_TYPE_ARRAY,
                                             "(sa(us))", &filters_arr)
      || !p_dbus_message_iter_open_container(&filters_arr, DBUS_TYPE_STRUCT,
                                             0, &filter_st)
      || !p_dbus_message_iter_append_basic(&filter_st, DBUS_TYPE_STRING,
                                           &label)
      || !p_dbus_message_iter_open_container(&filter_st, DBUS_TYPE_ARRAY,
                                             "(us)", &rules_arr))
    return 0;
  for (i = 0; i < nf; i++) {
    const char *ext = String_val(Field(vfilters, i));
    size_t elen = strlen(ext);
    char stack_pat[300];
    char *pat = elen + 3 <= sizeof(stack_pat)
      ? stack_pat : (char *) malloc(elen + 3);
    DBusMessageIter rule_st;
    dbus_uint32_t glob_kind = 0;
    const char *pat_ptr;
    int ok;
    if (pat == 0) return 0;
    pat[0] = '*';
    pat[1] = '.';
    memcpy(pat + 2, ext, elen + 1);
    pat_ptr = pat;
    ok = p_dbus_message_iter_open_container(&rules_arr, DBUS_TYPE_STRUCT,
                                            0, &rule_st)
      && p_dbus_message_iter_append_basic(&rule_st, DBUS_TYPE_UINT32,
                                          &glob_kind)
      && p_dbus_message_iter_append_basic(&rule_st, DBUS_TYPE_STRING, &pat_ptr)
      && p_dbus_message_iter_close_container(&rules_arr, &rule_st);
    if (pat != stack_pat) free(pat);
    if (!ok) return 0;
  }
  return p_dbus_message_iter_close_container(&filter_st, &rules_arr)
      && p_dbus_message_iter_close_container(&filters_arr, &filter_st)
      && p_dbus_message_iter_close_container(&var, &filters_arr)
      && p_dbus_message_iter_close_container(&ent, &var)
      && p_dbus_message_iter_close_container(arr, &ent);
}

static char *portal_build_match_rule(const char *path)
{
  size_t len = strlen(path) + 160;
  char *rule = (char *) malloc(len);
  if (rule == 0) return 0;
  snprintf(rule, len,
           "type='signal',sender='%s',interface='%s',member='Response',path='%s'",
           PORTAL_SERVICE, PORTAL_REQ_IFACE, path);
  return rule;
}

static int portal_add_match_sync(const char *rule)
{
  DBusError err;
  int ok = 1;
  p_dbus_error_init(&err);
  caml_release_runtime_system();
  p_dbus_bus_add_match(session, rule, &err);
  caml_acquire_runtime_system();
  if (p_dbus_error_is_set(&err)) {
    p_dbus_error_free(&err);
    ok = 0;
  }
  return ok;
}

static portal_request_t *portal_begin_request(char *token_out, size_t token_sz,
                                              int is_async, int async_id)
{
  const char *unique;
  char sanitized[256];
  size_t si = 0;
  const char *p;
  portal_request_t *req;
  size_t path_len;

  unique = p_dbus_bus_get_unique_name(session);
  if (unique == 0 || unique[0] == 0) return 0;
  /* Subscribe to portal owner changes before submitting requests so a portal
     crash or restart cannot strand open sync/async pickers while the session
     bus stays connected. */
  if (!portal_owner_match_installed) {
    if (!portal_add_match_sync(PORTAL_OWNER_MATCH_RULE)) return 0;
    portal_owner_match_installed = 1;
  }
  p = unique[0] == ':' ? unique + 1 : unique;
  while (*p != 0 && si + 1 < sizeof(sanitized)) {
    char c = *p++;
    if (c == '.') c = '_';
    if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
          || (c >= '0' && c <= '9') || c == '_'))
      return 0;
    sanitized[si++] = c;
  }
  if (*p != 0 || si == 0) return 0;
  sanitized[si] = 0;

  snprintf(token_out, token_sz, "lui_fc_%d_%lu", (int) getpid(),
           ++portal_req_seq);

  req = (portal_request_t *) calloc(1, sizeof(*req));
  if (req == 0) return 0;
  req->is_async = is_async;
  req->async_id = async_id;

  path_len = strlen("/org/freedesktop/portal/desktop/request/")
           + si + 1 + strlen(token_out) + 1;
  req->expected_path = (char *) malloc(path_len);
  if (req->expected_path == 0) {
    free(req);
    return 0;
  }
  snprintf(req->expected_path, path_len,
           "/org/freedesktop/portal/desktop/request/%s/%s",
           sanitized, token_out);

  req->expected_match = portal_build_match_rule(req->expected_path);
  if (req->expected_match == 0 || !portal_add_match_sync(req->expected_match)) {
    free(req->expected_match);
    free(req->expected_path);
    free(req);
    return 0;
  }

  req->next = portal_requests;
  portal_requests = req;
  return req;
}

static int portal_submit_call(portal_request_t *req, DBusMessage *call)
{
  DBusError err;
  DBusMessage *rep;
  DBusMessageIter it;
  const char *handle = 0;
  const char *sender = 0;

  rep = bus_call(call, &err);
  if (rep == 0 || p_dbus_error_is_set(&err)) {
    if (rep != 0) p_dbus_message_unref(rep);
    if (p_dbus_error_is_set(&err)) p_dbus_error_free(&err);
    return 0;
  }

  if (!p_dbus_message_iter_init(rep, &it)
      || p_dbus_message_iter_get_arg_type(&it) != DBUS_TYPE_OBJECT_PATH) {
    p_dbus_message_unref(rep);
    return 0;
  }
  p_dbus_message_iter_get_basic(&it, &handle);
  if (handle == 0 || handle[0] != '/') {
    p_dbus_message_unref(rep);
    return 0;
  }

  if (p_dbus_message_get_sender != 0) {
    sender = p_dbus_message_get_sender(rep);
    if (sender == 0 || sender[0] == 0) {
      p_dbus_message_unref(rep);
      return 0;
    }
    req->portal_sender = strdup(sender);
    if (req->portal_sender == 0) {
      p_dbus_message_unref(rep);
      return 0;
    }
  }

  if (strcmp(handle, req->expected_path) != 0) {
    req->actual_path = strdup(handle);
    if (req->actual_path == 0) {
      p_dbus_message_unref(rep);
      return 0;
    }
    req->actual_match = portal_build_match_rule(req->actual_path);
    if (req->actual_match != 0 && !portal_add_match_sync(req->actual_match)) {
      free(req->actual_match);
      req->actual_match = 0;
    }
  }

  p_dbus_message_unref(rep);
  return 1;
}

static DBusMessage *portal_build_open_call(const char *token, int dirs,
                                           int multi, value vfilters)
{
  DBusMessage *call = p_dbus_message_new_method_call(
      PORTAL_SERVICE, PORTAL_PATH, PORTAL_FC_IFACE, "OpenFile");
  DBusMessageIter it, opts;
  const char *parent = "";
  const char *title = "Open";
  dbus_bool_t modal = 1;
  dbus_bool_t multiple = multi ? 1 : 0;
  /* Match GTK fallback precedence: dirs wins when files defaults to true. */
  int directory = dirs != 0;
  int ok;
  if (call == 0) return 0;

  p_dbus_message_iter_init_append(call, &it);
  ok = p_dbus_message_iter_append_basic(&it, DBUS_TYPE_STRING, &parent)
    && p_dbus_message_iter_append_basic(&it, DBUS_TYPE_STRING, &title)
    && p_dbus_message_iter_open_container(&it, DBUS_TYPE_ARRAY, "{sv}", &opts)
    && portal_dict_add_string(&opts, "handle_token", token)
    && portal_dict_add_bool(&opts, "modal", modal)
    && portal_dict_add_bool(&opts, "multiple", multiple)
    && (!directory || portal_dict_add_bool(&opts, "directory", 1))
    && portal_dict_add_filters(&opts, vfilters)
    && p_dbus_message_iter_close_container(&it, &opts);
  if (!ok) {
    p_dbus_message_unref(call);
    return 0;
  }
  return call;
}

static DBusMessage *portal_build_save_call(const char *token,
                                           const char *current_name)
{
  DBusMessage *call = p_dbus_message_new_method_call(
      PORTAL_SERVICE, PORTAL_PATH, PORTAL_FC_IFACE, "SaveFile");
  DBusMessageIter it, opts;
  const char *parent = "";
  const char *title = "Save";
  dbus_bool_t modal = 1;
  int ok;
  if (call == 0) return 0;

  p_dbus_message_iter_init_append(call, &it);
  ok = p_dbus_message_iter_append_basic(&it, DBUS_TYPE_STRING, &parent)
    && p_dbus_message_iter_append_basic(&it, DBUS_TYPE_STRING, &title)
    && p_dbus_message_iter_open_container(&it, DBUS_TYPE_ARRAY, "{sv}", &opts)
    && portal_dict_add_string(&opts, "handle_token", token)
    && portal_dict_add_bool(&opts, "modal", modal)
    && (current_name == 0 || current_name[0] == 0
        || portal_dict_add_string(&opts, "current_name", current_name))
    && p_dbus_message_iter_close_container(&it, &opts);
  if (!ok) {
    p_dbus_message_unref(call);
    return 0;
  }
  return call;
}

static void portal_send_request_close(const char *handle_path)
{
  DBusMessage *call, *rep;
  DBusError err;
  if (session == 0 || handle_path == 0 || handle_path[0] != '/') return;
  if (p_dbus_connection_get_is_connected != 0
      && !p_dbus_connection_get_is_connected(session))
    return;
  call = p_dbus_message_new_method_call(PORTAL_SERVICE, handle_path,
                                        PORTAL_REQ_IFACE, "Close");
  if (call == 0) return;
  p_dbus_error_init(&err);
  caml_release_runtime_system();
  rep = p_dbus_connection_send_with_reply_and_block(session, call, 1000, &err);
  caml_acquire_runtime_system();
  p_dbus_message_unref(call);
  if (rep != 0) p_dbus_message_unref(rep);
  if (p_dbus_error_is_set(&err)) p_dbus_error_free(&err);
}

static int64_t monotonic_ms(void)
{
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0;
  return (int64_t) ts.tv_sec * 1000 + (int64_t) (ts.tv_nsec / 1000000);
}

static enum portal_result portal_wait_sync(portal_request_t *req,
                                           value *vcancel, value *verror)
{
  int has_cancel = Is_block(*vcancel);
  int64_t next_cancel_ms = has_cancel ? monotonic_ms() + 16 : 0;

  while (!req->completed
         && p_dbus_connection_dispatch(session) == DBUS_DISPATCH_DATA_REMAINS) {
  }

  while (!req->completed) {
    int fd = -1;
    int wait_ms = 100;
    if (!p_dbus_connection_get_is_connected(session))
      return PORTAL_CANCELED;

    /* When GTK is active (for example owning the clipboard), keep servicing
       GLib events with a bounded iteration budget so paste requests from the
       open portal picker do not stall. Portal-only sessions stay GTK-free. */
    if (gtk_ready && p_g_main_context_iteration != 0) {
      int spins = 0;
      while (spins++ < 64 && p_g_main_context_iteration(0, 0)) {
      }
      wait_ms = 16;
    }

    if (has_cancel) {
      int64_t now = monotonic_ms();
      if (now >= next_cancel_ms) {
        value res = caml_callback_exn(Field(*vcancel, 0), Val_unit);
        if (Is_exception_result(res)) {
          *verror = Extract_exception(res);
          return PORTAL_CANCELED;
        }
        if (Bool_val(res))
          return PORTAL_CANCELED;
        if (req->completed) break;
        next_cancel_ms = monotonic_ms() + 16;
      }
      now = monotonic_ms();
      wait_ms = next_cancel_ms > now ? (int) (next_cancel_ms - now) : 0;
      if (wait_ms > 16) wait_ms = 16;
    }

    if (p_dbus_connection_get_unix_fd(session, &fd) && fd >= 0) {
      struct pollfd pfd;
      int pr;
      pfd.fd = fd;
      pfd.events = POLLIN;
      pfd.revents = 0;
      caml_release_runtime_system();
      pr = poll(&pfd, 1, wait_ms);
      if (pr >= 0 || errno == EINTR)
        p_dbus_connection_read_write(session, 0);
      caml_acquire_runtime_system();
    } else {
      caml_release_runtime_system();
      p_dbus_connection_read_write(session, wait_ms);
      caml_acquire_runtime_system();
    }

    while (!req->completed
           && p_dbus_connection_dispatch(session) == DBUS_DISPATCH_DATA_REMAINS) {
    }
  }

  return req->response == 0 ? PORTAL_OK : PORTAL_CANCELED;
}

static enum portal_result portal_run_sync(DBusMessage *call,
                                          portal_request_t *req,
                                          value *vcancel, value *verror,
                                          char ***out_uris, size_t *out_count)
{
  enum portal_result status;
  *out_uris = 0;
  *out_count = 0;

  if (call == 0 || !portal_submit_call(req, call)) {
    portal_request_destroy(req);
    return PORTAL_UNAVAILABLE;
  }

  status = portal_wait_sync(req, vcancel, verror);
  if (status == PORTAL_OK) {
    *out_uris = req->uris;
    *out_count = req->uri_count;
    req->uris = 0;
    req->uri_count = 0;
    portal_request_destroy(req);
    return PORTAL_OK;
  }

  if (!req->completed) {
    char *close_path = strdup(req->actual_path != 0
                              ? req->actual_path : req->expected_path);
    portal_request_destroy(req);
    if (close_path != 0) {
      portal_send_request_close(close_path);
      free(close_path);
    }
  } else {
    portal_request_destroy(req);
  }
  return PORTAL_CANCELED;
}

static int portal_open_file_async(int dirs, int multi,
                                  value vfilters, int id)
{
  CAMLparam1(vfilters);
  char token[64];
  portal_request_t *req;
  DBusMessage *call;
  dbus_uint32_t min_ver = dirs ? 3 : 1;
  if (portal_file_chooser_version() < min_ver) CAMLreturnT(int, 0);
  req = portal_begin_request(token, sizeof(token), 1, id);
  if (req == 0) CAMLreturnT(int, 0);
  call = portal_build_open_call(token, dirs, multi, vfilters);
  if (call == 0 || !portal_submit_call(req, call)) {
    portal_request_destroy(req);
    CAMLreturnT(int, 0);
  }
  /* Dispatch any Response signal that arrived before the method reply so
     the result is queued for the next pump without stalling unix_fd polls.
     Do not dereference req afterwards: the filter frees completed async
     requests. */
  while (p_dbus_connection_dispatch(session) == DBUS_DISPATCH_DATA_REMAINS) {
  }
  CAMLreturnT(int, 1);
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

CAMLprim value lui_shx_portal_file_chooser_available(value unit)
{
  CAMLparam1(unit);
  CAMLreturn(Val_bool(portal_file_chooser_available()));
}

CAMLprim value lui_shx_can_present(value unit)
{
  CAMLparam1(unit);
  CAMLreturn(Val_bool(portal_file_chooser_available() || gtk_ready));
}

static value alloc_panel_result(int is_uris, char *const *items, size_t count)
{
  CAMLparam0();
  CAMLlocal4(vopt, vpair, varr, vs);
  size_t i;
  varr = caml_alloc((mlsize_t) count, 0);
  for (i = 0; i < count; i++) {
    vs = caml_copy_string(items[i]);
    Store_field(varr, i, vs);
  }
  vpair = caml_alloc(2, 0);
  Store_field(vpair, 0, Val_bool(is_uris));
  Store_field(vpair, 1, varr);
  vopt = caml_alloc(1, 0);
  Store_field(vopt, 0, vpair);
  CAMLreturn(vopt);
}

CAMLprim value lui_shx_open_panel(value vfiles, value vdirs,
                                  value vmulti, value vfilters, value vcancel)
{
  CAMLparam5(vfiles, vdirs, vmulti, vfilters, vcancel);
  CAMLlocal5(vopt, vpair, varr, vs, verror);
  void *dlg = 0;
  int response = -1;
  int dirs = Bool_val(vdirs);
  int multi = Bool_val(vmulti);
  dbus_uint32_t min_ver = dirs ? 3 : 1;
  vopt = Val_int(0);
  verror = Val_unit;

  if (portal_file_chooser_version() >= min_ver) {
    char token[64];
    portal_request_t *req = portal_begin_request(token, sizeof(token), 0, 0);
    if (req != 0) {
      DBusMessage *call = portal_build_open_call(token, dirs, multi,
                                                 vfilters);
      char **uris = 0;
      size_t uri_count = 0;
      enum portal_result pres = portal_run_sync(call, req, &vcancel, &verror,
                                                &uris, &uri_count);
      if (pres == PORTAL_OK) {
        size_t i;
        vopt = alloc_panel_result(1, uris, uri_count);
        for (i = 0; i < uri_count; i++) free(uris[i]);
        free(uris);
        CAMLreturn(vopt);
      }
      if (pres == PORTAL_CANCELED) {
        if (verror != Val_unit) caml_raise(verror);
        CAMLreturn(vopt);
      }
    }
  }

  if (gtk_ready) {
    /* GTK3 choosers cannot mix files and folders in one mode:
       folders win. */
    int action = dirs ? 2 /* SELECT_FOLDER */ : 0 /* OPEN */;
    dlg = p_gtk_file_chooser_native_new("Open", 0, action, "_Open",
                                        "_Cancel");
    if (dlg != 0) {
      mlsize_t nf = Wosize_val(vfilters);
      if (multi)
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
        vpair = caml_alloc(2, 0);
        Store_field(vpair, 0, Val_false);
        Store_field(vpair, 1, varr);
        vopt = caml_alloc(1, 0);
        Store_field(vopt, 0, vpair);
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
  int dirs = Bool_val(vdirs);
  int multi = Bool_val(vmulti);
  int id = Int_val(vid);
  int ok = 0;

  if (portal_open_file_async(dirs, multi, vfilters, id))
    CAMLreturn(Val_true);

  if (gtk_ready) {
    int action = dirs ? 2 /* SELECT_FOLDER */ : 0 /* OPEN */;
    dlg = p_gtk_file_chooser_native_new("Open", 0, action, "_Open",
                                        "_Cancel");
    if (dlg != 0) {
      mlsize_t nf = Wosize_val(vfilters);
      if (multi)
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
        asyncd->id = id;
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
  CAMLlocal5(vopt, vpair, varr, vs, verror);
  void *dlg = 0;
  int response = -1;
  vopt = Val_int(0);
  verror = Val_unit;

  if (portal_file_chooser_available()) {
    char token[64];
    portal_request_t *req = portal_begin_request(token, sizeof(token), 0, 0);
    if (req != 0) {
      const char *name = caml_string_length(vname) > 0 ? String_val(vname) : "";
      DBusMessage *call = portal_build_save_call(token, name);
      char **uris = 0;
      size_t uri_count = 0;
      enum portal_result pres = portal_run_sync(call, req, &vcancel, &verror,
                                                &uris, &uri_count);
      if (pres == PORTAL_OK) {
        size_t i;
        vopt = alloc_panel_result(1, uris, uri_count);
        for (i = 0; i < uri_count; i++) free(uris[i]);
        free(uris);
        CAMLreturn(vopt);
      }
      if (pres == PORTAL_CANCELED) {
        if (verror != Val_unit) caml_raise(verror);
        CAMLreturn(vopt);
      }
    }
  }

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
          varr = caml_alloc(1, 0);
          Store_field(varr, 0, vs);
          vpair = caml_alloc(2, 0);
          Store_field(vpair, 0, Val_false);
          Store_field(vpair, 1, varr);
          vopt = caml_alloc(1, 0);
          Store_field(vopt, 0, vpair);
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

/* Fallback when gio cannot launch: spawn xdg-open detached. */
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

CAMLprim value lui_shx_open_url(value vurl)
{
  CAMLparam1(vurl);
  int ok = 0;
  if (p_g_app_info_launch_default_for_uri != 0) {
    GError *err = 0;
    ok = p_g_app_info_launch_default_for_uri(String_val(vurl), 0,
                                             &err);
    if (err != 0) p_g_error_free(err);
  }
  if (!ok) ok = spawn_xdg_open(String_val(vurl));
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
    int timeout = (ev_len > 0 || ev_pending_len > 0) ? 0 : Int_val(vtimeout);
    if (p_dbus_connection_read_write != 0 && p_dbus_connection_dispatch != 0) {
      if (timeout > 0) {
        caml_release_runtime_system();
        p_dbus_connection_read_write(session, timeout);
        caml_acquire_runtime_system();
      } else {
        p_dbus_connection_read_write(session, 0);
      }
      while (p_dbus_connection_dispatch(session) == DBUS_DISPATCH_DATA_REMAINS) {
      }
    } else {
      p_dbus_connection_read_write_dispatch(session, timeout);
      drain_signals();
    }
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
CAMLprim value lui_shx_portal_file_chooser_available(value a) {
  (void)a; return unsupported(); }
CAMLprim value lui_shx_can_present(value a) {
  (void)a; return unsupported(); }
CAMLprim value lui_shx_open_panel(value a, value b, value c, value d, value e) {
  (void)a; (void)b; (void)c; (void)d; (void)e; return unsupported(); }
CAMLprim value lui_shx_open_panel_async(value a, value b, value c, value d, value e) {
  (void)a; (void)b; (void)c; (void)d; (void)e; return unsupported(); }
CAMLprim value lui_shx_save_panel(value a, value b) {
  (void)a; (void)b; return unsupported(); }
CAMLprim value lui_shx_open_url(value a) {
  (void)a; return unsupported(); }
CAMLprim value lui_shx_openurl_bus(value a, value b) {
  (void)a; (void)b; return unsupported(); }
CAMLprim value lui_shx_unix_fd(value a) {
  (void)a; return Val_int(-1); }
CAMLprim value lui_shx_test_push_event(value a, value b, value c) {
  (void)a; (void)b; (void)c; return unsupported(); }
CAMLprim value lui_shx_pump(value a) {
  (void)a; return unsupported(); }

#endif /* __linux__ */
