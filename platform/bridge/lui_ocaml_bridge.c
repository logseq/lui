#include <stdint.h>
#include <string.h>

#if !defined(_WIN32)
#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#endif

#include <caml/callback.h>
#include <caml/mlvalues.h>
#include <caml/signals.h>
#include <caml/startup.h>

#include "lui_caml_dispatch.h"

#if defined(_WIN32)
#define LUI_EXPORT __declspec(dllexport)
#else
#define LUI_EXPORT __attribute__((visibility("default")))
#endif

typedef void (*lui_patch_callback)(const char *json);

/* Probe before startup: codes 258/260 retain the native host identity while
   declaring support for bounded virtual-row feedback. */
LUI_EXPORT int32_t lui_ocaml_virtual_rows_version(void) {
  return 1;
}

/* Shared viewport retention is initially implemented by the Apple host only. */
LUI_EXPORT int32_t lui_ocaml_virtual_viewport_version(void) {
#if defined(__APPLE__)
  return 1;
#else
  return 0;
#endif
}

static int runtime_started = 0;
static lui_patch_callback patch_callback = NULL;

#if !defined(_WIN32)
static void signal_ownership_failure(const char *operation, int error) {
  /* Returning to an embedding runtime with a damaged signal stack is unsafe.
     No OCaml or host callback may run on this infrastructure failure path. */
  fprintf(stderr, "lui bridge: %s: %s\n", operation, strerror(error));
  abort();
}

static void startup_preserving_host_signals(char **arguments) {
  stack_t host_stack;
  sigset_t startup_mask, host_mask;
  int error;

  if (sigaltstack(NULL, &host_stack) != 0) {
    signal_ownership_failure("query host alternate signal stack", errno);
  }
  if ((host_stack.ss_flags & SS_ONSTACK) != 0) {
    signal_ownership_failure("initialize OCaml from an active signal stack",
                             EINVAL);
  }

  /* OCaml startup installs its own alternate stack and disables that stack
     when its program's registration code returns. Defer asynchronous signals
     until the embedding host's stack has been restored, including the short
     interval between OCaml's cleanup and this function regaining control.
     Synchronous faults must remain deliverable during foreign execution. */
  if (sigfillset(&startup_mask) != 0 ||
      sigdelset(&startup_mask, SIGSEGV) != 0 ||
      sigdelset(&startup_mask, SIGBUS) != 0 ||
      sigdelset(&startup_mask, SIGILL) != 0 ||
      sigdelset(&startup_mask, SIGFPE) != 0 ||
      sigdelset(&startup_mask, SIGTRAP) != 0) {
    signal_ownership_failure("prepare OCaml startup signal mask", errno);
  }
#if defined(SIGSYS)
  if (sigdelset(&startup_mask, SIGSYS) != 0) {
    signal_ownership_failure("preserve synchronous system-call signal", errno);
  }
#endif
#if defined(SIGEMT)
  if (sigdelset(&startup_mask, SIGEMT) != 0) {
    signal_ownership_failure("preserve synchronous emulator signal", errno);
  }
#endif
  error = pthread_sigmask(SIG_BLOCK, &startup_mask, &host_mask);
  if (error != 0) {
    signal_ownership_failure("defer OCaml startup signals", error);
  }

  caml_startup(arguments);

  /* Originally disabled stacks stay disabled. Restoring a disabled stack's
     unspecified pointer/size is invalid on some Unix implementations. */
  if ((host_stack.ss_flags & SS_DISABLE) == 0 &&
      sigaltstack(&host_stack, NULL) != 0) {
    signal_ownership_failure("restore host alternate signal stack", errno);
  }
  error = pthread_sigmask(SIG_SETMASK, &host_mask, NULL);
  if (error != 0) {
    signal_ownership_failure("restore host signal mask", error);
  }
}
#endif

/* Lock discipline: after lui_ocaml_start the host thread does NOT hold the
   OCaml runtime lock between calls, so OCaml worker domains keep running
   (stop-the-world GC included) while the host sits in its event loop. Every
   exported entry re-acquires the lock with caml_leave_blocking_section() on
   the way in and releases it with caml_enter_blocking_section() on the way
   out — including lui_ocaml_start, whose caml_startup leaves the lock held.
   caml_named_value runs only while the lock is held. Callers must be
   OCaml-registered threads and must not re-enter these functions from inside
   the patch callback, which runs while the lock is held.

   A dispatch may flush more than once. The OCaml side joins those batches
   with newlines; each line is delivered as its own callback so a re-entrant
   flush cannot drop a batch. */

