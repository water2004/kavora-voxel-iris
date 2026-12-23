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

#include "/program/light/upsample.glsl"
#include "/program/light/debug.glsl"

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
    float sky_light = is_end ? 1.0 : normal_and_light.w;

    // Compute vertical water depth above this opaque pixel (used for underwater caustics).
    float water_depth = 0.0;
    bool is_under_water = material_id != MAT_HAND && interfaceAt(uv).material == MAT_WATER;
    if (is_overworld && material_id != MAT_HAND) {
        if (isEyeInWater == 1 && !is_under_water) {
            water_depth = max(0.05, -pos_relative_to_camera.y);
        } else if (isEyeInWater != 1 && is_under_water) {
            vec3 water_surface_pos;
            if (surfaceAt(uv, true, water_surface_pos)) water_depth = max(0.0, water_surface_pos.y - pos_relative_to_camera.y);
        }
    }

    vec4 ssgi_sample = vec4(0.0);
    if (enable_screen_gi && material_id != MAT_HAND) {
        ssgi_sample = upsample_ssgi(uv, length(pos_relative_to_camera), flat_face_normal, isFoliage(material_id));
    }

    Surface surface = Surface(pos_relative_to_camera, flat_face_normal, detailed_normal,
                              color_and_shadow.a, parallax_self_shadow, sky_light, normal_and_light.z);
    MaterialSample source = MaterialSample(material_id, color_and_shadow.rgb, pbr_sample,
                                           glow_strength, glowing_area_ratio);
    Shading shaded = shade_surface(surface, source, dir_to_camera, false, is_under_water, water_depth, ssgi_sample);
    vec3 final_radiance = display_lighting(shaded, surface, source, uv);
    lit_scene_out = vec4(final_radiance, shaded.roughness);
    camera_light_out = vec4(shaded.camera, 1.0);
    sharp_reflection_out = vec4(sqrt(shaded.sharp), shaded.film);
}
