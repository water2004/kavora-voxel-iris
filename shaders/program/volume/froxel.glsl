#include "/lib/light/daylight.glsl"
#include "/lib/weather.glsl"
#include "/lib/light/water_sun.glsl"
#include "/lib/caustic_sample.glsl"
#include "/lib/body.glsl"
#include "/lib/noise.glsl"
#define KV_FOG_COMPUTE
#include "/lib/fog.glsl"
layout(local_size_x = 8, local_size_y = 8) in;
const vec2 workGroupsRender=vec2(1.0,0.75);
#ifdef KV_NETHER
const bool inNether = true;
#else
const bool inNether = false;
#endif
#ifdef KV_END
const bool inEnd = true;
#else
const bool inEnd = false;
#endif
#ifdef KV_OVERWORLD
#define secondsNow cloudClock
#else
#define secondsNow frameTimeCounter
#endif
float coverage(vec3 p) {
    vec3 d = p-eye;
    return (1.-smoothstep(37., 53., length(d.xz)))*(1.-smoothstep(12., 21., abs(d.y)));
}
vec3 probeScatter(int index, vec3 ray, float g) {
    int id = 3*index;
    vec3 mean = vec3(0.), first = vec3(0.);
    for (int axis = 0; axis<3; axis++) {
        uvec2 pair = filteredLobe(id+axis);
        vec3 a = energy(pair.x), b = energy(pair.y);
        mean += a+b;
        first += (a-b)*ray[axis];
    }
    return max(vec3(0.), mean/6.+.75*g*first);
}

// Artist-defined equilibrium radiance and extinction (m^-1) for each
// volcanic aerosol. Local emitters and their bounce enter separately.
const vec4 wastes = vec4(.009, .0010, .0008, .010);
const vec4 soul = vec4(.0006, .0085, .013, .022);
const vec4 crimson = vec4(.020, .0008, .0014, .016);
const vec4 warped = vec4(.0016, .0028, .011, .016);
const vec4 basalt = vec4(.010, .0065, .006, .024);


// Iris supplies the viewer biome. Smooth each contribution independently.
uniform float kvSoul, kvCrimson, kvWarped, kvBasalt;
vec4 cinderAir(vec3 world) {
    vec4 medium = wastes+kvSoul*(soul-wastes)+kvCrimson*(crimson-wastes)
                      +kvWarped*(warped-wastes)+kvBasalt*(basalt-wastes);
    medium = mix(wastes, medium, KV_BIOMES);
    vec3 drift = world-vec3(.25, .34, -.5)*secondsNow;
    float ash = cloudNoise(drift/32., 2048, true);
    float dust = cloudNoise((drift+ash*5.)/8., 8192, true);
    medium.w *= .36+.83*ash+.43*dust;
    return medium;
}
float hg(float mu, float g) {
    float x = inversesqrt(max(.001, 1.+g*g-2.*g*mu));
    // E/pi in the directional beam. Fold pi into the normalized phase.
    return .25*(1.-g*g)*x*x*x;
}

// Sample incoming light at cell centres. Both the stationary lamp field
// and the fine probes use the same spatial weights through their overlap.
struct MediumLight {
    vec3 indirect;
    vec3 lamps;
    vec3 beam;
    float probes;
    float open;
    float nearby;
    float fill;
};

vec3 probeLamp(uvec2 entry, vec3 ray, float g) {
    if ((entry.y&0xffffffu) == 0u) return vec3(0.);
    vec3 E = energy(entry.y);
    vec3 m = lampMoment(entry);
    float w = length(m);
    float cosine = clamp(dot(m, ray)/max(.001, w), -1., 1.);
    float width = inversesqrt(1.+luminance(E));
    return E*mix(1., 4.*hg(cosine, g*width), min(1., w));
}

