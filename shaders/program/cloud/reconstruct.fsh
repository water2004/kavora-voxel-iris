#include "/lib/cloud/screen.glsl"
#include "/lib/sky/lightning.glsl"
#include "/lib/core/frame_history.glsl"
in vec2 uv;
// 14/15 hold the sparse rays from clouds.glsl. Read last frame's 9/13
// while writing the reconstructed layer and its depth guide for this frame.
uniform sampler2D colortex14, colortex15, colortex9, colortex13;
/* RENDERTARGETS: 9,13,11 */
layout(location = 0) out vec4 cloud_history_out;
layout(location = 1) out vec2 cloud_guide_out; // mean cloud range and scene stop, in blocks
// Diffuse lighting has finished with 11. Save the unreprojected old layer
// for TAA to sample at the background's prior UV before bloom reuses 11.
layout(location = 2) out vec4 previous_cloud_out;
#include "/lib/temporal/cubic_kernel.glsl"

// Cloud history stores premultiplied radiance and opacity together.
// Interpolate all four channels linearly. Scene history instead filters
// square-root colour to limit the spread of specular highlights.
vec4 sample_cloud_history(vec2 previous_uv, vec2 history_size) {
    CubicKernel kernel = cubic_kernel(previous_uv, history_size);
    vec2 center = kernel.inner_uv;
    vec4 center_sample = textureLod(colortex9, center, 0.0);
    vec4 left_sample = textureLod(colortex9, vec2(kernel.lower_uv.x, center.y), 0.0);
    vec4 right_sample = textureLod(colortex9, vec2(kernel.upper_uv.x, center.y), 0.0);
    vec4 bottom_sample = textureLod(colortex9, vec2(center.x, kernel.lower_uv.y), 0.0);
    vec4 top_sample = textureLod(colortex9, vec2(center.x, kernel.upper_uv.y), 0.0);
    vec4 weighted_sample =
        center_sample * (kernel.inner_weight.x * kernel.inner_weight.y)
        + kernel.inner_weight.y
              * (kernel.weight_minus_one.x * left_sample + kernel.weight_plus_two.x * right_sample)
        + kernel.inner_weight.x
              * (kernel.weight_minus_one.y * bottom_sample + kernel.weight_plus_two.y * top_sample);
    return weighted_sample / kernel.retained_weight;
}

// A fresh estimate and the bounds of the samples that survived depth rejection.
struct CloudNeighborhood {
    vec4 radiance_opacity;
    vec4 minimum_sample;
    vec4 maximum_sample;
    float cloud_distance;
    float sample_alignment; // proximity of the nearest fresh ray to this history texel
    bool supported;
};

CloudNeighborhood gather_cloud_samples(float scene_distance) {
    ivec2 extent = textureSize(colortex14, 0);
    vec2 sample_position = uv * vec2(extent) - 0.5 - cloud_jitter_pixels();
    ivec2 cell = ivec2(floor(sample_position));
    vec2 texel_fraction = fract(sample_position);
    // Trust the new measurement most when a ray landed near this
    // centre. The squared tent avoids filtering the entire history on
    // every fractional shift of the lattice.
    vec2 center_distance = min(texel_fraction, 1.0 - texel_fraction);
    float sample_alignment = exp2(-9.0 * dot(center_distance, center_distance));
    texel_fraction = texel_fraction * texel_fraction
                     / (texel_fraction * texel_fraction + (1.0 - texel_fraction) * (1.0 - texel_fraction));
    float weight_sum = 0.0, weighted_distance = 0.0;
    vec4 cloud_layer = vec4(0.0), minimum_sample = vec4(65504.0), maximum_sample = vec4(0.0);
    for (int corner_index = 0; corner_index < 4; corner_index++) {
        ivec2 corner_offset = ivec2(corner_index & 1, corner_index >> 1);
        ivec2 sample_pixel = clamp(cell + corner_offset, ivec2(0), extent - 1);
        vec2 depth_guide = texelFetch(colortex15, sample_pixel, 0).xy;
        float valid = cloud_depth_weight(scene_distance, depth_guide);
        if (valid <= 0.0) continue;
        vec4 cloud_sample = texelFetch(colortex14, sample_pixel, 0);
        vec2 axis_weights = mix(1.0 - texel_fraction, texel_fraction, vec2(corner_offset));
        float weight = max(0.001, axis_weights.x * axis_weights.y) * valid;
        cloud_layer += cloud_sample * weight;
        weight_sum += weight;
        weighted_distance += depth_guide.x * cloud_sample.a * weight;
        minimum_sample = min(minimum_sample, cloud_sample);
        maximum_sample = max(maximum_sample, cloud_sample);
    }
    float cloud_distance = weighted_distance / max(0.000001, cloud_layer.a);
    cloud_layer /= max(weight_sum, 0.0001);
    return CloudNeighborhood(cloud_layer, minimum_sample, maximum_sample, cloud_distance, sample_alignment,
                             weight_sum > 0.001);
}

// Move towards the new sample with one weight for all four channels.
// Clipping each channel independently leaves bright fringes when a small
// opacity change cuts off the radiance of a nearly transparent cloud.
vec4 clip_cloud_layer(vec4 history_color, CloudNeighborhood fresh, float scale, vec4 padding) {
    vec4 margin = scale * (fresh.maximum_sample - fresh.minimum_sample) + padding;
    vec4 delta = history_color - fresh.radiance_opacity;
    vec4 bound = mix(fresh.minimum_sample, fresh.maximum_sample, greaterThan(delta, vec4(0.0)));
    vec4 ratio = abs(delta) / (abs(bound - fresh.radiance_opacity) + margin);
    return fresh.radiance_opacity + delta / max(1.0, max(peak(ratio.rgb), ratio.a));
}

