#include "/lib/light/field.glsl"
// Bound a beam from every point in the receiving voxel to the whole
// source. A proof can skip detailed visibility rays per pixel.
// 1 = clear, 2 = opaque at one common depth, 3 = cubes only,
// Unknown regions and all other cases (0) retain full material queries.
uint classifyBeam(ivec3 receiver, ivec3 target) {
    ivec3 delta = target - receiver;
    ivec3 absolute_delta = abs(delta);
    int count = max(absolute_delta.x, max(absolute_delta.y, absolute_delta.z));
    if (count <= 0) return 1u;
    int axis = absolute_delta.x == count ? 0 : absolute_delta.y == count ? 1 : 2;
    vec2 span = vec2(axis == 0 ? absolute_delta.yz : axis == 1 ? absolute_delta.xz : absolute_delta.xy);
    ivec3 stepDir = sign(delta);
    uint type = worldKind(worldLoad(target));
    // Inset of the source in its cell, including its offset along Y.
    float source_inset = 0.499 - emitterRadius(type) - emitterRise(type);
    float slab_count = float(count);
    // Reflect all axes towards positive indices. At path fraction t,
    // each component falls between (delta+a)*t and 1+(delta-a)*t.
    // Clip this swept box to one slab along its longest axis.
    vec2 lower_slope = (span + source_inset) / (slab_count - source_inset);
    vec2 upper_slope = max(vec2(0.0), span - source_inset) / (slab_count + source_inset);
    bool open = true, cubes = true;
    for (int slab = 0; slab <= count; slab++) {
        ivec2 first_cell = ivec2(floor(lower_slope * float(max(0, slab - 1)) + 0.00001));
        ivec2 last_cell = min(ivec2(span), ivec2(ceil(upper_slope * float(slab + 1) - 0.00001)));
        // At the selected depth every ray is inside the slab.
        // Blocking this smaller rectangle proves a fully opaque beam.
        float slab_fraction = float(slab) / slab_count;
        ivec2 fullLo = ivec2(floor((span + source_inset) * slab_fraction + 0.00001));
        ivec2 fullHi = ivec2(ceil((span - source_inset) * slab_fraction - 0.00001));
        bool blocked = slab < count;
        for (int row = first_cell.y; row <= last_cell.y; row++) {
            for (int column = first_cell.x; column <= last_cell.x; column++) {
                ivec3 cell_offset = axis == 0   ? ivec3(slab, column, row)
                                    : axis == 1 ? ivec3(column, slab, row)
                                                : ivec3(column, row, slab);
                if (cell_offset == absolute_delta) continue;
                uvec2 sampleCell = worldLoad(receiver + cell_offset * stepDir);
                uint kind = worldKind(sampleCell);
                if (kind == KV_UNKNOWN) return 0u;
                if ((kind != KV_AIR && kind != KV_THIN)) {
                    open = false;
                    if (kind != KV_SOLID) cubes = false;
                }
                if (kind != KV_SOLID && column >= fullLo.x && column <= fullHi.x && row >= fullLo.y
                    && row <= fullHi.y)
                    blocked = false;
            }
        }
        if (blocked) return 2u;
    }
    return open ? 1u : cubes ? 3u : 0u;
}

uint lightMask(ivec3 cell) {
    int tile = lightTile(vec3(cell) + 0.5);
    int count = int(lights[tile]);
    if (count == 0 || count > DETAIL_LIMIT) return 0u;
    vec3 origin = vec3(cell) + 0.5 - eyePoint();
    vec4 clip = gbufferProjection * gbufferModelView * vec4(origin, 1.0);
    if (max(abs(clip.x), abs(clip.y)) > clip.w + 2.9 || dot(origin, origin) > 26.0 * 26.0) return 0u;
    // Deep air cells rarely host a surface. Omitting them, like
    // omitting off-screen cells, always retains the exact pixel path.
    if (dot(origin, origin) > 25.0 && worldKind(worldLoad(cell)) == KV_AIR) {
        int face_index = 0;
        for (; face_index < 6; face_index++) {
            ivec3 stepDir = ivec3(0);
            stepDir[face_index >> 1] = (face_index & 1) * 2 - 1;
            if (worldKind(worldLoad(cell + stepDir)) != KV_AIR) break;
        }
        if (face_index == 6) return 0u;
    }
    uint bits = 0u;
    for (int light_index = 0; light_index < count; light_index++) {
        ivec3 lamp = emitterCell(tile, light_index);
        ivec3 cell_distance = abs(lamp - cell);
        if (dot(vec3(cell_distance), vec3(cell_distance)) > 15.0 * 15.0) continue;
        uint code = classifyBeam(cell, lamp);
        if (code != 0u) bits |= 1u << (light_index + 8 * (int(code) - 1));
    }
    return bits;
}

// Share the angular integration between face-connected samples in the same
// medium. Do not cross a wall or a colored pane to find a brighter estimate.
void main() {
    ivec3 probe_cell = gridInvocation();
    ivec3 cell = gridBase() + probe_cell;
    int base = 3 * gridIndex(probe_cell);
    uvec2 here = worldLoad(cell);
    uint center = worldKind(here);
    if (center == KV_UNKNOWN || center == KV_SOLID) {
        probeData[base] = probeData[base + 1] = probeData[base + 2] = uvec2(0);
        return;
    }
    int centerId = 3 * draftIndex(cell);
    mat3 plus, minus;
    float sum = 2.0;
    for (int lobe_axis = 0; lobe_axis < 3; lobe_axis++) {
        uvec2 pair = draftLobe(centerId + lobe_axis);
        plus[lobe_axis] = sum * energy(pair.x);
        minus[lobe_axis] = sum * energy(pair.y);
    }
    for (int neighbor_index = 0; KV_GI_FILTER > 0.0 && neighbor_index < 6; neighbor_index++) {
        ivec3 neighbor_offset = ivec3(0);
        neighbor_offset[neighbor_index >> 1] = (neighbor_index & 1) * 2 - 1;
        if (!inGrid(probe_cell + neighbor_offset)) continue;
        uvec2 there = worldLoad(cell + neighbor_offset);
        uint other = worldKind(there);
        if (other == KV_UNKNOWN || other == KV_SOLID || other == KV_GLASS || center == KV_GLASS) continue;
        bool sameMedium =
            (center == KV_WATER) == (other == KV_WATER) && (center == KV_LEAVES) == (other == KV_LEAVES);
        float neighbor_weight = KV_GI_FILTER * (sameMedium ? 1.0 : 0.16);
        neighbor_weight *= probeOpening(here, neighbor_index) * probeOpening(there, neighbor_index ^ 1);
        if (neighbor_weight == 0.0) continue;
        int id = 3 * draftIndex(cell + neighbor_offset);
        for (int axis_index = 0; axis_index < 3; axis_index++) {
            uvec2 pair = draftLobe(id + axis_index);
            plus[axis_index] += neighbor_weight * energy(pair.x);
            minus[axis_index] += neighbor_weight * energy(pair.y);
        }
        sum += neighbor_weight;
    }
    uint bits = lightMask(cell);
    for (int lobe_axis = 0; lobe_axis < 3; lobe_axis++) {
        uvec2 extra = lobe_axis == 0   ? uvec2(bits, bits >> 8u)
                      : lobe_axis == 1 ? uvec2(bits >> 16u, 0u)
                                       : uvec2(0u);
        probeData[base + lobe_axis] =
            uvec2(packEnergy(plus[lobe_axis] / sum), packEnergy(minus[lobe_axis] / sum)) | (extra << 24u);
    }
}
