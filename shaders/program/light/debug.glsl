// Debug modes replace only the display radiance. Preserve the lighting
// outputs used by reflections, the water interface and post-processing.
vec3 display_lighting(Shading shaded, Surface surface, MaterialSample source, bool distant) {
    if (KV_DEBUG == 0) return shaded.camera;
    if (KV_DEBUG == 1) return source.base_color * source.base_color;
    if (KV_DEBUG == 2) return 0.5 + 0.5 * surface.shading_normal;
    if (KV_DEBUG == 3) return shaded.transmittance;
    if (KV_DEBUG == 4) return interpolated_lamp_flux(surface.position + 0.48 * surface.face_normal);
    if (KV_DEBUG == 5) return vec3(surface.block_light, surface.sky_access, source.emission_level);
    if (KV_DEBUG == 6) return source.specular_map.rgb;
    if (KV_DEBUG == 7) {
        if (distant) return vec3(0.03, 0.87, 0.25);
        return vec3(0.03, 0.12, 0.35);
    }
    if (KV_DEBUG == 8) return shaded.indirect;
    return shaded.outgoing;
}
