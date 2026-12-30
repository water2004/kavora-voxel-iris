// Integrate the single-scatter GGX response of a white furnace once.
// x = sqrt(N.V), y = perceptual roughness. Uniform solid angles on the
// stretched view's visible cap (Dupuy and Benyoub 2023) importance sample
// the VNDF even for a camera almost tangent to an opaque surface.
#include "/lib/core/math.glsl"
#define BUILD_LOBES
#include "/lib/light/lobe.glsl"
layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(16, 12, 1);

void main() {
    ivec2 output_pixel = ivec2(gl_GlobalInvocationID.xy);
    vec2 uv = (vec2(output_pixel) + 0.5) / vec2(brdf_lut_size);
    float normal_dot_view = uv.x * uv.x;
    float alpha = max(0.002, uv.y * uv.y);
    vec3 view_direction = vec3(sqrt(1.0 - normal_dot_view * normal_dot_view), 0.0, normal_dot_view);
    vec3 stretch = vec3(alpha, alpha, 1.0);
    vec3 pole = normalize(stretch * view_direction);
    vec3 mirror = vec3(-view_direction.x, 0.0, normal_dot_view);
    float view_masking_term = length(stretch * view_direction);
    vec4 sum = vec4(0.0);
    const int count = 1024;
    for (int sample_index = 0; sample_index < count; sample_index++) {
        float sample_fraction = (float(sample_index) + 0.5) / float(count);
        float phi = 6.28318530718 * (float(bitfieldReverse(uint(sample_index))) * exp2(-32.0));
        float sample_height = 1.0 - (1.0 + pole.z) * sample_fraction;
        vec2 xy = sqrt(1.0 - sample_height * sample_height) * vec2(cos(phi), sin(phi));
        vec3 half_vector = normalize((pole + vec3(xy, sample_height)) * stretch);
        float view_dot_half = saturate(dot(view_direction, half_vector));
        vec3 light_direction = 2.0 * view_dot_half * half_vector - view_direction;
        float normal_dot_light = light_direction.z;
        if (normal_dot_light <= 0.0) continue;
        // Ratio of the height-correlated Smith G2 to the proposal's G1(v).
        float light_masking_term =
            sqrt(alpha * alpha + (1.0 - alpha * alpha) * normal_dot_light * normal_dot_light);
        float weight = normal_dot_light * (normal_dot_view + view_masking_term)
                       / (normal_dot_light * view_masking_term + normal_dot_view * light_masking_term);
        float edge = pow(1.0 - view_dot_half, 5.0);
        // Projection onto a narrow lobe around the mirror direction.
        // Split both the total and the sharp part into Fresnel coefficients.
        vec2 fresnel = weight * vec2(1.0 - edge, edge);
        float sharp = pow(saturate(dot(light_direction, mirror)), sharp_lobe_exponent);
        sum += vec4(fresnel, fresnel * sharp);
    }
    vec4 result = sum / float(count);
    integrated[output_pixel.y * brdf_lut_size.x + output_pixel.x] =
        uvec2(packHalf2x16(result.xy), packHalf2x16(result.zw));
}
