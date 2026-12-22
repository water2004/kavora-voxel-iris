#ifndef KV_LIGHTING
#define KV_LIGHTING
#include "/lib/light/mobile.glsl"
#include "/lib/light/lobe.glsl"
#include "/lib/light/emitters.glsl"
#include "/lib/light/distant.glsl"
#include "/lib/sky/weather.glsl"
#include "/lib/light/water_sun.glsl"
#include "/lib/water/caustic_sample.glsl"

vec3 irradianceAt(ivec3 local, vec3 n, float open) {
    vec3 coarse = ambientSky(n, open);
    ivec3 q = local-gridBase();
    float fine = inGrid(q) ? gridCoverage(q) : 0.0;
    if (fine<1.0) coarse += KV_LAMPS*outerIrradiance(local, 2.0*n);
    if (fine <= 0.0) return coarse;
    int id = 3*gridIndex(q);
    vec3 value = vec3(0.0);
    for (int axis = 0; axis<3; axis++) {
        if (abs(n[axis])<0.001) continue;
        uvec2 pair = filteredLobe(id+axis);
        value += n[axis]*n[axis]*energy(n[axis]>0.0 ? pair.x : pair.y);
    }
    return mix(coarse, value*KV_BOUNCE, fine);
}

vec3 cellFlux(vec3 p) {
    vec3 local = cellSpace(p)-0.5;
    ivec3 base = ivec3(floor(local));
    vec3 f = fract(local);
    vec3 sum = vec3(0.0);
    for (int i = 0; i<8; i++) {
        ivec3 stepCell = ivec3(i&1, (i>>1)&1, i>>2);
        vec3 w = mix(1.0-f, f, vec3(stepCell));
        sum += w.x*w.y*w.z*lampEstimate(base+stepCell);
    }
    vec3 border = min(local, vec3(extent)-local);
    float trust = smoothstep(0.0, 8.0, min(border.x, min(border.y, border.z)));
    return sum*trust;
}
// Resolve irradiance on the receiving side of the surface. Cells touching
// the receiver have a finite footprint. Missing solid-angle support at a
// corner contributes local occlusion independently of the normalized light.
vec4 sampleLight(vec3 p, vec3 n, float open, out vec3 bounce, out float ao) {
    bounce = vec3(0.0);
    vec3 f = fract(p-0.5);
    ivec3 base = ivec3(floor(p-0.5));
    vec4 light = vec4(0.0);
    float sum = 0.0;
    for (int i = 0; i<8; i++) {
        ivec3 delta = (ivec3(i)>>ivec3(0, 1, 2))&1;
        vec3 w = mix(1.0-f, f, vec3(delta));
        float k = w.x*w.y*w.z;
        if (k<0.0005) continue;
        uvec2 c = worldLoad(base+delta);
        if (worldKind(c) == KV_SOLID || worldKind(c) == KV_UNKNOWN) continue;
        vec3 farLight = cosineResponse(distantLight(lampIndex(base+delta)), n);
        light += vec4(farLight, open)*k;
        sum += k;
        bounce += irradianceAt(base+delta, n, open)*k;
    }
    ao = mix(1.0, 0.60+0.40*sqrt(min(1.0, sum)), KV_AO_STRENGTH);
    bounce /= max(0.001, sum);
    return light/max(0.001, sum);
}

