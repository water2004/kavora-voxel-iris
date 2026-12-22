// Orthographic projection onto the light plane centred on the observer.
// Camera-relative coordinates preserve the 65536 m weather wrap.
mat2x3 cloudPlane(vec3 light) {
    vec3 z = abs(light.z)<0.98 ? vec3(0, 0, 1) : vec3(1, 0, 0);
    vec3 u = normalize(cross(light, z));
    return mat2x3(u, cross(light, u));
}