vec4 reproject_cloud(CloudNeighborhood fresh, vec2 raster_uv, float scene_distance) {
    vec3 camera_motion = camera_displacement();
    bool settled = dot(camera_motion, camera_motion) < 1.0e-6 && abs(cloud_delta_seconds) < 0.001;
    if (!fresh.supported || (!settled && fresh.maximum_sample.a <= 0.0001) || length(camera_motion) >= camera_cut_distance
        || refresh_cloud_material != 0 || !temporal_sampling_enabled || !has_view_history())
        return fresh.radiance_opacity;

    float cloud_distance = fresh.cloud_distance;
    vec3 view_ray = world_view_ray(raster_uv);
    vec3 previous_position = view_ray * max(1.0, cloud_distance) + camera_motion;
    vec2 cloud_motion = cloud_displacement(cameraPosition.y + view_ray.y * cloud_distance);
    previous_position.xz -= cloud_motion;
    vec4 previous_clip = gbufferPreviousProjection * gbufferPreviousModelView * vec4(previous_position, 1.0);
    vec2 previous_uv = previous_clip.xy / max(0.0001, previous_clip.w) * 0.5 + 0.5;
    if (previous_clip.w <= 0.0 || any(lessThanEqual(previous_uv, vec2(0.0)))
        || any(greaterThanEqual(previous_uv, vec2(1.0))))
        return fresh.radiance_opacity;

    vec2 history_size = vec2(textureSize(colortex9, 0));
    vec2 previous_depths = textureLod(colortex13, previous_uv, 0.0).rg;
    vec4 history_color = sample_cloud_history(previous_uv, history_size);
    float predicted_distance = length(previous_position);
    float depth_rejection =
        smoothstep(0.13, 0.65, abs(previous_depths.x - predicted_distance) / max(predicted_distance, 32.0));
    // A thin, bright turret behind near mist can move the first
    // moment a long way between phases without moving its image.
    // Only reject a depth disagreement if it also causes parallax.
    vec3 relative_motion = camera_motion - vec3(cloud_motion.x, 0.0, cloud_motion.y);
    float parallax_display_pixels = length(relative_motion) * viewHeight * view_magnification()
                                    / max(32.0, min(predicted_distance, previous_depths.x));
    float motion_weight = smoothstep(0.06, 0.64, parallax_display_pixels);
    float endpoint_agreement = cloud_depth_weight(scene_distance, previous_depths);
    float history_confidence = endpoint_agreement * (1.0 - depth_rejection * motion_weight);
    vec4 clipped = clip_cloud_layer(history_color, fresh, 0.12, vec4(0.006, 0.006, 0.006, 0.012));
    float opacity_change = abs(fresh.radiance_opacity.a - clipped.a);
    float history_weight =
        history_confidence * mix(0.925 - 0.35 * fresh.sample_alignment, 0.15, smoothstep(0.09, 0.51, opacity_change));
    // Keep accumulating independent subpixel samples. Near a
    // moving silhouette or after a change of occluder use fresh
    // data instead. A rotation still needs ordinary reprojection.
    vec2 flow_texels = (previous_uv - uv) * history_size;
    bool stationary_ray = settled && dot(flow_texels, flow_texels) < 0.0004;
    float stable = endpoint_agreement * (1.0 - motion_weight);
    if (stationary_ray && endpoint_agreement > 0.999) {
        clipped = history_color;
        history_weight = 0.982;
    } else if (stable > 0.0) {
        vec4 limited = clip_cloud_layer(history_color, fresh, 0.48, vec4(0.016, 0.016, 0.016, 0.036));
        float relaxed_clip_weight =
            stable * (1.0 - smoothstep(0.085, 0.38, abs(limited.a - fresh.radiance_opacity.a)));
        clipped = mix(clipped, limited, relaxed_clip_weight);
        history_weight = mix(history_weight, 0.938 - 0.048 * fresh.sample_alignment, relaxed_clip_weight);
    }
    clipped = clipped.a < 0.0001 ? vec4(0.0) : max(vec4(0.0), clipped) / max(1.0, clipped.a);
    // A flash changes radiance instantly. Keep the accumulated
    // silhouette and depth rather than resetting the cloud geometry.
    float response = saturate(3.0 * flash_change() / max(0.001, max(flash_intensity(), previous_flash_intensity())));
    vec4 result = mix(fresh.radiance_opacity, clipped, history_weight);
    result.rgb = mix(result.rgb, fresh.radiance_opacity.rgb, response);
    return result;
}

void main() {
    // Depth uses the jittered raster grid. world_view_ray removes the jitter,
    // so cloud history stays on fixed texel centers in both frames.
    vec2 raster_uv = uv + current_jitter_uv();
    float scene_distance = cloud_ray_limit(raster_uv);
    CloudNeighborhood fresh = gather_cloud_samples(scene_distance);
    previous_cloud_out = texelFetch(colortex9, ivec2(gl_FragCoord.xy), 0);
    cloud_history_out = reproject_cloud(fresh, raster_uv, scene_distance);
    cloud_guide_out = vec2(fresh.cloud_distance, scene_distance);
}
