// d3d11_tri.exe - rotating triangle benchmark using embedded DXBC (compiled offline by vkd3d-compiler).
#include "bench_common.h"
#include <d3d11.h>
#include <dxgi.h>
#include "tri_vs_dxbc.h"
#include "tri_ps_dxbc.h"

struct Vtx { float p[3]; float c[4]; };

int main(int argc, char** argv) {
  BenchArgs a = parse_args(argc, argv);
  HWND hw = make_window("d3d11_tri", a.width, a.height);

  DXGI_SWAP_CHAIN_DESC sd = {};
  sd.BufferCount = 2;
  sd.BufferDesc.Width = a.width;
  sd.BufferDesc.Height = a.height;
  sd.BufferDesc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
  sd.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
  sd.OutputWindow = hw;
  sd.SampleDesc.Count = 1;
  sd.Windowed = TRUE;
  sd.SwapEffect = DXGI_SWAP_EFFECT_DISCARD;

  D3D_FEATURE_LEVEL want[] = { D3D_FEATURE_LEVEL_11_1, D3D_FEATURE_LEVEL_11_0, D3D_FEATURE_LEVEL_10_1, D3D_FEATURE_LEVEL_10_0 };
  D3D_FEATURE_LEVEL got = D3D_FEATURE_LEVEL_10_0;
  ID3D11Device* dev = nullptr; ID3D11DeviceContext* ctx = nullptr; IDXGISwapChain* sc = nullptr;
  HRESULT hr = D3D11CreateDeviceAndSwapChain(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, 0, want, 4, D3D11_SDK_VERSION,
                                             &sd, &sc, &dev, &got, &ctx);
  if (FAILED(hr)) { print_error("d3d11", "D3D11CreateDeviceAndSwapChain", hr); return 1; }

  std::string adapter = "unknown";
  {
    IDXGIDevice* dd = nullptr;
    if (SUCCEEDED(dev->QueryInterface(__uuidof(IDXGIDevice), (void**)&dd))) {
      IDXGIAdapter* ad = nullptr;
      if (SUCCEEDED(dd->GetAdapter(&ad))) {
        DXGI_ADAPTER_DESC desc;
        if (SUCCEEDED(ad->GetDesc(&desc))) {
          char buf[256]; WideCharToMultiByte(CP_UTF8, 0, desc.Description, -1, buf, sizeof buf, nullptr, nullptr);
          adapter = buf;
        }
        ad->Release();
      }
      dd->Release();
    }
  }

  ID3D11Texture2D* bb = nullptr; ID3D11RenderTargetView* rtv = nullptr;
  hr = sc->GetBuffer(0, __uuidof(ID3D11Texture2D), (void**)&bb);
  if (FAILED(hr) || !bb) { print_error("d3d11", "GetBuffer", hr); return 1; }
  hr = dev->CreateRenderTargetView(bb, nullptr, &rtv);
  bb->Release();
  if (FAILED(hr)) { print_error("d3d11", "CreateRenderTargetView", hr); return 1; }

  ID3D11VertexShader* vs = nullptr; ID3D11PixelShader* ps = nullptr;
  if (FAILED(hr = dev->CreateVertexShader(tri_vs_dxbc, tri_vs_dxbc_len, nullptr, &vs))) { print_error("d3d11", "CreateVertexShader", hr); return 1; }
  if (FAILED(hr = dev->CreatePixelShader(tri_ps_dxbc, tri_ps_dxbc_len, nullptr, &ps))) { print_error("d3d11", "CreatePixelShader", hr); return 1; }

  D3D11_INPUT_ELEMENT_DESC il[] = {
    { "POSITION", 0, DXGI_FORMAT_R32G32B32_FLOAT,    0, 0,  D3D11_INPUT_PER_VERTEX_DATA, 0 },
    { "COLOR",    0, DXGI_FORMAT_R32G32B32A32_FLOAT, 0, 12, D3D11_INPUT_PER_VERTEX_DATA, 0 },
  };
  ID3D11InputLayout* layout = nullptr;
  if (FAILED(hr = dev->CreateInputLayout(il, 2, tri_vs_dxbc, tri_vs_dxbc_len, &layout))) { print_error("d3d11", "CreateInputLayout", hr); return 1; }

  Vtx tri[3] = {
    {{ 0.0f,  0.7f, 0.5f}, {1, 0, 0, 1}},
    {{ 0.7f, -0.6f, 0.5f}, {0, 1, 0, 1}},
    {{-0.7f, -0.6f, 0.5f}, {0, 0, 1, 1}},
  };
  D3D11_BUFFER_DESC bd = {}; bd.ByteWidth = sizeof tri; bd.Usage = D3D11_USAGE_IMMUTABLE; bd.BindFlags = D3D11_BIND_VERTEX_BUFFER;
  D3D11_SUBRESOURCE_DATA sr = { tri, 0, 0 };
  ID3D11Buffer* vb = nullptr;
  if (FAILED(hr = dev->CreateBuffer(&bd, &sr, &vb))) { print_error("d3d11", "CreateBuffer(vb)", hr); return 1; }

  float aspect = (float)a.width / (float)a.height;
  D3D11_BUFFER_DESC cbd = {}; cbd.ByteWidth = 16; cbd.Usage = D3D11_USAGE_DYNAMIC; cbd.BindFlags = D3D11_BIND_CONSTANT_BUFFER; cbd.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;
  ID3D11Buffer* cb = nullptr;
  if (FAILED(hr = dev->CreateBuffer(&cbd, nullptr, &cb))) { print_error("d3d11", "CreateBuffer(cb)", hr); return 1; }

  D3D11_VIEWPORT vp = { 0, 0, (float)a.width, (float)a.height, 0, 1 };
  UINT stride = sizeof(Vtx), offset = 0;
  const float clear[4] = { 0.06f, 0.06f, 0.12f, 1.0f };

  std::vector<double> ft;
  double t0 = now_ms(), last = t0, end = t0 + a.seconds * 1000.0;
  size_t frames = 0; int rc = 0;
  while (true) {
    if (!pump()) { rc = 2; break; }
    double t = now_ms();
    if (t >= end) break;
    float ang = (float)((t - t0) * 0.002);
    D3D11_MAPPED_SUBRESOURCE m;
    hr = ctx->Map(cb, 0, D3D11_MAP_WRITE_DISCARD, 0, &m);
    if (FAILED(hr)) { print_error("d3d11", "Map(cb)", hr); return 1; }
    {
      float* f = (float*)m.pData; f[0] = cosf(ang); f[1] = sinf(ang); f[2] = 1.0f / aspect; f[3] = 0;
      ctx->Unmap(cb, 0);
    }
    ctx->OMSetRenderTargets(1, &rtv, nullptr);
    ctx->RSSetViewports(1, &vp);
    ctx->ClearRenderTargetView(rtv, clear);
    ctx->IASetInputLayout(layout);
    ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    ctx->IASetVertexBuffers(0, 1, &vb, &stride, &offset);
    ctx->VSSetShader(vs, nullptr, 0);
    ctx->VSSetConstantBuffers(0, 1, &cb);
    ctx->PSSetShader(ps, nullptr, 0);
    ctx->Draw(3, 0);
    HRESULT hr_p = sc->Present(a.vsync ? 1 : 0, 0);
    if (FAILED(hr_p)) { print_error("d3d11", "Present", hr_p); return 1; }
    double t2 = now_ms();
    ft.push_back(t2 - last); last = t2; frames++;
  }
  double secs = (now_ms() - t0) / 1000.0;
  char extra[64]; snprintf(extra, sizeof extra, ",\"feature_level\":\"0x%x\"", (unsigned)got);
  print_result("d3d11", frames, secs, ft, adapter, rc, extra);
  ctx->ClearState(); ctx->Flush();
  return rc;
}
