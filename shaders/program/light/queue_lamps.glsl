#include "/program/light/receivers.glsl"
#include "/lib/light/crowding.glsl"
layout(local_size_x = 16, local_size_y = 16) in;
const vec2 workGroupsRender = vec2(0.5, 0.5);

// Neighbours need the apron only for matching. All samples, including
// those on the boundary, have a single owner in the output image.
const int tile_edge = 32;
const int tile_area = tile_edge * tile_edge;
const int row_size = tile_edge / projection_step + 2;
const int plane_count = row_size * row_size;
const uint lanes = gl_WorkGroupSize.x * gl_WorkGroupSize.y;
// Signed plane distance, octahedral normal and emitter class. Class zero
// is a valid non-emitter. Only a negative class marks an absent sample.
shared vec4 sample_plane[plane_count];
shared uint job_pixel[tile_area];
shared uint job_count;
shared uint first_job;

// Only this pass decides which pixels require projection. The apron
// includes off-viewport samples, so clip before reading any attachment.
bool select_receiver(ivec2 pixel, out ProjectionReceiver receiver) {
    if (any(lessThan(pixel, ivec2(0))) || any(greaterThanEqual(pixel, ivec2(render_extent())))) return false;
    SceneHit hit = opaque_hit((vec2(pixel) + 0.5) * render_pixel_uv());
    if (!hit.found || voxel_support(hit.position, NEAR_LAMP_RADIUS) <= 0.0) return false;
    receiver = projection_receiver(hit.position, texelFetch(colortex3, pixel, 0));
    vec3 position = camera_to_grid(hit.position) + receiver.normal * lamp_receiver_bias;
    int tile = receiver_tile_index(position);
    return lamp_tiles[tile].projected_pages != 0u && isolated_share(tile, position) != 1.0;
}

// An attached emitter must not borrow the shadow of its supporting wall.
bool same_receiver_plane(vec4 plane, ProjectionReceiver receiver) {
    if (plane.w != float(receiver.emitter_class)) return false;
    vec3 normal = decode_octahedral(plane.yz);
    float separation = abs(dot(normal, receiver.camera_relative) - plane.x);
    return dot(normal, receiver.normal) > 0.999 && separation < 0.01;
}

void schedule_sample(ivec2 pixel) {
    job_pixel[atomicAdd(job_count, 1u)] = uint(pixel.x) + uint(render_extent().x) * uint(pixel.y);
}

void classify_pixel(ivec2 tile_base, ivec2 offset) {
    ivec2 pixel = tile_base + offset;
    if (any(greaterThanEqual(pixel, ivec2(render_extent())))) return;
    ProjectionReceiver receiver;
    if (!select_receiver(pixel, receiver)) {
        store_projection(pixel, vec3(0.0), vec3(0.0));
        return;
    }

    // The one-sample apron shifts the first grid point to index (1, 1).
    ivec2 lower = (offset + projection_center) / projection_step;
    int first = lower.x + lower.y * row_size;
    ivec4 corners = first + ivec4(0, 1, row_size, row_size + 1);
    vec2 fraction = vec2(projection_offset(offset)) / float(projection_step);
    vec4 weights = vec4(1.0 - fraction.x, fraction.x, 1.0 - fraction.x, fraction.x)
                 * vec4(1.0 - fraction.yy, fraction.yy);
    for (int corner = 0; corner < 4; ++corner)
        if (!same_receiver_plane(sample_plane[corners[corner]], receiver)) weights[corner] = 0.0;
    if (dot(weights, vec4(1.0)) > 0.0) {
        // The unnormalised weights are exact multiples of 1/16.
        imageStore(colorimg21, pixel, weights);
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
        ivec2 offset = location * projection_step + projection_center;
        ivec2 pixel = tile_base + offset;
        ProjectionReceiver receiver;
        bool valid = select_receiver(pixel, receiver);
        sample_plane[index] = valid
            ? vec4(dot(receiver.normal, receiver.camera_relative), receiver.encoded_normal, float(receiver.emitter_class))
            : vec4(0.0, 0.0, 0.0, -1.0);
        if (any(lessThan(offset, ivec2(0))) || any(greaterThanEqual(offset, ivec2(tile_edge)))) continue;
        if (valid)
            schedule_sample(pixel);
        else if (all(lessThan(pixel, ivec2(render_extent()))))
            store_projection(pixel, vec3(0.0), vec3(0.0));
    }
    barrier();
    // Keep extra edge jobs after the regular grid. A later wave only
    // runs when enough different surfaces actually occupy this tile.
    for (uint index = lane; index < uint(tile_area); index += lanes) {
        ivec2 offset = ivec2(index % uint(tile_edge), index / uint(tile_edge));
        if (projection_offset(offset) != ivec2(0))
            classify_pixel(tile_base, offset);
    }
    barrier();
    if (job_count == 0u) return;
    if (lane == 0u) first_job = atomicAdd(projection_count, job_count);
    barrier();
    for (uint job = lane; job < job_count; job += lanes)
        projection_pixel[first_job + job] = job_pixel[job];
}
