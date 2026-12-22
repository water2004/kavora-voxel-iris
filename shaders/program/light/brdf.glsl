// Integrate the single-scatter GGX response of a white furnace once.
// x = sqrt(N.V), y = perceptual roughness. Uniform solid angles on the
// stretched view's visible cap (Dupuy and Benyoub 2023) importance sample
// the VNDF even for a camera almost tangent to an opaque surface.
#include "/lib/core/math.glsl"
#define BUILD_LOBES
#include "/lib/light/lobe.glsl"
layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups=ivec3(16,12,1);

void main() {
    ivec2 p = ivec2(gl_GlobalInvocationID.xy);
    vec2 uv = (vec2(p)+0.5)/vec2(lobeSize);
    float nv = uv.x*uv.x;
    float alpha = max(0.002, uv.y*uv.y);
    vec3 v = vec3(sqrt(1.0-nv*nv), 0.0, nv);
    vec3 stretch = vec3(alpha, alpha, 1.0);
    vec3 pole = normalize(stretch*v);
    vec3 mirror = vec3(-v.x, 0.0, nv);
    float tv = length(stretch*v);
    vec4 sum = vec4(0.0);
    const int count = 1024;
    for (int i = 0; i<count; i++) {
        float u = (float(i)+0.5)/float(count);
        float phi = 6.28318530718*(float(bitfieldReverse(uint(i)))*exp2(-32.0));
        float z = 1.0-(1.0+pole.z)*u;
        vec2 xy = sqrt(1.0-z*z)*vec2(cos(phi), sin(phi));
        vec3 h = normalize((pole+vec3(xy, z))*stretch);
        float vh = saturate(dot(v, h));
        vec3 l = 2.0*vh*h-v;
        float nl = l.z;
        if (nl <= 0.0) continue;
        // Ratio of the height-correlated Smith G2 to the proposal's G1(v).
        float tl = sqrt(alpha*alpha+(1.0-alpha*alpha)*nl*nl);
        float weight = nl*(nv+tv)/(nl*tv+nv*tl);
        float edge = pow(1.0-vh, 5.0);
        // Projection onto a narrow lobe around the mirror direction.
        // Split both the total and the sharp part into Fresnel coefficients.
        vec2 fresnel = weight*vec2(1.0-edge, edge);
        float sharp = pow(saturate(dot(l, mirror)), 64.0);
        sum += vec4(fresnel, fresnel*sharp);
    }
    vec4 result = sum/float(count);
    integrated[p.y*lobeSize.x+p.x] = uvec2(packHalf2x16(result.xy), packHalf2x16(result.zw));
}
