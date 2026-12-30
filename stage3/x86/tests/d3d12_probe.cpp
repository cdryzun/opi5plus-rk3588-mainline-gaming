// d3d12_probe.exe - D3D12 capability probe + optional swapchain clear loop.
//  Tries feature levels 12_2, 12_1, 12_0, 11_1, 11_0 (highest first), creates a direct queue,
//  queries the highest shader model, then (unless --probe-only) clears a flip-model swapchain for --seconds.
//  d3d12.dll / dxgi.dll are loaded dynamically so a missing DLL is reported in JSON rather than as a loader error.
#include "bench_common.h"
#include <cstdint>
#include <d3d12.h>
#include <dxgi1_4.h>

typedef HRESULT(WINAPI* PFN_CREATE_DEVICE)(IUnknown*, D3D_FEATURE_LEVEL, REFIID, void**);
typedef HRESULT(WINAPI* PFN_CREATE_FACTORY1)(REFIID, void**);

static const struct { D3D_FEATURE_LEVEL fl; const char* name; } kLevels[] = {
  { D3D_FEATURE_LEVEL_12_2, "12_2" }, { D3D_FEATURE_LEVEL_12_1, "12_1" }, { D3D_FEATURE_LEVEL_12_0, "12_0" },
  { D3D_FEATURE_LEVEL_11_1, "11_1" }, { D3D_FEATURE_LEVEL_11_0, "11_0" },
};

static std::string g_tried;  // JSON array body

static int fail(const char* stage, HRESULT hr) {
  printf("{\"api\":\"d3d12\",\"frames\":0,\"seconds\":0,\"fps\":0,\"frame_ms_avg\":0,\"frame_ms_p95\":0,\"adapter\":\"\","
         "\"exit\":1,\"error_stage\":\"%s\",\"hresult\":\"0x%08lx\",\"feature_level\":null,\"tried\":[%s]}\n",
         stage, (unsigned long)hr, g_tried.c_str());
  fflush(stdout);
  return 1;
}

