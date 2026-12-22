#ifndef KAVORA_HIGH_ICE_GLSL
#define KAVORA_HIGH_ICE_GLSL

const float ICE_ELEVATION = 5504.0;
const float ICE_TILT = 0.0062;

#ifdef BAKE_CIRRUS
// Store the direct irradiance at the two ends of the useful twilight arc.
// Both camera and reflection interpolate the same irradiance from skyView.
void iceBeams(uint i, float sy, float rain) {
    if (i < 9u || i > 12u) return;
    bool moon = i >= 11u;
    float mu = (moon ? -sy : sy) + (((i & 1u) != 0u) ? -ICE_TILT : ICE_TILT);
    vec3 flux = moon ? FLUX_M * smoothstep(0.074, 0.14, -sy) : FLUX_S;
    imageStore(skyViewOut, ivec2(int(i), 0),
               vec4(flux * beamAt((ICE_ELEVATION - 63.0) * 0.001, mu, rain), 1.0));
}
#else

#include "/lib/cloud/mips.glsl"
const float ICE_RADIUS = 6371000.0;
const float ICE_HORIZON = 102400.0;
// Two overlapping distributions of the precipitating crystals and the
// source populations. Each vec2 holds the base altitude and full thickness.
const vec2 ICE_FALL = vec2(5320.0, 232.0);
const vec2 ICE_HEAD = vec2(5468.0, 224.0);

vec2 iceAxes(vec2 v) {
    return vec2(dot(v, vec2(0.8, 0.6)), dot(v, vec2(-0.6, 0.8)));
}

float iceAngular(float mu, float g) {
    float r = inversesqrt(1.0 + g * (g - 2.0 * mu));
    return (1.0 - g * g) * (0.07957747155 * r) * r * r;
}

// Parabolic correction for the horizon relative to the tangent at the
// viewer, using the same planet as the atmosphere. Solve mu*t+k*t*t=dy.
// q avoids cancellation at a height boundary. If the lower surface is
// missed, its two roots coalesce at closest approach.
vec2 iceRoots(float mu, float k, float dy) {
    float det = mu * mu + 4.0 * k * dy;
    if (det <= 0.0) return vec2(-0.5 * mu / k);
    float q = -0.5 * (mu + (mu < 0.0 ? -sqrt(det) : sqrt(det)));
    float a = q / k;
    float b = -dy / q;
    return vec2(min(a, b), max(a, b));
}

// The two monotone branches remain separate at tangency. Splitting here
// avoids losing a distant upward crossing as a downward ray grazes a bank.
vec4 iceBounds(vec2 deck, float mu, float k, float reach) {
    float dy = deck.x - cameraPosition.y;
    vec2 lo = iceRoots(mu, k, dy);
    vec2 hi = iceRoots(mu, k, dy + deck.y);
    return clamp(vec4(hi.x, lo.x, lo.y, hi.y), 0.0, reach);
}

struct IceLight {
    vec2 sun;
    vec3 beamA;
    vec3 beamB;
    vec3 sky;
    float phase;
    float tilt;
    float below;
    float inverseY;
};

struct IceBank {
    vec3 source;
    float opacity;
    float distance;
};

IceBank noIce() {
    return IceBank(vec3(0.0), 0.0, 0.0);
}

// Alpha compositing using the expected foreground in overlap. The short
// transition covers the case where both populations surround the observer.
IceBank joinIce(IceBank a, IceBank b, float halfSpan) {
    float order = smoothstep(-halfSpan, halfSpan, b.distance - a.distance);
    float wa = 1.0 - b.opacity * (1.0 - order);
    float wb = 1.0 - a.opacity * order;
    float opacity = a.opacity * wa + b.opacity * wb;
    float moment = a.distance * a.opacity * wa + b.distance * b.opacity * wb;
    return IceBank(a.source * wa + b.source * wb, opacity, moment / max(opacity, 1.0e-8));
}

