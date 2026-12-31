#include "/lib/cloud/screen.glsl"
uniform sampler2D colortex9, colortex13;
vec4 resolve_cloud_layer(vec2 uv, float scene_distance, out float cloud_distance) {
    vec2 raster = uv - current_jitter_uv();
    // Open sky has no raster silhouette. Its cloud history already lies
    // on display centres, so adding raster jitter here shakes the outline.
    if (scene_distance < CLOUD_SKY) uv = raster;
    vec2 meta = textureLod(colortex13, uv, 0.0).xy;
    cloud_distance = meta.x;
    vec4 layer = textureLod(colortex9, uv, 0.0);
    // A bilinear endpoint different from this pixel means the footprint
    // straddles at least two surfaces. Gather and renormalize only here.
    if (abs(scene_distance - meta.y) > 0.025 * scene_distance + 1.0) {
        ivec2 extent = textureSize(colortex13, 0);
        vec2 texel_position = uv * vec2(extent) - 0.5;
        vec2 texel_fraction = fract(texel_position);
        float total = 0.0, moment = 0.0;
        layer = vec4(0.0);
        for (int corner_index = 0; corner_index < 4; corner_index++) {
            ivec2 corner = ivec2(corner_index & 1, corner_index >> 1);
            ivec2 neighbor_pixel = clamp(ivec2(floor(texel_position)) + corner, ivec2(0), extent - 1);
            vec2 depth_guide = texelFetch(colortex13, neighbor_pixel, 0).xy;
            vec2 axis_weights = mix(1.0 - texel_fraction, texel_fraction, vec2(corner));
            float weight = axis_weights.x * axis_weights.y * cloud_depth_weight(scene_distance, depth_guide);
            vec4 cloud_sample = texelFetch(colortex9, neighbor_pixel, 0);
            layer += cloud_sample * weight;
            total += weight;
            moment += cloud_sample.a * depth_guide.x * weight;
        }
        cloud_distance = moment / max(0.000001, layer.a);
        layer /= max(total, 0.0001);
    }
    return layer;
}