// Receiver position, hit BRDF and normal are shared by primary and
// secondary queries. Only the visibility budget differs for reflections.
vec3 incidentLight(vec3 p, vec3 n, int id, float open, float relief, float scatter,
                   float depth, Highlight h, bool secondary, out vec3 specular, out vec3 tr) {
    vec3 air = keyDir();
    bool leaves = isFoliage(id);
    bool submerged = depth>0.0;
    vec3 face = leaves ? air : n;
    float cosine = dot(n, air);
    vec3 direct = vec3(0.0);
    tr = vec3(0.0);
    specular = vec3(0.0);
    if (submerged) {
        vec3 bent = refractedSun(air);
        vec3 sigma = waterAttenuation(viewerClimate());
        float path = depth/bent.y;
        vec3 entry = p+bent*path;
        tr = shadowAt(entry, air, 1)*cloudShadow(entry)*waterBeamThrough(air, bent, path, sigma);
        vec3 q = cellSpace(p)+0.025*n;
        if (worldContains(ivec3(floor(q)))) {
            float traced;
            vec3 detail = waterSunlight(q, air, bent, sigma, traced);
            if (traced>0.0) {
                float trust = 1.0-smoothstep(37.0, 53.0, length(p.xz));
                tr = mix(tr, detail, trust);
                path = mix(path, traced, trust);
            }
        }
        float footprint = 2.0*length(gbufferProjectionInverse[1].xyz)*length(p)/renderSize().y;
        tr *= mix(1.0, causticGain(q, air, bent, path), 1.0-smoothstep(0.08, 0.35, footprint));
        cosine = dot(n, bent);
    } else if (open>0.0 && (cosine>0.0 || leaves)) {
        tr = id == MAT_HAND ? vec3(1.0) : shadowAt(p, face, secondary ? 1 : KV_SHADOW_TAPS) * cloudShadow(p);
        tr *= relief*smoothstep(0.0, 0.64, open);
        float shading = max(0.0, dot(h.normal, air));
        // Apply the geometric horizon to specular and diffuse together.
        shading = min(shading, 2.0*max(0.0, cosine));
        if (!leaves) cosine = shading;
        if (h.alpha2>0.0) {
#ifdef KV_END
            const float radius2 = 0.096;
#else
            const float radius2 = SUN_RADIUS*SUN_RADIUS;
#endif
            specular = keyLight()*tr*shading*ggx(h, air, radius2);
        }
    }
    float response;
    if (id == MAT_FOLIAGE) {
        float blade = mix(0.42 + 0.52 * abs(cosine), 0.36 + 0.64 * max(0.0, air.y), 0.6);
        response = blade * (cosine < 0.0 ? mix(0.65, 1.0, min(KV_LEAF_LIGHT, 1.0)) : 1.0);
    } else if (id == MAT_LEAVES) {
        response = (0.34 + 0.58 * abs(cosine)) * (cosine < 0.0 ? KV_LEAF_LIGHT : 1.0);
    } else {
        response = max(0.0, cosine);
    }
    direct = keyLight() * tr * response;
    float sss = max(scatter, id == MAT_FOLIAGE ? 0.55 * KV_GRASS_SSS : id == MAT_LEAVES ? 0.38 * KV_GRASS_SSS : 0.0);
    if (!submerged && sss>0.0) {
        float forward = pow(saturate(dot(air, -h.view)), 3.0);
        if (leaves) {
            float transmit = max(0.35, -dot(h.normal, air));
            direct += keyLight()*tr*sss*KV_LEAF_LIGHT*transmit*(0.32+0.58*forward);
        } else if (dot(h.normal, air)<0.0) {
            vec3 exitPoint = p-n*1.025;
            vec3 visibility = shadowAt(exitPoint, -n, 1)*cloudShadow(exitPoint);
            direct += keyLight()*visibility*sss*max(0.0, -dot(h.normal, air))*(0.36+0.52*forward);
        }
    }
    return direct;
}

vec3 diffuseField(vec3 p, ivec3 owner, vec3 n, float skyLight, float blockLight, Highlight h,
                   vec3 albedo, vec3 broad, bool secondary, out vec3 specular, out vec3 incoming) {
    vec3 q = cellSpace(p)+n*0.026;
    ivec3 receiver = ivec3(floor(q));
    float trust = lampCoverage(p);
    float open = skyLight;
#ifndef KV_OVERWORLD
    open = 1.0;
#endif
    incoming = ambientSky(n, open);
    vec3 regionalLight = trust<1.0 ? regionalLighting(p+n*0.026, owner, n, blockLight) : vec3(0.0);
    vec3 local = regionalLight;
    specular = vec3(0.0);
    if (trust>0.0) {
        float ao;
        vec3 bounce;
        vec3 distant = sampleLight(cellSpace(p)+n*0.499, n, open, bounce, ao).rgb;
        incoming = mix(incoming, bounce*ao, trust);
        vec3 direct = localRadiance(q, owner, n, distant, lampTail(h, broad), albedo, 0.01+peak(incoming*albedo), secondary, specular);
        vec3 unused = vec3(0.0);
        // The traced lobe sees the luminous geometry. Hand lights have no
        // matching world geometry and keep the complete highlight.
        specular *= broad;
        if (!secondary) direct += movingLight(q, n, false, h, specular, unused);
        else if (hasMovingLights) {
            ivec3 cell = receiver-gridBase();
            if (inGrid(cell)) direct += max(vec3(0.0), lampIrradiance(receiver, n)-cosineResponse(lampAt(receiver), n));
        }
        local = mix(regionalLight, direct, trust);
        specular *= trust*KV_LAMPS;
    }
    return local*KV_LAMPS;
}

