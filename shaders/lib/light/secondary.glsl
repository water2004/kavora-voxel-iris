#include "/lib/surface/lab_pbr.glsl"
#include "/lib/world/trace.glsl"
#include "/lib/light/distant.glsl"

// The voxel trace returns the face and sprite coordinates. Evaluate
// normal and specular maps only after the closest visible texel is known.
Shading shade_hit(OpticalHit hit, vec3 ray_direction, WaterColumn water, int view_path) {
    vec4 specular_map = vec4(0.0);
    float ambient_occlusion = 1.0;
    vec3 shading_normal = hit.face;
    if (hit.mip >= 0.0) {
        specular_map = sample_specular_map(blockSpecular, hit.uv, hit.mip);
        if (hit.emission_rect.x != 0u) {
            int level = min(int(round(hit.mip)), textureQueryLevels(blockSpecular) - 1);
            vec2 span = exp2(hit.mip) / vec2(textureSize(blockAtlas, 0));
            specular_map.a = painted_emission(blockSpecular, blockAtlas, hit.uv, span,
                unpackUnorm2x16(hit.emission_rect.x), 0.5 * unpackUnorm2x16(hit.emission_rect.y),
                level, specular_map.a);
        }
        vec3 normal_sample = textureLod(blockNormals, hit.uv, hit.mip).rgb;
        shading_normal =
            decode_surface_normal(normal_sample, mat3(hit.tangent, hit.bitangent, hit.face), ambient_occlusion);
    }
    Surface surface =
        Surface(hit.point, hit.face, shading_normal, ambient_occlusion, 1.0, 1.0, 0.0, voxel_sky_access(hit.cell), 0.0);
    MaterialSample source = MaterialSample(cell_material(hit.cell.x), hit.base, specular_map,
                                           cell_light_fraction(hit.cell.x), hit.mask_coverage);
    // A secondary hit need not have a screen pixel. Query the same regional
    // sources in world space and read the full directional lamp field.
    ProbeLighting probes = sample_probes(surface, FULL_LAMP_FIELD);
    vec3 regional = vec3(0.0);
    if (probes.near_weight < 1.0) {
        LampOwner owner = LampOwner(hit.cell_position, indexed_lamp(hit.cell.x));
        vec3 receiver = hit.point + hit.face * lamp_receiver_bias;
        regional = regional_lighting(receiver, owner, hit.face, surface.block_light);
    }
    vec3 diffuse = mix(regional, probes.lamps, probes.near_weight) * KV_LAMPS;
    LocalLighting local = LocalLighting(probes.indirect, diffuse, vec3(0.0));
    // Refraction sees a camera-facing bed. GI and reflection queries
    // consume outgoing radiance and never spawn a second mirror ray.
    bool submerged = water.depth > 0.0;
    SurfaceMaterial material = evaluate_material(surface, source, submerged);
    SurfaceResponse response = surface_response(surface, source, material, -ray_direction, submerged, view_path);
    SolarVisibility visibility = trace_sunlight(surface.position, surface.face_normal, source.id,
                                                surface.height_visibility, surface.sky_access, water, 1);
    return shade_surface(surface, source.id, response, local, visibility, vec4(0.0), view_path != diffuse_return);
}

vec3 reflected_hit_radiance(OpticalHit hit, vec3 ray_direction) {
    return shade_hit(hit, ray_direction, DRY, reflected_return).outgoing;
}