MediumLight mediumLight(vec3 p, vec3 ray, float g, bool water) {
    MediumLight m = MediumLight(vec3(0.), vec3(0.), vec3(0.), 0., 0., 0., 0.);
    vec3 coord = p-.5;
    ivec3 base = ivec3(floor(coord));
    vec3 f = fract(coord);
    float veil = coverage(p);
    float background = 0.;
    // Missing cells have ambient sky, never a stale wrapped light sample.
    // Mask the other medium before normalization. Its share of the path
    // contributes no extinction to this slice.
    for (int i = 0; i<8; i++) {
        ivec3 offset = (ivec3(i)>>ivec3(0, 1, 2))&1;
        ivec3 cell = base+offset;
        uvec2 v = worldLoad(cell);
        uint type = worldKind(v);
        if (type == 2u || (!water && type == 3u)) continue;
        vec3 k = mix(1.-f, f, vec3(offset));
        float w = k.x*k.y*k.z;
        float nearby = type == 0u ? 0. : veil;
        float farOpen = inNether ? 0. : (inEnd ? 1. : float(eyeBrightnessSmooth.y)/240.);
        float open = mix(farOpen, type == KV_AIR ? farOpen : skyAccess(v), nearby);
        m.fill += w;
        m.nearby += w*nearby;
        m.open += w*open;
        ivec3 q = cell-gridBase();
        float fine = inGrid(q) ? gridCoverage(q) : 0.;
        if (fine>0.) {
            int id = gridIndex(q);
            uvec2 direct = directProbe(id);
            float weight = w*fine;
            m.probes += weight;
            m.beam += weight*unpackUnorm4x8(direct.x).rgb;
            m.lamps += weight*probeLamp(direct, ray, g);
            m.indirect += weight*probeScatter(id, ray, g);
        }
        if (fine<1.) {
            // Integrate the incoming field with the phase function, not the surface cosine.
            m.indirect += w*(1.-fine)*KV_LAMPS*outerIrradiance(cell, 3.*g*ray);
            m.lamps += (w*(1.-fine))*probeLamp(lampAt(cell), ray, g);
            background += w*(1.-fine)*(inEnd ? 1. : open);
        }
    }
#ifdef KV_END
    vec3 sky = max(vec3(0.), skyIrradiance()+g*(endGradient()*ray));
#else
    vec3 sky = skyIrradiance()*.63;
#endif
    float inv = 1./max(1e-5, m.fill);
    m.indirect = (m.indirect+background*sky)*inv;
    m.lamps *= inv;
    m.beam /= max(1e-5, m.probes);
    m.probes *= inv;
    m.open *= inv;
    m.nearby *= inv;
    return m;
}



// Low-frequency world-locked moist air near the condensation layer.
// Voxel data contains a habitat estimate at quart-biome resolution.
float extinctionAt(vec3 world, vec4 climate, float open) {
    float humidity = .425+dot(climate, vec4(.575, -.378, -.11, -.055));
    float h = world.y-64.;
    float exposure = mix(.14, 1., smoothstep(.0, .46, open));
    float morning = sunDir().x>0. ? 1.-smoothstep(.27, .85, sunDir().y) : (.37-.37*smoothstep(.19, .55, sunDir().y));
    morning *= smoothstep(-.19, .04, sunDir().y);
    float wet = max(KV_MORNING_MIST*morning, .82*rainStrength*1.);
    float mist = 0.;
    if (wet>.01) {
        vec2 p = world.xz-vec2(.3125, .125)*secondsNow;
        float fogbank = cloudNoise(vec3(p.x, 0, p.y)/128., 512, false);
        float curl = cloudNoise(vec3(p.x, h*1.4, p.y)/32., 2048, true);
        float mask = smoothstep(.12, .86, mix(fogbank, curl, .27));
        float height = exp(-abs(h)/(h>0. ? 18. : 8.));
        float woodland = smoothstep(.46, .68, humidity)*smoothstep(2., 11., h);
        mist = .021*wet*humidity*height*(.16+.89*mask)*(1.+2.05*KV_WOODLAND_MIST*woodland);
        // A shallow temperature inversion gathers above water level and
        // dissolves into smaller filaments of mist among the tree trunks.
        if (h<52. && h> -7.) {
            vec3 phase = vec3(p/128., h/31.);
            vec4 low = cloudBody(phase);
            float strand = smoothstep(.43, .78, dot(low.xyz, vec3(.56, .32, .12)));
            float layer = h-1.8-(low.g-.5)*3.-(fogbank-.5)*6.;
            float bank = exp(-.50*layer*layer)*(.085+strand);
            float wisps = (strand*strand+.068)*exp(-.045*abs(h-12.));
            wisps *= smoothstep(-7., 3., h)*(1.-smoothstep(36., 52., h));
            mist += wet*humidity*(.040*bank+.056*wisps*(.14+KV_WOODLAND_MIST*woodland));
        }
    }
    float profile = exp(-max(0., h)/KV_HAZE_HEIGHT);
    return hazeDensity(climate, exposure*rainStrength)*profile+exposure*mist;
}