// q=140[h(1-h)]^3. Four nodes integrate the profile and its first moment
// exactly along an uncurved ray. At grazing angles they also sample height
// curvature. No density texture is read for this scalar quadrature.
vec3 iceMass(vec2 span, vec2 deck, float mu, float k) {
    const vec4 u = vec4(0.0694318442, 0.3300094782, 0.6699905218, 0.9305681558);
    const vec4 w = vec4(0.1739274226, 0.3260725774, 0.3260725774, 0.1739274226);
    float ds = span.y - span.x;
    vec4 t = span.x + ds * u;
    vec4 h = clamp(((cameraPosition.y - deck.x) + t * (mu + k * t)) / deck.y, 0.0, 1.0);
    vec4 f = h * (1.0 - h);
    vec4 q = w * f * f * f;
    float total = dot(q, vec4(1.0));
    float at = span.x + ds * dot(q, u) / max(total, 1.0e-15);
    float localH = clamp(((cameraPosition.y - deck.x) + at * (mu + k * at)) / deck.y, 0.0, 1.0);
    return vec3(140.0 * total * ds / deck.y, at, localH);
}

// R is the upper seed head, G the crystal fallstreak, B a second
// population nucleated in moist updraft cells. Evaluate the 2022 type
// blend and coverage response separately on the two physical populations.
vec3 iceMix(vec3 w, bool upper) {
    if (upper) return vec3(dot(w, vec3(0.95, 0.72, 0.26)), 0.0, 0.0);
    return vec3(0.0, dot(w, vec3(0.96, 0.68, 0.06)), dot(w, vec3(0.02, 0.34, 1.0)));
}

float iceColumn(vec3 morphology, vec3 family, vec2 response) {
    return KV_ICE_DENSITY * response.y * pow(clamp(dot(morphology, family), 0.0, 1.0), response.x);
}

// For q above, the surviving mass above horizontal level h equals
// r^4*(35-84*r+70*r^2-20*r^3). Its own first moment gives the location
// of the beam sample. The lower bank can therefore receive shade from
// the actual feeder above it even when that feeder is outside the view.
float iceOcclusion(vec2 uv, vec2 axis, vec3 family, vec2 response, float lod,
                   float invY, float height, vec2 deck, float shift) {
    float h = clamp((height - deck.x) / deck.y, 0.0, 1.0);
    float r = 1.0 - h;
    float f = 35.0 + r * (-84.0 + r * (70.0 - 20.0 * r));
    float r2 = r * r;
    float h2 = h * h;
    float z = 0.5 + 17.5 * h2 * h2 / f;
    float delta = max(0.0, deck.x - height + deck.y * z);
    vec2 dp = axis * (delta * invY);
    float mip = max(lod, log2(max(1.0, delta * invY / 176.0)));
    vec3 field = iceField(vec3(uv + (dp + vec2(shift, 0.0)) / 16384.0, 0.0), mip).rgb;
    return r2 * r2 * f * invY * iceColumn(field, family, response);
}

