float overlay_reflectance(vec3 view_ray, vec3 normal) {
    return 0.042 + 0.958 * pow(1.0 - saturate(-dot(normal, view_ray)), 5.0);
}

// Ice, held items and unclassified translucent surfaces have no known back face.
vec3 tinted_overlay(vec3 background, vec3 position, vec3 view_ray, vec3 normal, InterfaceLayer layer,
                    vec4 overlay, inout vec3 scatter) {
    vec3 tint = overlay.rgb * overlay.rgb;
    float transmission = 1.0 - overlay_reflectance(view_ray, normal);
    vec3 filter_color = mix(vec3(1.0), tint, overlay.a);
    scatter *= transmission * filter_color;
    vec3 local = 0.18 * diffuse_sky_light() * layer.sky + 0.2 * interpolated_lamp_flux(position);
    return transmission * (background * filter_color + tint * overlay.a * local);
}
