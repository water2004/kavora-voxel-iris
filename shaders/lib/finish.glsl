#include "/lib/math.glsl"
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
    vec3 m = vec3(.83, .041, .55);
    if (id == 2) m = vec3(.62, .030, .20); // leaves
    else if (id == 3) m = vec3(.88, .033, .80); // turf
    else if (id == 4 || id == 5) m = vec3(.08, .041, .0);
    else if (id == 6) m = vec3(.20, .018, .0); // ice
    else if (id == 7) m = vec3(.78, .024, .65);
    else if (id == 8) m = vec3(.94, .041, 1.);
    else if (id == 9) m = vec3(.49, .040, .13);
    else if (id == 10) m = vec3(.70, .030, .32);
    else if (id == 11) m = vec3(.375, .042, .10); // polished stone
    else if (id == 13) m = vec3(.65, .036, .43); // milled timber
    else if (id == 14) m = vec3(.06, .0204, .0);
    else if (id == 15) m = vec3(.46, .045, .0);
    else if (id == 16) m = vec3(.73, .036, .36); // actor fallback
    else if (id == 17) m = vec3(.96, .033, .92); // earth
    else if (id == 18) m = vec3(.94, .034, .80); // cloth
    else if (id == 19) m = vec3(.90, .034, .71); // bark
    else if (id == 23) m = vec3(.74, .049, .37); // patina
    else if (id == 24) m = vec3(.21, .067, .01); // decorative crystal
    else if (id == 25) m = vec3(.22, .043, .03); // glazed tile
    else if (id == 26) m = vec3(.27, .052, .01); // obsidian
    else if (id == 27) m = vec3(.81, .043, .67); // fired brick
    else if (id == 28) m = vec3(.80, .041, .62); // concrete
    else if (id == 30) m = vec3(.17, .029, .02); // gel
    else if (id == 31) m = vec3(.87, .044, .86); // sandstone
    else if (id == 12 || id == 20 || id == 21 || id == 22 || id == 29) {
        // Linear conductor colour with a small art-texture contribution.
        vec3 conductor = id == 20 ? vec3(.98, .75, .34) : id == 21 || id == 22 ?
                vec3(.94, .64, .54) : id == 29 ? vec3(.28, .25, .26) : vec3(.56, .57, .58);
        float r = id == 20 ? .23 : id == 21 ? .285 : id == 22 ? .49 : id == 29 ? .395 : .32;
        // Worn edges and oxidation in the block texture affect coverage as
        // well as the conductor colour. Values are artistic material priors.
        float brightness = luminance(linearAlbedo);
        float mean = id == 20 ? .66 : id == 21 ? .28 : id == 22 ? .32 : id == 29 ? .075 : .68;
        float relief = clamp(brightness/mean-1., -.7, .5);
        float metal = id == 22 ? .48 : .94;
        vec3 tint = min(vec3(.998), mix(conductor, linearAlbedo, .51)*(1.+.31*relief));
        vec3 f0 = mix(vec3(.043), tint, metal);
        return DryMaterial(f0, saturate(KV_ROUGHNESS*(r-.11*relief)), metal, id == 22 ? .12 : .0);
    }
    // A small amount of finish variation follows the source texture at
    // its sampled mip level. No noise tied to the camera or atlas size.
    float grain = smoothstep(.09, .48, luminance(linearAlbedo))-.5;
    if (id == 11 || id == 13 || id == 25 || id == 26) m.x -= .10*grain;
    return DryMaterial(vec3(m.y), saturate(m.x*KV_ROUGHNESS), 0., m.z);
}

vec3 filmFresnel(DryMaterial mat, float film) {
    return mix(mat.f0, vec3(.0204), film*(1.-mat.metallic));
}

struct Highlight {
    vec3 normal;
    vec3 view;
    vec3 f0;
    float alpha2;
};

Highlight diffuseOnly() { return Highlight(vec3(0.), vec3(0.), vec3(0.), 0.); }

