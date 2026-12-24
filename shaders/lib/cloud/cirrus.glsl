#ifndef KAVORA_HIGH_ICE_GLSL
#define KAVORA_HIGH_ICE_GLSL

const float ICE_ELEVATION = 5504.0;
const float ICE_TILT = 0.0062;

#ifdef BAKE_CIRRUS
// Store the direct irradiance at the two ends of the useful twilight arc.
// Both camera and reflection interpolate the same irradiance from skyView.
void iceBeams(uint lut_index, float sun_height, float rain) {
    if (lut_index < 9u || lut_index > 12u) return;
    bool moon = lut_index >= 11u;
    float beam_height = (moon ? -sun_height : sun_height) + (((lut_index & 1u) != 0u) ? -ICE_TILT : ICE_TILT);
    vec3 flux = moon ? FLUX_M * smoothstep(0.074, 0.14, -sun_height) : FLUX_S;
    imageStore(skyViewOut, ivec2(int(lut_index), 0),
               vec4(flux * beamAt((ICE_ELEVATION - 63.0) * 0.001, beam_height, rain), 1.0));
}
#else

#include "/lib/cloud/mips.glsl"
const float ICE_RADIUS = 6371000.0;
const float ICE_HORIZON = 102400.0;
// Two overlapping distributions of the precipitating crystals and the
// source populations. Each vec2 holds the base altitude and full thickness.
const vec2 ICE_FALL = vec2(5320.0, 232.0);
const vec2 ICE_HEAD = vec2(5468.0, 224.0);

vec2 iceAxes(vec2 horizontal_vector) {
    return vec2(dot(horizontal_vector, vec2(0.8, 0.6)), dot(horizontal_vector, vec2(-0.6, 0.8)));
}

float iceAngular(float light_cosine, float anisotropy) {
    float inverse_phase_root = inversesqrt(1.0 + anisotropy * (anisotropy - 2.0 * light_cosine));
    return (1.0 - anisotropy * anisotropy) * (0.07957747155 * inverse_phase_root) * inverse_phase_root
           * inverse_phase_root;
}

// Approximate the curved layer by a parabola in the viewer's tangent plane.
// Choose the root whose numerator adds like signs, then recover the other
// from their product. A missed layer collapses to the closest approach.
vec2 iceRoots(float vertical_speed, float curvature, float height_delta) {
    float discriminant = vertical_speed * vertical_speed + 4.0 * curvature * height_delta;
    if (discriminant <= 0.0) return vec2(-0.5 * vertical_speed / curvature);
    float stable_numerator =
        -0.5 * (vertical_speed + (vertical_speed < 0.0 ? -sqrt(discriminant) : sqrt(discriminant)));
    float first_root = stable_numerator / curvature;
    float second_root = -height_delta / stable_numerator;
    return vec2(min(first_root, second_root), max(first_root, second_root));
}

