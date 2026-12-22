#version 430 core
#define KV_END
layout(local_size_x=8,local_size_y=8) in;
const ivec3 workGroups=ivec3(1,1,1);
#include "/lib/core/view.glsl"
uniform sampler2D environmentTex;
#include "/lib/light/lattice.glsl"

// Quadrature of the actual reflected sky. 510 unique longitudes,
// excluding the seam guard columns. Each filtered fetch covers 2x2
// texels. Store E/pi on the axes, mean background and beam irradiance
// in the same spare row occupied by atmospheric lighting in the Overworld.
layout(rgba16f) uniform writeonly image2D skyViewOut;
shared vec3 partial[8][64];

void main() {
    uint lane = gl_LocalInvocationIndex;
    mat3 plus = mat3(0.0), minus = mat3(0.0);
    vec3 mean = vec3(0.0), key = vec3(0.0);
    for (uint j=lane;j<255u*80u;j+=64u) {
        vec2 q = vec2(j%255u,j/255u)+0.5;
        vec2 angle = (q/vec2(255.0,80.0)-0.5)*vec2(6.28318531,3.14159265);
        float c = cos(angle.y);
        vec3 d = vec3(cos(angle.x)*c,sin(angle.y),sin(angle.x)*c);
        vec2 uv = (q*2.0+vec2(1.0,0.0))/vec2(512.0,160.0);
        vec3 L = textureLod(environmentTex,uv,0.0).rgb;
        // Only the luminous excess near the lens is assigned to the
        // geometrically shadowed light. The rest is diffuse sky.
        float mu = dot(d,sunDir());
        float beam = smoothstep(0.68,0.85,mu)*max(0.0,1.0-0.025/max(1e-6,luminance(L)));
        vec3 sky = L*(c*(1.0-beam));
        plus += outerProduct(sky,max(vec3(0.0),d));
        minus += outerProduct(sky,max(vec3(0.0),-d));
        key += L*(c*beam*mu);
        mean += sky*0.25;
    }
    for (int i=0;i<3;i++) {
        partial[2*i][lane] = plus[i];
        partial[2*i+1][lane] = minus[i];
    }
    partial[6][lane] = mean;
    partial[7][lane] = key;
    // All invocations reach the same six workgroup barriers.
    barrier();
    if (lane<32u) for (int i=0;i<8;i++) partial[i][lane] += partial[i][lane+32u];
    barrier();
    if (lane<16u) for (int i=0;i<8;i++) partial[i][lane] += partial[i][lane+16u];
    barrier();
    if (lane<8u) for (int i=0;i<8;i++) partial[i][lane] += partial[i][lane+8u];
    barrier();
    if (lane<4u) for (int i=0;i<8;i++) partial[i][lane] += partial[i][lane+4u];
    barrier();
    if (lane<2u) for (int i=0;i<8;i++) partial[i][lane] += partial[i][lane+2u];
    barrier();
    if (lane<1u) for (int i=0;i<8;i++) partial[i][lane] += partial[i][lane+1u];
    barrier();
    float gain = 6.28318531/(255.0*80.0);
    if (lane<8u) imageStore(skyViewOut,ivec2(lane,0),vec4(partial[lane][0]*gain,1.0));
    // Project the first moment onto every antipodal pair once per sky
    // update. The 3x3 matrix need not stay live during the voxel walk.
    mat3 gradient = mat3(0.0);
    for (int i=0;i<3;i++) gradient[i] = (0.75*gain)*(partial[2*i][0]-partial[2*i+1][0]);
    mean = partial[6][0]*gain;
    for (int slot=int(lane);slot<8*probePairs();slot+=64) {
        vec3 d = probeDirection(slot/probePairs(),slot%probePairs());
        imageStore(skyViewOut,ivec2(8+slot,0),vec4(clamp(gradient*d,-mean,mean),1.0));
    }
}
