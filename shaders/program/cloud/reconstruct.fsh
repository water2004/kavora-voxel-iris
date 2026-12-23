#include "/lib/cloud/screen.glsl"
in vec2 uv;
uniform sampler2D colortex14, colortex15, colortex9, colortex13;
/* RENDERTARGETS: 9,13,11 */
layout(location = 0) out vec4 history;
layout(location = 1) out vec2 guide;
// The first bloom target is free until the temporal resolve consumes it.
layout(location = 2) out vec4 lastLayer;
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

void main() {
    ivec2 size = textureSize(colortex9, 0);
    vec2 physical = uv + currentJitter();
    float stop = cloudEndpoint(physical);
    ivec2 extent = textureSize(colortex14, 0);
    vec2 samplePos = uv * vec2(extent) - 0.5 - cloudOffset();
    ivec2 cell = ivec2(floor(samplePos));
    vec2 texel_fraction = fract(samplePos);
    // Trust the new measurement most when a ray landed near this
    // centre. The squared tent avoids filtering the entire history on
    // every fractional shift of the lattice.
    vec2 center_distance = min(texel_fraction, 1.0 - texel_fraction);
    float confidence = exp2(-9.0 * dot(center_distance, center_distance));
    texel_fraction = texel_fraction * texel_fraction
                     / (texel_fraction * texel_fraction + (1.0 - texel_fraction) * (1.0 - texel_fraction));
    float sum = 0.0, moment = 0.0;
    vec4 value = vec4(0.0), minimum_sample = vec4(65504.0), maximum_sample = vec4(0.0);
    for (int corner_index = 0; corner_index < 4; corner_index++) {
        ivec2 corner_offset = ivec2(corner_index & 1, corner_index >> 1);
        ivec2 sample_pixel = clamp(cell + corner_offset, ivec2(0), extent - 1);
        vec2 depth_guide = texelFetch(colortex15, sample_pixel, 0).xy;
        float valid = acceptEndpoint(stop, depth_guide);
        if (valid <= 0.0) continue;
        vec4 cloud_sample = texelFetch(colortex14, sample_pixel, 0);
        vec2 axis_weights = mix(1.0 - texel_fraction, texel_fraction, vec2(corner_offset));
        float weight = max(0.001, axis_weights.x * axis_weights.y) * valid;
        value += cloud_sample * weight;
        sum += weight;
        moment += depth_guide.x * cloud_sample.a * weight;
        minimum_sample = min(minimum_sample, cloud_sample);
        maximum_sample = max(maximum_sample, cloud_sample);
    }
    float cloud_distance = moment / max(0.000001, value.a);
    value /= max(sum, 0.0001);
    vec3 viewDelta = cameraPosition - previousCameraPosition;
    bool settled = dot(viewDelta, viewDelta) < 1.0e-6 && abs(simulationDelta) < 0.001;
    if (sum > 0.001 && (maximum_sample.a > 0.0001 || settled) && length(viewDelta) < 12.0 && cloudRelight == 0
        && temporal_sampling_enabled && frameCounter > 1) {
        vec3 dir = worldRay(physical);
        vec3 before = dir * max(1.0, cloud_distance) + viewDelta;
        vec2 wind = cloudAdvection(cameraPosition.y + dir.y * cloud_distance);
        before.xz -= wind * simulationDelta;
        vec4 clip = gbufferPreviousProjection * gbufferPreviousModelView * vec4(before, 1.0);
        vec2 oldUV = clip.xy / max(0.0001, clip.w) * 0.5 + 0.5;
        if (clip.w > 0.0 && all(greaterThan(oldUV, vec2(0.0))) && all(lessThan(oldUV, vec2(1.0)))) {
            vec2 last = textureLod(colortex13, oldUV, 0.0).rg;
            vec4 color = sample_cloud_history(oldUV, vec2(size));
            float distance = length(before);
            float reject = smoothstep(0.13, 0.65, abs(last.x - distance) / max(distance, 32.0));
            // A thin, bright turret behind near mist can move the first
            // moment a long way between phases without moving its image.
            // Only reject a depth disagreement if it also causes parallax.
            vec3 relative = viewDelta - vec3(wind.x, 0.0, wind.y) * simulationDelta;
            float shift = length(relative) * viewHeight * viewMagnification() / max(32.0, min(distance, last.x));
            float moving = smoothstep(0.06, 0.64, shift);
            float endpoint = acceptEndpoint(stop, last);
            float trust = endpoint * (1.0 - reject * moving);
            vec4 pad = 0.12 * (maximum_sample - minimum_sample) + vec4(0.006, 0.006, 0.006, 0.012);
            vec4 clipped = clamp(color, max(vec4(0.0), minimum_sample - pad), maximum_sample + pad);
            clipped.a = min(1.0, clipped.a);
            float change = abs(value.a - clipped.a);
            float keep = trust * mix(0.925 - 0.35 * confidence, 0.15, smoothstep(0.09, 0.51, change));
            // Keep accumulating independent subpixel samples. Near a
            // moving silhouette or after a change of occluder use fresh
            // data instead. A rotation still needs ordinary reprojection.
            vec2 flow = (oldUV - uv) * vec2(size);
            bool fixedRay = settled && dot(flow, flow) < 0.0004;
            float stable = endpoint * (1.0 - moving);
            if (fixedRay && endpoint > 0.999) {
                clipped = color;
                keep = 0.982;
            } else if (stable > 0.0) {
                vec4 margin = 0.48 * (maximum_sample - minimum_sample) + vec4(0.016, 0.016, 0.016, 0.036);
                vec4 limited = clamp(color, max(vec4(0.0), minimum_sample - margin), maximum_sample + margin);
                float axis_weights = stable * (1.0 - smoothstep(0.085, 0.38, abs(limited.a - value.a)));
                clipped = mix(clipped, limited, axis_weights);
                keep = mix(keep, 0.938 - 0.048 * confidence, axis_weights);
            }
            clipped.a = clamp(clipped.a, 0.0, 1.0);
            if (clipped.a < 0.0001) clipped.rgb = vec3(0.0);
            value = mix(value, clipped, keep);
        }
    }
    lastLayer = texelFetch(colortex9, ivec2(gl_FragCoord.xy), 0);
    history = value;
    guide = vec2(cloud_distance, stop);
}
