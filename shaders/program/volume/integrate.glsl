#include "/lib/core/view.glsl"
#include "/lib/sky/climate.glsl"
#define KV_FOG_COMPUTE
#include "/lib/volume/fog.glsl"
layout(local_size_x = 8, local_size_y = 8) in;
const vec2 workGroupsRender=vec2(0.125,0.125);
// Each invocation owns an entire column. RGB = accumulated in-scatter,
// alpha = remaining transmittance. The initial per-slice source function
// is constant over the interval, not multiplied by the far-edge opacity.
void main() {
    ivec2 p = ivec2(gl_GlobalInvocationID.xy);
    ivec2 cellsXY = fogCells();
    if (any(greaterThanEqual(p, cellsXY))) return;
    vec3 L = vec3(0.0);
    if (isEyeInWater == 1) {
        vec3 sigma = waterAttenuation(viewerClimate());
        vec3 T = vec3(1.0);
        vec3 albedo = waterParticles(viewerClimate())/sigma;
        for (int i = 0; i<fogSteps; i++) {
            ivec2 q = p+cellsXY*fogTile(i);
            vec4 medium = imageLoad(colorimg7, q);
            vec3 tr = exp(-sigma*medium.w);
            L += T*(1.0-tr)*albedo*medium.rgb;
            T *= tr;
            imageStore(colorimg7, q, vec4(L, 1.0));
        }
        return;
    }
    float T = 1.0;
    for (int i = 0; i<fogSteps; i++) {
        ivec2 q = p+cellsXY*fogTile(i);
        vec4 medium = imageLoad(colorimg7, q);
        float tr = exp(-medium.w);
        L += T*(1.0-tr)*medium.rgb;
        T *= tr;
        imageStore(colorimg7, q, vec4(L, T));
    }
}
