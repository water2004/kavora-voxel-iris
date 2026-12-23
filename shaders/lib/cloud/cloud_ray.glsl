#include "/lib/cloud/source.glsl"
// Shared primary and secondary cloud integrator. Inputs are camera-relative
// in XZ; altitude, material and incident optical depths are view-independent.
#include "/lib/cloud/cloud_material.glsl"
#include "/lib/cloud/cirrus.glsl"
uniform sampler3D opticalTex;

vec2 opticalDepth(int level, vec2 p, float k) {
    vec3 coord = vec3(cloudGridXZ(level, p), clamp(k, 1.0, 127.0)+float(level*128))/vec3(256.0, 256.0, 512.0);
    vec2 depth = periodic3D(opticalTex, coord).rg;
    return vec2(48.0, 192.0)*depth*depth;
}

// Schneider, Nubis Cubed (2023), notes p. 125 and VoxelCloudSampler.cg.
// RG store curled wisps, BA billows. All channels encode erosion.
// Return (visible extinction, intrinsic density). Softening the near
// clip must not change the sunDir() and sky paths at a fixed world point.
vec2 detailDensity(vec4 v, vec3 p, float t) {
    float profile = v.r;
    if (profile<0.001) return vec2(0.0);
    float kind = saturate(v.b/profile);
    float water = saturate(v.g/profile);
    vec3 point = vec3(p.xz+cloudPhase.xz, p.y);
    float lod = log2(1.0+t*0.00058);
    // The skew tilts filaments with the prevailing shear. Whole turns
    // per kilometre keep the wrapped XZ material phase continuous.
    vec3 km = point*0.001;
    vec3 coord = mat3(7.0, -3.0, 1.0, 3.0, 7.0, 2.0, -1.67, -1.42, 7.46)*km;
    vec3 large = vec3(cloudGridXZ(0, p.xz)*(1.0/256.0), km.z);
    vec3 phase = mat3(6.0, -5.0, 2.0, 5.0, 6.0, 5.0, -0.8, 0.8, 2.1)*large;
    vec3 u = abs(2.0*fract(phase)-1.0);
    coord += 0.30*(u*u*(3.0-2.0*u)-0.5);
    vec4 n = billow(coord, max(0.0, lod-0.39));
    float rootP = sqrt(profile);
    float extra = smoothstep(0.16, 0.34, profile)*(1.0-smoothstep(0.7, 1.7, lod));
    float wisp = mix(n.r, n.g, mix(profile, rootP, extra));
    float billow = 0.3*mix(n.b, n.a, sqrt(rootP));

    float erosion = min(0.999, mix(wisp, billow, kind)*mix(1.13, 1.86, kind));
    float fine = saturate((profile-erosion)/max(0.00001, 1.0-erosion));
    float scale = water*water;
    scale *= scale;
    float exponent = mix(0.3, 0.6, max(0.00001, scale));
    float intrinsic = pow(fine*scale, exponent);
    if (t >= 150.0) return vec2(intrinsic);
    float range = saturate((t-50.0)*0.01);
    vec2 f = abs(2.0*abs(2.0*n.ga-1.0)-1.0);
    f *= f;
    float detail = mix(1.0-f.x*f.x, f.y, kind);
    erosion = mix(detail, erosion, 0.9+0.1*range);
    fine = saturate((profile-erosion)/max(0.00001, 1.0-erosion));
    float visible = pow(fine*scale, exponent*mix(0.5, 1.0, range))*mix(0.666, 1.0, range);
    return vec2(visible*mix(0.25, 1.0, saturate((t-10.0)/110.0)), intrinsic);
}

vec2 columnAt(vec3 p, int level, float r, float k) {
    vec2 depth = opticalDepth(level, p.xz, k);
    float blend = smoothstep(CLOUD_JOIN[level], CLOUD_END[level], r);
    if (level<3 && blend>0.0) depth = mix(depth, opticalDepth(level+1, p.xz, k), blend);
    return depth;
}

