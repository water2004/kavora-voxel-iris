#include "/lib/cloud/state.glsl"
// The 192 samples of a complete line belong to one workgroup. Reading
// every texel before the first barrier makes the two scans safe in place.
// Integrate the projected square source with fractional boundary cells.
layout(rgba16f) uniform coherent image2D cloudShadowOut;
shared vec4 prefix[193];

vec4 integral(float at) {
    int i = min(191, int(at));
    return mix(prefix[i], prefix[i+1], at-float(i));
}

vec4 shadowAverage(float center, float radius) {
    float a = max(0.0, center-radius), b = min(192.0, center+radius);
    return (integral(b)-integral(a))/(b-a);
}

void scan(int lane, int first, int offset, inout vec4 sum) {
    if (lane >= offset) sum += prefix[first+3-3*offset];
    barrier();
    prefix[first+3] = sum;
    barrier();
}
void main() {
    float sine = keyDir().y;
    if (sine <= 0.04) return;
    int lane = int(gl_LocalInvocationIndex);
    int line = int(gl_WorkGroupID.x);
    int first = 3*lane;
    ivec2 stepDir = ALONG_X ? ivec2(1, 0) : ivec2(0, 1);
    ivec2 p = first*stepDir + line*stepDir.yx;
    vec4 a = imageLoad(cloudShadowOut, p);
    vec4 b = a+imageLoad(cloudShadowOut, p+stepDir);
    vec4 sum = b+imageLoad(cloudShadowOut, p+2*stepDir);
    memoryBarrierImage();
    if (lane == 0) prefix[0] = vec4(0.0);
    prefix[first+3] = sum;
    barrier();
    scan(lane, first, 1, sum);
    scan(lane, first, 2, sum);
    scan(lane, first, 4, sum);
    scan(lane, first, 8, sum);
    scan(lane, first, 16, sum);
    scan(lane, first, 32, sum);
    vec4 prior = prefix[first];
    prefix[first+1] = prior+a;
    prefix[first+2] = prior+b;
    barrier();

    // Radii on the plane perpendicular to the light. The first channel
    // spans from sea level to the lower deck, the others start inside it.
    float m = SUN_RADIUS/(sine*CLOUD_PITCH);
    float ground = (CLOUD_BASE-64.0+128.0)*m;
    float aloft = max(0.5, 192.0*m);
    for (int i = 0; i<3; i++) {
        float u = float(first+i)+0.5;
        vec4 visibility = vec4(shadowAverage(u, ground).r, shadowAverage(u, aloft).gba);
        imageStore(cloudShadowOut, p+i*stepDir, clamp(visibility, 0.0, 1.0));
    }
}
