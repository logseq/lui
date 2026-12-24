#include <caml/mlvalues.h>
#ifndef _WIN32
#include <sys/ioctl.h>
#include <unistd.h>
#endif

CAMLprim value lui_tui_size(value unit) {
#ifndef _WIN32
  struct winsize size;
  if (ioctl(STDOUT_FILENO, TIOCGWINSZ, &size) == 0)
    return Val_long(((intnat)size.ws_row << 16) | size.ws_col);
#endif
  return Val_long(0);
}
