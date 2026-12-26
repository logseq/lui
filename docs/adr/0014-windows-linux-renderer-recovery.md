# ADR 0014: Windows and Linux renderer recovery

Status: proposed

Date: 2026-12-20

## Context

A renderer can produce correct pixels in memory while the window stays blank.
The experimental [Win32 host](../../platform/native/lui_window_windows/main.ml)
and [Linux host](../../platform/native/lui_window_linux/main.ml) both have a
renderer fallback order. Today the [shared recovery code](../../platform/native/lui_window/lui_window.ml)
can only react to failures that reach it. It catches an exception during
rendering and tries the replacement once. An error in that second attempt
escapes the handler.

**Windows.** The host first tries D3D11 with a DXGI flip-model swap chain
on the existing HWND. Device creation tries hardware, then WARP. If
`Lui_d3d11.init_hwnd` fails, the host tries offscreen D3D11 with readback
to a GDI bitmap. The GL step is unavailable in this build. CPU rasterization
uses GDI directly. The [D3D11 binding](../../platform/native/lui_d3d11/lui_d3d11_stubs.c)
discards the result of `Present`. The host also ignores failed GDI blits.

**Linux.** The host tries offscreen Vulkan with readback and
[SDL software presentation](../../platform/native/lui_blit/lui_blit.ml),
then windowed OpenGL, then CPU rasterization with the same SDL presentation
path as Vulkan. Several failures bypass recovery.

- The host can select Vulkan without a working blit target. It catches
  `Lui_vulkan.Error` and `Lui_gl.Error` and returns zeroed bytes.
- The host ignores some upload and copy errors. The GL swap occurs
  outside the render handler.
- Creating the replacement SDL window or making the GL context current
  can raise an exception that stops the fallback sequence before CPU mode.

The [original Windows report](https://x.com/FarSideOfMoonvy/status/2133837628482924672)
describes a driver-specific rendering defect. Native Shell users reported
[monitor flicker with G-Sync](https://github.com/longbridge/nsh/issues/5979#issuecomment-7687516592)
and [clipped glyphs with GTK GPU renderers on Linux](https://github.com/longbridge/nsh/issues/6573).
These reports motivate tests for silent failures. They do not establish
that LUI has the same defects.

## Decision

Keep GPU acceleration first and preserve an independently selectable CPU
rasterizer. Make each host responsible for recovery through the final
window submission. This proposal covers only the experimental Windows and
Linux hosts.

Logseq keeps Electron on Windows and Linux. The WebView host, Apple SwiftUI,
mobile and web backends retain their current behavior.

### 1. Recover the whole frame

A windowed path is usable only when it can both draw and submit a frame.
The host owns one recovery decision for initialization, resize, draw,
readback, upload, copy and presentation. Keep native error codes at the
host boundary. Do not add GPU state to the application model or protocol.

- On success, advance the damage baseline. Submission alone cannot prove
  display, as described in [ADR 0013](0013-quiet-scroll-performance-evidence.md).
- While minimized or zero-sized, defer drawing until drawable again. Keep
  the frame dirty. Retry a known transient failure once on the next
  scheduled frame. Advance on a second failure or a permanent graphics error.
- On device loss, release affected resources immediately and advance without
  retrying the lost device. Apply the same rule if a replacement fails on
  its first frame. Each transition consumes a candidate, so persistent
  failure cannot cause an unbounded loop. Keep unrelated application
  exceptions visible to the caller.
- Preserve the retained scene, focus, selection and scroll position. Rebind
  input and accessibility if the native window changes. Discard stale
  damage history and submit a full repaint before resuming partial updates.
- If every path fails, report a terminal presentation error through the
  host's diagnostics. A no-op renderer can exercise a headless loop.
  It cannot count as recovery for an interactive window.

### 2. Respect each platform's presentation constraints

**Windows.** Check the [DXGI presentation result](https://learn.microsoft.com/en-us/windows/win32/api/dxgi/nf-dxgi-idxgiswapchain-present)
and capture the device removal reason before releasing a lost device.
For a removed or reset D3D11 device, skip D3D11 readback and switch to
CPU rendering. WARP still depends on D3D11. Use a fresh GDI-compatible
window when leaving a flip-model HWND, since [DXGI restricts GDI updates
on that window](https://learn.microsoft.com/en-us/windows/win32/direct3ddxgi/dxgi-flip-model).
Check both full and partial bitmap transfers.

**Linux.** Require a working blit target before accepting Vulkan in a
window. Propagate Vulkan draw and readback errors, SDL texture and copy
failures, SDL reset events and [GL swap failures](https://wiki.libsdl.org/SDL3/SDL_GL_SwapWindow)
to the same recovery decision. Recreate the SDL window with the flags
required by the next renderer. Preserve the user's window size where possible
and query the new drawable size and scale before repainting.
CPU mode bypasses LUI's Vulkan and GL code but still depends on SDL and
the display system. A failed SDL presenter needs fresh resources even
when the new rasterizer runs entirely on the CPU.

### 3. Give users a way out of silent failures

Keep `LUI_GPU=cpu` and `LUI_GPU=0` available before the first window opens.
Applications should offer a persistent CPU preference and a way to retry
acceleration. An explicit CPU override always wins. After repeated confirmed
GPU failures across launches, start in CPU mode and explain how to retry.
A generic crash or a shared SDL failure alone is insufficient evidence to
disable acceleration.

Provide a local, user-exportable report with the requested and active paths,
failure stage, native error, fallback history, OS build, adapter, driver,
display scale and refresh rate where available. Include the SDL video driver
on Linux. Exclude document content and screenshots. Defer driver exclusions
until a reproducible case identifies the affected versions and a way to
verify when the exclusion can be removed.

## Consequences and verification

Maintaining a CPU path costs testing time and can increase CPU use and
memory traffic at high resolutions. Making it the default requires measured
editing, scrolling and resize performance at 4K and high refresh rates.
Recreating a window can disrupt input, which makes recovery an interaction
test as well as a rendering test.

Before claiming recovery works, collect the following evidence.

1. Inject initialization failure, device loss, transient failure, failure of
   the replacement and exhaustion. Verify bounded attempts, resource release,
   a full repaint, subsequent partial updates and preserved editor state.
   Force SDL window creation and GL context activation to fail in separate
   runs and check that the host reaches CPU mode. Test a failed upload
   followed by an otherwise unchanged frame.
2. On Windows, verify visible output after DXGI failure and transition to
   GDI. Cover hardware, WARP, forced CPU, hybrid graphics and variable
   refresh displays. On Linux, exercise Vulkan readback, GL swap, SDL
   reset and forced CPU under both Wayland and X11. Cover Mesa and
   proprietary NVIDIA drivers where available.
3. On both platforms, check resize, minimize and restore, display changes,
   popup menus, text input and scrolling on real displays. Compare the same
   scene in accelerated and forced CPU modes. Record untested configurations
   explicitly. Headless pixel parity cannot establish compositor behavior.

This ADR changes no runtime behavior. Implementation changes to public APIs,
defaults or events must include examples in [the migration guide](../api-migrations.md).
