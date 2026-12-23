#ifndef KV_LIGHTING
#define KV_LIGHTING
#include "/lib/light/mobile.glsl"
#include "/lib/light/lobe.glsl"
#include "/lib/light/emitters.glsl"
#include "/lib/light/distant.glsl"
#include "/lib/sky/weather.glsl"
#include "/lib/light/water_sun.glsl"
#include "/lib/water/caustic_sample.glsl"

#include "/lib/surface/material.glsl"
#include "/lib/light/probe_sampling.glsl"
#include "/lib/light/direct_sun.glsl"
#include "/lib/light/local_lighting.glsl"

// Radiance returned to another ray excludes the specular lobe seen only by
// the camera. Primary pixels and off-screen hits share the same material.
struct Shading {
    vec3 outgoing;
    vec3 camera;
    vec3 sharp;
    vec3 transmittance;
    float roughness;
    float film;
};
// Crossed plants have no actual volume at the root. Approximate its
// contact occlusion only above a supporting block. Upper segments of
// tall plants stay continuous across the cell boundary.
float plantExposure(vec3 point) {
    ivec3 below = ivec3(floor(point)) - ivec3(0, 1, 0);
    if (worldKind(worldLoad(below)) != KV_SOLID) return 1.0;
    return mix(0.72, 1.0, smoothstep(0.0, 0.78, fract(point.y)));
}

// Screen-space GI is already zero for off-screen hits. Only the camera
// needs highlights and the energy reserved for the later reflection pass.
Shading shade_surface(Surface surface, MaterialSample source, vec3 direction_to_camera, bool secondary,
                      bool covered, float water_depth, vec4 screen_gi) {
    SurfaceMaterial material = evaluate_material(surface, source);
    vec3 face_normal = surface.face_normal;
    vec3 shading_normal = visibleNormal(face_normal, surface.shading_normal, direction_to_camera);
    float roughness = max(0.045, material.finish.roughness);
    bool direct_view = !secondary && !covered;
    Highlight highlight = Highlight(shading_normal, direction_to_camera, material.finish.f0,
                                    direct_view ? roughness * roughness * roughness * roughness : 0.0);
    vec3 base_reflectance = filmFresnel(material.finish, material.wet_film);
    vec4 integrated_lobe = lobe(dot(shading_normal, direction_to_camera), roughness);
    vec3 energy = reflectedFraction(integrated_lobe, base_reflectance);
    vec3 mirror_energy = vec3(0.0);
    bool matte = (isFoliage(source.id) || source.id == MAT_ENTITY) && !material.has_specular_map;
    if (direct_view && !matte)
        mirror_energy = sharpFraction(integrated_lobe, base_reflectance, length(surface.position), roughness);
    vec3 broad_specular_fraction = 1.0 - min(vec3(1.0), mirror_energy / max(energy, vec3(1e-5)));
    vec3 lamp_highlight, ambient;
    ivec3 emitter_cell = source.emission_level > 0.0 && source.id != MAT_ENTITY
                             ? ivec3(floor(cellSpace(surface.position) - face_normal * 0.025))
                             : ivec3(-1);
    vec3 lamps =
        diffuseField(surface.position, emitter_cell, face_normal, surface.sky_access, surface.block_light,
                     highlight, material.albedo, broad_specular_fraction, secondary, lamp_highlight, ambient);
    vec3 sun_highlight, transmission;
    vec3 sun =
        incidentLight(surface.position, face_normal, source.id, surface.sky_access, surface.height_visibility,
                      material.scattering, water_depth, highlight, secondary, sun_highlight, transmission);

    // Mirror energy is reserved for a later reflection query. Counting
    // the same energy here would brighten smooth surfaces twice.
    vec3 reflected_energy =
        material.finish.metallic > 0.0 ? reflectedFraction(integrated_lobe, vec3(0.043)) : energy;
    vec3 diffuse = (1.0 - reflected_energy) * (1.0 - material.finish.metallic) * material.albedo;
    ambient *= surface.ambient_occlusion;
    ambient = ambient * (1.0 - screen_gi.a * KV_SSGI_AO) + screen_gi.rgb * KV_SSGI_STRENGTH;
    if (source.id == MAT_FOLIAGE) {
        ambient *= plantExposure(cellSpace(surface.position));
    }
    if (source.id == MAT_FOLIAGE && water_depth > 0.0) diffuse *= vec3(0.58, 0.84, 0.91);
    vec3 diffuse_radiance = KV_EMISSION * material.emission + diffuse * (ambient + sun + lamps + 0.0035);
    vec3 outgoing = diffuse_radiance + energy * ambient;
    vec3 camera = diffuse_radiance + sun_highlight + lamp_highlight + (energy - mirror_energy) * ambient;
    if (source.id == MAT_LAVA && !material.has_specular_map) {
        outgoing = molten(material.albedo);
        camera = outgoing;
        mirror_energy = vec3(0.0);
    }
    return Shading(outgoing, camera, mirror_energy, transmission, roughness, material.wet_film);
}
#endif
