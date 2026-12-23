layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups=ivec3(24,14,1);
#include "/lib/sky/air_model.glsl"
layout(rgba16f) uniform writeonly image2D skyViewOut;

// The flux scale is shared with Lambertian scene lighting. Moonlight and
// airglow are exposed for playability under the game's bounded night exposure.
#define FLUX_S vec3(4.74,4.91,5.12)
const vec3 FLUX_M = (vec3(0.17,0.285,0.43)*KV_MOON);
const vec3 AIRGLOW = vec3(0.0035, 0.007, 0.014);

vec3 skyIntegral(float h, float mu, float azimuth, float sy, float rain) {
    bool ground = mu < tangentMu(h);
    float span = ground ? groundDistance(h, mu) : topDistance(h, mu);
    // Fixed quadratic spacing on either side of closest approach. Above the
    // boundary layer down-looking rays need more samples at the far end.
    float nearPoint = clamp(-(PLANET+h)*mu, 0.0, span);
    float l = sqrt(nearPoint);
    float r = sqrt(max(0.0, span-nearPoint));
    float c = mu*sy+cos(azimuth)*sqrt(max(0.0, (1.0-mu*mu)*(1.0-sy*sy)));
    vec2 phaseS = airPhase(c, rain);
    vec2 phaseM = airPhase(-c, rain);
    vec3 sum = vec3(0.0), tr = vec3(1.0);
    float a = 0.0;
    for (int k = 1; k <= 28; ++k) {
        float x = (l+r)*(float(k)/28.0)-l;
        float b = nearPoint+x*abs(x);
        float s = 0.5*(a+b);
        float z = altitude(h, mu, s);
        vec3 density = profiles(z);
        vec3 tau = airExtinction(density, rain)*(b-a);
        vec3 stepT = exp(-tau);
        float local = ((PLANET+h)*sy+s*c)/(PLANET+z);
        vec3 scatter = airScattering(density, rain);
        vec3 source = vec3(0.0);
        if (sy>-0.4) {
            vec3 direct = airSource(density, phaseS, rain)*pathToLight(z, local, rain, 0.006);
            source += FLUX_S*(direct+scatter*multipleSource(z, local, rain));
        }
        if (sy<0.4) {
            vec3 direct = airSource(density, phaseM, rain)*pathToLight(z, -local, rain, 0.006);
            source += FLUX_M*(direct+scatter*multipleSource(z, -local, rain));
        }
        sum += tr*source*stepWeight(tau, stepT, b-a);
        tr *= stepT;
        a = b;
    }
    if (ground) {
        float m = ((PLANET+h)*sy+span*c)/PLANET;
        vec3 land = FLUX_S*(max(m, 0.0)*pathToLight(0.0, m, rain, 0.006)/AIR_PI+multipleSource(0.0, m, rain));
        land += FLUX_M*(max(-m, 0.0)*pathToLight(0.0, -m, rain, 0.006)/AIR_PI+multipleSource(0.0, -m, rain));
        sum += tr*land*ALBEDO;
    }
    sum = mix(sum, vec3(luminance(sum)), 0.68*rain)*(1.0-0.46*rain);
    return sum + AIRGLOW*(1.0-smoothstep(-0.15, 0.01, sy))*(1.0-0.6*rain);
}

// Solar attenuation averaged over the finite vertical extent of the square
// sun. The partial horizon cut is integrated before sampling the lit interval.
vec3 clearBeam(float h, float mu, float rain) {
    float halfY = SUN_RADIUS*sqrt(max(1e-5, 1.0-mu*mu));
    float lo = max(tangentMu(h), mu-halfY);
    float hi = mu+halfY;
    if (lo >= hi) return vec3(0.0);
    vec3 beam = vec3(0.0);
    for (int i = 0; i<8; ++i) beam += clearPath(h, mix(lo, hi, (float(i)+0.5)/8.0), rain);
    return beam*((hi-lo)/(2.0*halfY*8.0));
}

vec3 beamAt(float h, float mu, float rain) {
    return clearBeam(h, mu, rain)*(1.0-0.93*rain);
}

// Reuse the spare border for illumination independent of viewing direction.
// No reads from concurrent writes to this image, no per-fragment quadrature.
shared vec4 samplesSky[64];
shared vec3 beams[4];
// A flash is a short-lived diffuse sky source. Both cloud paths and
// surface irradiance consume this LUT. Local sky visibility still applies.
vec3 stormLight() {
    return lightningBoltPosition.w*vec3(0.30, 0.37, 0.52);
}

