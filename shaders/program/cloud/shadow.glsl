#include "/lib/cloud/plane.glsl"
#include "/lib/cloud/cloud_material.glsl"
#include "/lib/cloud/ice_field.glsl"
layout(rgba16f) uniform writeonly image2D cloudShadowOut;

// Project the same advected field into four receivers on the light plane.
// Height-space quadrature keeps every interval anchored during flight.
void main() {
    if (KV_CLOUD_SHADOW == 0.0) return;
    ivec2 output_pixel = ivec2(gl_GlobalInvocationID.xy);
    ivec2 shadow_size = imageSize(cloudShadowOut);
    vec3 light = key_light_direction();
    if (light.y <= 0.04) {
        imageStore(cloudShadowOut, output_pixel, vec4(1.0));
        return;
    }
    vec2 horizontal_position = (vec2(output_pixel) + 0.5 - 0.5 * vec2(shadow_size)) * cloud_shadow_pitch;
    vec3 origin = vec3(0.0, cameraPosition.y, 0.0) + cloud_shadow_basis(light) * horizontal_position;
    vec4 optical_depth = vec4(0.0);
    float lower_height = CLOUD_BASE;
    for (int step_index = 1; step_index <= 64; step_index++) {
        float upper_height = cloud_altitude(2.0 * float(step_index));
        float height = 0.5 * (lower_height + upper_height);
        vec3 point = origin + light * ((height - origin.y) / light.y);
        float water_density = surviving_water_density(point);
        vec4 width = clamp(upper_height - CLOUD_BASE - cloud_shadow_heights, 0.0, upper_height - lower_height);
        optical_depth += water_density * width;
        lower_height = upper_height;
    }
    vec3 receiver = origin + light * ((CLOUD_BASE - origin.y) / light.y);
    float ice_depth = incident_ice_depth(receiver, light);
    imageStore(cloudShadowOut, output_pixel, exp((-cloud_extinction() / light.y) * optical_depth - ice_depth));
}
