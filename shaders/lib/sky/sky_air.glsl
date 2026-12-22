#ifndef KV_SKY_AIR
#define KV_SKY_AIR
#include "/lib/sky/air_model.glsl"
uniform sampler2D skyView;
vec3 airLight(int index) { return texelFetch(skyView, ivec2(index, 0), 0).rgb; }
vec3 skyAir(vec3 d, vec3 sun, float rain) {
    float cosAz = dot(d.xz, sun.xz)*inversesqrt(max(1e-14, dot(d.xz, d.xz)*dot(sun.xz, sun.xz)));
    float u = acos(clamp(cosAz, -1.0, 1.0))/AIR_PI;
    float h = airHeight();
    float horizon = tangentMu(h);
    vec2 size = textureSize(skyView, 0);
    float x = 0.5+u*(size.x-1.0);
    float y = 17.5+(size.y-18.0)*skyRow(d.y, horizon);
    vec3 sky = textureLod(skyView, vec2(x, y)/size, 0.0).rgb;
    if (d.y<horizon) {
        float down = 17.5-16.0*sqrt((horizon-d.y)/(1.0+horizon));
        vec3 below = textureLod(skyView, vec2(x, down)/size, 0.0).rgb;
        // The spherical ground supplies the lower boundary radiance.
        // A downward ray crosses the humid lower atmosphere before reaching it.
        float vertical = (0.235+0.46*rain)*(1.0-exp(-h/0.145));
        float opacity = 1.0-exp(-vertical/max(0.023, -d.y));
        vec3 field = mix(sky, airLight(6), 0.32*smoothstep(0.02, 0.60, -d.y));
        below = mix(below*vec3(0.63, 0.82, 0.62), field, opacity);
        sky = mix(sky, below, smoothstep(0.0, 0.085, horizon-d.y));
    }
    return sky;
}
#endif