static void deliver(const char *json) {
  if (patch_callback != NULL) {
    patch_callback(json);
  }
}

#define LUI_NODE_EXPORT(c_name, callback_name)                                \
  LUI_EXPORT int32_t c_name(int64_t node) {                                   \
    int32_t accepted;                                                         \
    caml_leave_blocking_section();                                            \
    accepted = lui_dispatch_node(callback_name, node, deliver);               \
    caml_enter_blocking_section();                                            \
    return accepted;                                                          \
  }

LUI_EXPORT int32_t lui_ocaml_start(lui_patch_callback callback,
                                   int32_t platform_code, int32_t host_code) {
  int32_t accepted = 0;
  patch_callback = callback;
  if (!runtime_started) {
#if defined(_WIN32)
    char_os *arguments[] = {(char_os *)L"lui_ocaml", NULL};
    caml_startup(arguments);
#else
    char *arguments[] = {"lui_ocaml", NULL};
    startup_preserving_host_signals(arguments);
#endif
    runtime_started = 1;
  } else {
    caml_leave_blocking_section();
  }
  accepted = lui_dispatch_init("lui_ocaml_init", platform_code, host_code,
                               deliver);
  caml_enter_blocking_section();
  return accepted;
}

LUI_NODE_EXPORT(lui_ocaml_appear, "lui_ocaml_appear")
LUI_NODE_EXPORT(lui_ocaml_press, "lui_ocaml_press")
LUI_NODE_EXPORT(lui_ocaml_pointer_enter, "lui_ocaml_pointer_enter")
LUI_NODE_EXPORT(lui_ocaml_pointer_leave, "lui_ocaml_pointer_leave")
LUI_NODE_EXPORT(lui_ocaml_long_press, "lui_ocaml_long_press")
LUI_NODE_EXPORT(lui_ocaml_submit, "lui_ocaml_submit")
LUI_NODE_EXPORT(lui_ocaml_dismiss, "lui_ocaml_dismiss")
LUI_NODE_EXPORT(lui_ocaml_double_press, "lui_ocaml_double_press")
LUI_NODE_EXPORT(lui_ocaml_radio_changed, "lui_ocaml_radio_changed")
LUI_NODE_EXPORT(lui_ocaml_load, "lui_ocaml_load")
LUI_NODE_EXPORT(lui_ocaml_navigate_previous, "lui_ocaml_navigate_previous")
LUI_NODE_EXPORT(lui_ocaml_navigate_next, "lui_ocaml_navigate_next")

LUI_EXPORT int32_t lui_ocaml_navigation_key_utf8(int64_t node, const char *key,
                                                 int32_t length, int32_t shift) {
  int32_t accepted;
  if (key == NULL || length < 0) return 0;
  caml_leave_blocking_section();
  accepted = lui_dispatch_text_bool("lui_ocaml_navigation_key", node, key,
                                     length, shift, deliver);
  caml_enter_blocking_section();
  return accepted;
}

LUI_EXPORT int32_t lui_ocaml_environment_changed(int64_t node, double width,
                                                   int32_t dark) {
  caml_leave_blocking_section();
  int32_t accepted = lui_dispatch_environment("lui_ocaml_environment_changed",
                                              node, width, dark, deliver);
  caml_enter_blocking_section();
  return accepted;
}

LUI_EXPORT int32_t lui_ocaml_frame_changed(int64_t node, double x, double y,
                                           double width, double height) {
  caml_leave_blocking_section();
  int32_t accepted = lui_dispatch_frame("lui_ocaml_frame_changed", node, x, y,
                                       width, height, deliver);
  caml_enter_blocking_section();
  return accepted;
}

LUI_EXPORT int32_t lui_ocaml_scroll_edges(int64_t node, int32_t at_start,
                                         int32_t at_end) {
  int32_t accepted;
  caml_leave_blocking_section();
  accepted = lui_dispatch_node_bools("lui_ocaml_scroll_edges", node, at_start,
                                      at_end, deliver);
  caml_enter_blocking_section();
  return accepted;
}

LUI_EXPORT int32_t lui_ocaml_scroll_phase_utf8(int64_t node, const char *phase,
                                                int32_t byte_length) {
  int32_t accepted;
  caml_leave_blocking_section();
  accepted = lui_dispatch_bytes("lui_ocaml_scroll_phase", node, phase,
                                byte_length, deliver);
  caml_enter_blocking_section();
  return accepted;
}

