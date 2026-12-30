// hlsl2dxbc.exe <in.hlsl> <out.dxbc> <profile e.g. vs_4_0> [entry=main]
// Offline helper: compiles HLSL to DXBC via d3dcompiler_47.dll (Wine's builtin one is fine) so that the
// test programs can embed precompiled bytecode. Debian's vkd3d-compiler is built without HLSL input.
#include <windows.h>
#include <stdio.h>
#include <vector>
typedef HRESULT(WINAPI* PFN_D3DCompile)(const void*, SIZE_T, const char*, const void*, void*, const char*, const char*, UINT, UINT, void**, void**);
struct IBlob : IUnknown { virtual void* STDMETHODCALLTYPE GetBufferPointer() = 0; virtual SIZE_T STDMETHODCALLTYPE GetBufferSize() = 0; };
int main(int argc, char** argv) {
  if (argc < 4) { fprintf(stderr, "usage: %s in.hlsl out.dxbc profile [entry]\n", argv[0]); return 2; }
  FILE* f = fopen(argv[1], "rb"); if (!f) { perror("open"); return 2; }
  std::vector<char> src; char buf[4096]; size_t n; while ((n = fread(buf, 1, sizeof buf, f)) > 0) src.insert(src.end(), buf, buf + n); fclose(f);
  HMODULE m = LoadLibraryA("d3dcompiler_47.dll"); if (!m) { fprintf(stderr, "no d3dcompiler_47.dll\n"); return 3; }
  PFN_D3DCompile comp = (PFN_D3DCompile)GetProcAddress(m, "D3DCompile");
  IBlob *code = nullptr, *err = nullptr;
  HRESULT hr = comp(src.data(), src.size(), argv[1], nullptr, nullptr, argc > 4 ? argv[4] : "main", argv[3], 0, 0, (void**)&code, (void**)&err);
  if (err) fprintf(stderr, "%.*s\n", (int)err->GetBufferSize(), (char*)err->GetBufferPointer());
  if (FAILED(hr) || !code) { fprintf(stderr, "D3DCompile failed 0x%08lx\n", (unsigned long)hr); return 1; }
  f = fopen(argv[2], "wb");
  if (!f) { perror("fopen output"); return 1; }
  size_t sz = (size_t)code->GetBufferSize();
  bool ok = (sz == 0 || fwrite(code->GetBufferPointer(), 1, sz, f) == sz);
  if (fclose(f) != 0) ok = false;
  if (!ok) {
    perror("write output");
    DeleteFileA(argv[2]);
    return 1;
  }
  printf("%s: %zu bytes\n", argv[2], sz);
  return 0;
}