struct Incident {
    vec3 beamLow, beamHigh, sky, ground;
    float single, forward, alignment, multiple;
};

// The broad sun lobe, forward peak and weak return lobe form a
// normalized angular mixture. The weights and gains below are calibrated
// for the sky irradiance units of this renderer.
Incident incident(vec3 d) {
    vec3 sun = cloudLight();
    float mu = clamp(dot(d, sun), -1.0, 1.0);
    float wide = 0.96*pow(1.04-0.4*mu, -1.5);
    float silver = 0.3916*pow(1.6084-1.56*mu, -1.5);
    float backward = 0.84*pow(1.16+0.8*mu, -1.5);
    // Redistribute the single-scattering lobe without adding flux.
    float peak = 0.19*KV_SILVER_LINING;
    float phase = 0.07957747*((0.91-peak)*wide+peak*silver+0.09*backward);
    vec3 upper = airLight(4)*KV_SKY;
    // Map the g=.2 HG lobe from its back and forward extrema onto
    // the calibrated secondary scattering gain.
    float secondary = 1.76+0.46*(wide-0.55555556)*0.75789474;
    vec3 bounce = ALBEDO*(0.80*airDiffuse()+directLight()*max(0.0, keyDir().y));
    return Incident(airLight(7), airLight(8),
                    upper, 0.4*bounce, phase, exp2(-4.8*(1.0-mu)), saturate(mu/0.9), secondary);
}

vec2 sunDensity(vec3 q, float t) {
    if (q.y <= CLOUD_BASE || q.y >= CLOUD_BASE+CLOUD_EXTENT) return vec2(0.0);
    float r = length(q.xz);
    vec4 mass = materialAt(cloudLevel(r), q.xz, heightCell(q.y), r);
    return vec2(detailDensity(mass, q, max(t, 150.0)).y, mass.g);
}

vec3 sourceFunction(Incident light, vec3 p, int level, float radius, float k, float rho,
                    float profile, float inward, float t, bool reflection) {
    vec2 column = columnAt(p, level, radius, k);
    float tau = column.x;
    if (reflection) {
        tau += cloud_extinction()*CLOUD_NEAR_SUN*profile;
    } else {
        // Nubis Cubed notes p. 129. The exact short-path quadrature is
        // our fit to high resolution paths through independent plumes.
        // Both estimates integrate a constant field over exactly 48 m.
        vec3 sun = cloudLight();
        vec2 local = vec2(rho, profile);
        vec2 segment;
        if (cloudQuality == 0) {
            vec2 mid = sunDensity(p+24.0*sun, t);
            segment = 8.0*local+24.0*mid+16.0*mid.yy;
        } else {
            vec2 first = sunDensity(p+14.0*sun, t);
            vec2 second = sunDensity(p+37.0*sun, t);
            segment = 6.0*local+19.0*first+23.0*second;
        }
        tau += cloud_extinction()*segment.x;

        // When the sun is high, the sky and sun paths nearly coincide.
        // Correct the overhead integral by the local high-frequency residual.
        float delta = mix(14.0*(rho-profile), segment.x-segment.y, saturate(sun.y));
        column.y = max(0.0, column.y+cloud_extinction()*delta);
    }
    float height = saturate((p.y-CLOUD_BASE)/CLOUD_EXTENT);
    vec3 beam = mix(light.beamLow, light.beamHigh, height);
    // Our correction for the difference between the low frequency P*W
    // integral and the nonlinear, eroded density near the interface.
    tau *= 1.54;
    vec3 power = beam*(1.34*light.single*exp(-tau));
    // Page 142. Scattering is progressively more probable inside
    // the profile. Deep, sunward paths attenuate as slowly as exp(-.05 t).
    float decay = mix(0.25, 0.05, light.alignment*inward);
    float multi = profile*exp(-decay*tau);
    float gain = KV_CLOUD_SCATTERING*1.25*light.multiple*mix(0.74, 1.0, light.alignment);
    power += beam*(gain*multi);
    // Page 150. The sky integral already includes the spectrum of the
    // atmosphere. Apply the overhead column before adding ground return.
    float sky = exp(-mix(0.112, 0.049, rainStrength)*column.y);
    // A fit to the thick-deck limit of two-stream transmission.
    // The linear term is 3/4*(1-g) with g=.85. Suppress the thin path
    // already represented by the directed and forward lobes.
    float deck = deckFraction();
    float path = column.y;
    float diffuse = (1.0-exp(-0.22*path))/(1.0+0.1125*path);
    power += light.beamHigh*(KV_CLOUD_SCATTERING*deck*max(0.0, cloudLight().y)*0.19*diffuse);
    power += light.sky*(sqrt(max(0.0, 1.0-profile))*sky);
    return power+KV_CLOUD_BOUNCE*light.ground*(1.0-0.63*profile);
}

