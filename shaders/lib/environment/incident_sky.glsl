#include "/lib/sky/lightning.glsl"
uniform sampler2D environmentTex;
// Diffuse integration feeds a persistent irradiance history. Keep the
// instantaneous discharge out of that history and apply it to glossy
// lookups, particles and directly visible surfaces in the current frame.
vec4 ambient_environment(vec3 ray_direction) {
#if defined(KV_CLOUDS) && defined(KV_OVERWORLD)
    vec2 sky_size = textureSize(environmentTex, 0);
    float longitude_uv = atan(ray_direction.z, ray_direction.x + 1e-7) * 0.159154943 + 0.5;
    float normalized_elevation = asin(clamp(ray_direction.y, 0.0, 1.0)) * 0.63661977;
    float latitude_uv = (sqrt(0.16 + 2.4 * normalized_elevation) - 0.4) / 1.2;
    vec2 uv = vec2((1.0 + longitude_uv * (sky_size.x - 2.0)) / sky_size.x, latitude_uv);
    return textureLod(environmentTex, uv, 0.0);
#elif defined(KV_END)
    float longitude_uv = atan(ray_direction.z, ray_direction.x + 1e-7) * 0.159154943 + 0.5;
    return textureLod(environmentTex,
                      vec2((1.0 + longitude_uv * 510.0) / 512.0,
                           0.5 + asin(clamp(ray_direction.y, -1.0, 1.0)) * 0.318309886),
                      0.0);
#elif defined(KV_OVERWORLD)
    return vec4(atmospheric_radiance(ray_direction, world_sun_direction(), rainStrength), 1.0);
#else
    return vec4(0.0);
#endif
}

vec4 environment_sample(vec3 ray_direction) {
    vec4 sky = ambient_environment(ray_direction);
    sky.rgb += storm_sky(ray_direction, 1.0 - sky.a);
    return sky;
}
