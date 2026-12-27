#include "/program/light/receivers.glsl"
layout(local_size_x = 16, local_size_y = 16) in;
const vec2 workGroupsRender = vec2(0.5, 0.5);

#include "/lib/light/projection_grid.glsl"

// Neighbours need the apron only for matching. All samples, including
// those on the boundary, have a single owner in the output image.
const int tile_edge = 32;
const int tile_area = tile_edge * tile_edge;
const int row_size = tile_edge / sample_step + 2;
const int plane_count = row_size * row_size;
const uint lanes = gl_WorkGroupSize.x * gl_WorkGroupSize.y;
shared vec4 sample_plane[plane_count];
shared uint job_pixel[tile_area];
shared uint job_count;
shared uint first_job;

float matched_weight(vec4 plane, vec4 hit, vec3 normal) {
    if (plane.w != hit.w) return 0.0;
    vec3 face = octDecode(plane.yz);
    float separation = abs(dot(face, hit.xyz) - plane.x);
    return float(dot(face, normal) > 0.999 && separation < 0.01);
}

void schedule_sample(ivec2 pixel) {
    job_pixel[atomicAdd(job_count, 1u)] = uint(pixel.x) + uint(renderSize().x) * uint(pixel.y);
}

void classify_pixel(ivec2 tile_base, ivec2 offset) {
    ivec2 pixel = tile_base + offset;
    if (any(greaterThanEqual(pixel, ivec2(renderSize())))) return;
    vec2 face;
    vec4 hit = read_receiver(pixel, face);
    if (hit.w == 0.0) {
        imageStore(colorimg18, pixel, vec4(0.0, 0.0, 0.0, -1.0));
        return;
    }

    vec2 local = vec2(offset - sample_step / 2) / float(sample_step) + 1.0;
    ivec2 lower = ivec2(floor(local));
    int first = lower.x + lower.y * row_size;
    ivec4 corners = first + ivec4(0, 1, row_size, row_size + 1);
    vec2 fraction = fract(local);
    vec4 weights = vec4(1.0 - fraction.x, fraction.x, 1.0 - fraction.x, fraction.x)
                 * vec4(1.0 - fraction.yy, fraction.yy);
    vec3 normal = octDecode(face);
    for (int corner = 0; corner < 4; ++corner)
        weights[corner] *= matched_weight(sample_plane[corners[corner]], hit, normal);
    if (dot(weights, vec4(1.0)) > 0.0) {
        // The unnormalised weights are exact multiples of 1/16.
        imageStore(colorimg18, pixel, weights);
        return;
    }
    schedule_sample(pixel);
}

void main() {
    if (!camera_ready()) return;
    uint lane = gl_LocalInvocationIndex;
    ivec2 tile_base = ivec2(gl_WorkGroupID.xy) * tile_edge;
    if (lane == 0u) job_count = 0u;
    barrier();

    // Compact visible grid points first. This keeps adjacent samples
    // together without reserving a lane for every patch of empty sky.
    for (uint index = lane; index < uint(plane_count); index += lanes) {
        ivec2 location = ivec2(int(index) % row_size, int(index) / row_size) - 1;
        ivec2 offset = location * sample_step + sample_step / 2;
        ivec2 pixel = tile_base + offset;
        vec2 face;
        vec4 hit = read_receiver(pixel, face);
        sample_plane[index] = vec4(dot(octDecode(face), hit.xyz), face, hit.w);
        if (any(lessThan(offset, ivec2(0))) || any(greaterThanEqual(offset, ivec2(tile_edge)))) continue;
        if (hit.w > 0.0)
            schedule_sample(pixel);
        else if (all(lessThan(pixel, ivec2(renderSize()))))
            imageStore(colorimg18, pixel, vec4(0.0, 0.0, 0.0, -1.0));
    }
    barrier();
    // Keep extra edge jobs after the regular grid. A later wave only
    // runs when enough different surfaces actually occupy this tile.
    for (uint index = lane; index < uint(tile_area); index += lanes) {
        ivec2 offset = ivec2(index % uint(tile_edge), index / uint(tile_edge));
        if (any(notEqual(offset % sample_step, ivec2(sample_step / 2))))
            classify_pixel(tile_base, offset);
    }
    barrier();
    if (job_count == 0u) return;
    if (lane == 0u) first_job = atomicAdd(projection_count, job_count);
    barrier();
    for (uint job = lane; job < job_count; job += lanes)
        projection_pixel[first_job + job] = job_pixel[job];
}