// Returns premultiplied in-scatter and opacity. Distance is an extinction
// centroid, not the midpoint of the deck. Empty pixels have distance zero.
vec4 traceInterior(vec3 d, float reach, vec2 jitter, bool reflection, out float meanRange) {
    meanRange = 0.0;
    float y = cameraPosition.y;
    if (reach <= 0.0) return vec4(0.0);
    vec3 direction = mix(vec3(-1.0), vec3(1.0), greaterThanEqual(d, vec3(0.0)));
    // A clamped reciprocal is safe for conservative empty steps, but can
    // fabricate an intersection or truncate one in a horizontal slab.
    vec3 invD = 1.0/max(abs(d), vec3(0.000001));
    float t = 0.0, end = reach;
    if (d.y != 0.0) {
        float a = (CLOUD_BASE-y)/d.y;
        float b = (CLOUD_BASE+CLOUD_EXTENT-y)/d.y;
        t = max(0.0, min(a, b));
        end = min(reach, max(a, b));
    } else if (y<CLOUD_BASE || y>CLOUD_BASE+CLOUD_EXTENT) return vec4(0.0);
    if (t >= end) return vec4(0.0);
    float horizontal = length(d.xz);
    float invH = 1.0/max(0.000001, horizontal);
    Incident light = incident(d);
    vec3 energy = vec3(0.0);
    float tr = 1.0, moment = 0.0;
    float foot = cloudQuality == 2 ? 1.75 : cloudQuality == 1 ? 3.85 : 4.60;
    float scale = (cloudQuality == 2 ? 0.00435 : cloudQuality == 1 ? 0.0095 : 0.0108)/viewMagnification();
    // From high altitude a projected step can span a complete thin
    // voxel and its interpolation footprint. Bound the vertical fall
    // per interval by two of the shortest Y cells. Keep the same ray
    // sequence whether the background is open sky or a mountain.
    float fall = min(CLOUD_RANGE*max(0.0, -d.y), max(0.0, y-CLOUD_BASE));
    scale = min(scale, (24.0-foot*abs(d.y))/max(1.0, fall));
    float stop = light.forward>0.87?0.00045:0.004;
    float slope = reflection ? 0.017 : scale;
    // At smaller slopes the sqrt law can dominate. There we can still
    // avoid sampling empty space, but retain the exact reference steps.
    bool geometric = reflection || (slope >= 0.00128);
    // Nubis Cubed notes pp. 172, 174. Jitter only the sample.
    // Use the larger phase to bound all skipped samples in the blend.
    float bound = max(jitter.x, jitter.y);
    vec2 ratios = slope/(1.0+slope*vec2(bound, jitter.y));
    // log2(1+b), expanded before adding 1 to avoid losing significant
    // bits of the small slope over hundreds of consecutive steps.
    float growth = 1.44269504089*slope*(1.0-slope*(0.5-slope*(1.0/3.0-0.25*slope)));
    float inverseGrowth = 1.0/max(growth, 0.00001);
    for (int i = 0; i<4096 && t<end; i++) {
        // Reference (2023 notes p. 174) remains available for measurement.
        // Increase the interval when a step falls below the projected
        // sample footprint. Limit the last one at a foreground occluder.
        float width = max(1.0, 0.08*sqrt(t));
        if (reflection) width = 4.0+t*0.017;
        else width = max(width, foot+scale*t);
        float ds = min(end-t, width);
        float phase = mix(jitter.x, jitter.y, smoothstep(200.0, 250.0, t));
        float at = t+ds*phase;
        vec3 p = vec3(d.x*at, y+d.y*at, d.z*at);
        float radius = at*horizontal;
        int cascade = cloudLevel(radius);
        float k = heightCell(p.y);
        // Query the actual stratified sample. Positive clearance certifies
        // both a zero contribution here and an unoccupied interval ahead.
        float clear = emptyStep(cascade, p.xz, k, invD, direction);
        if (cascade<3 && clear>0.0) {
            // Start testing the next torus slightly before the exact
            // join to cover float roundoff at kilometre distances.
            float join = CLOUD_JOIN[cascade]-0.004;
            if (radius >= join)
                clear = min(clear, emptyStep(cascade+1, p.xz, k, invD, direction));
            else clear = min(clear, (join-radius)*invH);
            clear = min(clear, (CLOUD_END[cascade]-radius)*invH);
        }
        if (clear>0.0) {
            // Preserve the original jittered sequence in empty space.
            // With ds=a+b*t the displacement of sample n relative to
            // sample 0 is ds*(1+b*phase)*((1+b)^n-1)/b. Leave the last
            // five centimetres uncertified to cover rounding over long rays.
            if (clear>2.0*width && geometric) {
                // At a phase change the last discarded sample can be
                // later by up to (bound-phase) widths at the origin,
                // in addition to the geometric growth already counted.
                float safe = clear-0.05;
                if (t<250.0) safe -= (bound-phase)*width;
                float ratio = t<250.0 ? ratios.x : ratios.y;
                float n = ceil(log2(1.0+safe*ratio/width)*inverseGrowth);
                float skip = (exp2(n*growth)-1.0)*(width/slope);
                t += max(ds, skip);
            } else t += ds;
            continue;
        }
        t += ds;
        vec4 mass = materialAt(cascade, p.xz, k, radius);
        if (mass.r<0.001) continue;
        vec2 density = reflection ? vec2(mass.g) : detailDensity(mass, p, at);
        float rho = density.x;
        if (rho<0.0005) continue;
        float absorbed = tr*(1.0-exp(-cloud_extinction()*ds*rho));
        vec3 source = sourceFunction(light, p, cascade, radius, k, density.y, mass.g, mass.a, at, reflection);
        energy += absorbed*source;
        moment += absorbed*at;
        tr -= absorbed;
        if (tr<stop) break;
    }
    float alpha = 1.0-tr;
    if (alpha<0.0001) return vec4(0.0);
    meanRange = moment/alpha;
    return vec4(airPerspective(energy/alpha, d, meanRange)*alpha, alpha);
}