LUI_EXPORT int32_t lui_ocaml_scroll_phase(int64_t node, const char *phase) {
  if (phase == NULL) {
    return 0;
  }
  return lui_ocaml_scroll_phase_utf8(node, phase, (int32_t)strlen(phase));
}

LUI_EXPORT int32_t lui_ocaml_stop(void) {
  int32_t accepted;
  caml_leave_blocking_section();
  accepted = lui_dispatch_unit("lui_ocaml_dispose", deliver);
  caml_enter_blocking_section();
  return accepted;
}

/* Press carrying the host's modifier state at tap time. `modifiers` is a
   bitmask: 1=ctrl, 2=shift, 4=command/meta, 8=secondary (right click). */
LUI_EXPORT int32_t lui_ocaml_press_ex(int64_t node, int32_t modifiers) {
  int32_t accepted;
  const value *callback;
  caml_leave_blocking_section();
  callback = caml_named_value("lui_ocaml_press_ex");
  if (callback == NULL) {
    accepted = lui_dispatch_node("lui_ocaml_press", node, deliver);
  } else {
    accepted = lui_dispatch_node_int("lui_ocaml_press_ex", node, modifiers,
                                     deliver);
  }
  caml_enter_blocking_section();
  return accepted;
}

/* Keep the original C-string exports for existing Swift hosts. Length-carrying
 * exports preserve embedded NULs for runtimes using the complete wire payload. */
#define LUI_POINTER_EXPORT(function_name, callback_name)                         \
  LUI_EXPORT int32_t function_name##_utf8(                                       \
      int64_t node, double x, double y, int32_t modifiers, int32_t button,        \
      const char *target_class, int32_t class_length) {                          \
    int32_t accepted;                                                          \
    if (class_length < 0 || (target_class == NULL && class_length != 0))        \
      return 0;                                                               \
    caml_leave_blocking_section();                                             \
    accepted = lui_dispatch_pointer(callback_name, node, x, y, modifiers,       \
                                     button, target_class, class_length, deliver); \
    caml_enter_blocking_section();                                             \
    return accepted;                                                          \
  }                                                                           \
  LUI_EXPORT int32_t function_name(                                             \
      int64_t node, double x, double y, int32_t modifiers, int32_t button,        \
      const char *target_class) {                                              \
    return function_name##_utf8(                                               \
        node, x, y, modifiers, button, target_class,                            \
        target_class != NULL ? (int32_t)strlen(target_class) : 0);               \
  }

LUI_POINTER_EXPORT(lui_ocaml_press_detail, "lui_ocaml_press_detail")
LUI_POINTER_EXPORT(lui_ocaml_pointer_down, "lui_ocaml_pointer_down")
LUI_POINTER_EXPORT(lui_ocaml_pointer_up, "lui_ocaml_pointer_up")
LUI_POINTER_EXPORT(lui_ocaml_pointer_move, "lui_ocaml_pointer_move")
LUI_POINTER_EXPORT(lui_ocaml_pointer_cancel, "lui_ocaml_pointer_cancel")
LUI_POINTER_EXPORT(lui_ocaml_context_menu_press, "lui_ocaml_context_menu_press")

#undef LUI_POINTER_EXPORT

LUI_EXPORT int32_t lui_ocaml_text_changed_utf8(int64_t node, const char *text,
                                               int32_t byte_length) {
  int32_t accepted;
  caml_leave_blocking_section();
  accepted = lui_dispatch_bytes("lui_ocaml_text_changed", node, text,
                                byte_length, deliver);
  caml_enter_blocking_section();
  return accepted;
}

LUI_EXPORT int32_t lui_ocaml_text_changed(int64_t node, const char *text) {
  if (text == NULL) {
    return 0;
  }
  return lui_ocaml_text_changed_utf8(node, text, (int32_t)strlen(text));
}

LUI_EXPORT int32_t lui_ocaml_selection_changed(int64_t node, int64_t anchor,
                                               int64_t head) {
  int32_t accepted;
  if (node <= 0 || node > Max_long || anchor < 0 || anchor > Max_long ||
      head < 0 || head > Max_long) {
    return 0;
  }
  caml_leave_blocking_section();
  accepted = lui_dispatch_node_int_pair("lui_ocaml_selection_changed", node,
                                        anchor, head, deliver);
  caml_enter_blocking_section();
  return accepted;
}

LUI_EXPORT int32_t lui_ocaml_picked_utf8(int64_t node, const char *payload,
                                         int32_t byte_length) {
  int32_t accepted;
  caml_leave_blocking_section();
  accepted = lui_dispatch_bytes("lui_ocaml_picked", node, payload, byte_length,
                                deliver);
  caml_enter_blocking_section();
  return accepted;
}

