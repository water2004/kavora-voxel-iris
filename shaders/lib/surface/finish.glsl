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
    vec3 m = vec3(0.83, 0.041, 0.55);
    if (id == MAT_LEAVES) m = vec3(0.62, 0.030, 0.20); // leaves
    else if (id == MAT_GRASS_BLOCK) m = vec3(0.88, 0.033, 0.80); // turf
    else if (id == MAT_TINTED_GLASS || id == MAT_CLEAR_GLASS) m = vec3(0.08, 0.041, 0.0);
    else if (id == MAT_ICE) m = vec3(0.20, 0.018, 0.0); // ice
    else if (id == MAT_SNOW) m = vec3(0.78, 0.024, 0.65);
    else if (id == MAT_SAND) m = vec3(0.94, 0.041, 1.0);
    else if (id == MAT_UNUSED) m = vec3(0.49, 0.040, 0.13);
    else if (id == MAT_FOLIAGE) m = vec3(0.70, 0.030, 0.32);
    else if (id == MAT_POLISHED_STONE) m = vec3(0.375, 0.042, 0.10); // polished stone
    else if (id == MAT_WOOD) m = vec3(0.65, 0.036, 0.43); // milled timber
    else if (id == MAT_WATER) m = vec3(0.06, 0.0204, 0.0);
    else if (id == MAT_LAVA) m = vec3(0.46, 0.045, 0.0);
    else if (id == MAT_ENTITY) m = vec3(0.73, 0.036, 0.36); // actor fallback
    else if (id == MAT_SOIL) m = vec3(0.96, 0.033, 0.92); // earth
    else if (id == MAT_CLOTH) m = vec3(0.94, 0.034, 0.80); // cloth
    else if (id == MAT_BARK) m = vec3(0.90, 0.034, 0.71); // bark
    else if (id == MAT_PATINA) m = vec3(0.74, 0.049, 0.37); // patina
    else if (id == MAT_CRYSTAL) m = vec3(0.21, 0.067, 0.01); // decorative crystal
    else if (id == MAT_GLAZED_TILE) m = vec3(0.22, 0.043, 0.03); // glazed tile
    else if (id == MAT_OBSIDIAN) m = vec3(0.27, 0.052, 0.01); // obsidian
    else if (id == MAT_BRICK) m = vec3(0.81, 0.043, 0.67); // fired brick
    else if (id == MAT_CONCRETE) m = vec3(0.80, 0.041, 0.62); // concrete
    else if (id == MAT_GEL) m = vec3(0.17, 0.029, 0.02); // gel
    else if (id == MAT_SANDSTONE) m = vec3(0.87, 0.044, 0.86); // sandstone
    else if (id == MAT_IRON || id == MAT_GOLD || id == MAT_COPPER || id == MAT_EXPOSED_COPPER || id == MAT_NETHERITE) {
        // Linear conductor colour with a small art-texture contribution.
        vec3 conductor = id == MAT_GOLD ? vec3(0.98, 0.75, 0.34) : id == MAT_COPPER || id == MAT_EXPOSED_COPPER ?
                vec3(0.94, 0.64, 0.54) : id == MAT_NETHERITE ? vec3(0.28, 0.25, 0.26) : vec3(0.56, 0.57, 0.58);
        float r = id == MAT_GOLD ? 0.23 : id == MAT_COPPER ? 0.285 : id == MAT_EXPOSED_COPPER ? 0.49 : id == MAT_NETHERITE ? 0.395 : 0.32;
        // Worn edges and oxidation in the block texture affect coverage as
        // well as the conductor colour. Values are artistic material priors.
        float brightness = luminance(linearAlbedo);
        float mean = id == MAT_GOLD ? 0.66 : id == MAT_COPPER ? 0.28 : id == MAT_EXPOSED_COPPER ? 0.32 : id == MAT_NETHERITE ? 0.075 : 0.68;
        float relief = clamp(brightness/mean-1.0, -0.7, 0.5);
        float metal = id == MAT_EXPOSED_COPPER ? 0.48 : 0.94;
        vec3 tint = min(vec3(0.998), mix(conductor, linearAlbedo, 0.51)*(1.0+0.31*relief));
        vec3 f0 = mix(vec3(0.043), tint, metal);
        return DryMaterial(f0, saturate(KV_ROUGHNESS*(r-0.11*relief)), metal, id == MAT_EXPOSED_COPPER ? 0.12 : 0.0);
    }
    // A small amount of finish variation follows the source texture at
    // its sampled mip level. No noise tied to the camera or atlas size.
    float grain = smoothstep(0.09, 0.48, luminance(linearAlbedo))-0.5;
    if (id == MAT_POLISHED_STONE || id == MAT_WOOD || id == MAT_GLAZED_TILE || id == MAT_OBSIDIAN) m.x -= 0.10*grain;
    return DryMaterial(vec3(m.y), saturate(m.x*KV_ROUGHNESS), 0.0, m.z);
}