#define BAKE_CIRRUS
#include "/lib/cloud/cirrus.glsl"
void prepareLight(float h, float sy, float rain) {
    uint i = gl_LocalInvocationIndex;
    iceBeams(i, sy, rain);
    // Deterministic 16x16 quadrature of E_sky/pi. The elevation measure is
    // mu dmu, and a cosine warp resolves both forward scattering lobes.
    vec4 acc = vec4(0.0);
    float t = (float(i%16u)+0.5)*(AIR_PI/16.0);
    float az = 0.5*AIR_PI*(1.0-cos(t));
    for (int j = 0; j<4; ++j) {
        float el = (float(i/16u)+0.5+float(j)*4.0)*(AIR_PI/32.0);
        float weight = sin(t)*sin(2.0*el);
        acc += weight*vec4(skyIntegral(h, sin(el), az, sy, rain), 1.0);
    }
    samplesSky[i] = acc;
    if (i <= 3u) {
        float z = i<2u ? h : 1.15;
        bool moon = (i&1u) != 0u;
        vec3 beam = beamAt(z, moon ? -sy : sy, rain)*(moon ? FLUX_M : FLUX_S);
        beams[i] = beam;
        imageStore(skyViewOut, ivec2(i, 0), vec4(beam, 1.0));
    }
    barrier();
    if (i == 0u) {
        vec4 mean = vec4(0.0);
        for (int k = 0; k<64; ++k) mean += samplesSky[k];
        vec3 diffuse = mean.rgb/mean.a + stormLight();
        imageStore(skyViewOut, ivec2(4, 0), vec4(diffuse, 1.0));
        // Statistical loss of the direct beam to diffuse cloud transmission.
        // Use the rainStrength field for sharp cloud shadows in the surface pass.
        vec3 cloud = beams[2]*max(sy, 0.0)+beams[3]*max(-sy, 0.0);
        imageStore(skyViewOut, ivec2(6, 0), vec4(diffuse+(0.082/AIR_PI)*cloud, 1.0));
    }
    if (i == 7u || i == 8u) {
        // Sample the beam at both deck boundaries, converted to km above sea level.
        float z = 0.001*(224.0-63.0+(i == 8u ? 1540.0 : 0.0));
        bool moon = sy<-0.061;
        vec3 flux = moon ? FLUX_M*smoothstep(0.061, 0.13, -sy) : FLUX_S*smoothstep(-0.061, -0.051, sy);
        // Surface overcast attenuation already includes the storm above
        // the observer. Inside the deck, its resolved optical column
        // accounts for most of that loss, particularly on its upper face.
        float veil = 1.0 - (i == 8u ? 0.22 : 0.81)*rain;
        imageStore(skyViewOut, ivec2(i, 0), vec4(clearBeam(z, moon ? -sy : sy, rain)*flux*veil, 1.0));
    }

    if (i == 5u) {
        vec3 iso = FLUX_S*multipleSource(h, sy, rain)+FLUX_M*multipleSource(h, -sy, rain);
        imageStore(skyViewOut, ivec2(5, 0), vec4(iso*(1.0-0.46*rain), 1.0));
    }
}

void main() {
    ivec2 p = ivec2(gl_GlobalInvocationID.xy);
    ivec2 res = imageSize(skyViewOut);
    float h = airHeight();
    float sy = sunDir().y;
    if (all(equal(gl_WorkGroupID.xy, uvec2(0)))) prepareLight(h, sy, rainStrength);
    if (any(greaterThanEqual(p, res))) return;
    if (p.y == 0) {
        if (p.x >= 13) imageStore(skyViewOut, p, vec4(0.0));
        return;
    }

    // One half turn suffices under axial symmetry. Reserve a few rows for the
    // ground seen from altitude. The reader blends to the tangent below the skyline.
    float az = AIR_PI*float(p.x)/float(res.x-1);
    float horizon = tangentMu(h);
    float v = float(p.y-17)/float(p.y<17 ? 16 : res.y-18);
    float mu = v<0.0 ? horizon-v*v*(1.0+horizon) : skyElevation(v, horizon);
    vec3 radiance = skyIntegral(h, mu, az, sy, rainStrength) + stormLight()*smoothstep(-0.22, 0.28, mu);
    imageStore(skyViewOut, p, vec4(radiance, 1.0));
}
