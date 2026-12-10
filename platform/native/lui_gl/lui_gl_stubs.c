/* glibc before 2.36 exposes RTLD_DEFAULT only when _GNU_SOURCE is defined
   before the first libc header. Other libcs declare it unconditionally.
   Linux-only so the macOS dlfcn.h and the Windows GetProcAddress path stay
   unchanged. */
#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE
#endif

/* Byte copies between OCaml Bytes and the bigarrays the GL bindings
   consume, so atlas, image and framebuffer pixels cross as one memcpy
   instead of an elementwise loop. */
#include <string.h>
#include <caml/mlvalues.h>
#include <caml/bigarray.h>
#include <caml/memory.h>
#include <caml/fail.h>
#include <limits.h>
#include <stdint.h>

#if defined(_WIN32)
#include <windows.h>
#define LUI_GL_CALL APIENTRY
#else
#include <dlfcn.h>
#define LUI_GL_CALL
#endif

/* lui_gl_blit_bytes_to_ba src src_off dst dst_off len */
value lui_gl_blit_bytes_to_ba(value src, value src_off, value dst,
                              value dst_off, value len)
{
  CAMLparam5(src, src_off, dst, dst_off, len);
  memcpy((char *)Caml_ba_data_val(dst) + Long_val(dst_off),
         (const char *)Bytes_val(src) + Long_val(src_off),
         (size_t)Long_val(len));
  CAMLreturn(Val_unit);
}

/* Keep the source rooted across the upload. A pointer-to-string FFI cell
   does not retain the temporary C string stored behind that pointer. */
CAMLprim value lui_gl_shader_source(value shader, value source)
{
  CAMLparam2(shader, source);
  typedef void (LUI_GL_CALL *shader_source_fn)(unsigned int, int, const char *const *, const int *);
  shader_source_fn submit;
#if defined(_WIN32)
  HMODULE library = GetModuleHandleA("opengl32.dll");
  typedef PROC (WINAPI *get_proc_fn)(LPCSTR);
  get_proc_fn get_proc = library ? (get_proc_fn)GetProcAddress(library, "wglGetProcAddress") : NULL;
  submit = get_proc ? (shader_source_fn)get_proc("glShaderSource") : NULL;
#else
  submit = (shader_source_fn)dlsym(RTLD_DEFAULT, "glShaderSource");
#endif
  if (!submit) caml_failwith("lui_gl: glShaderSource is unavailable in the active context");
  mlsize_t length = caml_string_length(source);
  if (length > INT_MAX) caml_invalid_argument("lui_gl: shader source is too large");
  const char *text = String_val(source);
  int count = (int)length;
  submit((unsigned int)Int_val(shader), 1, &text, &count);
  CAMLreturn(Val_unit);
}


/* glVertexAttribPointer through tgls boxes the integer offset into a
   ctypes pointer object for every attribute of every batch. Instance
   attributes are rebound once per batch, so that conversion dominated
   per-frame allocation on large scenes even though the GL call itself
   only changes VAO state. Resolve the entry point once and pass the
   offset directly; this renderer always uses float attributes. */
CAMLprim value lui_gl_vertex_attrib_pointer_float_offset(value index, value size,
                                                         value stride, value offset)
{
  CAMLparam4(index, size, stride, offset);
  typedef void (LUI_GL_CALL *vertex_attrib_pointer_fn)(unsigned int, int, unsigned int, unsigned char, int, const void *);
  static vertex_attrib_pointer_fn submit;
  if (!submit) {
#if defined(_WIN32)
    HMODULE library = GetModuleHandleA("opengl32.dll");
    typedef PROC (WINAPI *get_proc_fn)(LPCSTR);
    get_proc_fn get_proc = library ? (get_proc_fn)GetProcAddress(library, "wglGetProcAddress") : NULL;
    submit = get_proc ? (vertex_attrib_pointer_fn)get_proc("glVertexAttribPointer") : NULL;
#else
    submit = (vertex_attrib_pointer_fn)dlsym(RTLD_DEFAULT, "glVertexAttribPointer");
#endif
  }
  if (!submit) caml_failwith("lui_gl: glVertexAttribPointer is unavailable in the active context");
  submit((unsigned int)Int_val(index), Int_val(size), 0x1406 /* GL_FLOAT */, 0,
         Int_val(stride), (const void *)(intptr_t)Int_val(offset));
  CAMLreturn(Val_unit);
}

/* Resolve one GL entry point. The hot render loop uses these direct
   wrappers instead of tgls' ctypes/libffi calls: those wrappers allocate
   hundreds of bytes per integer-only call, while these calls neither
   allocate nor touch the OCaml runtime and are declared [@@noalloc]. */
static void *lui_gl_proc(const char *name)
{
#if defined(_WIN32)
  HMODULE library = GetModuleHandleA("opengl32.dll");
  typedef PROC (WINAPI *get_proc_fn)(LPCSTR);
  get_proc_fn get_proc = library ? (get_proc_fn)GetProcAddress(library, "wglGetProcAddress") : NULL;
  void *proc = get_proc ? (void *)get_proc(name) : NULL;
  /* wglGetProcAddress only serves extension entry points. Core OpenGL
     1.1 calls such as glEnable and glViewport are exported by the DLL. */
  if (!proc && library) proc = (void *)GetProcAddress(library, name);
  return proc;
#else
  return dlsym(RTLD_DEFAULT, name);
#endif
}