LUI_EXPORT int32_t lui_ocaml_picked(int64_t node, const char *payload) {
  if (payload == NULL) {
    return 0;
  }
  return lui_ocaml_picked_utf8(node, payload, (int32_t)strlen(payload));
}

LUI_EXPORT int32_t lui_ocaml_focus_within_changed(int64_t node, int32_t within) {
  int32_t accepted;
  caml_leave_blocking_section();
  accepted = lui_dispatch_node_bool("lui_ocaml_focus_within_changed", node, within,
                                    deliver);
  caml_enter_blocking_section();
  return accepted;
}

LUI_EXPORT int32_t lui_ocaml_toggle_changed(int64_t node, int32_t checked) {
  int32_t accepted;
  caml_leave_blocking_section();
  accepted = lui_dispatch_node_bool("lui_ocaml_toggle_changed", node, checked,
                                    deliver);
  caml_enter_blocking_section();
  return accepted;
}

LUI_EXPORT int32_t lui_ocaml_toggle_changed_detail(int64_t node, int32_t checked,
                                                   int32_t modifiers) {
  int32_t accepted;
  caml_leave_blocking_section();
  accepted = lui_dispatch_node_bool_int("lui_ocaml_toggle_changed_detail", node,
                                         checked, modifiers, deliver);
  caml_enter_blocking_section();
  return accepted;
}

LUI_EXPORT int32_t lui_ocaml_slider_changed(int64_t node, double fraction) {
  int32_t accepted;
  caml_leave_blocking_section();
  accepted = lui_dispatch_node_double("lui_ocaml_slider_changed", node,
                                      fraction, deliver);
  caml_enter_blocking_section();
  return accepted;
}

LUI_EXPORT int32_t lui_ocaml_visible_range(int64_t node, int64_t first,
                                           int64_t last) {
  int32_t accepted;
  caml_leave_blocking_section();
  accepted = lui_dispatch_visible_range("lui_ocaml_visible_range", node, first,
                                        last, deliver);
  caml_enter_blocking_section();
  return accepted;
}

LUI_EXPORT int32_t lui_ocaml_virtual_window(int64_t node, int64_t generation,
                                           int64_t first, int64_t last,
                                           const int64_t *pins, int32_t count) {
  int32_t accepted;
  if (node <= 0 || node > Max_long || generation <= 0 || generation > Max_long ||
      first < 0 || last < first || last > Max_long || count < 0 ||
      (count > 0 && pins == NULL)) return 0;
  for (int32_t index = 0; index < count; index++) {
    if (pins[index] <= 0 || pins[index] > Max_long) return 0;
  }
  caml_leave_blocking_section();
  accepted = lui_dispatch_virtual_window("lui_ocaml_virtual_window", node,
      generation, first, last, pins, count, deliver);
  caml_enter_blocking_section();
  return accepted;
}

LUI_EXPORT int32_t lui_ocaml_virtual_retention_utf8(
    int64_t owner, int64_t ticket, const char *receipt, int32_t length) {
  int32_t accepted;
  if (owner <= 0 || owner > Max_long || ticket <= 0 || ticket > Max_long ||
      receipt == NULL || length < 0) {
    return 0;
  }
  caml_leave_blocking_section();
  accepted = lui_dispatch_virtual_retention(
      "lui_ocaml_virtual_retention_utf8", owner, ticket, receipt, length,
      deliver);
  caml_enter_blocking_section();
  return accepted;
}

LUI_EXPORT int32_t lui_ocaml_scroll_completed(int64_t node, int64_t token,
                                              const char *outcome) {
  int32_t accepted;
  int32_t length;
  if (outcome == NULL) {
    return 0;
  }
  length = (int32_t)strlen(outcome);
  caml_leave_blocking_section();
  accepted = lui_dispatch_scroll_completed("lui_ocaml_scroll_completed", node,
                                           token, outcome, length, deliver);
  caml_enter_blocking_section();
  return accepted;
}

LUI_EXPORT int32_t lui_ocaml_extension_event_utf8(
    int64_t node, const char *identifier, int32_t identifier_len,
    const char *name, int32_t name_len, const char *json_values,
    int32_t json_len) {
  int32_t accepted;
  if (identifier == NULL || name == NULL || identifier_len < 0 ||
      name_len < 0) {
    return 0;
  }
  caml_leave_blocking_section();
  accepted = lui_dispatch_extension(
      "lui_ocaml_extension_event", node, identifier, identifier_len, name,
      name_len, json_values != NULL ? json_values : "",
      json_values != NULL && json_len >= 0 ? json_len : 0, deliver);
  caml_enter_blocking_section();
  return accepted;
}

