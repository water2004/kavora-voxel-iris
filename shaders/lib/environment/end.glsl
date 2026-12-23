// The End sky stores six directional samples, their mean and a key light.
vec3 atmosphericBeam() {
    return airLight(7);
}

vec3 keyLight() {
    return atmosphericBeam();
}

vec3 skyIrradiance() {
    return airLight(6) * KV_SKY;
}

mat3 endGradient() {
    return 0.75 * KV_SKY * mat3(airLight(0) - airLight(1), airLight(2) - airLight(3), airLight(4) - airLight(5));
}

vec3 ambientSky(vec3 surface_normal, float sky_access) {
    vec3 axis_weight = surface_normal * surface_normal;
    vec3 dome = axis_weight.x * airLight(int(surface_normal.x < 0.0))
                + axis_weight.y * airLight(2 + int(surface_normal.y < 0.0))
                + axis_weight.z * airLight(4 + int(surface_normal.z < 0.0));
    return dome * KV_SKY;
}
