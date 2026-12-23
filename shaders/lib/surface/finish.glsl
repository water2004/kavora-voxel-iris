#include "/lib/core/math.glsl"
#ifndef VOXEL_FINISH
#define VOXEL_FINISH
// Roughness is perceptual, F0 and albedo are linear. Apply r*r exactly once when computing GGX alpha.
// The dry controls are art-directed defaults for unannotated art, not measured surface properties.
struct DryMaterial {
    vec3 f0;
    float roughness;
    float metallic;
    float porosity;
};

DryMaterial dryMaterial(int id, vec3 linearAlbedo) {
    // x = perceptual roughness, y = dielectric F0, z = porosity
    vec3 material_parameters = vec3(0.83, 0.041, 0.55);
    if (id == MAT_LEAVES)
        material_parameters = vec3(0.62, 0.030, 0.20); // leaves
    else if (id == MAT_GRASS_BLOCK)
        material_parameters = vec3(0.88, 0.033, 0.80); // turf
    else if (id == MAT_TINTED_GLASS || id == MAT_CLEAR_GLASS)
        material_parameters = vec3(0.08, 0.041, 0.0);
    else if (id == MAT_ICE)
        material_parameters = vec3(0.20, 0.018, 0.0); // ice
    else if (id == MAT_SNOW)
        material_parameters = vec3(0.78, 0.024, 0.65);
    else if (id == MAT_SAND)
        material_parameters = vec3(0.94, 0.041, 1.0);
    else if (id == MAT_FOLIAGE)
        material_parameters = vec3(0.70, 0.030, 0.32);
    else if (id == MAT_POLISHED_STONE)
        material_parameters = vec3(0.375, 0.042, 0.10); // polished stone
    else if (id == MAT_WOOD)
        material_parameters = vec3(0.65, 0.036, 0.43); // milled timber
    else if (id == MAT_WATER)
        material_parameters = vec3(0.06, 0.0204, 0.0);
    else if (id == MAT_LAVA)
        material_parameters = vec3(0.46, 0.045, 0.0);
    else if (id == MAT_ENTITY)
        material_parameters = vec3(0.73, 0.036, 0.36); // actor fallback
    else if (id == MAT_SOIL)
        material_parameters = vec3(0.96, 0.033, 0.92); // earth
    else if (id == MAT_CLOTH)
        material_parameters = vec3(0.94, 0.034, 0.80); // cloth
    else if (id == MAT_BARK)
        material_parameters = vec3(0.90, 0.034, 0.71); // bark
    else if (id == MAT_PATINA)
        material_parameters = vec3(0.74, 0.049, 0.37); // patina
    else if (id == MAT_CRYSTAL)
        material_parameters = vec3(0.21, 0.067, 0.01); // decorative crystal
    else if (id == MAT_GLAZED_TILE)
        material_parameters = vec3(0.22, 0.043, 0.03); // glazed tile
    else if (id == MAT_OBSIDIAN)
        material_parameters = vec3(0.27, 0.052, 0.01); // obsidian
    else if (id == MAT_BRICK)
        material_parameters = vec3(0.81, 0.043, 0.67); // fired brick
    else if (id == MAT_CONCRETE)
        material_parameters = vec3(0.80, 0.041, 0.62); // concrete
    else if (id == MAT_GEL)
        material_parameters = vec3(0.17, 0.029, 0.02); // gel
    else if (id == MAT_SANDSTONE)
        material_parameters = vec3(0.87, 0.044, 0.86); // sandstone
    else if (id == MAT_IRON || id == MAT_GOLD || id == MAT_COPPER || id == MAT_EXPOSED_COPPER
             || id == MAT_NETHERITE) {
        // Linear conductor colour with a small art-texture contribution.
        vec3 conductor = id == MAT_GOLD                                 ? vec3(0.98, 0.75, 0.34)
                         : id == MAT_COPPER || id == MAT_EXPOSED_COPPER ? vec3(0.94, 0.64, 0.54)
                         : id == MAT_NETHERITE                          ? vec3(0.28, 0.25, 0.26)
                                                                        : vec3(0.56, 0.57, 0.58);
        float metal_roughness = id == MAT_GOLD             ? 0.23
                                : id == MAT_COPPER         ? 0.285
                                : id == MAT_EXPOSED_COPPER ? 0.49
                                : id == MAT_NETHERITE      ? 0.395
                                                           : 0.32;
        // Worn edges and oxidation in the block texture affect coverage as
        // well as the conductor colour. Values are artistic material priors.
        float brightness = luminance(linearAlbedo);
        float mean = id == MAT_GOLD             ? 0.66
                     : id == MAT_COPPER         ? 0.28
                     : id == MAT_EXPOSED_COPPER ? 0.32
                     : id == MAT_NETHERITE      ? 0.075
                                                : 0.68;
        float relief = clamp(brightness / mean - 1.0, -0.7, 0.5);
        float metal = id == MAT_EXPOSED_COPPER ? 0.48 : 0.94;
        vec3 tint = min(vec3(0.998), mix(conductor, linearAlbedo, 0.51) * (1.0 + 0.31 * relief));
        vec3 f0 = mix(vec3(0.043), tint, metal);
        return DryMaterial(f0, saturate(KV_ROUGHNESS * (metal_roughness - 0.11 * relief)), metal,
                           id == MAT_EXPOSED_COPPER ? 0.12 : 0.0);
    }
    // A small amount of finish variation follows the source texture at
    // its sampled mip level. No noise tied to the camera or atlas size.
    float grain = smoothstep(0.09, 0.48, luminance(linearAlbedo)) - 0.5;
    if (id == MAT_POLISHED_STONE || id == MAT_WOOD || id == MAT_GLAZED_TILE || id == MAT_OBSIDIAN)
        material_parameters.x -= 0.10 * grain;
    return DryMaterial(vec3(material_parameters.y), saturate(material_parameters.x * KV_ROUGHNESS), 0.0,
                       material_parameters.z);
}

