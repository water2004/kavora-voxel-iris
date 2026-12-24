#ifndef KV_LIGHTING
#define KV_LIGHTING
#include "/lib/light/daylight.glsl"
#include "/lib/light/specular.glsl"
#include "/lib/light/lobe.glsl"
#include "/lib/core/blue_noise.glsl"
#include "/lib/light/emitters.glsl"
#include "/lib/light/distant.glsl"
#include "/lib/sky/weather.glsl"
#include "/lib/light/water_sun.glsl"
#include "/lib/water/caustic_sample.glsl"

#include "/lib/surface/material.glsl"
#include "/lib/light/probe_sampling.glsl"
#include "/lib/world/screen_trace.glsl"
#include "/lib/light/direct_sun.glsl"
#include "/lib/light/local_lighting.glsl"

// Radiance returned to another ray excludes the specular lobe seen only by
// the camera. Primary pixels and off-screen hits share the same material.
struct Shading {
    vec3 indirect;
    vec3 outgoing;
    vec3 emitted;
    vec3 camera;
    vec3 sharp;
    vec3 transmittance;
    float roughness;
    float film;
};
// Crossed plants have no actual volume at the root. Approximate its
// contact occlusion only above a supporting block. Upper segments of
// tall plants stay continuous across the cell boundary.
float plant_exposure(vec3 point) {
    ivec3 below = ivec3(floor(point)) - ivec3(0, 1, 0);
    if (kind_at(below) != KV_SOLID) return 1.0;
    float root_density = 1.0 - smoothstep(0.0, 0.78, fract(point.y));
    return 1.0 - 0.52 * root_density * voxel_window_weight(point);
}

// A leaf cube or crossed sprite stands in for many differently oriented
// blades. Viewed edge-on, only a projected fraction of that proxy can
// return the same highlight. Authored surface maps describe their own finish.
float coherent_specular_area(int material_id, SurfaceMaterial material, float facing) {
    if (material.has_specular_map) return 1.0;
    float projected_area = saturate(facing);
    if (isFoliage(material_id)) return projected_area;
    // Dry, porous surfaces lose the grazing glint between grains. A wet
    // film connects those grains and restores a continuous reflecting surface.
    float grain = material.finish.porosity * material.finish.roughness * (1.0 - material.wet_film);
    return mix(1.0, projected_area, grain);
}

// Secondary hits use probe lighting for subsequent bounces. Only the camera
// needs highlights and the energy reserved for the later reflection pass.
const int DIRECT_VIEW = 0;
const int SUBMERGED_SURFACE = 1;
const int SECONDARY_HIT = 2;

Shading shade_surface(Surface surface, MaterialSample source, vec3 direction_to_camera, int view_path,
                      float water_depth, vec4 traced_irradiance) {
    SurfaceMaterial material = evaluate_material(surface, source);
    vec3 face_normal = surface.face_normal;
    vec3 shading_normal = visibleNormal(face_normal, surface.shading_normal, direction_to_camera);
    float roughness = max(0.045, material.finish.roughness);
    bool direct_view = view_path == DIRECT_VIEW;
    bool secondary = view_path == SECONDARY_HIT;
    float facing = dot(face_normal, direction_to_camera);
    float coherent_area = coherent_specular_area(source.id, material, facing);
    float alpha = roughness * roughness;
    Highlight highlight = Highlight(shading_normal, direction_to_camera, material.finish.f0,
                                    direct_view ? alpha * alpha : 0.0, coherent_area);
    vec3 base_reflectance = filmFresnel(material.finish, material.wet_film);
    vec4 integrated_lobe = lobe(dot(shading_normal, direction_to_camera), roughness);
    vec3 energy = reflectedFraction(integrated_lobe, base_reflectance);
    vec3 mirror_energy = vec3(0.0);
    bool matte = (isFoliage(source.id) || source.id == MAT_ENTITY) && !material.has_specular_map;
    if (direct_view && !matte)
        mirror_energy = sharpFraction(integrated_lobe, base_reflectance, length(surface.position), roughness);
    vec3 broad_specular_fraction = 1.0 - min(vec3(1.0), mirror_energy / max(energy, vec3(1e-5)));
    ivec3 emitter_cell = source.emission_level > 0.0 && source.id != MAT_ENTITY
                             ? ivec3(floor(cellSpace(surface.position) - face_normal * 0.025))
                             : ivec3(-1);
    LocalLighting local =
        local_lighting(surface, emitter_cell, highlight, material.albedo, broad_specular_fraction, secondary);
    SunLighting sun = sunlight(surface, source.id, material.scattering, water_depth, highlight, secondary);

    // Mirror energy is reserved for a later reflection query. Counting
    // the same energy here would brighten smooth surfaces twice.
    vec3 reflected_energy =
        material.finish.metallic > 0.0 ? reflectedFraction(integrated_lobe, vec3(0.043)) : energy;
    vec3 diffuse = (1.0 - reflected_energy) * (1.0 - material.finish.metallic) * material.albedo;
    // Vertex AO estimates missing geometry between probes. A traced path
    // already sees that geometry. LabPBR AO describes detail below both scales.
    float corner = max(0.0, mix(1.0, surface.corner_visibility, KV_AO_STRENGTH));
    vec3 ambient = local.ambient * corner;
    if (trace_diffuse && !secondary && source.id != MAT_HAND && traced_irradiance.a >= 0.0) {
        // The world field already supplies the base illumination. Test
        // the traced correction against its error. A brightly lit wall
        // alone does not make a noisy correction more trustworthy.
        float error = traced_irradiance.a;
        float correction = length(traced_irradiance.rgb - ambient);
        // Reject isolated bright samples even where the probe is dark.
        float reference = max(length(ambient), length(traced_irradiance.rgb) - 2.0 * error);
        float signal = min(correction, reference);
        float confidence = signal * signal / max(signal * signal + error * error, 1e-10);
        ambient = mix(ambient, traced_irradiance.rgb, KV_DIFFUSE_WEIGHT * confidence);
    }
    ambient *= surface.material_ao;
    if (isFoliage(source.id) && water_depth <= 0.0)
        ambient += foliage_skylight(face_normal, surface.sky_access) * surface.material_ao;
    if (source.id == MAT_FOLIAGE) {
        float root_visibility = plant_exposure(cellSpace(surface.position));
        ambient *= root_visibility;
        sun.diffuse *= root_visibility;
        sun.specular *= root_visibility;
    }
    if (source.id == MAT_FOLIAGE && water_depth > 0.0) diffuse *= vec3(0.58, 0.84, 0.91);
    // Keep display gain out of feedback. The next bounce samples outgoing
    // radiance, so applying the slider to it would amplify light on each frame.
    vec3 emitted = KV_EMISSION * material.emission;
    vec3 direct = emitted + diffuse * (sun.diffuse + local.diffuse + 0.0035);
    vec3 outgoing = direct + (diffuse + energy) * ambient;
    vec3 camera = direct + sun.specular + local.specular + (diffuse + energy - mirror_energy) * ambient * KV_BOUNCE;
    if (source.id == MAT_LAVA && !material.has_specular_map) {
        emitted = molten(material.albedo);
        outgoing = emitted;
        camera = outgoing;
        mirror_energy = vec3(0.0);
    }
    return Shading(ambient * KV_BOUNCE, outgoing, emitted, camera, mirror_energy, sun.transmission, roughness,
                   material.wet_film);
}
#endif