vec3 filmFresnel(DryMaterial mat, float film) {
    return mix(mat.f0, vec3(0.0204), film*(1.0-mat.metallic));
}

struct Highlight {
    vec3 normal;
    vec3 view;
    vec3 f0;
    float alpha2;
};

Highlight diffuseOnly() { return Highlight(vec3(0.0), vec3(0.0), vec3(0.0), 0.0); }

// The reflected image integrates the narrow peak. Represent only the
// unresolved tail analytically, using the same roughness boundary as
// sharpFraction so the proxy cannot create a second image of the light.
Highlight lampTail(Highlight h, vec3 broad) {
    float resolved = 1.0-min(broad.r, min(broad.g, broad.b));
    if (h.alpha2>0.0) h.alpha2 = mix(h.alpha2, max(h.alpha2, 0.56*0.56*0.56*0.56), resolved);
    return h;
}

// Return the specular BRDF times pi. Light intensities use E/pi for white
// Lambertian reflection. Widen the half-vector lobe by the finite emitter
// radius, retaining a normalized distribution as the emitter approaches.
vec3 ggx(Highlight h, vec3 l, float radius2) {
    float nl = dot(h.normal, l);
    if (h.alpha2 <= 0.0 || nl <= 0.001) return vec3(0.0);
    float nv = max(0.001, dot(h.normal, h.view));
    float a2 = h.alpha2+0.25*radius2;
    vec3 m = normalize(h.view+l);
    float nh = saturate(dot(h.normal, m));
    float d = a2*nh*nh+(1.0-nh*nh);
    float tv = sqrt(a2+(1.0-a2)*nv*nv);
    float tl = sqrt(a2+(1.0-a2)*nl*nl);
    float smith = 0.5/(nl*tv+nv*tl);
    float edge = 1.0-saturate(dot(h.view, m));
    float edge2 = edge*edge;
    return mix(h.f0, vec3(1.0), edge*edge2*edge2)*(smith*a2/(d*d));
}

// Complex IOR at normal incidence. The albedo tints the reflected
// radiance of a conductor. Unassigned metal codes use the custom F0.
vec3 metalF0(uint code, vec3 tint) {
    const vec3 N[8] = vec3[8](
        vec3(2.9114, 2.9497, 2.5845), vec3(0.18299, 0.42108, 1.3734),
        vec3(1.3456, 0.96521, 0.61722), vec3(3.1071, 3.1812, 2.3230),
        vec3(0.27105, 0.67693, 1.3164), vec3(1.91, 1.83, 1.44),
        vec3(2.3757, 2.0847, 1.8453), vec3(0.15943, 0.14512, 0.13547));
    const vec3 K[8] = vec3[8](
        vec3(3.0893, 2.9318, 2.767), vec3(3.4242, 2.3459, 1.7704),
        vec3(7.4746, 6.3995, 5.3031), vec3(3.3314, 3.3291, 3.135),
        vec3(3.6092, 2.6248, 2.2921), vec3(3.51, 3.4, 3.18),
        vec3(4.2655, 3.7153, 3.1365), vec3(3.9291, 3.19, 2.3808));
    if (code>237u) return tint;
    vec3 n = N[code-230u], k = K[code-230u];
    return tint*((n-1.0)*(n-1.0)+k*k)/((n+1.0)*(n+1.0)+k*k);
}

vec3 visibleNormal(vec3 n, vec3 ns, vec3 v) {
    // Keep visible relief walls intact. Only fold a back-facing map
    // normal back to the horizon of the view.
    float nv = dot(ns, v);
    if (nv >= 0.0) return ns;
    vec3 tangent = ns-nv*v;
    return dot(tangent, tangent)>1e-8 ? normalize(tangent) : n;
}
bool hasSpec(vec4 s) {return any(greaterThan(s.rgb, vec3(0.0))) || (s.a>0.0 && s.a<1.0); }
DryMaterial finishAt(int id, inout vec3 albedo, vec4 s, vec3 n, float openness, out float film) {
    DryMaterial m = dryMaterial(id, albedo);
    if (hasSpec(s)) {
        uint code = uint(round(s.g*255.0));
        // Preserve the dry dielectric response on smoothness-only art.
        vec3 dielectric = m.metallic>0.0 ? vec3(0.041) : m.f0;
        m.f0 = code >= 230u ? metalF0(code, albedo) : code == 0u && s.r>0.0 ? dielectric : vec3(s.g);
        m.metallic = float(code >= 230u);
        m.roughness = saturate(KV_ROUGHNESS*(1.0-s.r));
        m.porosity = s.b <= 0.251?s.b*3.984:0.0;
    }
    film = saturate(wetness*KV_WET*smoothstep(0.8, 0.99, openness)*max(0.0, n.y));
    albedo *= 1.0-0.46*film*m.porosity;
    m.roughness = mix(m.roughness, 0.08, film*(1.0-0.7*m.porosity));
    return m;
}
#endif