// A broad art-directed band of converging shafts modulates the FFT
// caustics in suspension. Integrate along the projected ray footprint
// so thin shafts don't break up at the logarithmic shell boundaries.
float convergence(vec2 entry) {
    vec4 f = cloudBody(vec3(entry, secondsNow*(164./65536.)));
    float broad = smoothstep(.52, .735, .57*f.r+.43*f.g);
    float narrow = smoothstep(.53, .75, .41*f.g+.59*f.b);
    return .1+3.9*broad*broad+2.8*narrow*narrow;
}

float beamGain(vec3 p, vec3 light, vec3 below, float path, vec2 footprint) {
    if (path <= 0.) return 1.;
    vec2 at = cameraPosition.xz + ((p-eye)+path*below).xz;
    vec2 slope = textureLod(swellTex, fract(at/64.), 0.).zw*KV_SWELL;
    // Integer periods in the 65536 m and 65536 s rebasing windows.
    const float cycles = 2427./65536.;
    vec2 entry = (at-1.65*slope)*cycles-vec2(388., 158.)*(secondsNow/65536.);
    vec2 halfStep = (.288675*cycles)*footprint;
    float shafts = .5*(convergence(entry-halfStep)+convergence(entry+halfStep));
    float detail = 1.-smoothstep(.17, .8, length(footprint));
    float gain = min(2.6, causticGain(p, light, below, path));
    float coherence = smoothstep(.2, 3., path)*(1.-smoothstep(29., 49., path));
    return mix(1., shafts*mix(1., gain, .82*detail), coherence);
}

// Water occupies the first camera segment. The pixel shader supplies
// its exact endpoint, so it does not need a low-resolution depth approximation.
// Evaluate the directional source before integrating the three channels.
vec3 submergedSource(vec3 p, vec3 ray, uvec2 v, float width) {
    if (worldKind(v) == KV_SOLID) return vec3(0.);
    vec3 light = keyDir();
    vec3 below = refractedSun(light);
    float g = .4;
    float path = 0.;
    vec3 trans = waterSunlight(p, light, below, waterAttenuation(viewerClimate()), path);
    float mu = clamp(dot(ray, below), -1., 1.);
    float lobe = mix(hg(mu, .47), hg(mu, .78), .24);
    float gain = inEnd || inNether ? 1. : beamGain(p, light, below, path, width*(ray.xz-ray.y*below.xz/below.y));
    vec3 sun = atmosphericBeam()*trans*lobe*gain*vec3(1.24, 1.65, 1.47);
    MediumLight lightField = mediumLight(p, ray, g, true);
    return KV_SHAFTS*sun+lightField.indirect+KV_LAMPS*lightField.lamps;
}

// A slow sheet of luminescent dust drifts between the islands. Both
// density and colour are functions of the world, so the optical length
// ends at the visible face even when looking up from underneath it.
vec4 endDust(vec3 p, vec3 ray, float width) {
    float band = exp(-.036*abs(p.y-46.));
    float background = .000095+.00098*band;
    if (abs(p.y-34.)>68.) return vec4(0., 0., 0., background);
    vec2 xz = (p.xz-vec2(.625, .125)*secondsNow)/vec2(1024., 512.);
    vec4 field = cloudBody(vec3(xz, .19));
    vec3 w = vec3(1.5*xz, p.y/192.-secondsNow/8192.)+.23*field.yxz;
    vec4 curl = cloudBody(w);
    float offset = 43.*(field.x-.52)+21.*(field.y-.49)+8.*(curl.z-.47);
    float h = p.y-33.-offset;
    float slope = dot(ray, vec3(.095, 1., .15));
    float footprint = width*(abs(slope)+.19);
    float scale = inversesqrt(33.+.085*footprint*footprint);
    float thick = exp(-.5*h*h*scale*scale)*(5.75*scale);
    float strand = smoothstep(.40, .78, .52*field.g+.18*field.b+.24*curl.y+.18*curl.z);
    float cloud = (.00084+.012*strand*strand)*thick;
    float sigma = background+cloud;
    vec3 light = mix(vec3(.030, .011, .073), vec3(.013, .059, .099),
            smoothstep(.40, .80, .78*field.r+.22*curl.r));
    return vec4(light*(cloud/sigma), sigma);
}

