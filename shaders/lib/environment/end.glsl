// The End sky stores six directional samples, their mean and a key light.
vec3 atmospheric_beam() {
    return sky_probe(end_key_beam);
}

vec3 surface_beam() {
    return atmospheric_beam();
}

vec3 diffuse_sky_light() {
    return sky_probe(end_mean_sky) * KV_SKY;
}

vec3 end_axis_radiance(int axis, bool negative) {
    return sky_probe(end_axis_probe(axis, negative));
}

mat3 end_sky_gradient() {
    vec3 dx = end_axis_radiance(0, false) - end_axis_radiance(0, true);
    vec3 dy = end_axis_radiance(1, false) - end_axis_radiance(1, true);
    vec3 dz = end_axis_radiance(2, false) - end_axis_radiance(2, true);
    return 0.75 * KV_SKY * mat3(dx, dy, dz);
}

vec3 ambient_sky(vec3 surface_normal, float sky_access) {
    vec3 axis_weight = surface_normal * surface_normal;
    vec3 dome = axis_weight.x * end_axis_radiance(0, surface_normal.x < 0.0)
                + axis_weight.y * end_axis_radiance(1, surface_normal.y < 0.0)
                + axis_weight.z * end_axis_radiance(2, surface_normal.z < 0.0);
    return dome * KV_SKY;
}
