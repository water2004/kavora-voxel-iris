#include "/lib/core/dimensions.glsl"
#include "/lib/light/lighting.glsl"
#include "/lib/sky/sky.glsl"
#include "/lib/sky/weather.glsl"

in vec2 uv;
// G-buffer inputs from surface/opaque.fsh + half-res filtered SSGI (colortex12):
//   colortex0: rgb = base color, a = corner shadow
//   colortex1: xy = detailed normal (oct), z = block light, w = sky light
//   colortex2: LabPBR specular/roughness/metalness texture
//   colortex3: xy = flat face normal (oct), z = material_id + parallax depth, w = glow + parallax shadow + glow area ratio
uniform sampler2D colortex0, colortex1, colortex2, colortex3, colortex12;

// Deferred lighting outputs:
//   colortex6 (lit_scene_out):       rgb = shaded radiance, a = roughness
//   colortex0 (camera_light_out):    rgb = direct/indirect light for reflections, a = 1.0
//   colortex2 (sharp_reflection_out): rgb = sqrt(mirror reflection), a = wet film factor
/* RENDERTARGETS: 6,0,2 */
layout(location = 0) out vec4 lit_scene_out;
layout(location = 1) out vec4 camera_light_out;
layout(location = 2) out vec4 sharp_reflection_out;

#ifdef KV_SSGI
// Depth- and normal-aware bilateral upsample from half-resolution SSGI (colortex12) to full resolution.
vec4 upsample_ssgi(vec2 screen_uv, float dist_to_camera, vec3 flat_face_normal, bool is_plant) {
    if (dist_to_camera > 45.0) return vec4(0.0);
    vec2 half_res_size = vec2(textureSize(colortex12, 0));
    ivec2 full_res_size = ivec2(renderSize());
    vec2 half_texel_pos = screen_uv * half_res_size - 0.5;
    vec2 base_uv = (floor(half_texel_pos) + 0.5) / half_res_size;
    vec2 uv_step = 1.0 / half_res_size;
    float depth_sensitivity = 1.0 / max(0.06, (is_plant ? 0.12 : 0.06) * dist_to_camera);

    float inv_proj_zz = gbufferProjectionInverse[2].z, inv_proj_wz = gbufferProjectionInverse[3].z;
    float inv_proj_zw = gbufferProjectionInverse[2].w, inv_proj_ww = gbufferProjectionInverse[3].w;

    vec4 weighted_sum = vec4(0.0);
    float total_weight = 0.0;
    for (int offset_y = 0; offset_y <= 1; offset_y++) {
        for (int offset_x = 0; offset_x <= 1; offset_x++) {
            vec2 sample_uv = clamp(base_uv + vec2(float(offset_x), float(offset_y)) * uv_step, uv_step * 0.5, 1.0 - uv_step * 0.5);
            float depth_val = textureLod(depthtex1, sceneUV(sample_uv), 0.0).r;
            if (depth_val >= 1.0) continue;
            float ndc_z = depth_val * 2.0 - 1.0;
            float sample_dist = -(inv_proj_zz * ndc_z + inv_proj_wz) / (inv_proj_zw * ndc_z + inv_proj_ww);
            ivec2 full_px = clamp(ivec2(sample_uv * vec2(full_res_size)), ivec2(0), full_res_size - 1);
            vec3 sample_normal = octDecode(texelFetch(colortex3, full_px, 0).xy);
            float normal_dot = max(0.0, dot(sample_normal, flat_face_normal));
            float normal_weight = is_plant ? (0.5 + 0.5 * normal_dot) : pow(normal_dot, 8.0);
            float sample_weight = exp(-abs(sample_dist - dist_to_camera) * depth_sensitivity) * normal_weight;
            weighted_sum += textureLod(colortex12, sample_uv, 0.0) * sample_weight;
            total_weight += sample_weight;
        }
    }
    return total_weight > 1e-4 ? weighted_sum / total_weight : textureLod(colortex12, screen_uv, 0.0);
}
#endif

