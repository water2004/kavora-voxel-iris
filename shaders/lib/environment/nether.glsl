// The Nether has no celestial illumination. Lava, emissive blocks and
// the local irradiance field still contribute through their usual paths.
vec3 atmospheric_beam() {
    return vec3(0.0);
}

vec3 surface_beam() {
    return vec3(0.0);
}

vec3 diffuse_sky_light() {
    return vec3(0.0);
}

vec3 ambient_sky(vec3 surface_normal, float sky_access) {
    return vec3(0.0);
}