LUI_EXPORT int32_t lui_ocaml_extension_event(int64_t node, const char *identifier,
                                             const char *name,
                                             const char *json_values) {
  if (identifier == NULL || name == NULL) {
    return 0;
  }
  return lui_ocaml_extension_event_utf8(
      node, identifier, (int32_t)strlen(identifier), name, (int32_t)strlen(name),
      json_values, json_values != NULL ? (int32_t)strlen(json_values) : 0);
}

/* Host recovery: deliver a full-tree batch at the runtime's current
   generation. The host clears its mirror, then applies the batch. */
LUI_EXPORT int32_t lui_ocaml_resync(void) {
  int32_t accepted;
  caml_leave_blocking_section();
  accepted = lui_dispatch_unit("lui_ocaml_resync", deliver);
  caml_enter_blocking_section();
  return accepted;
}

/* After any call returns 0: hands `receiver` one JSON object
   {"bridge","phase","node"?,"message","recovery":"resync"} describing the
   OCaml failure, then clears it. Returns 1 when a diagnostic was delivered.
   The host mirror is stale after such a failure; call lui_ocaml_resync. */
LUI_EXPORT int32_t lui_ocaml_last_error(lui_patch_callback receiver) {
  int32_t found;
  caml_leave_blocking_section();
  found = lui_dispatch_last_error("lui_ocaml_last_error", receiver);
  caml_enter_blocking_section();
  return found;
}

/* Application clock. The host owns only the wakeup: after any call, read
   lui_ocaml_clock_next_delay and, when it is >= 0, call
   lui_ocaml_clock_tick with its monotonic time in milliseconds once that
   many milliseconds have passed. Timer patches are delivered like an
   event's. A driver pauses the clock to make host ticks no-ops and steps it
   with lui_ocaml_clock_advance. */
LUI_EXPORT int32_t lui_ocaml_clock_tick(double now_ms) {
  int32_t accepted;
  caml_leave_blocking_section();
  accepted = lui_dispatch_double("lui_ocaml_clock_tick", now_ms, deliver);
  caml_enter_blocking_section();
  return accepted;
}

LUI_EXPORT int32_t lui_ocaml_clock_advance(double ms) {
  int32_t accepted;
  caml_leave_blocking_section();
  accepted = lui_dispatch_double("lui_ocaml_clock_advance", ms, deliver);
  caml_enter_blocking_section();
  return accepted;
}

LUI_EXPORT int32_t lui_ocaml_clock_set_paused(int32_t paused) {
  int32_t accepted;
  caml_leave_blocking_section();
  accepted = lui_dispatch_bool("lui_ocaml_clock_set_paused", paused, deliver);
  caml_enter_blocking_section();
  return accepted;
}

/* Milliseconds until the next lui_ocaml_clock_tick is due; negative when
   no timer is pending, the clock is paused or the app is not started. */
LUI_EXPORT double lui_ocaml_clock_next_delay(void) {
  double delay;
  caml_leave_blocking_section();
  delay = lui_dispatch_query_double("lui_ocaml_clock_next_delay", -1.0);
  caml_enter_blocking_section();
  return delay;
}

/* Agent channel: one lui-agent request, a flat JSON object such as
   {"op":"press","selector":"text:Save"}. Patch batches produced by the
   request's action go to the patch callback given to lui_ocaml_start, then
   `reply` receives the reply object. Returns 1 when answered, including
   {"ok":false,...}, and 0 when the request was refused: read
   lui_ocaml_last_error and resync as after any refused call. */
LUI_EXPORT int32_t lui_ocaml_agent_utf8(const char *request, int32_t length,
                                        lui_patch_callback reply) {
  int32_t accepted;
  caml_leave_blocking_section();
  accepted = lui_dispatch_agent("lui_ocaml_agent", request, length, reply,
                                deliver);
  caml_enter_blocking_section();
  return accepted;
}

LUI_EXPORT int32_t lui_ocaml_agent(const char *request,
                                   lui_patch_callback reply) {
  return lui_ocaml_agent_utf8(
      request, request != NULL ? (int32_t)strlen(request) : 0, reply);
}

LUI_EXPORT int64_t lui_ocaml_root_node(void) {
  int64_t node;
  caml_leave_blocking_section();
  node = lui_dispatch_root("lui_ocaml_root_node");
  caml_enter_blocking_section();
  return node;
}