int main(int argc, char** argv) {
  BenchArgs a = parse_args(argc, argv);
  bool probe_only = false;
  for (int i = 1; i < argc; i++) if (!strcmp(argv[i], "--probe-only")) probe_only = true;

  HMODULE m12 = LoadLibraryA("d3d12.dll");
  if (!m12) return fail("LoadLibrary(d3d12.dll)", HRESULT_FROM_WIN32(GetLastError()));
  PFN_CREATE_DEVICE create = (PFN_CREATE_DEVICE)GetProcAddress(m12, "D3D12CreateDevice");
  if (!create) return fail("GetProcAddress(D3D12CreateDevice)", E_FAIL);

  ID3D12Device* dev = nullptr; const char* flname = nullptr; HRESULT last_hr = E_FAIL;
  for (auto& L : kLevels) {
    ID3D12Device* d = nullptr;
    HRESULT hr = create(nullptr, L.fl, __uuidof(ID3D12Device), (void**)&d);
    last_hr = hr;
    char b[96]; snprintf(b, sizeof b, "%s{\"fl\":\"%s\",\"hresult\":\"0x%08lx\"}", g_tried.empty() ? "" : ",", L.name, (unsigned long)hr);
    g_tried += b;
    if (SUCCEEDED(hr)) { dev = d; flname = L.name; break; }
  }
  if (!dev) return fail("D3D12CreateDevice", FAILED(last_hr) ? last_hr : E_FAIL);

  int sm = 0;
  static const int kShaderModels[] = { 0x69, 0x68, 0x67, 0x66, 0x65, 0x64, 0x63, 0x62, 0x61, 0x60, 0x51 };
  for (int v : kShaderModels) {
    D3D12_FEATURE_DATA_SHADER_MODEL s = { (D3D_SHADER_MODEL)v };
    if (SUCCEEDED(dev->CheckFeatureSupport(D3D12_FEATURE_SHADER_MODEL, &s, sizeof s))) { sm = (int)s.HighestShaderModel; break; }
  }
  D3D12_FEATURE_DATA_D3D12_OPTIONS opt = {};
  dev->CheckFeatureSupport(D3D12_FEATURE_D3D12_OPTIONS, &opt, sizeof opt);

  D3D12_COMMAND_QUEUE_DESC qd = {}; qd.Type = D3D12_COMMAND_LIST_TYPE_DIRECT;
  ID3D12CommandQueue* q = nullptr;
  HRESULT hr = dev->CreateCommandQueue(&qd, __uuidof(ID3D12CommandQueue), (void**)&q);
  if (FAILED(hr)) return fail("CreateCommandQueue", hr);

  HMODULE mdxgi = LoadLibraryA("dxgi.dll");
  if (!mdxgi) {
    if (!probe_only) return fail("LoadLibrary(dxgi.dll)", HRESULT_FROM_WIN32(GetLastError()));
  }
  IDXGIFactory4* fac = nullptr; std::string adapter = "unknown";
  if (mdxgi) {
    PFN_CREATE_FACTORY1 cf = (PFN_CREATE_FACTORY1)GetProcAddress(mdxgi, "CreateDXGIFactory1");
    if (!cf) {
      if (!probe_only) return fail("GetProcAddress(CreateDXGIFactory1)", E_FAIL);
    } else {
      HRESULT fhr = cf(__uuidof(IDXGIFactory4), (void**)&fac);
      if (FAILED(fhr) || !fac) {
        if (!probe_only) return fail("CreateDXGIFactory1", FAILED(fhr) ? fhr : E_FAIL);
      } else {
        IDXGIAdapter1* ad = nullptr;
        if (SUCCEEDED(fac->EnumAdapterByLuid(dev->GetAdapterLuid(), __uuidof(IDXGIAdapter1), (void**)&ad)) && ad) {
          DXGI_ADAPTER_DESC1 d; if (SUCCEEDED(ad->GetDesc1(&d))) { char buf[256]; WideCharToMultiByte(CP_UTF8, 0, d.Description, -1, buf, sizeof buf, nullptr, nullptr); adapter = buf; }
          ad->Release();
        }
      }
    }
  }

  char sm_json[32];
  if (sm > 0) snprintf(sm_json, sizeof sm_json, "\"%d_%d\"", sm >> 4, sm & 0xf);
  else snprintf(sm_json, sizeof sm_json, "null");
  char extra[640];
  snprintf(extra, sizeof extra, ",\"feature_level\":\"%s\",\"shader_model\":%s,\"resource_binding_tier\":%d,\"tried\":[%s]",
           flname, sm_json, (int)opt.ResourceBindingTier, g_tried.c_str());

  if (probe_only) {
    print_result("d3d12", 0, 0, {}, adapter, 0, extra);
    return 0;
  }
  if (!fac) return fail("CreateDXGIFactory1", E_FAIL);

  HWND hw = make_window("d3d12_probe", a.width, a.height);
  DXGI_SWAP_CHAIN_DESC1 sd = {};
  sd.Width = a.width; sd.Height = a.height; sd.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
  sd.SampleDesc.Count = 1; sd.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT; sd.BufferCount = 2; sd.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
  IDXGISwapChain1* sc1 = nullptr;
  hr = fac->CreateSwapChainForHwnd(q, hw, &sd, nullptr, nullptr, &sc1);
  if (FAILED(hr)) return fail("CreateSwapChainForHwnd", hr);
  IDXGISwapChain3* sc = nullptr;
  sc1->QueryInterface(__uuidof(IDXGISwapChain3), (void**)&sc);
  if (!sc) return fail("QueryInterface(IDXGISwapChain3)", E_NOINTERFACE);

  D3D12_DESCRIPTOR_HEAP_DESC hd = {}; hd.NumDescriptors = 2; hd.Type = D3D12_DESCRIPTOR_HEAP_TYPE_RTV;
  ID3D12DescriptorHeap* heap = nullptr;
  if (FAILED(hr = dev->CreateDescriptorHeap(&hd, __uuidof(ID3D12DescriptorHeap), (void**)&heap))) return fail("CreateDescriptorHeap", hr);
  UINT inc = dev->GetDescriptorHandleIncrementSize(D3D12_DESCRIPTOR_HEAP_TYPE_RTV);
  ID3D12Resource* bufs[2] = {};
  D3D12_CPU_DESCRIPTOR_HANDLE h = heap->GetCPUDescriptorHandleForHeapStart();
  for (UINT i = 0; i < 2; i++) {
    if (FAILED(hr = sc->GetBuffer(i, __uuidof(ID3D12Resource), (void**)&bufs[i]))) return fail("GetBuffer", hr);
    dev->CreateRenderTargetView(bufs[i], nullptr, h);
    h.ptr += inc;
  }
  ID3D12CommandAllocator* alloc = nullptr; ID3D12GraphicsCommandList* cl = nullptr; ID3D12Fence* fence = nullptr;
  if (FAILED(hr = dev->CreateCommandAllocator(D3D12_COMMAND_LIST_TYPE_DIRECT, __uuidof(ID3D12CommandAllocator), (void**)&alloc))) return fail("CreateCommandAllocator", hr);
  if (FAILED(hr = dev->CreateCommandList(0, D3D12_COMMAND_LIST_TYPE_DIRECT, alloc, nullptr, __uuidof(ID3D12GraphicsCommandList), (void**)&cl))) return fail("CreateCommandList", hr);
  cl->Close();
  if (FAILED(hr = dev->CreateFence(0, D3D12_FENCE_FLAG_NONE, __uuidof(ID3D12Fence), (void**)&fence))) return fail("CreateFence", hr);
  HANDLE ev = CreateEventA(nullptr, FALSE, FALSE, nullptr);
  if (!ev) return fail("CreateEventA", HRESULT_FROM_WIN32(GetLastError()));
  UINT64 fv = 0;

  std::vector<double> ft;
  double t0 = now_ms(), last = t0, end = t0 + a.seconds * 1000.0;
  size_t frames = 0; int rc = 0;
  while (true) {
    if (!pump()) { rc = 2; break; }
    double t = now_ms();
    if (t >= end) break;
    UINT idx = sc->GetCurrentBackBufferIndex();
    if (FAILED(hr = alloc->Reset())) return fail("CommandAllocator::Reset", hr);
    if (FAILED(hr = cl->Reset(alloc, nullptr))) return fail("CommandList::Reset", hr);
    D3D12_RESOURCE_BARRIER b = {};
    b.Type = D3D12_RESOURCE_BARRIER_TYPE_TRANSITION; b.Transition.pResource = bufs[idx];
    b.Transition.StateBefore = D3D12_RESOURCE_STATE_PRESENT; b.Transition.StateAfter = D3D12_RESOURCE_STATE_RENDER_TARGET;
    b.Transition.Subresource = D3D12_RESOURCE_BARRIER_ALL_SUBRESOURCES;
    cl->ResourceBarrier(1, &b);
    D3D12_CPU_DESCRIPTOR_HANDLE rtv = heap->GetCPUDescriptorHandleForHeapStart(); rtv.ptr += (SIZE_T)idx * inc;
    float ph = (float)((t - t0) * 0.001);
    const float col[4] = { 0.5f + 0.5f * sinf(ph), 0.5f + 0.5f * sinf(ph + 2.1f), 0.5f + 0.5f * sinf(ph + 4.2f), 1.0f };
    cl->ClearRenderTargetView(rtv, col, 0, nullptr);
    std::swap(b.Transition.StateBefore, b.Transition.StateAfter);
    cl->ResourceBarrier(1, &b);
    if (FAILED(hr = cl->Close())) return fail("CommandList::Close", hr);
    ID3D12CommandList* lists[] = { cl };
    q->ExecuteCommandLists(1, lists);
    if (FAILED(hr = sc->Present(a.vsync ? 1 : 0, 0))) return fail("Present", hr);
    if (FAILED(hr = q->Signal(fence, ++fv))) return fail("CommandQueue::Signal", hr);
    UINT64 done = fence->GetCompletedValue();
    if (done == UINT64_MAX) {
      HRESULT rhr = dev->GetDeviceRemovedReason();
      return fail("DeviceRemoved(GetCompletedValue)", FAILED(rhr) ? rhr : DXGI_ERROR_DEVICE_REMOVED);
    }
    if (done < fv) {
      if (FAILED(hr = fence->SetEventOnCompletion(fv, ev))) return fail("Fence::SetEventOnCompletion", hr);
      DWORD wr = WaitForSingleObject(ev, 5000);
      if (wr != WAIT_OBJECT_0) return fail("WaitForSingleObject", wr == WAIT_TIMEOUT ? E_ABORT : HRESULT_FROM_WIN32(GetLastError()));
      done = fence->GetCompletedValue();
      if (done == UINT64_MAX || done < fv) {
        HRESULT rhr = dev->GetDeviceRemovedReason();
        return fail("DeviceRemoved(AfterWait)", FAILED(rhr) ? rhr : (done == UINT64_MAX ? DXGI_ERROR_DEVICE_REMOVED : E_FAIL));
      }
    }
    double t2 = now_ms(); ft.push_back(t2 - last); last = t2; frames++;
  }
  double secs = (now_ms() - t0) / 1000.0;
  print_result("d3d12", frames, secs, ft, adapter, rc, extra);
  return rc;
}
