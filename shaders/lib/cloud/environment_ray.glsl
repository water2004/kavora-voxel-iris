// The same ray parameterization serves the predicted field and composition.
vec3 cloud_environment_ray(ivec2 pixel, ivec2 size) {
    vec2 uv = (vec2(pixel) + vec2(-0.5, 0.5)) / vec2(size - ivec2(2, 0));
    float phi = (uv.x - 0.5) * 6.2831853;
    float theta = uv.y * (0.4 + 0.6 * uv.y) * 1.5707963;
    return vec3(cos(phi) * cos(theta), sin(theta), sin(phi) * cos(theta));
}
