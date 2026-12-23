layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(1, 1, 1);
#include "/lib/core/view.glsl"
uniform sampler2D environmentTex;
#include "/lib/light/lattice.glsl"

// Quadrature of the actual reflected sky. 510 unique longitudes,
// excluding the seam guard columns. Each filtered fetch covers 2x2
// texels. Store E/pi on the axes, mean background and beam irradiance
// in the same spare row occupied by atmospheric lighting in the Overworld.
layout(rgba16f) uniform writeonly image2D skyViewOut;
shared vec3 partial[8][64];

void main() {
    uint lane = gl_LocalInvocationIndex;
    mat3 plus = mat3(0.0), minus = mat3(0.0);
    vec3 mean = vec3(0.0), key = vec3(0.0);
    for (uint sample_index = lane; sample_index < 255u * 80u; sample_index += 64u) {
        vec2 sample_uv = vec2(sample_index % 255u, sample_index / 255u) + 0.5;
        vec2 angle = (sample_uv / vec2(255.0, 80.0) - 0.5) * vec2(6.28318531, 3.14159265);
        float elevation_cosine = cos(angle.y);
        vec3 sample_direction =
            vec3(cos(angle.x) * elevation_cosine, sin(angle.y), sin(angle.x) * elevation_cosine);
        vec2 uv = (sample_uv * 2.0 + vec2(1.0, 0.0)) / vec2(512.0, 160.0);
        vec3 sky_radiance = textureLod(environmentTex, uv, 0.0).rgb;
        // Only the luminous excess near the lens is assigned to the
        // geometrically shadowed light. The rest is diffuse sky.
        float sun_cosine = dot(sample_direction, sunDir());
        float beam =
            smoothstep(0.68, 0.85, sun_cosine) * max(0.0, 1.0 - 0.025 / max(1e-6, luminance(sky_radiance)));
        vec3 sky = sky_radiance * (elevation_cosine * (1.0 - beam));
        plus += outerProduct(sky, max(vec3(0.0), sample_direction));
        minus += outerProduct(sky, max(vec3(0.0), -sample_direction));
        key += sky_radiance * (elevation_cosine * beam * sun_cosine);
        mean += sky * 0.25;
    }
    for (int reduction_step = 0; reduction_step < 3; reduction_step++) {
        partial[2 * reduction_step][lane] = plus[reduction_step];
        partial[2 * reduction_step + 1][lane] = minus[reduction_step];
    }
    partial[6][lane] = mean;
    partial[7][lane] = key;
    // All invocations reach the same six workgroup barriers.
    barrier();
    if (lane < 32u)
        for (int reduction_step = 0; reduction_step < 8; reduction_step++)
            partial[reduction_step][lane] += partial[reduction_step][lane + 32u];
    barrier();
    if (lane < 16u)
        for (int reduction_step = 0; reduction_step < 8; reduction_step++)
            partial[reduction_step][lane] += partial[reduction_step][lane + 16u];
    barrier();
    if (lane < 8u)
        for (int reduction_step = 0; reduction_step < 8; reduction_step++)
            partial[reduction_step][lane] += partial[reduction_step][lane + 8u];
    barrier();
    if (lane < 4u)
        for (int reduction_step = 0; reduction_step < 8; reduction_step++)
            partial[reduction_step][lane] += partial[reduction_step][lane + 4u];
    barrier();
    if (lane < 2u)
        for (int reduction_step = 0; reduction_step < 8; reduction_step++)
            partial[reduction_step][lane] += partial[reduction_step][lane + 2u];
    barrier();
    if (lane < 1u)
        for (int reduction_step = 0; reduction_step < 8; reduction_step++)
            partial[reduction_step][lane] += partial[reduction_step][lane + 1u];
    barrier();
    float gain = 6.28318531 / (255.0 * 80.0);
    if (lane < 8u) imageStore(skyViewOut, ivec2(lane, 0), vec4(partial[lane][0] * gain, 1.0));
    // Project the first moment onto every antipodal pair once per sky
    // update. The 3x3 matrix need not stay live during the voxel walk.
    mat3 gradient = mat3(0.0);
    for (int reduction_step = 0; reduction_step < 3; reduction_step++)
        gradient[reduction_step] =
            (0.75 * gain) * (partial[2 * reduction_step][0] - partial[2 * reduction_step + 1][0]);
    mean = partial[6][0] * gain;
    for (int slot = int(lane); slot < 8 * probePairs(); slot += 64) {
        vec3 sample_direction = probeDirection(slot / probePairs(), slot % probePairs());
        imageStore(skyViewOut, ivec2(8 + slot, 0), vec4(clamp(gradient * sample_direction, -mean, mean), 1.0));
    }
}