// The two monotone branches remain separate at tangency. Splitting here
// avoids losing a distant upward crossing as a downward ray grazes a bank.
vec4 iceBounds(vec2 deck, float vertical_speed, float curvature, float reach) {
    float height_delta = deck.x - cameraPosition.y;
    vec2 bottom_crossings = iceRoots(vertical_speed, curvature, height_delta);
    vec2 top_crossings = iceRoots(vertical_speed, curvature, height_delta + deck.y);
    return clamp(vec4(top_crossings.x, bottom_crossings.x, bottom_crossings.y, top_crossings.y), 0.0, reach);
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
IceBank joinIce(IceBank first_bank, IceBank second_bank, float overlap_distance) {
    float order = smoothstep(-overlap_distance, overlap_distance, second_bank.distance - first_bank.distance);
    float first_weight = 1.0 - second_bank.opacity * (1.0 - order);
    float second_weight = 1.0 - first_bank.opacity * order;
    float opacity = first_bank.opacity * first_weight + second_bank.opacity * second_weight;
    float moment = first_bank.distance * first_bank.opacity * first_weight
                   + second_bank.distance * second_bank.opacity * second_weight;
    return IceBank(first_bank.source * first_weight + second_bank.source * second_weight, opacity,
                   moment / max(opacity, 1.0e-8));
}

// q=140[h(1-h)]^3. Four nodes integrate the profile and its first moment
// exactly along an uncurved ray. At grazing angles they also sample height
// curvature. No density texture is read for this scalar quadrature.
vec3 iceMass(vec2 span, vec2 deck, float vertical_speed, float curvature) {
    const vec4 sample_fractions = vec4(0.0694318442, 0.3300094782, 0.6699905218, 0.9305681558);
    const vec4 quadrature_weights = vec4(0.1739274226, 0.3260725774, 0.3260725774, 0.1739274226);
    float path_length = span.y - span.x;
    vec4 sample_distances = span.x + path_length * sample_fractions;
    vec4 normalized_heights = clamp(
        ((cameraPosition.y - deck.x) + sample_distances * (vertical_speed + curvature * sample_distances)) / deck.y,
        0.0, 1.0);
    vec4 height_profile = normalized_heights * (1.0 - normalized_heights);
    vec4 weighted_density = quadrature_weights * height_profile * height_profile * height_profile;
    float total = dot(weighted_density, vec4(1.0));
    float mean_distance = span.x + path_length * dot(weighted_density, sample_fractions) / max(total, 1.0e-15);
    float mean_height_fraction =
        clamp(((cameraPosition.y - deck.x) + mean_distance * (vertical_speed + curvature * mean_distance)) / deck.y,
              0.0, 1.0);
    return vec3(140.0 * total * path_length / deck.y, mean_distance, mean_height_fraction);
}

// R is the upper seed head, G the crystal fallstreak, B a second
// population nucleated in moist updraft cells. Evaluate the 2022 type
// blend and coverage response separately on the two physical populations.
vec3 iceMix(vec3 family_weights, bool upper) {
    if (upper) return vec3(dot(family_weights, vec3(0.95, 0.72, 0.26)), 0.0, 0.0);
    return vec3(0.0, dot(family_weights, vec3(0.96, 0.68, 0.06)), dot(family_weights, vec3(0.02, 0.34, 1.0)));
}

float iceColumn(vec3 morphology, vec3 family, vec2 response) {
    return KV_ICE_DENSITY * response.y * pow(clamp(dot(morphology, family), 0.0, 1.0), response.x);
}

// For q above, the surviving mass above horizontal level h equals
// r^4*(35-84*r+70*r^2-20*r^3). Its own first moment gives the location
// of the beam sample. The lower bank can therefore receive shade from
// the actual feeder above it even when that feeder is outside the view.
float iceOcclusion(vec2 uv, vec2 axis, vec3 family, vec2 response, float lod, float inverse_vertical_speed,
                   float height, vec2 deck, float shift) {
    float height_fraction = clamp((height - deck.x) / deck.y, 0.0, 1.0);
    float remaining_fraction = 1.0 - height_fraction;
    float profile_integral =
        35.0 + remaining_fraction * (-84.0 + remaining_fraction * (70.0 - 20.0 * remaining_fraction));
    float remaining_squared = remaining_fraction * remaining_fraction;
    float height_squared = height_fraction * height_fraction;
    float mean_height_fraction = 0.5 + 17.5 * height_squared * height_squared / profile_integral;
    float delta = max(0.0, deck.x - height + deck.y * mean_height_fraction);
    vec2 horizontal_offset = axis * (delta * inverse_vertical_speed);
    float mip = max(lod, log2(max(1.0, delta * inverse_vertical_speed / 176.0)));
    vec3 field = iceField(vec3(uv + (horizontal_offset + vec2(shift, 0.0)) / 16384.0, 0.0), mip).rgb;
    return remaining_squared * remaining_squared * profile_integral * inverse_vertical_speed
           * iceColumn(field, family, response);
}

IceBank iceSection(vec3 ray_direction, float curvature, vec2 span, bool upper, vec2 salt, IceLight sun) {
    vec2 deck = upper ? ICE_HEAD : ICE_FALL;
    vec3 band = iceMass(span, deck, ray_direction.y, curvature);
    if (band.x < 1.0e-5) return noIce();
    float sample_distance = band.y;
    float height_fraction = band.z;
    float height = deck.x + deck.y * height_fraction;
    float along = (span.y - span.x) * length(ray_direction.xz);
    float pitch = 1.4 * sample_distance / (max(1.0, renderSize().y) * viewMagnification());
    float area = max(pitch * inversesqrt(max(0.085, abs(ray_direction.y + 2.0 * curvature * sample_distance))),
                     along * mix(0.023, 0.083, smoothstep(1350.0, 9700.0, along)));
    float lod = log2(max(1.0, area / 16.0));
    vec2 travel = iceAxes(ray_direction.xz) * sample_distance;
    vec2 material = icePhaseUV.xy + travel / 16384.0 + salt.yx;
    vec2 climate = icePhaseUV.zw + travel / 98304.0;
    const uvec2 skew = uvec2(53u, 71u);
    uvec2 cell = (uvec2(cameraPositionInt.xz) * skew) & uvec2(0x03ffffffu);
    vec2 skewUV =
        (vec2(cell) + vec2(skew) * (cameraPositionFract.xz + ray_direction.xz * sample_distance)) / 67108864.0;
    vec4 front = iceField(vec3(climate + salt + skewUV, 1.0), max(0.0, lod - 2.58496));
    vec2 regionUV = mat2(6.0, -8.0, 8.0, 6.0) * climate + salt.yx + skewUV;
    vec4 region = iceField(vec3(regionUV, 1.0), lod + 0.74);
    vec2 uv = material + 0.49 * (front.ba - 0.5) + 0.051 * (region.ba - 0.5);
    float shear = 46.0 * (height_fraction - 0.5);
    vec4 pattern = iceField(vec3(uv + vec2(shear / 16384.0, 0.0), 0.0), lod);

    float wet = clamp(0.74 * rainStrength + 0.26 * thunderStrength, 0.0, 1.0);
    float kind = 0.34 + 1.26 * (front.g - 0.31) + 0.53 * (region.g - 0.31);
    float family_blend = mix(clamp(kind, 0.0, 1.0), 0.5, 0.42 * wet);
    // Both populations share the synoptic front but retain their own
    // fine structure and optical density. Leave clear sky between banks.
    float ice_humidity = 0.49 + 0.53 * (region.r - 0.651) + 1.14 * (front.r - 0.651) + 0.21 * wet;
    float cover = min(0.94, cloud_availability(ice_humidity));
    vec3 family_weights = max(
        vec3(1.0 - 2.0 * family_blend, 1.0 - abs(2.0 * family_blend - 1.0), 2.0 * family_blend - 1.0), vec3(0.0));
    vec2 response = vec2(1.9 - 1.8 * cover, 0.727 * min(1.0, 2.0 * cover * cover * cover));
    vec3 family = iceMix(family_weights, upper);
    float column = iceColumn(pattern.rgb, family, response);
    float optical_depth = column * band.x;
    if (optical_depth < 0.00002) return noIce();

    // Narrow filaments follow the physical material coordinates. Larger
    // cell populations retain round tops and a gentler concentration field.
    float footprint = max(1.16 * area, min(0.034 * along, pitch + 0.020 * along));
    float contrast = 0.52 * (pattern.a - 0.5);
    if (footprint < 61.0) {
        vec2 noise_position = material + vec2(shear, upper ? 40.0 : -37.0) / 16384.0;
        vec2 wave = 3.0 * noise_position + salt + vec2(0.29, -0.51);
        float fine = iceField(vec3(wave, 0.0), log2(max(1.0, footprint * (3.0 / 16.0)))).a;
        contrast += 0.81 * (1.0 - smoothstep(13.0, 61.0, footprint)) * (fine - 0.5);
        if (footprint < 12.0) {
            wave = 7.0 * noise_position + salt.yx + vec2(0.36, 0.68);
            fine = iceField(vec3(wave, 0.0), log2(max(1.0, footprint * (7.0 / 16.0)))).a;
            contrast += 0.48 * (1.0 - smoothstep(4.0, 12.0, footprint)) * (fine - 0.5);
        }
    }
    optical_depth *= 1.0 + clamp(contrast * KV_ICE_DETAIL * (1.0 - 0.46 * family.b), -0.78, 0.78);

    float transmittance = exp(-optical_depth);
    float alpha = 1.0 - transmittance;
    // Expected first extinction in *optical* coordinates. A long opaque
    // chord in a nearly horizontal bank should be seen at the near side,
    // rather than halfway to the horizon. The square root compensates
    // for the slow onset of density on a complete entrance ramp.
    float mean_fraction =
        optical_depth < 0.035 ? 0.5 - optical_depth / 12.0 : 1.0 / optical_depth - transmittance / alpha;
    float distance_blend = clamp(2.0 * mean_fraction, 0.0, 1.0);
    float relative_height_span = (span.y - span.x) * abs(ray_direction.y + curvature * (span.y + span.x)) / deck.y;
    float first = mix(span.x, sample_distance,
                      mix(distance_blend, sqrt(distance_blend), smoothstep(0.14, 0.80, relative_height_span)));

    // Each source samples its own integrated light column. Falling crystals
    // also receive the shadow of the higher crystals from which they came.
    float shadow = iceOcclusion(uv, sun.sun, family, response, lod, sun.inverseY, height, deck, shear);
    if (!upper)
        shadow += iceOcclusion(uv, sun.sun, iceMix(family_weights, true), response, lod, sun.inverseY, height,
                               ICE_HEAD, 0.0);
    float direct = exp(-shadow);
    vec3 flux = mix(sun.beamA, sun.beamB, clamp(0.5 + sun.tilt * first, 0.0, 1.0));
    // Isotropized fraction of light lost from the sunDir() beam. The lower
    // hemisphere contributes reflected daylight from land and water clouds.
    float multiple = 0.082 * (1.0 - exp(-0.94 * shadow - 0.64 * column)) / (1.0 + 0.34 * shadow);
    float bounce = KV_CLOUD_BOUNCE * sun.below * (0.18 + 0.10 * cover) * exp(-0.33 * column * height_fraction);
    vec3 energy = flux * (sun.phase * direct + multiple + bounce);
    energy += sun.sky * (0.86 - 0.20 * column * (1.0 - height_fraction));
    return IceBank(energy * alpha, alpha, first);
}

IceBank icePopulation(vec4 bounds, vec3 ray_direction, float curvature, bool upper, vec2 salt, IceLight sun) {
    bool descends = bounds.y - bounds.x > 0.001;
    bool rises = bounds.w - bounds.z > 0.001;
    if (!(descends || rises)) return noIce();
    // A downward ray may traverse both sides of the tangent. Splitting
    // only when exactly one side exists makes the foreground disappear
    // as the vanishingly short incoming half enters the integration.
    int arcs = descends && rises ? 2 : 1;
    IceBank gas = noIce();
    for (int sample_index = 0; sample_index < arcs; ++sample_index) {
        vec2 span = (sample_index == 0 && descends) ? bounds.xy : bounds.zw;
        float span_length = span.y - span.x;
        float limit = mix(380.0, 1280.0, smoothstep(120.0, 2200.0, span.x));
        float split = smoothstep(0.86 * limit, 2.15 * limit, span_length * length(ray_direction.xz));
        split *= 1.0 - smoothstep(2600.0, 6000.0, span.x);
        float cut = mix(span.y, span.x + min(0.5 * span_length, limit), split);
        IceBank bank = iceSection(ray_direction, curvature, vec2(span.x, cut), upper, salt, sun);
        if (span.y - cut > 0.001 && bank.opacity < 0.9999) {
            IceBank tail = iceSection(ray_direction, curvature, vec2(cut, span.y), upper, salt, sun);
            bank = joinIce(bank, tail, 0.01);
        }
        if (sample_index == 0)
            gas = bank;
        else
            gas = joinIce(gas, bank, 0.01);
        if (gas.opacity > 0.9999) break;
    }
    return gas;
}

vec4 iceVeil(vec3 ray_direction, float reach, out float distance) {
    distance = 0.0;
    if (KV_ICE_DENSITY == 0.0 || cloudCover() <= 0.0 || reach <= 0.0) return vec4(0.0);
    if (reach == CLOUD_SKY) reach = ICE_HORIZON;
    float curvature = max(1.0e-12, 0.5 * dot(ray_direction.xz, ray_direction.xz) / ICE_RADIUS);
    vec4 fall = iceBounds(ICE_FALL, ray_direction.y, curvature, reach);
    vec4 head = iceBounds(ICE_HEAD, ray_direction.y, curvature, reach);
    vec4 support = vec4(fall.yw - fall.xz, head.yw - head.xz);
    if (all(lessThanEqual(support, vec4(0.001)))) return vec4(0.0);

    bool lunar = sunDir().y < -0.074;
    vec3 light_direction = lunar ? -sunDir() : sunDir();
    int base = lunar ? 11 : 9;
    float light_cosine = clamp(dot(ray_direction, light_direction), -1.0, 1.0);
    IceLight sun;
    sun.sun = iceAxes(light_direction.xz);
    sun.sky = airLight(4) * KV_SKY;
    sun.beamA = airLight(base);
    sun.beamB = airLight(base + 1);
    sun.phase = 0.53 * iceAngular(light_cosine, 0.62) + 0.13 * iceAngular(light_cosine, 0.912)
                + 0.34 * iceAngular(light_cosine, -0.20);
    sun.tilt = dot(ray_direction.xz, light_direction.xz) / (ICE_RADIUS * (2.0 * ICE_TILT));
    sun.inverseY = 1.0 / max(0.085, light_direction.y);
    sun.below = (0.5 - 0.5 * ray_direction.y) * max(0.0, light_direction.y) * 0.31830988618;
    vec2 salt = vec2(uvec2(cloudSeed & 65535u, cloudSeed >> 16u)) / 65536.0;
    IceBank lower = icePopulation(fall, ray_direction, curvature, false, salt, sun);
    IceBank upper = icePopulation(head, ray_direction, curvature, true, salt, sun);
    IceBank gas = joinIce(lower, upper, 60.0);
    if (gas.opacity < 0.0001) return vec4(0.0);
    distance = gas.distance;
    vec3 rgb = airPerspective(gas.source / gas.opacity, ray_direction, distance);
    return vec4(rgb, 1.0) * (gas.opacity * (1.0 - smoothstep(42000.0, ICE_HORIZON, distance)));
}
#endif
#endif
