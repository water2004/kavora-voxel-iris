float overlay_reflectance(vec3 view_ray, vec3 normal) {
    return 0.042 + 0.958 * pow(1.0 - saturate(-dot(normal, view_ray)), 5.0);
}

// Ice, held items and unclassified translucent surfaces have no known back face.
vec3 tinted_overlay(vec3 background, vec3 position, vec3 view_ray, vec3 normal, InterfaceLayer layer,
                    vec4 overlay) {
    float density = overlay.a;
    vec3 tint = overlay.rgb * overlay.rgb;
    vec3 transmitted = background * mix(vec3(1.0), tint, density);
    transmitted += tint * density * (0.18 * skyIrradiance() * layer.sky + 0.2 * interpolated_lamp_flux(position));

    return (1.0 - overlay_reflectance(view_ray, normal)) * transmitted;
}
