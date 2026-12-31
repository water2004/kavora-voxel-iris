layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(1, 1, 1);
#include "/lib/core/view.glsl"
uniform sampler2D environmentTex;
#include "/lib/light/lattice.glsl"
#include "/lib/sky/view_layout.glsl"

// Quadrature of the actual reflected sky. 510 unique longitudes,
// excluding the seam guard columns. Each filtered fetch covers 2x2
// texels. Store E/pi on the axes, mean background and beam irradiance
// in the same spare row occupied by atmospheric lighting in the Overworld.
layout(rgba16f) uniform writeonly image2D skyViewOut;
const uint sky_lanes = gl_WorkGroupSize.x * gl_WorkGroupSize.y;
shared vec3 partial[sky_gradient_base][sky_lanes];

void main() {
    uint lane = gl_LocalInvocationIndex;
    mat3 positive_lobes = mat3(0.0), negative_lobes = mat3(0.0);
    vec3 mean_sky = vec3(0.0), beam_irradiance = vec3(0.0);
    for (uint sample_index = lane; sample_index < 255u * 80u; sample_index += sky_lanes) {
        vec2 sample_uv = vec2(sample_index % 255u, sample_index / 255u) + 0.5;
        vec2 angle = (sample_uv / vec2(255.0, 80.0) - 0.5) * vec2(6.28318531, 3.14159265);
        float elevation_cosine = cos(angle.y);
        vec3 sample_direction =
            vec3(cos(angle.x) * elevation_cosine, sin(angle.y), sin(angle.x) * elevation_cosine);
        vec2 uv = (sample_uv * 2.0 + vec2(1.0, 0.0)) / vec2(512.0, 160.0);
        vec3 sky_radiance = textureLod(environmentTex, uv, 0.0).rgb;
        // Only the luminous excess near the lens is assigned to the
        // geometrically shadowed light. The rest is diffuse sky.
        float sun_cosine = dot(sample_direction, world_sun_direction());
        float beam =
            smoothstep(0.68, 0.85, sun_cosine) * max(0.0, 1.0 - 0.025 / max(1e-6, luminance(sky_radiance)));
        vec3 sky = sky_radiance * (elevation_cosine * (1.0 - beam));
        positive_lobes += outerProduct(sky, max(vec3(0.0), sample_direction));
        negative_lobes += outerProduct(sky, max(vec3(0.0), -sample_direction));
        beam_irradiance += sky_radiance * (elevation_cosine * beam * sun_cosine);
        mean_sky += sky * 0.25;
    }
    for (int axis = 0; axis < 3; axis++) {
        partial[end_axis_probe(axis, false)][lane] = positive_lobes[axis];
        partial[end_axis_probe(axis, true)][lane] = negative_lobes[axis];
    }
    partial[end_mean_sky][lane] = mean_sky;
    partial[end_key_beam][lane] = beam_irradiance;
    // All lanes reach each barrier, including those that have finished
    // contributing to the current level of the reduction.
    for (uint stride = sky_lanes / 2u; stride > 0u; stride >>= 1u) {
        barrier();
        if (lane < stride) {
            for (int component = 0; component < sky_gradient_base; ++component)
                partial[component][lane] += partial[component][lane + stride];
        }
    }
    barrier();
    float gain = 6.28318531 / (255.0 * 80.0);
    if (lane < uint(sky_gradient_base)) imageStore(skyViewOut, ivec2(lane, 0), vec4(partial[lane][0] * gain, 1.0));
    // Project the first moment onto every antipodal pair once per sky
    // update. The 3x3 matrix need not stay live during the voxel walk.
    mat3 gradient = mat3(0.0);
    for (int axis = 0; axis < 3; axis++)
        gradient[axis] =
            (0.75 * gain) * (partial[end_axis_probe(axis, false)][0] - partial[end_axis_probe(axis, true)][0]);
    mean_sky = partial[end_mean_sky][0] * gain;
    for (int slot = int(lane); slot < probe_orientation_count * probe_pair_count; slot += int(sky_lanes)) {
        vec3 sample_direction = probe_pair_direction(slot / probe_pair_count, slot % probe_pair_count);
        vec3 variation = clamp(gradient * sample_direction, -mean_sky, mean_sky);
        imageStore(skyViewOut, ivec2(sky_gradient_base + slot, 0), vec4(variation, 1.0));
    }
}