IceBank iceSection(vec3 d, float k, vec2 span, bool upper, vec2 salt, IceLight sun) {
    vec2 deck = upper ? ICE_HEAD : ICE_FALL;
    vec3 band = iceMass(span, deck, d.y, k);
    if (band.x < 1.0e-5) return noIce();
    float at = band.y;
    float h = band.z;
    float height = deck.x + deck.y * h;
    float along = (span.y - span.x) * length(d.xz);
    float pitch = 1.4 * at / (max(1.0, renderSize().y) * viewMagnification());
    float area = max(pitch * inversesqrt(max(0.085, abs(d.y + 2.0 * k * at))),
                     along * mix(0.023, 0.083, smoothstep(1350.0, 9700.0, along)));
    float lod = log2(max(1.0, area / 16.0));
    vec2 travel = iceAxes(d.xz) * at;
    vec2 material = icePhaseUV.xy + travel / 16384.0 + salt.yx;
    vec2 climate = icePhaseUV.zw + travel / 98304.0;
    const uvec2 skew = uvec2(53u, 71u);
    uvec2 cell = (uvec2(cameraPositionInt.xz) * skew) & uvec2(0x03ffffffu);
    vec2 skewUV = (vec2(cell) + vec2(skew) * (cameraPositionFract.xz + d.xz * at)) / 67108864.0;
    vec4 front = iceField(vec3(climate + salt + skewUV, 1.0), max(0.0, lod - 2.58496));
    vec2 regionUV = mat2(6.0, -8.0, 8.0, 6.0) * climate + salt.yx + skewUV;
    vec4 region = iceField(vec3(regionUV, 1.0), lod + 0.74);
    vec2 uv = material + 0.49 * (front.ba - 0.5) + 0.051 * (region.ba - 0.5);
    float shear = 46.0 * (h - 0.5);
    vec4 pattern = iceField(vec3(uv + vec2(shear / 16384.0, 0.0), 0.0), lod);

    float wet = clamp(0.74 * rainStrength + 0.26 * thunderStrength, 0.0, 1.0);
    float kind = 0.34 + 1.26 * (front.g - 0.31) + 0.53 * (region.g - 0.31);
    float u = mix(clamp(kind, 0.0, 1.0), 0.5, 0.42 * wet);
    float cover = clamp(0.648 + 0.42 * (region.r - 0.651) + 0.80 * (front.r - 0.651)
                        + 0.106 * wet + 0.21 * (cloudCover() - 1.0), 0.0, 0.94);
    vec3 w = max(vec3(1.0 - 2.0 * u, 1.0 - abs(2.0 * u - 1.0), 2.0 * u - 1.0), vec3(0.0));
    vec2 response = vec2(1.9 - 1.8 * cover, 0.727 * min(1.0, 2.0 * cover * cover * cover));
    vec3 family = iceMix(w, upper);
    float column = iceColumn(pattern.rgb, family, response);
    float tau = column * band.x;
    if (tau < 0.00002) return noIce();

    // Narrow filaments follow the physical material coordinates. Larger
    // cell populations retain round tops and a gentler concentration field.
    float footprint = max(1.16 * area, min(0.034 * along, pitch + 0.020 * along));
    float contrast = 0.52 * (pattern.a - 0.5);
    if (footprint < 61.0) {
        vec2 p = material + vec2(shear, upper ? 40.0 : -37.0) / 16384.0;
        vec2 wave = 3.0 * p + salt + vec2(0.29, -0.51);
        float fine = iceField(vec3(wave, 0.0), log2(max(1.0, footprint * (3.0 / 16.0)))).a;
        contrast += 0.81 * (1.0 - smoothstep(13.0, 61.0, footprint)) * (fine - 0.5);
        if (footprint < 12.0) {
            wave = 7.0 * p + salt.yx + vec2(0.36, 0.68);
            fine = iceField(vec3(wave, 0.0), log2(max(1.0, footprint * (7.0 / 16.0)))).a;
            contrast += 0.48 * (1.0 - smoothstep(4.0, 12.0, footprint)) * (fine - 0.5);
        }
    }
    tau *= 1.0 + clamp(contrast * KV_ICE_DETAIL * (1.0 - 0.46 * family.b), -0.78, 0.78);

    float transmittance = exp(-tau);
    float alpha = 1.0 - transmittance;
    // Expected first extinction in *optical* coordinates. A long opaque
    // chord in a nearly horizontal bank should be seen at the near side,
    // rather than halfway to the horizon. The square root compensates
    // for the slow onset of density on a complete entrance ramp.
    float z = tau < 0.035 ? 0.5 - tau / 12.0 : 1.0 / tau - transmittance / alpha;
    float f = clamp(2.0 * z, 0.0, 1.0);
    float dh = (span.y - span.x) * abs(d.y + k * (span.y + span.x)) / deck.y;
    float first = mix(span.x, at, mix(f, sqrt(f), smoothstep(0.14, 0.80, dh)));

    // Each source samples its own integrated light column. Falling crystals
    // also receive the shadow of the higher crystals from which they came.
    float shadow = iceOcclusion(uv, sun.sun, family, response, lod, sun.inverseY,
                                height, deck, shear);
    if (!upper) shadow += iceOcclusion(uv, sun.sun, iceMix(w, true), response, lod,
                                       sun.inverseY, height, ICE_HEAD, 0.0);
    float direct = exp(-shadow);
    vec3 flux = mix(sun.beamA, sun.beamB, clamp(0.5 + sun.tilt * first, 0.0, 1.0));
    // Isotropized fraction of light lost from the sunDir() beam. The lower
    // hemisphere contributes reflected daylight from land and water clouds.
    float multiple = 0.082 * (1.0 - exp(-0.94 * shadow - 0.64 * column)) / (1.0 + 0.34 * shadow);
    float bounce = KV_CLOUD_BOUNCE * sun.below * (0.18 + 0.10 * cover) * exp(-0.33 * column * h);
    vec3 energy = flux * (sun.phase * direct + multiple + bounce);
    energy += sun.sky * (0.86 - 0.20 * column * (1.0 - h));
    return IceBank(energy * alpha, alpha, first);
}

