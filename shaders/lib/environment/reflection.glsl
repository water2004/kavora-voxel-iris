uniform sampler2D environmentTex;
vec3 reflectedSky(vec3 ray_direction, float slope_deviation) {
#if defined(KV_CLOUDS) && defined(KV_OVERWORLD)
    vec2 sky_size = textureSize(environmentTex, 0);
    float longitude_uv = atan(ray_direction.z, ray_direction.x + 1e-7) * 0.159154943 + 0.5;
    float normalized_elevation = asin(clamp(ray_direction.y, 0.0, 1.0)) * 0.63661977;
    float latitude_uv = (sqrt(0.16 + 2.4 * normalized_elevation) - 0.4) / 1.2;
    vec4 sky_sample =
        textureLod(environmentTex, vec2((1.0 + longitude_uv * (sky_size.x - 2.0)) / sky_size.x, latitude_uv), 0.0);
    vec3 solar = sunDir();
    if (dot(ray_direction, solar) < 0.93) return sky_sample.rgb + sky_sample.a * skyDiscs(ray_direction, solar);
    // Integrate the same finite disc seen in the sky over the band of
    // unresolved slopes. The reflected sun is included exactly once.
    vec3 tangent = normalize(cross(solar, vec3(0.0, 0.0, 1.0)));
    vec2 offset = abs(vec2(dot(ray_direction, tangent), dot(ray_direction, cross(solar, tangent))));
    vec2 width = max(0.5 * pixelSize(), 2.5 * slope_deviation * vec2(1.0, max(0.53, abs(solar.y))));
    vec2 disc_coverage =
        smoothstep(-width, width, offset + SUN_RADIUS) - smoothstep(-width, width, offset - SUN_RADIUS);
    return sky_sample.rgb + sky_sample.a * solarDisc() * (disc_coverage.x * disc_coverage.y);
#elif defined(KV_END)
    float longitude_uv = atan(ray_direction.z, ray_direction.x + 1e-7) * 0.159154943 + 0.5;
    return textureLod(environmentTex,
                      vec2((1.0 + longitude_uv * 510.0) / 512.0,
                           0.5 + asin(clamp(ray_direction.y, -1.0, 1.0)) * 0.318309886),
                      0.0)
        .rgb;
#else
    return skyRadiance(ray_direction);
#endif
}
