#include <metal_stdlib>
using namespace metal;

// All coordinates are top-left based. The source and encoder surfaces stay
// GPU-backed, including at 4K. Distances below are expressed in output pixels.
struct Params {
    float4 box;       // origin + size
    float4 camera;    // zoom, normalized pan x/y, theme
    float4 pointer;   // normalized x/y, click age, logical pixel size
    float4 click;     // normalized click x/y, blur region count
};

float roundedBox(float2 p, float2 halfExtent, float radius) {
    float2 d=abs(p)-halfExtent+radius;
    return length(max(d,0.0f))+min(max(d.x,d.y),0.0f)-radius;
}

float arrow(float2 p) {
    constexpr float2 pts[]={{0,0},{1,31},{9,23},{16,37},{22,34},{15,21},{27,20}};
    float d=1e6f;
    bool inside=false;
    for (int i=0,j=6;i<7;j=i++) {
        float2 a=pts[j], b=pts[i], e=b-a, w=p-a;
        float2 v=w-e*saturate(dot(w,e)/dot(e,e));
        d=min(d,dot(v,v));
        if ((a.y>p.y)!=(b.y>p.y) && p.x<(b.x-a.x)*(p.y-a.y)/(b.y-a.y)+a.x)
            inside=!inside;
    }
    return sqrt(d)*(inside?-1.0f:1.0f);
}

float3 backdrop(float2 uv, int theme) {
    if (theme==1) return float3(0.879,0.883,0.89);
    float t=saturate(dot(uv,float2(.67,-.51))+.39);
    if (theme==2) {
        float3 color=mix(float3(.17,.18,.47),float3(.61,.50,.92),smoothstep(.0,.73,t));
        return mix(color,float3(1,.70,.53),smoothstep(.47,1.14,t+uv.y*.19));
    }
    float u=length((uv-float2(.74,-.32))*float2(1.05,.82));
    float3 c=mix(float3(.079,.009,.033),float3(.94,.077,.153),1-smoothstep(.15,1.19,u));
    return c+float3(.45,.021,.065)*(1-smoothstep(0.0,.76,length(uv-float2(.08,1.14))));
}

constexpr sampler linearSampler(coord::normalized, address::clamp_to_edge, filter::linear);

// Average a 4x4 source footprint with four bilinear reads before decimation.
// Both blur passes operate on the whole window, independent of the camera.
kernel void reduce4(texture2d<float, access::sample> src [[texture(0)]],
                    texture2d<float, access::write> dst [[texture(1)]],
                    uint2 gid [[thread_position_in_grid]]) {
    float2 size=float2(dst.get_width(),dst.get_height());
    float2 uv=(float2(gid)+.5)/size, d=.25/size;
    float2 e=float2(d.x,-d.y);
    dst.write(.25*(src.sample(linearSampler,uv-d)+src.sample(linearSampler,uv+d)
                  +src.sample(linearSampler,uv-e)+src.sample(linearSampler,uv+e)),gid);
}

// Separable 25-tap Gaussian (sigma 4). Pair adjacent taps in the sampler.
kernel void gaussian(texture2d<float, access::sample> src [[texture(0)]],
                     texture2d<float, access::write> dst [[texture(1)]],
                     constant float2 &step [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    constexpr float2 taps[]={{1.476580,.18500332},{3.445530,.13601227},{5.414899,.07817687},
                             {7.384912,.03512782},{9.355775,.01233833},{11.327668,.00338721}};
    float2 uv=(float2(gid)+.5)/float2(dst.get_width(),dst.get_height());
    float4 color=.09990836*src.sample(linearSampler,uv);
    for (int i=0;i<6;i++) {
        float2 d=step*taps[i].x;
        color+=taps[i].y*(src.sample(linearSampler,uv-d)+src.sample(linearSampler,uv+d));
    }
    dst.write(color,gid);
}

kernel void composite(texture2d<float, access::sample> src [[texture(0)]],
                      texture2d<float, access::write> dst [[texture(1)]],
                      texture2d<float, access::sample> soft [[texture(2)]],
                      constant Params &u [[buffer(0)]], constant float4 *rects [[buffer(1)]],
                      uint2 gid [[thread_position_in_grid]]) {
    float2 p=float2(gid)+.5, size=float2(dst.get_width(),dst.get_height());
    float2 b=u.box.zw, q=p-u.box.xy;
    float s=u.pointer.w;
    float radius=min(25*s,min(b.x,b.y)*.095);
    float d=roundedBox(q-b*.5,b*.5,radius);
    float3 col=backdrop(p/size,int(u.camera.w));
    float shadow=max(0.0f,roundedBox(q-b*.5-float2(0,20*s),b*.5,radius));
    col*=1-.54*exp(-shadow*shadow/(2*32*32*s*s));
    if (d<1) {
        float zoom=u.camera.x;
        float2 pan=u.camera.yz;
        float2 uv=(q/b+pan)/zoom;
        // Inverse framing maps this fragment back to the original window.
        // Select the source there, before adding the pointer or click effects.
        bool blur=false;
        for (int i=0;i<int(u.click.z);i++) {
            float4 r=rects[i];
            blur=blur || (all(uv>=r.xy) && all(uv<r.zw));
        }
        float4 v=blur ? soft.sample(linearSampler,uv) : src.sample(linearSampler,uv);
        float3 color=v.rgb+(1-v.a)*col;
        float age=u.pointer.z;
        if (age>=0 && age<.53) {
            float t=age/.53;
            float2 o=(u.click.xy*zoom-pan)*b;
            float r=length(q-o)/s;
            float ring=14+46*(1-pow(1-t,3.0f));
            float3 accent=u.camera.w==0?float3(.898,.102,.192):float3(.29,.48,1);
            color=mix(color,accent,(1-smoothstep(ring-3,ring+2,r))*.23*(1-t));
            color=mix(color,float3(1), (1-smoothstep(1.0,2.1,abs(r-ring+1.6)))*(1-t)*.9);
            color=mix(color,accent,(1-smoothstep(1.4,2.5,abs(r-ring)))*(1-t));
        }
        float2 m=(q-(u.pointer.xy*zoom-pan)*b)/s;
        if (u.pointer.x>=0 && all(m>float2(-16)) && all(m<float2(51,60))) {
            float2 pt=m/(1-.15*exp(-max(0.0f,age)*14));
            float edge=arrow(pt);
            color*=1-.37*(1-smoothstep(-1.0,8.0,arrow(pt-float2(1.4,3.4))));
            color=mix(color,float3(1),1-smoothstep(1.6,2.9,edge));
            color=mix(color,float3(.035,.035,.045),1-smoothstep(-.8,.4,edge));
        }
        color=mix(color,float3(1),.29*smoothstep(-2*s,-.6*s,d));
        col=mix(col,color,1-smoothstep(-.65,.65,d));
    }
    dst.write(float4(col,1),gid);
}
