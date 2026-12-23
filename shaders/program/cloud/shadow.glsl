#include "/lib/cloud/plane.glsl"
#include "/lib/cloud/cloud_material.glsl"
layout(rgba16f) uniform writeonly image2D cloudShadowOut;

// Project the same advected field into four receivers on the light plane.
// Height-space quadrature keeps every interval anchored during flight.
void main() {
    ivec2 p = ivec2(gl_GlobalInvocationID.xy);
    ivec2 res = imageSize(cloudShadowOut);
    vec3 light = keyDir();
    if (light.y <= 0.04) {
        imageStore(cloudShadowOut, p, vec4(1.0));
        return;
    }
    vec2 q = (vec2(p)+0.5-0.5*vec2(res))*CLOUD_PITCH;
    vec3 origin = vec3(0.0, cameraPosition.y, 0.0)+cloudPlane(light)*q;
    vec4 tau = vec4(0.0);
    float start = CLOUD_BASE;
    for (int i = 1; i <= 64; i++) {
        float end = cloudHeight(2.0*float(i));
        float height = 0.5*(start+end);
        vec3 point = origin+light*((height-origin.y)/light.y);
        float rho = macroWater(point);
        vec4 width = clamp(end-CLOUD_BASE-CLOUD_LEVELS, 0.0, end-start);
        tau += rho*width;
        start = end;
    }
    imageStore(cloudShadowOut, p, exp((-cloud_extinction()/light.y)*tau));
}