#define LUI_GL_RESOLVE(var, type, name) \
  if (!var) { \
    var = (type)lui_gl_proc(name); \
    if (!var) caml_failwith("lui_gl: " name " is unavailable in the active context"); \
  }

CAMLprim value lui_gl_use_program(value program)
{
  typedef void (LUI_GL_CALL *fn_t)(unsigned int);
  static fn_t fn;
  LUI_GL_RESOLVE(fn, fn_t, "glUseProgram");
  fn((unsigned int)Int_val(program));
  return Val_unit;
}

CAMLprim value lui_gl_bind_vertex_array(value array)
{
  typedef void (LUI_GL_CALL *fn_t)(unsigned int);
  static fn_t fn;
  LUI_GL_RESOLVE(fn, fn_t, "glBindVertexArray");
  fn((unsigned int)Int_val(array));
  return Val_unit;
}

CAMLprim value lui_gl_bind_buffer(value target, value buffer)
{
  typedef void (LUI_GL_CALL *fn_t)(unsigned int, unsigned int);
  static fn_t fn;
  LUI_GL_RESOLVE(fn, fn_t, "glBindBuffer");
  fn((unsigned int)Int_val(target), (unsigned int)Int_val(buffer));
  return Val_unit;
}

CAMLprim value lui_gl_active_texture(value texture)
{
  typedef void (LUI_GL_CALL *fn_t)(unsigned int);
  static fn_t fn;
  LUI_GL_RESOLVE(fn, fn_t, "glActiveTexture");
  fn((unsigned int)Int_val(texture));
  return Val_unit;
}

CAMLprim value lui_gl_bind_texture(value target, value texture)
{
  typedef void (LUI_GL_CALL *fn_t)(unsigned int, unsigned int);
  static fn_t fn;
  LUI_GL_RESOLVE(fn, fn_t, "glBindTexture");
  fn((unsigned int)Int_val(target), (unsigned int)Int_val(texture));
  return Val_unit;
}

CAMLprim value lui_gl_enable(value cap)
{
  typedef void (LUI_GL_CALL *fn_t)(unsigned int);
  static fn_t fn;
  LUI_GL_RESOLVE(fn, fn_t, "glEnable");
  fn((unsigned int)Int_val(cap));
  return Val_unit;
}

CAMLprim value lui_gl_disable(value cap)
{
  typedef void (LUI_GL_CALL *fn_t)(unsigned int);
  static fn_t fn;
  LUI_GL_RESOLVE(fn, fn_t, "glDisable");
  fn((unsigned int)Int_val(cap));
  return Val_unit;
}

CAMLprim value lui_gl_blend_func(value sfactor, value dfactor)
{
  typedef void (LUI_GL_CALL *fn_t)(unsigned int, unsigned int);
  static fn_t fn;
  LUI_GL_RESOLVE(fn, fn_t, "glBlendFunc");
  fn((unsigned int)Int_val(sfactor), (unsigned int)Int_val(dfactor));
  return Val_unit;
}

CAMLprim value lui_gl_blend_func_separate(value src_rgb, value dst_rgb, value src_alpha, value dst_alpha)
{
  typedef void (LUI_GL_CALL *fn_t)(unsigned int, unsigned int, unsigned int, unsigned int);
  static fn_t fn;
  LUI_GL_RESOLVE(fn, fn_t, "glBlendFuncSeparate");
  fn((unsigned int)Int_val(src_rgb), (unsigned int)Int_val(dst_rgb),
     (unsigned int)Int_val(src_alpha), (unsigned int)Int_val(dst_alpha));
  return Val_unit;
}

CAMLprim value lui_gl_scissor(value x, value y, value width, value height)
{
  typedef void (LUI_GL_CALL *fn_t)(int, int, int, int);
  static fn_t fn;
  LUI_GL_RESOLVE(fn, fn_t, "glScissor");
  fn(Int_val(x), Int_val(y), Int_val(width), Int_val(height));
  return Val_unit;
}

CAMLprim value lui_gl_draw_arrays_instanced(value mode, value first, value count, value instances)
{
  typedef void (LUI_GL_CALL *fn_t)(unsigned int, int, int, int);
  static fn_t fn;
  LUI_GL_RESOLVE(fn, fn_t, "glDrawArraysInstanced");
  fn((unsigned int)Int_val(mode), Int_val(first), Int_val(count), Int_val(instances));
  return Val_unit;
}

CAMLprim value lui_gl_viewport(value x, value y, value width, value height)
{
  typedef void (LUI_GL_CALL *fn_t)(int, int, int, int);
  static fn_t fn;
  LUI_GL_RESOLVE(fn, fn_t, "glViewport");
  fn(Int_val(x), Int_val(y), Int_val(width), Int_val(height));
  return Val_unit;
}