void main() {
    vec3 pos_relative_to_camera;
    if (!surfaceAt(uv, false, pos_relative_to_camera)) {
        // Sky pixel: evaluate sky dome radiance directly.
        lit_scene_out = vec4(skyRadiance(worldRay(uv)), 0.0);
        camera_light_out = lit_scene_out;
        sharp_reflection_out = vec4(0.0);
        return;
    }

    vec4 color_and_shadow = textureLod(colortex0, sceneUV(uv), 0.0);
    vec4 normal_and_light = textureLod(colortex1, sceneUV(uv), 0.0);
    vec4 extra_surface_data = texelFetch(colortex3, ivec2(gl_FragCoord.xy), 0);
    vec4 pbr_sample = textureLod(colortex2, sceneUV(uv), 0.0);

    vec3 flat_face_normal = octDecode(extra_surface_data.xy);
    vec3 detailed_normal = octDecode(normal_and_light.xy);
    vec3 dir_to_camera = normalize(-pos_relative_to_camera);

    int material_id = unpackSurfaceId(extra_surface_data);
    float glow_strength = unpackEmissionLevel(extra_surface_data);
    float parallax_self_shadow = unpackReliefVisibility(extra_surface_data);
    float glowing_area_ratio = unpackMaskFill(extra_surface_data);
    float sky_light = normal_and_light.w;
#ifdef KV_END
    sky_light = 1.0;
#endif

    // Compute vertical water depth above this opaque pixel (used for underwater caustics).
    float water_depth = 0.0;
    bool is_under_water = material_id != MAT_HAND && interfaceAt(uv).material == MAT_WATER;
#ifdef KV_OVERWORLD
    if (material_id != MAT_HAND) {
        if (isEyeInWater == 1 && !is_under_water) {
            water_depth = max(0.05, -pos_relative_to_camera.y);
        } else if (isEyeInWater != 1 && is_under_water) {
            vec3 water_surface_pos;
            if (surfaceAt(uv, true, water_surface_pos)) water_depth = max(0.0, water_surface_pos.y - pos_relative_to_camera.y);
        }
    }
#endif

    vec4 ssgi_sample = vec4(0.0);
#ifdef KV_SSGI
    if (material_id != MAT_HAND) {
        ssgi_sample = upsample_ssgi(uv, length(pos_relative_to_camera), flat_face_normal, isFoliage(material_id));
    }
#endif

    Receiver surface_receiver = Receiver(
        pos_relative_to_camera, flat_face_normal, detailed_normal, color_and_shadow.rgb, pbr_sample, material_id,
        color_and_shadow.a, parallax_self_shadow, sky_light, glow_strength, normal_and_light.z,
        water_depth, glowing_area_ratio, ssgi_sample
    );
    Shading shaded = shadeSurface(surface_receiver, dir_to_camera, false, is_under_water);
    vec3 final_radiance = shaded.outgoing;

#if KV_DEBUG == 1
    final_radiance = color_and_shadow.rgb * color_and_shadow.rgb;
#elif KV_DEBUG == 2
    final_radiance = 0.5 + 0.5 * detailed_normal;
#elif KV_DEBUG == 3
    final_radiance = shaded.transmittance;
#elif KV_DEBUG == 4
    final_radiance = cellFlux(pos_relative_to_camera + 0.48 * flat_face_normal);
#elif KV_DEBUG == 5
    final_radiance = vec3(normal_and_light.zw, glow_strength);
#elif KV_DEBUG == 6
    final_radiance = pbr_sample.rgb;
#elif KV_DEBUG == 7
    final_radiance = vec3(0.03, 0.12, 0.35);
#ifdef VOXY
    if (textureLod(depthtex1, sceneUV(uv), 0.0).r >= 1.0) final_radiance = vec3(0.03, 0.87, 0.25);
#endif
#endif

    lit_scene_out = vec4(final_radiance, shaded.roughness);
    camera_light_out = vec4(shaded.camera, 1.0);
    sharp_reflection_out = vec4(sqrt(shaded.sharp), shaded.film);
}
