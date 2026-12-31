// Iris stores the texture +U direction and the sign of +V relative to cross(U, normal).
in vec4 at_tangent;

vec4 world_texture_tangent(mat4 view_inverse) {
    // A tangent follows the surface edges under non-uniform scaling. Only the normal
    // uses the inverse transpose. Mirroring the model also reverses the basis orientation.
    mat3 local_to_world = mat3(view_inverse) * mat3(modelViewMatrix);
    vec3 texture_right = safe_normalize(local_to_world * at_tangent.xyz);
    float orientation = sign(determinant(local_to_world));
    return vec4(texture_right, at_tangent.w * orientation);
}