// The reflected image integrates the narrow peak. Represent only the
// unresolved tail analytically, using the same roughness boundary as
// sharpFraction so the proxy cannot create a second image of the light.
Highlight lampTail(Highlight h, vec3 broad) {
    float resolved = 1.-min(broad.r, min(broad.g, broad.b));
    if (h.alpha2>0.) h.alpha2 = mix(h.alpha2, max(h.alpha2, .56*.56*.56*.56), resolved);
    return h;
}

// Return the specular BRDF times pi. Light intensities use E/pi for white
// Lambertian reflection. Widen the half-vector lobe by the finite emitter
// radius, retaining a normalized distribution as the emitter approaches.
vec3 ggx(Highlight h, vec3 l, float radius2) {
    float nl = dot(h.normal, l);
    if (h.alpha2 <= 0. || nl <= .001) return vec3(0.);
    float nv = max(.001, dot(h.normal, h.view));
    float a2 = h.alpha2+.25*radius2;
    vec3 m = normalize(h.view+l);
    float nh = saturate(dot(h.normal, m));
    float d = a2*nh*nh+(1.-nh*nh);
    float tv = sqrt(a2+(1.-a2)*nv*nv);
    float tl = sqrt(a2+(1.-a2)*nl*nl);
    float smith = .5/(nl*tv+nv*tl);
    float edge = 1.-saturate(dot(h.view, m));
    float edge2 = edge*edge;
    return mix(h.f0, vec3(1.), edge*edge2*edge2)*(smith*a2/(d*d));
}

// Complex IOR at normal incidence. The albedo tints the reflected
// radiance of a conductor. Unassigned metal codes use the custom F0.
vec3 metalF0(uint code, vec3 tint) {
    const vec3 N[8] = vec3[8](
        vec3(2.9114, 2.9497, 2.5845), vec3(.18299, .42108, 1.3734),
        vec3(1.3456, .96521, .61722), vec3(3.1071, 3.1812, 2.3230),
        vec3(.27105, .67693, 1.3164), vec3(1.91, 1.83, 1.44),
        vec3(2.3757, 2.0847, 1.8453), vec3(.15943, .14512, .13547));
    const vec3 K[8] = vec3[8](
        vec3(3.0893, 2.9318, 2.767), vec3(3.4242, 2.3459, 1.7704),
        vec3(7.4746, 6.3995, 5.3031), vec3(3.3314, 3.3291, 3.135),
        vec3(3.6092, 2.6248, 2.2921), vec3(3.51, 3.4, 3.18),
        vec3(4.2655, 3.7153, 3.1365), vec3(3.9291, 3.19, 2.3808));
    if (code>237u) return tint;
    vec3 n = N[code-230u], k = K[code-230u];
    return tint*((n-1.)*(n-1.)+k*k)/((n+1.)*(n+1.)+k*k);
}

vec3 visibleNormal(vec3 n, vec3 ns, vec3 v) {
    // Keep visible relief walls intact. Only fold a back-facing map
    // normal back to the horizon of the view.
    float nv = dot(ns, v);
    if (nv >= 0.) return ns;
    vec3 tangent = ns-nv*v;
    return dot(tangent, tangent)>1e-8 ? normalize(tangent) : n;
}
bool hasSpec(vec4 s) {return any(greaterThan(s.rgb, vec3(0.))) || (s.a>0. && s.a<1.); }
DryMaterial finishAt(int id, inout vec3 albedo, vec4 s, vec3 n, float openness, out float film) {
    DryMaterial m = dryMaterial(id, albedo);
    if (hasSpec(s)) {
        uint code = uint(round(s.g*255.));
        // Preserve the dry dielectric response on smoothness-only art.
        vec3 dielectric = m.metallic>0. ? vec3(.041) : m.f0;
        m.f0 = code >= 230u ? metalF0(code, albedo) : code == 0u && s.r>0. ? dielectric : vec3(s.g);
        m.metallic = float(code >= 230u);
        m.roughness = saturate(KV_ROUGHNESS*(1.-s.r));
        m.porosity = s.b <= .251?s.b*3.984:0.;
    }
    film = saturate(wetness*KV_WET*smoothstep(.8, .99, openness)*max(0., n.y));
    albedo *= 1.-.46*film*m.porosity;
    m.roughness = mix(m.roughness, .08, film*(1.-.7*m.porosity));
    return m;
}
#endif
