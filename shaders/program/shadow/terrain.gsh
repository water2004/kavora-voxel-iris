#include "/lib/world/shape_pool.glsl"
layout(triangles) in;
layout(triangle_strip, max_vertices = 3) out;

in vec2 terrain_uv[];
in vec4 terrain_color[];
flat in int terrain_material_id[];
flat in int capture_cell[];
flat in ivec3 model_position[];

out vec2 texture_uv;
out vec4 vertex_color;
flat out int material_id;

// Coordinates are measured in 1/64 block units before wind deformation.
// Only a rectangle's triangle containing the low-U edge needs to publish it.
void capture_rectangle(uint cell) {
    ivec3 a = model_position[0], b = model_position[1], c = model_position[2];
    ivec3 lower = min(a, min(b, c)), upper = max(a, max(b, c));
    ivec3 normal = ivec3(cross(vec3(b - a), vec3(c - a)));
    if (normal == ivec3(0)) return;
    int axis = normal.x != 0 ? 0 : normal.y != 0 ? 1 : 2;
    int u = (axis + 1) % 3, v = (axis + 2) % 3;
    if (upper[axis] != lower[axis] || abs(normal[axis]) != (upper[u] - lower[u]) * (upper[v] - lower[v])
        || any(lessThan(lower, ivec3(0))) || any(greaterThan(upper, ivec3(64)))) {
        atomicOr(directory[shape_heads + cell], unsupported_shape);
        return;
    }
    if (a[u] + b[u] + c[u] != lower[u] * 2 + upper[u]) return;
    uint side = uint(axis * 2 + int(normal[axis] > 0));
    if (!cutout_pass && upper[u] - lower[u] == 64 && upper[v] - lower[v] == 64 && lower[axis] == int(side & 1u) * 64) {
        atomicOr(directory[shape_heads + cell], 1u << (25u + side));
        return;
    }
    uint index = atomicAdd(rectangle_count, 1u);
    if (index >= max_faces) {
        atomicOr(directory[shape_heads + cell], unsupported_shape);
        return;
    }
    ivec3 lo = lower >> 2, hi = (upper + 3) >> 2;
    uint plane = uint(clamp(((lower[axis] + 2) >> 2) - int(side & 1u), 0, 15));
    uint rect = uint(lo[u] | ((hi[u] - 1) << 4) | (lo[v] << 8) | ((hi[v] - 1) << 12))
                | (plane << 16u) | (side << 20u);
    uint head = atomicOr(directory[shape_heads + cell], 0u);
    for (;;) {
        uint replacement = (head & ~face_index_mask) | (index + 1u) | (cutout_pass ? cutout_shape : 0u);
        uint old = atomicCompSwap(directory[shape_heads + cell], head, replacement);
        if (old == head) break;
        head = old;
    }
    uint slot = face_base + face_words * index;
    if (cutout_pass) {
        // Fit the texture coordinates to the model face, including rotated and mirrored UVs.
        int opposite = a[u] == upper[u] ? 0 : b[u] == upper[u] ? 1 : 2;
        int first = (opposite + 1) % 3, second = (opposite + 2) % 3;
        int bottom = model_position[first][v] < model_position[second][v] ? first : second;
        int top = bottom == first ? second : first;
        vec2 uv_start = terrain_uv[bottom];
        vec2 dv = terrain_uv[top] - uv_start;
        vec2 du = terrain_uv[opposite] - terrain_uv[model_position[opposite][v] == lower[v] ? bottom : top];
        rect |= 1u << 24u;
        if (abs(du.y) > abs(du.x)) rect |= 1u << 25u;
        directory[slot + 2u] = packUnorm2x16(uv_start);
        directory[slot + 3u] = packUnorm2x16(uv_start + du + dv);
    }
    directory[slot] = rect;
    directory[slot + 1u] = head & face_index_mask;
}

void main() {
    if (detailed_block_shadows && capture_cell[0] >= 0
        && capture_cell[0] == capture_cell[1] && capture_cell[0] == capture_cell[2])
        capture_rectangle(uint(capture_cell[0]));
    for (int corner = 0; corner < 3; corner++) {
        gl_Position = gl_in[corner].gl_Position;
        texture_uv = terrain_uv[corner];
        vertex_color = terrain_color[corner];
        material_id = terrain_material_id[corner];
        EmitVertex();
    }
    EndPrimitive();
}