vec3 filmFresnel(DryMaterial mat, float film) {
    return mix(mat.f0, vec3(0.0204), film * (1.0 - mat.metallic));
}

struct Highlight {
    vec3 normal;
    vec3 view;
    vec3 f0;
    float alpha2;
};

Highlight diffuseOnly() {
    return Highlight(vec3(0.0), vec3(0.0), vec3(0.0), 0.0);
}

// The reflected image integrates the narrow peak. Represent only the
// unresolved tail analytically, using the same roughness boundary as
// sharpFraction so the proxy cannot create a second image of the light.
Highlight lampTail(Highlight highlight, vec3 broad) {
    float resolved = 1.0 - min(broad.r, min(broad.g, broad.b));
    if (highlight.alpha2 > 0.0)
        highlight.alpha2 = mix(highlight.alpha2, max(highlight.alpha2, 0.56 * 0.56 * 0.56 * 0.56), resolved);
    return highlight;
}

// Return the specular BRDF times pi. Light intensities use E/pi for white
// Lambertian reflection. Widen the half-vector lobe by the finite emitter
// radius, retaining a normalized distribution as the emitter approaches.
vec3 ggx(Highlight highlight, vec3 light_direction, float radius2) {
    float normal_dot_light = dot(highlight.normal, light_direction);
    if (highlight.alpha2 <= 0.0 || normal_dot_light <= 0.001) return vec3(0.0);
    float normal_dot_view = max(0.001, dot(highlight.normal, highlight.view));
    float effective_alpha_squared = highlight.alpha2 + 0.25 * radius2;
    vec3 half_vector = normalize(highlight.view + light_direction);
    float normal_dot_half = saturate(dot(highlight.normal, half_vector));
    float distribution_denominator =
        effective_alpha_squared * normal_dot_half * normal_dot_half + (1.0 - normal_dot_half * normal_dot_half);
    float view_masking_term =
        sqrt(effective_alpha_squared + (1.0 - effective_alpha_squared) * normal_dot_view * normal_dot_view);
    float light_masking_term =
        sqrt(effective_alpha_squared + (1.0 - effective_alpha_squared) * normal_dot_light * normal_dot_light);
    float smith = 0.5 / (normal_dot_light * view_masking_term + normal_dot_view * light_masking_term);
    float edge = 1.0 - saturate(dot(highlight.view, half_vector));
    float edge2 = edge * edge;
    return mix(highlight.f0, vec3(1.0), edge * edge2 * edge2)
           * (smith * effective_alpha_squared / (distribution_denominator * distribution_denominator));
}

