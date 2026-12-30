#include <metal_stdlib>
#include <metal_raytracing>
using namespace metal;
using namespace metal::raytracing;

struct Vertex { float4 position, normal, color; };
struct Uniforms { float4x4 viewProjection, lightProjection; float4 sun; };
struct Varying { float4 position [[position]]; float3 world; float3 normal; float3 color; };
vertex Varying geometryVertex(const device Vertex *v [[buffer(0)]],
                              constant Uniforms &u [[buffer(1)]], uint i [[vertex_id]]) {
    Varying o; o.position=u.viewProjection*v[i].position; o.world=v[i].position.xyz;
    o.normal=v[i].normal.xyz; o.color=v[i].color.xyz; return o;
}
vertex float4 shadowVertex(const device Vertex *v [[buffer(0)]],
                           constant Uniforms &u [[buffer(1)]], uint i [[vertex_id]]) {
    return u.lightProjection*v[i].position;
}
struct GBuffer { float4 position [[color(0)]]; float4 normal [[color(1)]]; float4 color [[color(2)]]; };
fragment GBuffer geometryFragment(Varying in [[stage_in]]) {
    GBuffer o; o.position=float4(in.world,1); o.normal=float4(normalize(in.normal),1);
    o.color=float4(in.color,1); return o;
}
inline float3 shade(float3 albedo, float3 n, float3 sun, float visibility) {
    float diffuse=max(dot(n,sun),0.0f);
    return albedo*(float3(0.40,0.46,0.56)+visibility*diffuse*float3(1.15,1.00,0.77));
}
inline float4 sky(uint2 tid, uint height) {
    float t=float(tid.y)/float(height);
    return float4(mix(float3(0.12,0.25,0.45),float3(0.56,0.73,0.83),t),1);
}
kernel void rasterLighting(texture2d<float,access::read> positions [[texture(0)]],
    texture2d<float,access::read> normals [[texture(1)]],
    texture2d<float,access::read> colors [[texture(2)]],
    texture2d<float,access::write> output [[texture(3)]],
    depth2d<float> shadow [[texture(4)]],
    constant Uniforms &u [[buffer(0)]], uint2 p [[thread_position_in_grid]]) {
    if (p.x>=output.get_width() || p.y>=output.get_height()) return;
    float4 pos=positions.read(p);
    if (pos.w<0.5) { output.write(sky(p,output.get_height()),p); return; }
    float3 n=normalize(normals.read(p).xyz);
    float4 clip=u.lightProjection*float4(pos.xyz+n*0.025,1);
    float3 q=clip.xyz/clip.w;
    float2 uv=q.xy*float2(0.5,-0.5)+0.5;
    constexpr sampler smp(coord::normalized,address::clamp_to_edge,filter::nearest,compare_func::less_equal);
    float visibility=1;
    if (all(uv>=0.0f) && all(uv<=1.0f) && q.z>=0 && q.z<=1)
        visibility=shadow.sample_compare(smp,uv,q.z-0.0007f);
    output.write(float4(shade(colors.read(p).xyz,n,u.sun.xyz,visibility),1),p);
}
kernel void rtLighting(texture2d<float,access::read> positions [[texture(0)]],
    texture2d<float,access::read> normals [[texture(1)]],
    texture2d<float,access::read> colors [[texture(2)]],
    texture2d<float,access::write> output [[texture(3)]],
    constant Uniforms &u [[buffer(0)]],
    primitive_acceleration_structure scene [[buffer(1)]], uint2 p [[thread_position_in_grid]]) {
    if (p.x>=output.get_width() || p.y>=output.get_height()) return;
    float4 pos=positions.read(p);
    if (pos.w<0.5) { output.write(sky(p,output.get_height()),p); return; }
    float3 n=normalize(normals.read(p).xyz);
    float visibility=1;
    if (dot(n,u.sun.xyz)>0) {
        ray r; r.origin=pos.xyz+n*0.015; r.direction=u.sun.xyz;
        r.min_distance=0.001; r.max_distance=160.0;
        intersector<triangle_data> inter;
        inter.assume_geometry_type(geometry_type::triangle);
        inter.force_opacity(forced_opacity::opaque);
        inter.accept_any_intersection(true);
        auto hit=inter.intersect(r,scene);
        visibility=hit.type==intersection_type::none ? 1.0f : 0.0f;
    }
    output.write(float4(shade(colors.read(p).xyz,n,u.sun.xyz,visibility),1),p);
}
kernel void intersectionTest(primitive_acceleration_structure scene [[buffer(0)]],
    device float4 *results [[buffer(1)]], uint tid [[thread_position_in_grid]]) {
    if(tid>=3) return;
    ray r; r.origin=tid==1 ? float3(4,0,0) : float3(0,0,0);
    r.direction=float3(0,0,-1); r.min_distance=0.001; r.max_distance=tid==2 ? 1.0f : 10.0f;
    intersector<triangle_data> inter;
    inter.assume_geometry_type(geometry_type::triangle);
    inter.force_opacity(forced_opacity::opaque);
    auto h=inter.intersect(r,scene);
    bool hit=h.type==intersection_type::triangle;
    results[tid]=float4(hit?1.0f:0.0f,hit?h.distance:-1.0f,hit?float(h.primitive_id):-1.0f,0);
}
struct ScreenVarying { float4 position [[position]]; float2 uv; };
vertex ScreenVarying screenVertex(uint i [[vertex_id]]) {
    float2 uv=float2((i<<1)&2,i&2);
    ScreenVarying o; o.position=float4(uv*float2(2,-2)+float2(-1,1),0,1); o.uv=uv; return o;
}
fragment float4 screenFragment(ScreenVarying in [[stage_in]], texture2d<float> image [[texture(0)]]) {
    constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::linear);
    float3 c=max(float3(0.0f),image.sample(s,in.uv).xyz);
    return float4(c/(1.0f+0.35f*c),1); // sRGB framebuffer performs transfer conversion.
}
