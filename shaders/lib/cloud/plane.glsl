// Orthographic projection onto the light plane centred on the observer.
// Camera-relative coordinates preserve the 65536 m weather wrap.
mat2x3 cloud_shadow_basis(vec3 light) {
    vec3 reference_axis = abs(light.z) < 0.98 ? vec3(0, 0, 1) : vec3(1, 0, 0);
    vec3 plane_tangent = normalize(cross(light, reference_axis));
    return mat2x3(plane_tangent, cross(light, plane_tangent));
}