// Complex IOR at normal incidence. The albedo tints the reflected
// radiance of a conductor. Unassigned metal codes use the custom F0.
vec3 metalF0(uint code, vec3 tint) {
    const vec3 refractive_indices[8] =
        vec3[8](vec3(2.9114, 2.9497, 2.5845), vec3(0.18299, 0.42108, 1.3734), vec3(1.3456, 0.96521, 0.61722),
                vec3(3.1071, 3.1812, 2.3230), vec3(0.27105, 0.67693, 1.3164), vec3(1.91, 1.83, 1.44),
                vec3(2.3757, 2.0847, 1.8453), vec3(0.15943, 0.14512, 0.13547));
    const vec3 extinction_coefficients[8] =
        vec3[8](vec3(3.0893, 2.9318, 2.767), vec3(3.4242, 2.3459, 1.7704), vec3(7.4746, 6.3995, 5.3031),
                vec3(3.3314, 3.3291, 3.135), vec3(3.6092, 2.6248, 2.2921), vec3(3.51, 3.4, 3.18),
                vec3(4.2655, 3.7153, 3.1365), vec3(3.9291, 3.19, 2.3808));
    if (code > 237u) return tint;
    vec3 refractive_index = refractive_indices[code - 230u],
         extinction_coefficient = extinction_coefficients[code - 230u];
    return tint
           * ((refractive_index - 1.0) * (refractive_index - 1.0) + extinction_coefficient * extinction_coefficient)
           / ((refractive_index + 1.0) * (refractive_index + 1.0)
              + extinction_coefficient * extinction_coefficient);
}

vec3 visibleNormal(vec3 geometric_normal, vec3 shading_normal, vec3 view_direction) {
    // Keep visible relief walls intact. Only fold a back-facing map
    // normal back to the horizon of the view.
    float normal_dot_view = dot(shading_normal, view_direction);
    if (normal_dot_view >= 0.0) return shading_normal;
    vec3 tangent = shading_normal - normal_dot_view * view_direction;
    return dot(tangent, tangent) > 1e-8 ? normalize(tangent) : geometric_normal;
}

bool hasSpec(vec4 specular_sample) {
    return any(greaterThan(specular_sample.rgb, vec3(0.0))) || (specular_sample.a > 0.0 && specular_sample.a < 1.0);
}

DryMaterial finishAt(int id, inout vec3 albedo, vec4 specular_sample, vec3 surface_normal, float openness,
                     out float film) {
    DryMaterial material = dryMaterial(id, albedo);
    if (hasSpec(specular_sample)) {
        uint code = uint(round(specular_sample.g * 255.0));
        // Preserve the dry dielectric response on smoothness-only art.
        vec3 dielectric = material.metallic > 0.0 ? vec3(0.041) : material.f0;
        material.f0 = code >= 230u                            ? metalF0(code, albedo)
                      : code == 0u && specular_sample.r > 0.0 ? dielectric
                                                              : vec3(specular_sample.g);
        material.metallic = float(code >= 230u);
        material.roughness = saturate(KV_ROUGHNESS * (1.0 - specular_sample.r));
        material.porosity = specular_sample.b <= 0.251 ? specular_sample.b * 3.984 : 0.0;
    }
    film = saturate(wetness * KV_WET * smoothstep(0.8, 0.99, openness) * max(0.0, surface_normal.y));
    albedo *= 1.0 - 0.46 * film * material.porosity;
    material.roughness = mix(material.roughness, 0.08, film * (1.0 - 0.7 * material.porosity));
    return material;
}
#endif
