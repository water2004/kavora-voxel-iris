#include "/lib/sky/climate.glsl"
#include "/lib/water/medium.glsl"
#include "/lib/water/wave_strength.glsl"
#include "/lib/water/ripple.glsl"

// Partial derivatives of a bilinear patch in metres. Gather order is
// (01,11,10,00). The two frequency bands are sampled in world coordinates.
vec2 patch_derivative(vec4 values, vec2 texel_fraction) {
    vec2 base_gradient = vec2(values.z, values.x) - values.w;
    return base_gradient + texel_fraction.yx * (values.y + values.w - values.x - values.z);
}

mat3 wave_patch(sampler2D field, vec2 world_xz, WaveBand band, float footprint) {
    float size = band.period;
    float peak = band.peak_wavelength;
    vec2 uv = fract(world_xz / size);
    vec2 texel_fraction = fract(uv * float(wave_resolution) - 0.5);
    float scale = float(wave_resolution) / size;
    vec2 slope_gradient_x = scale * patch_derivative(textureGather(field, uv, 2), texel_fraction);
    vec2 slope_gradient_z = scale * patch_derivative(textureGather(field, uv, 3), texel_fraction);
    vec2 speed = scale * patch_derivative(textureGather(field, uv, 1), texel_fraction);
    vec2 slope = textureLod(field, uv, 0.0).zw;
    // Row y stores the spatial gradient of vertical speed = time
    // derivative of slope. Only rows xz carry spatial slope derivatives.
    return mat3(vec3(slope_gradient_x.x, speed.x, slope_gradient_z.x),
                vec3(slope_gradient_x.y, speed.y, slope_gradient_z.y), vec3(slope.x, 0.0, slope.y))
           * exp(-1.3 * footprint * footprint / (peak * peak));
}

vec3 orthogonal(vec3 direction, vec3 axis) {
    return direction - axis * dot(direction, axis);
}

// The derivative of either Snell branch, eta=1 and a negative outgoing
// cosine for reflection. du and dn are changes of unit-length directions.
vec3 outgoing_ray_derivative(vec3 view_direction, vec3 wave_normal, float eta, float normal_scale,
                             float scale_derivative, vec3 view_change, vec3 normal_change) {
    return eta * view_change + normal_scale * normal_change
           - wave_normal
                 * (scale_derivative * (dot(view_change, wave_normal) + dot(normal_change, view_direction)));
}

// Find the horizontal displacement of the water point whose outgoing ray
// still intersects the same object from the previous camera. Minimize the
// angular residual in the tangent plane with damping for folded highlights.
vec2 wave_motion_offset(vec3 eye_offset, float surface_tag, vec3 receiver_delta, float sky_access,
                        bool view_from_below, out float confidence) {
    bool transmitted = water_transmitted(surface_tag);
    float distance_ratio = water_distance_ratio(surface_tag);
    float view_distance = length(eye_offset);
    vec3 view_direction = eye_offset / view_distance;
    vec2 world_xz = cameraPosition.xz + eye_offset.xz;
    float footprint = render_pixel_span(view_distance) / max(0.012, abs(view_direction.y));
    mat3 wave = (KV_SWELL * wave_patch(swellTex, world_xz, swell_band, footprint)
                 + KV_CHOP * wave_patch(chopTex, world_xz, chop_band, footprint))
                * surface_wind(world_xz, sky_access);
    wave += ripple_patch(eye_in_grid() + eye_offset, footprint, true) * sky_access;
    vec3 axis = vec3(0, 1, 0) - wave[2];
    float inverse_length = inversesqrt(dot(axis, axis));
    vec3 wave_normal = axis * inverse_length;
    if (view_from_below) {
        wave_normal = -wave_normal;
        inverse_length = -inverse_length;
    }
    float incident_cosine = max(0.005, -dot(view_direction, wave_normal));
    float eta = transmitted ? (view_from_below ? 1.0 / WATER_ETA : WATER_ETA) : 1.0;
    float outgoing_cosine = transmitted
                                ? sqrt(max(0.0004, 1.0 - eta * eta * (1.0 - incident_cosine * incident_cosine)))
                                : -incident_cosine;
    float normal_scale = eta * incident_cosine - outgoing_cosine,
          scale_derivative = eta - eta * eta * incident_cosine / outgoing_cosine;
    vec3 outgoing_direction = eta * view_direction + normal_scale * wave_normal;
    // At the previous time the slope was grad(h)-dt*grad(dh/dt).
    vec3 wave_motion =
        view_distance * frameTime * inverse_length * orthogonal(vec3(wave[0].y, 0.0, wave[1].y), wave_normal);
    vec3 eye_motion = orthogonal(camera_displacement(), view_direction);
    vec3 angular_error = (1.0 - distance_ratio)
                         * outgoing_ray_derivative(view_direction, wave_normal, eta, normal_scale,
                                                   scale_derivative, eye_motion, wave_motion);
    // Match the moving endpoint as well as the changing wave slope.
    angular_error -= distance_ratio * orthogonal(receiver_delta, outgoing_direction);
    vec3 jacobian[2];
    for (int axis_index = 0; axis_index < 2; axis_index++) {
        vec3 axis_step = axis_index == 0 ? vec3(1, 0, 0) : vec3(0, 0, 1);
        vec3 view_change = orthogonal(axis_step, view_direction);
        vec3 normal_change =
            -view_distance * inverse_length * orthogonal(wave[axis_index] * vec3(1, 0, 1), wave_normal);
        vec3 outgoing_change = outgoing_ray_derivative(view_direction, wave_normal, eta, normal_scale,
                                                       scale_derivative, view_change, normal_change);
        jacobian[axis_index] = (1.0 - distance_ratio) * outgoing_change
                               + distance_ratio * orthogonal(axis_step, outgoing_direction);
    }
    // Solve the two normal equations for horizontal motion. The diagonal
    // damping limits the correction when the wave folds toward the viewer.
    const float damping = 0.013;
    float gram_xx = dot(jacobian[0], jacobian[0]) + damping;
    float gram_xz = dot(jacobian[0], jacobian[1]);
    float gram_zz = dot(jacobian[1], jacobian[1]) + damping;
    float determinant_floor = max(0.0001, gram_xx * gram_zz - gram_xz * gram_xz);
    vec2 projected_error = vec2(dot(jacobian[0], angular_error), dot(jacobian[1], angular_error));
    vec2 displacement = vec2(projected_error.y * gram_xz - projected_error.x * gram_zz,
                             projected_error.x * gram_xz - projected_error.y * gram_xx)
                        / determinant_floor;
    float displacement_length = length(displacement);
    vec3 residual = angular_error + jacobian[0] * displacement.x + jacobian[1] * displacement.y;
    float error = length(residual) * render_extent().y / view_distance;
    confidence = 1.0 - 0.8 * smoothstep(0.4, 3.0, error + displacement_length * 6.0);
    return displacement * min(1.0, 0.24 / max(0.0001, displacement_length));
}
