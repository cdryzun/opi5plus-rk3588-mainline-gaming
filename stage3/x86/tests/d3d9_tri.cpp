// d3d9_tri.exe - fixed-function rotating triangle benchmark (no shaders).
#include "bench_common.h"
#include <d3d9.h>

struct Vtx { float x, y, z; DWORD color; };
#define FVF (D3DFVF_XYZ | D3DFVF_DIFFUSE)

int main(int argc, char** argv) {
  BenchArgs a = parse_args(argc, argv);
  HWND hw = make_window("d3d9_tri", a.width, a.height);
  IDirect3D9* d3d = Direct3DCreate9(D3D_SDK_VERSION);
  if (!d3d) { print_error("d3d9", "Direct3DCreate9", 0); return 1; }

  std::string adapter = "unknown";
  D3DADAPTER_IDENTIFIER9 id = {};
  if (SUCCEEDED(d3d->GetAdapterIdentifier(D3DADAPTER_DEFAULT, 0, &id))) adapter = id.Description;

  D3DPRESENT_PARAMETERS pp = {};
  pp.Windowed = TRUE;
  pp.SwapEffect = D3DSWAPEFFECT_DISCARD;
  pp.BackBufferFormat = D3DFMT_UNKNOWN;
  pp.BackBufferWidth = a.width;
  pp.BackBufferHeight = a.height;
  pp.hDeviceWindow = hw;
  pp.PresentationInterval = a.vsync ? D3DPRESENT_INTERVAL_ONE : D3DPRESENT_INTERVAL_IMMEDIATE;

  IDirect3DDevice9* dev = nullptr;
  HRESULT hr = d3d->CreateDevice(D3DADAPTER_DEFAULT, D3DDEVTYPE_HAL, hw, D3DCREATE_SOFTWARE_VERTEXPROCESSING, &pp, &dev);
  if (FAILED(hr)) { print_error("d3d9", "CreateDevice", hr); return 1; }

  float aspect = (float)a.width / (float)a.height;
  Vtx tri[3] = {
    {  0.0f,  0.7f, 0.5f, 0xffff0000 },
    {  0.7f, -0.6f, 0.5f, 0xff00ff00 },
    { -0.7f, -0.6f, 0.5f, 0xff0000ff },
  };
  dev->SetRenderState(D3DRS_LIGHTING, FALSE);
  dev->SetRenderState(D3DRS_CULLMODE, D3DCULL_NONE);
  dev->SetRenderState(D3DRS_ZENABLE, FALSE);
  dev->SetFVF(FVF);

  std::vector<double> ft;
  double t0 = now_ms(), last = t0, end = t0 + a.seconds * 1000.0;
  size_t frames = 0;
  int rc = 0;
  while (true) {
    if (!pump()) { rc = 2; break; }
    double t = now_ms();
    if (t >= end) break;
    float ang = (float)((t - t0) * 0.002);
    float c = cosf(ang), s = sinf(ang);
    D3DMATRIX w = {};
    w._11 = c / aspect; w._12 = s; w._21 = -s / aspect; w._22 = c; w._33 = 1; w._44 = 1;
    // aspect correction applied on X; rotation about Z.
    dev->SetTransform(D3DTS_WORLD, &w);
    D3DMATRIX id4 = {}; id4._11 = id4._22 = id4._33 = id4._44 = 1;
    dev->SetTransform(D3DTS_VIEW, &id4);
    dev->SetTransform(D3DTS_PROJECTION, &id4);
    dev->Clear(0, nullptr, D3DCLEAR_TARGET, D3DCOLOR_XRGB(16, 16, 32), 1.0f, 0);
    HRESULT hr_b = dev->BeginScene();
    if (FAILED(hr_b)) { print_error("d3d9", "BeginScene", hr_b); dev->Release(); d3d->Release(); return 1; }
    HRESULT hr_d = dev->DrawPrimitiveUP(D3DPT_TRIANGLELIST, 1, tri, sizeof(Vtx));
    if (FAILED(hr_d)) { dev->EndScene(); print_error("d3d9", "DrawPrimitiveUP", hr_d); dev->Release(); d3d->Release(); return 1; }
    HRESULT hr_e = dev->EndScene();
    if (FAILED(hr_e)) { print_error("d3d9", "EndScene", hr_e); dev->Release(); d3d->Release(); return 1; }
    HRESULT hr_p = dev->Present(nullptr, nullptr, nullptr, nullptr);
    if (FAILED(hr_p)) { print_error("d3d9", "Present", hr_p); dev->Release(); d3d->Release(); return 1; }
    double t2 = now_ms();
    ft.push_back(t2 - last);
    last = t2;
    frames++;
  }
  double secs = (now_ms() - t0) / 1000.0;
  print_result("d3d9", frames, secs, ft, adapter, rc);
  dev->Release(); d3d->Release();
  return rc;
}
