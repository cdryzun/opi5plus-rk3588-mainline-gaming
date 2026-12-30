cbuffer cb0 : register(b0) { float4 rot; }  // x=cos y=sin z=1/aspect w=unused
struct VSIn  { float3 p : POSITION; float4 c : COLOR; };
struct VSOut { float4 p : SV_POSITION; float4 c : COLOR; };
VSOut main(VSIn i) {
  VSOut o;
  float x = i.p.x * rot.x - i.p.y * rot.y;
  float y = i.p.x * rot.y + i.p.y * rot.x;
  o.p = float4(x * rot.z, y, i.p.z, 1.0);
  o.c = i.c;
  return o;
}
