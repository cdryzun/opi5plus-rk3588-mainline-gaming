// Shared helpers for the d3d*_tri / d3d12_probe test programs (header-only, mingw-w64, no CRT extras).
#pragma once
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <algorithm>
#include <string>
#include <vector>

struct BenchArgs {
  double seconds = 5.0;
  int width = 800;
  int height = 480;
  int vsync = 0;
};

static BenchArgs parse_args(int argc, char** argv) {
  BenchArgs a;
  for (int i = 1; i < argc; i++) {
    if (!strcmp(argv[i], "--seconds") && i + 1 < argc) a.seconds = atof(argv[++i]);
    else if (!strcmp(argv[i], "--width") && i + 1 < argc) a.width = atoi(argv[++i]);
    else if (!strcmp(argv[i], "--height") && i + 1 < argc) a.height = atoi(argv[++i]);
    else if (!strcmp(argv[i], "--vsync")) a.vsync = 1;
  }
  if (a.seconds <= 0) a.seconds = 5.0;
  if (a.width < 64) a.width = 64;
  if (a.height < 64) a.height = 64;
  return a;
}

static double now_ms() {
  static LARGE_INTEGER f = [] { LARGE_INTEGER x; QueryPerformanceFrequency(&x); return x; }();
  LARGE_INTEGER c; QueryPerformanceCounter(&c);
  return (double)c.QuadPart * 1000.0 / (double)f.QuadPart;
}

static std::string json_escape(const std::string& s) {
  std::string o;
  for (unsigned char c : s) {
    if (c == '"' || c == '\\') { o += '\\'; o += (char)c; }
    else if (c < 0x20) { char b[8]; snprintf(b, sizeof b, "\\u%04x", c); o += b; }
    else o += (char)c;
  }
  return o;
}

static LRESULT CALLBACK bench_wndproc(HWND h, UINT m, WPARAM w, LPARAM l) {
  if (m == WM_CLOSE || m == WM_DESTROY) { PostQuitMessage(0); return 0; }
  return DefWindowProcA(h, m, w, l);
}

static HWND make_window(const char* title, int w, int h) {
  WNDCLASSA wc = {};
  wc.lpfnWndProc = bench_wndproc;
  wc.hInstance = GetModuleHandleA(nullptr);
  wc.hCursor = LoadCursorA(nullptr, IDC_ARROW);
  wc.lpszClassName = "BenchWnd";
  RegisterClassA(&wc);
  RECT r = {0, 0, w, h};
  AdjustWindowRect(&r, WS_OVERLAPPEDWINDOW, FALSE);
  HWND hw = CreateWindowA("BenchWnd", title, WS_OVERLAPPEDWINDOW | WS_VISIBLE, 0, 0, r.right - r.left, r.bottom - r.top,
                          nullptr, nullptr, wc.hInstance, nullptr);
  return hw;
}

// Returns false when WM_QUIT was received.
static bool pump() {
  MSG msg;
  while (PeekMessageA(&msg, nullptr, 0, 0, PM_REMOVE)) {
    if (msg.message == WM_QUIT) return false;
    TranslateMessage(&msg);
    DispatchMessageA(&msg);
  }
  return true;
}

static double percentile(std::vector<double> v, double p) {
  if (v.empty()) return 0;
  std::sort(v.begin(), v.end());
  size_t i = (size_t)std::min<double>(v.size() - 1, std::floor(p * (v.size() - 1) + 0.5));
  return v[i];
}

static void print_result(const char* api, size_t frames, double seconds, const std::vector<double>& ft,
                         const std::string& adapter, int exitcode, const char* extra = "") {
  double avg = 0;
  for (double x : ft) avg += x;
  if (!ft.empty()) avg /= ft.size();
  double fps = seconds > 0 ? frames / seconds : 0;
  printf("{\"api\":\"%s\",\"frames\":%zu,\"seconds\":%.3f,\"fps\":%.2f,\"frame_ms_avg\":%.3f,\"frame_ms_p95\":%.3f,"
         "\"adapter\":\"%s\",\"exit\":%d%s}\n",
         api, frames, seconds, fps, avg, percentile(ft, 0.95), json_escape(adapter).c_str(), exitcode, extra);
  fflush(stdout);
}

[[maybe_unused]] static void print_error(const char* api, const char* stage, long hr, int exitcode = 1) {
  printf("{\"api\":\"%s\",\"frames\":0,\"seconds\":0,\"fps\":0,\"frame_ms_avg\":0,\"frame_ms_p95\":0,"
         "\"adapter\":\"\",\"exit\":%d,\"error_stage\":\"%s\",\"hresult\":\"0x%08lx\"}\n",
         api, exitcode, stage, (unsigned long)hr);
  fflush(stdout);
}