void main() {
    ivec2 index = ivec2(gl_GlobalInvocationID.xy);
    if (any(greaterThanEqual(index, fogCells()*ivec2(8, 6)))) return;
    ivec2 columns = fogCells();
    ivec2 tile = index/columns;
    int i = tile.x+tile.y*8;
    vec2 uv = (vec2(index-tile*columns)+.5)/vec2(columns);
    vec3 ray = worldRay(uv);
    float a = fogRange(float(i)), b = fogRange(float(i+1));
    vec3 rel = ray*(.5*(a+b));
    vec3 p = eye+rel;
    vec3 world = cameraPosition.xyz+rel;
    ivec3 cell = ivec3(floor(p));
    uvec2 v = worldLoad(cell);
    if (isEyeInWater == 1) {
        vec3 incident = a>56. ? vec3(0.) : submergedSource(p, ray, v, b-a);
        imageStore(colorimg7, index, vec4(incident, b-a));
        return;
    }
    float g = inNether ? .18 : .45;
    MediumLight field = mediumLight(p, ray, g, false);
    if (field.fill <= 0.) {
        imageStore(colorimg7, index, vec4(0.));
        return;
    }
    float path = (b-a)*field.fill;
    if (inNether) {
        vec4 medium = cinderAir(world);
        vec3 local = .052*KV_FOG_INDIRECT*field.indirect+.13*KV_FOG_LAMPS*KV_LAMPS*field.lamps;
        imageStore(colorimg7, index, vec4(medium.rgb+local, KV_FOG*medium.w*path));
        return;
    }
    float open = field.open, nearby = field.nearby;
    vec4 dust = inEnd ? endDust(world, ray, b-a) : vec4(0.);
    vec4 climate = viewerClimate();
    float extinction = KV_FOG*(inEnd ? dust.a : extinctionAt(world, climate, open));
    vec3 lightDir = keyDir();
    float mu = dot(ray, lightDir);
    vec3 trans = vec3(open);
    if (open>.01) {
        float coarse = field.probes*(1.-smoothstep(.55, .8, mu));
        if (nearby<1. && coarse<.999) trans *= shadowAt(rel, lightDir, 1);
        if (nearby>0. && coarse<.999) {
            // In the bright forward cone, filter the projected slice along the
            // camera ray before compositing. Both taps share the cloud shadow.
            vec3 incident;
            if (mu>.64 && a>1.) {
                vec3 stepRay = ray*((b-a)*.272);
                incident = .5*(shadowAt(rel-stepRay, lightDir, 1)+shadowAt(rel+stepRay, lightDir, 1));
            } else incident = shadowAt(rel, lightDir, 1);
            trans = mix(trans, incident, nearby);
        }
        if (lightDir.y>.04 && coarse<.999 && max(max(trans.r, trans.g), trans.b)>.012)
            trans *= cloudShadow(rel);
        if (coarse>0.) trans = mix(trans, field.beam, coarse);
    } else trans = vec3(0.);
    vec3 beam = atmosphericBeam();
    float lobe = mix(hg(mu, g), hg(mu, .81), .16);
    float lowSun = inEnd ? 0. : (1.-smoothstep(.2, .78, sunDir().y))*smoothstep(.02, .18, sunDir().y)*(1.-rainStrength);
    lobe = mix(lobe, mix(hg(mu, .51), hg(mu, .75), .35), lowSun);
    float beamPath = exp(-max(0., extinction-.001)*mix(12., 5.2, lowSun)/max(.075, lightDir.y));
    vec3 radiance = (KV_SHAFTS*lobe*beamPath)*beam*trans*(inEnd ? vec3(.47, .45, .84) : mix(vec3(1.), vec3(1.35, 1.14, .84), lowSun));
    radiance = (radiance+KV_FOG_INDIRECT*field.indirect)*hazeTint(climate)+KV_FOG_LAMPS*KV_LAMPS*field.lamps;
    imageStore(colorimg7, index, vec4(.91*radiance+dust.rgb, extinction*path));
}
