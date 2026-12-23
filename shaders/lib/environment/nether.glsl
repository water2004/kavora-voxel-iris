// The Nether has no celestial illumination. Lava, emissive blocks and
// the local irradiance field still contribute through their usual paths.
vec3 atmosphericBeam() {
    return vec3(0.0);
}

vec3 keyLight() {
    return vec3(0.0);
}

vec3 skyIrradiance() {
    return vec3(0.0);
}

vec3 ambientSky(vec3 surface_normal, float sky_access) {
    return vec3(0.0);
}