// Radiance returned to another ray excludes the specular lobe seen only by
// the camera. Primary pixels and off-screen hits share the same material.
struct Receiver {
    vec3 p;
    vec3 n;
    vec3 normal;
    vec3 base;
    vec4 spec;
    int id;
    float ao, visibility, opening, level, blockLight, depth;
    float maskFill;
    vec4 ssgi;
};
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
    ivec3 below = ivec3(floor(point))-ivec3(0, 1, 0);
    if (worldKind(worldLoad(below)) != KV_SOLID) return 1.0;
    return mix(0.72, 1.0, smoothstep(0.0, 0.78, fract(point.y)));
}

Shading shadeSurface(Receiver hit, vec3 v, bool secondary, bool covered) {
    vec3 n = hit.n;
    vec3 ns = visibleNormal(n, hit.normal, v);
    vec3 albedo = hit.base*hit.base;
    float film;
    DryMaterial m = finishAt(hit.id, albedo, hit.spec, n, hit.opening, film);
    bool mapped = hasSpec(hit.spec);
    float r = max(0.045, m.roughness);
    bool directView = !secondary && !covered;
    Highlight h = Highlight(ns, v, m.f0, directView ? r*r*r*r : 0.0);
    vec3 f0 = filmFresnel(m, film);
    vec4 integral = lobe(dot(ns, v), r);
    vec3 energy = reflectedFraction(integral, f0);
    vec3 sharp = vec3(0.0);
    bool matte = (isFoliage(hit.id) || hit.id == MAT_ENTITY) && !mapped;
    if (directView && !matte) sharp = sharpFraction(integral, f0, length(hit.p), r);
    vec3 broad = 1.0 - min(vec3(1.0), sharp / max(energy, vec3(1e-5)));
    vec3 lampSpec, ambient;
    ivec3 owner = hit.level > 0.0 && hit.id != MAT_ENTITY ? ivec3(floor(cellSpace(hit.p) - n * 0.025)) : ivec3(-1);
    vec3 lamps = diffuseField(hit.p, owner, n, hit.opening, hit.blockLight, h, albedo, broad, secondary, lampSpec, ambient);
    vec3 sunSpec, tr;
    float scatter = max(0.0, (hit.spec.b*255.0-65.0)/190.0);
    vec3 sun = incidentLight(hit.p, n, hit.id, hit.opening, hit.visibility, scatter, hit.depth, h, secondary, sunSpec, tr);
    vec3 loss = m.metallic>0.0 ? reflectedFraction(integral, vec3(0.043)) : energy;
    vec3 diffuse = (1.0-loss)*(1.0-m.metallic)*albedo;
    ambient *= hit.ao;
#ifdef KV_SSGI
    if (!secondary) {
        ambient = ambient*(1.0-hit.ssgi.a*KV_SSGI_AO)+hit.ssgi.rgb*KV_SSGI_STRENGTH;
    }
#endif
    if (hit.id == MAT_FOLIAGE) {
        ambient *= plantExposure(cellSpace(hit.p));
    }
    vec3 glow = vec3(0.0);
    float strength = hit.spec.a < 0.999 ? hit.spec.a * (255.0 / 254.0) : 0.0;
    if (strength > 0.0) glow = maskGain(hit.maskFill) * strength * albedo;
    else if (hit.id == MAT_ENTITY && hit.level > 0.0) glow = 1.25 * albedo;
    else if (hit.maskFill == 0.0 && hit.level > 0.0) {
        float mask = defaultMask(hit.id);
        glow = mask > 0.0 ? 5.0 * mask * albedo : luminousPaint(albedo, hit.level, panelLight(hit.id));
    }
    if (hit.id == MAT_FOLIAGE && hit.depth > 0.0) diffuse *= vec3(0.58, 0.84, 0.91);
    vec3 body = KV_EMISSION * glow + diffuse * (ambient + sun + lamps + 0.0035);
    vec3 outgoing = body + energy * ambient;
    vec3 camera = body + sunSpec + lampSpec + (energy - sharp) * ambient;
    if (hit.id == MAT_LAVA && !mapped) {
        outgoing = molten(albedo);
        camera = outgoing;
        sharp = vec3(0.0);
    }
    return Shading(outgoing, camera, sharp, tr, r, film);
}
#endif