uniform sampler3D outerTex;

// Keep marching the original ray beyond the detailed rings. The two
// representations overlap between 21 and 24 km. Only a true sky ray
// can travel past the sentinel used by the half-float depth guides.
vec4 traceCumulus(vec3 d, float reach, vec2 jitter, bool reflection, out float meanRange) {
    float horizontal = length(d.xz);
    float invH = 1.0/max(0.00001, horizontal);
    float y = cameraPosition.y;
    float nearReach = min(reach, CLOUD_END.w*invH);
    vec4 nearLayer = traceInterior(d, nearReach, jitter, reflection, meanRange);
    if (nearLayer.a>0.992) return nearLayer;
    float t = CLOUD_JOIN.w*invH;
    float end = min(109000.0*invH, reach == CLOUD_SKY ? 115000.0 : reach);
    if (d.y != 0.0) {
        float a = (CLOUD_BASE-y)/d.y;
        float b = (CLOUD_BASE+CLOUD_EXTENT-y)/d.y;
        t = max(t, min(a, b));
        end = min(end, max(a, b));
    } else if (y<CLOUD_BASE || y>CLOUD_BASE+CLOUD_EXTENT) return nearLayer;
    if (end <= t) return nearLayer;
    Incident light = incident(d);
    vec3 beam = mix(light.beamLow, light.beamHigh, 0.34);
    vec2 shift = cloudResidual[3].xy;
    vec2 origin = vec2((cloudWindow[3].xy>>1)&511);
    float pitch = cloudResidual[3].w*0.5;
    float tr = 1.0, moment = 0.0, irradiance = 0.0;
    float phase = jitter.y;
    for (int i = 0; i<180 && t<end; i++) {
        float ds = min(end-t, min(335.0+0.012*t, 148.0/max(0.001, abs(d.y))));
        float at = t+ds*phase;
        float z = y+at*d.y;
        float k = heightCell(z);
        vec2 grid = origin+(shift+d.xz*at)*pitch;
        vec3 q = vec3(grid, clamp(k*0.125, 0.5, 15.5))/vec3(512.0, 512.0, 16.0);
        vec2 v = periodic3D(outerTex, q).rg;
        float a = smoothstep(CLOUD_JOIN.w, CLOUD_END.w, at*horizontal)*v.r;
        float height = 8.0*(12.0+0.1875*k);
        float absorb = tr*(1.0-pow(1.0-min(0.9999, a), ds/height));
        moment += absorb*at;
        irradiance += absorb*v.g/max(0.0001, v.r);
        tr -= absorb;
        t += ds;
        if (tr<0.015) break;
    }
    float opacity = 1.0-tr;
    if (opacity<0.0001) return nearLayer;
    float sun = irradiance/opacity;
    float range = moment/opacity;
    vec3 color = light.sky*(0.46+0.54*sun)+light.ground*0.6+
               beam*(0.033+(0.095+0.81*light.single)*sun);
    float amount = (1.0-nearLayer.a)*opacity*(1.0-smoothstep(68000.0, 108000.0, range*horizontal));
    float alpha = nearLayer.a+amount;
    meanRange = min(CLOUD_SKY, (nearLayer.a*meanRange+amount*range)/max(0.00001, alpha));
    return vec4(nearLayer.rgb+amount*airPerspective(color, d, range), alpha);
}

vec4 traceDecks(vec3 d, float reach, vec2 jitter, bool reflection, out float meanRange) {
    vec4 water = traceCumulus(d, reach, jitter, reflection, meanRange);
    if (water.a>0.999 && d.y>0.0) return water;
    float t;
    vec4 ice = iceVeil(d, reach, t);
    if (ice.a <= 0.0) return water;
    bool behind = meanRange>0.0 && t>meanRange;
    vec4 sum = behind ? water+(1.0-water.a)*ice : ice+(1.0-ice.a)*water;
    float iceWeight = ice.a*(behind?1.0-water.a:1.0);
    meanRange = min(CLOUD_SKY, mix(meanRange, t, iceWeight/max(0.0001, sum.a)));
    return sum;
}

// Weight the haze by the cloud opacity just as the pipeline weights
// the unoccluded background by its complementary transmittance.
vec4 traceClouds(vec3 d, float reach, vec2 jitter, bool reflection, out float meanRange) {
    vec4 layer = traceDecks(d, reach, jitter, reflection, meanRange);
    if (layer.a<0.0001) return layer;
    layer.rgb = layer.a*beyondFroxels(layer.rgb/layer.a, d, meanRange, cameraPosition.y, reflection);
    return layer;
}
