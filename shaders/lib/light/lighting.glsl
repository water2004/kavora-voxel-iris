#ifndef KV_LIGHTING
#define KV_LIGHTING
#include "/lib/light/field.glsl"
#include "/lib/light/sun_visibility.glsl"
#include "/lib/light/lobe.glsl"
#include "/lib/light/specular.glsl"

#include "/lib/surface/material.glsl"
#include "/lib/light/probe_sampling.glsl"
#include "/lib/light/direct_sun.glsl"
#include "/lib/sky/lightning.glsl"

struct LocalLighting {
    vec3 ambient;
    vec3 diffuse;
    vec3 specular;
};

// Radiance returned to another ray excludes the specular lobe seen only by
// the camera. Primary pixels and off-screen hits share the same material.
struct Shading {
    vec3 indirect;
    vec3 outgoing;
    vec3 emitted;
    vec3 camera;
    vec3 mirror;
    vec3 transmittance;
    float roughness;
    float puddle;
    float light_change;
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
    if (is_foliage(material_id)) return projected_area;
    // Dry, porous surfaces lose the grazing glint between grains. A wet
    // film connects those grains and restores a continuous reflecting surface.
    float grain = material.finish.porosity * material.finish.roughness * (1.0 - material.wet_film);
    return mix(1.0, projected_area, grain);
}

// Split the BRDF once. Camera-visible lamps need this split before shading
// so a traced reflection and an analytic highlight never count the same peak.
struct SurfaceResponse {
    SurfaceMaterial material;
    Highlight highlight;
    float roughness;
    vec3 diffuse;
    vec3 reflected;
    vec3 mirror;
};

// Only an unobstructed camera pixel owns a subsequent reflection ray.
const int diffuse_return = 0;
const int transmitted_view = 1;
const int camera_view = 2;
const int reflected_return = 3;

SurfaceResponse surface_response(Surface surface, MaterialSample source, SurfaceMaterial material,
                                 vec3 to_viewer, bool submerged, int view_path) {
    vec3 face_normal = surface.face_normal;
    vec3 shading_normal = visible_normal(face_normal, surface.shading_normal, to_viewer);
    float roughness = max(0.045, material.finish.roughness);
    float facing = dot(face_normal, to_viewer);
    float coherent_area = coherent_specular_area(source.id, material, facing);
    float alpha = roughness * roughness;
    bool direct_highlights = view_path == transmitted_view || view_path == camera_view;
    Highlight highlight = Highlight(shading_normal, to_viewer, material.finish.f0,
                                    direct_highlights ? alpha * alpha : 0.0, coherent_area);
    vec3 base_reflectance = film_fresnel(material.finish, material.wet_film);
    vec4 integrated_lobe = sample_brdf_integral(dot(shading_normal, to_viewer), roughness);
    vec3 reflected = reflected_fraction(integrated_lobe, base_reflectance);
    vec3 mirror_energy = vec3(0.0);
    bool matte = (is_foliage(source.id) || source.id == MAT_ENTITY) && !material.has_specular_map;
    if (view_path == camera_view && !matte)
        mirror_energy = mirror_fraction(integrated_lobe, base_reflectance, reflected,
                                        length(surface.position), roughness);
    vec3 dielectric_reflection = reflected;
    if (material.finish.metallic > 0.0) {
        float substrate = submerged ? submerged_reflectance(0.043) : 0.043;
        dielectric_reflection = reflected_fraction(integrated_lobe, vec3(substrate));
    }
    vec3 diffuse = (1.0 - dielectric_reflection) * (1.0 - material.finish.metallic) * material.albedo;
    return SurfaceResponse(material, highlight, roughness, diffuse, reflected, mirror_energy);
}

Shading shade_surface(Surface surface, int material_id, SurfaceResponse response, LocalLighting local,
                      SolarVisibility visibility, vec4 traced_irradiance, bool transient_light) {
    SurfaceMaterial material = response.material;
    SunLighting sun = sunlight(surface, material_id, material.scattering, visibility, response.highlight);
    // Recover current sunlight before mixing in unrelated light sources.
    // Only a change in visible direct light should invalidate history.
    float changed_sunlight = 0.0;
    if (visibility.caustic_change != 0.0) {
        changed_sunlight = abs(visibility.caustic_change) * luminance(response.diffuse * sun.diffuse + sun.specular);
        float current_fraction = 1.0 + min(0.0, visibility.caustic_change);
        sun.diffuse *= current_fraction;
        sun.specular *= current_fraction;
        sun.transmission *= current_fraction;
    }
    if (transient_light && flash_active()) {
        vec3 direction;
        vec3 incident = storm_irradiance(surface.position, surface.sky_access, direction);
        float cosine = saturate(dot(response.highlight.normal, direction));
        float visible = saturate(4.0 * dot(surface.face_normal, direction));
        sun.diffuse += incident * (0.22 + 0.78 * cosine * visible);
        if (cosine > 0.0 && visible > 0.0)
            sun.specular += incident * (cosine * visible) * ggx(response.highlight, direction, 0.05);
    }
    vec3 diffuse = response.diffuse;

    // Preserve vertex AO for directions without a visibility query.
    // Tracing weight controls the radiance blend, not a second shadow.
    float corner = max(0.0, mix(1.0, surface.corner_visibility, KV_AO_STRENGTH));
    float covered = traced_irradiance.a;
    vec3 ambient = local.ambient * ((1.0 - covered) * corner + covered * (1.0 - KV_DIFFUSE_WEIGHT))
                 + KV_DIFFUSE_WEIGHT * traced_irradiance.rgb;
    ambient *= surface.material_ao;
    if (is_foliage(material_id) && !visibility.submerged)
        ambient += foliage_skylight(surface.face_normal, surface.sky_access) * surface.material_ao;
    if (material_id == MAT_FOLIAGE) {
        float root_visibility = plant_exposure(camera_to_grid(surface.position));
        ambient *= root_visibility;
        sun.diffuse *= root_visibility;
        sun.specular *= root_visibility;
        if (visibility.submerged) diffuse *= vec3(0.58, 0.84, 0.91);
    }
    // Keep display gain out of feedback. The next bounce samples outgoing
    // radiance, so applying the slider to it would amplify light on each frame.
    vec3 emitted = KV_EMISSION * material.emission;
    vec3 direct = emitted + diffuse * (sun.diffuse + local.diffuse + 0.0035);
    vec3 outgoing = direct + (diffuse + response.reflected) * ambient;
    // Mirror energy is reserved for the later reflection query.
    vec3 camera = direct + sun.specular + local.specular
                  + (diffuse + response.reflected - response.mirror) * ambient * KV_BOUNCE;
    if (material_id == MAT_LAVA && !material.has_specular_map) {
        emitted = molten(material.albedo);
        outgoing = emitted;
        camera = outgoing;
        response.mirror = vec3(0.0);
    }
    float light_change = changed_sunlight > 0.0 ? saturate(changed_sunlight / max(0.001, luminance(camera))) : 0.0;
    return Shading(ambient * KV_BOUNCE, outgoing, emitted, camera, response.mirror, sun.transmission,
                  response.roughness, material.puddle, light_change);
}
#endif
