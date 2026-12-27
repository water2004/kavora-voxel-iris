#include "/lib/surface/lab_pbr.glsl"
#include "/lib/world/trace.glsl"

// The voxel trace returns the face and sprite coordinates. Evaluate
// normal and specular maps only after the closest visible texel is known.
Shading shade_hit(OpticalHit hit, vec3 ray_direction, WaterColumn water) {
    vec4 specular_map = vec4(0.0);
    float ambient_occlusion = 1.0;
    vec3 shading_normal = hit.face;
    if (hit.mip >= 0.0) {
        specular_map = sample_specular_map(blockSpecular, hit.uv, hit.mip);
        vec3 normal_sample = textureLod(blockNormals, hit.uv, hit.mip).rgb;
        shading_normal =
            decode_surface_normal(normal_sample, mat3(hit.tangent, hit.bitangent, hit.face), ambient_occlusion);
    }
    Surface surface =
        Surface(hit.point, hit.face, shading_normal, ambient_occlusion, 1.0, 1.0, skyAccess(hit.cell), 0.0);
    MaterialSample source =
        MaterialSample(cellId(hit.cell.x), hit.base, specular_map, cellGlow(hit.cell.x), hit.maskFill);
    // The outgoing term has no next specular bounce. Sample the same
    // directional incident light for diffuse, reflected and refracted rays.
    ivec3 owner = indexed_lamp(hit.cell.x) ? hit.cell_position : ivec3(-1);
    return shade_surface(surface, source, owner, -ray_direction, false, water, vec4(0.0));
}

vec3 hitRadiance(OpticalHit hit, vec3 ray_direction, WaterColumn water) {
    return shade_hit(hit, ray_direction, water).outgoing;
}
