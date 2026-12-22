#ifndef KV_WEATHER
#define KV_WEATHER
#include "/lib/core/view.glsl"
#include "/lib/cloud/state.glsl"
#include "/lib/cloud/plane.glsl"
uniform sampler2D cloudShadowTex;
float cloudShadow(vec3 local) {
#if defined(KV_CLOUDS) && defined(KV_OVERWORLD)
    vec3 light = keyDir();
    float yWorld = cameraPosition.y+local.y;
    if (yWorld >= CLOUD_BASE+CLOUD_EXTENT || light.y <= 0.04) return 1.0;

    vec2 uv = (local*cloudPlane(light))/(CLOUD_PITCH*vec2(textureSize(cloudShadowTex, 0)));
    float weight = 1.0-smoothstep(0.38, 0.50, length(uv));
    vec4 t = textureLod(cloudShadowTex, 0.5+uv, 0.0);
    float y = max(0.0, yWorld-CLOUD_BASE);
    vec4 levels = CLOUD_LEVELS;
    vec4 w = clamp((y-levels)/(vec4(levels.yzw, CLOUD_EXTENT)-levels), 0.0, 1.0);
    float visibility = mix(t.r, t.g, w.x);
    visibility = mix(visibility, t.b, w.y);
    visibility = mix(visibility, t.a, w.z);
    visibility = mix(visibility, 1.0, w.w);
    float strength = 0.90*smoothstep(0.04, 0.085, light.y)*(1.0-0.36*rainStrength);
    return mix(1.0, visibility, strength*weight*KV_CLOUD_SHADOW);
#else
    return 1.0;
#endif
}
#endif