IceBank icePopulation(vec4 bounds, vec3 d, float k, bool upper, vec2 salt, IceLight sun) {
    bool descends = bounds.y - bounds.x > 0.001;
    bool rises = bounds.w - bounds.z > 0.001;
    if (!(descends || rises)) return noIce();
    // A downward ray may traverse both sides of the tangent. Splitting
    // only when exactly one side exists makes the foreground disappear
    // as the vanishingly short incoming half enters the integration.
    int arcs = descends && rises ? 2 : 1;
    IceBank gas = noIce();
    for (int i = 0; i < arcs; ++i) {
        vec2 span = (i == 0 && descends) ? bounds.xy : bounds.zw;
        float len = span.y - span.x;
        float limit = mix(380.0, 1280.0, smoothstep(120.0, 2200.0, span.x));
        float split = smoothstep(0.86 * limit, 2.15 * limit, len * length(d.xz));
        split *= 1.0 - smoothstep(2600.0, 6000.0, span.x);
        float cut = mix(span.y, span.x + min(0.5 * len, limit), split);
        IceBank bank = iceSection(d, k, vec2(span.x, cut), upper, salt, sun);
        if (span.y - cut > 0.001 && bank.opacity < 0.9999) {
            IceBank tail = iceSection(d, k, vec2(cut, span.y), upper, salt, sun);
            bank = joinIce(bank, tail, 0.01);
        }
        if (i == 0) gas = bank;
        else gas = joinIce(gas, bank, 0.01);
        if (gas.opacity > 0.9999) break;
    }
    return gas;
}


vec4 iceVeil(vec3 d, float reach, out float distance) {
    distance = 0.0;
    if (KV_ICE_DENSITY == 0.0 || reach <= 0.0) return vec4(0.0);
    if (reach == CLOUD_SKY) reach = ICE_HORIZON;
    float k = max(1.0e-12, 0.5 * dot(d.xz, d.xz) / ICE_RADIUS);
    vec4 fall = iceBounds(ICE_FALL, d.y, k, reach);
    vec4 head = iceBounds(ICE_HEAD, d.y, k, reach);
    vec4 support = vec4(fall.yw - fall.xz, head.yw - head.xz);
    if (all(lessThanEqual(support, vec4(0.001)))) return vec4(0.0);

    bool lunar = sunDir().y < -0.074;
    vec3 L = lunar ? -sunDir() : sunDir();
    int base = lunar ? 11 : 9;
    float mu = clamp(dot(d, L), -1.0, 1.0);
    IceLight sun;
    sun.sun = iceAxes(L.xz);
    sun.sky = airLight(4) * KV_SKY;
    sun.beamA = airLight(base);
    sun.beamB = airLight(base + 1);
    sun.phase = 0.53 * iceAngular(mu, 0.62) + 0.13 * iceAngular(mu, 0.912)
              + 0.34 * iceAngular(mu, -0.20);
    sun.tilt = dot(d.xz, L.xz) / (ICE_RADIUS * (2.0 * ICE_TILT));
    sun.inverseY = 1.0 / max(0.085, L.y);
    sun.below = (0.5 - 0.5 * d.y) * max(0.0, L.y) * 0.31830988618;
    vec2 salt = vec2(uvec2(cloudSeed & 65535u, cloudSeed >> 16u)) / 65536.0;
    IceBank lower = icePopulation(fall, d, k, false, salt, sun);
    IceBank upper = icePopulation(head, d, k, true, salt, sun);
    IceBank gas = joinIce(lower, upper, 60.0);
    if (gas.opacity < 0.0001) return vec4(0.0);
    distance = gas.distance;
    vec3 rgb = airPerspective(gas.source / gas.opacity, d, distance);
    return vec4(rgb, 1.0) * (gas.opacity * (1.0 - smoothstep(42000.0, ICE_HORIZON, distance)));
}
#endif
#endif
