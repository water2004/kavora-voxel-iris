#include "/lib/water/medium.glsl"
uniform sampler2D environmentTex;
vec3 reflectedSky(vec3 d, float sigma) {
#if defined(KV_CLOUDS) && defined(KV_OVERWORLD)
    vec2 res = textureSize(environmentTex, 0);
    float u = atan(d.z, d.x+1e-7)*0.159154943+0.5;
    float h = asin(clamp(d.y, 0.0, 1.0))*0.63661977;
    float v = (sqrt(0.16+2.4*h)-0.4)/1.2;
    vec4 sampleSky = textureLod(environmentTex, vec2((1.0+u*(res.x-2.0))/res.x, v), 0.0);
    vec3 solar = sunDir();
    if (dot(d, solar)<0.93) return sampleSky.rgb+sampleSky.a*skyDiscs(d, solar);
    // Integrate the same finite disc seen in the sky over the band of
    // unresolved slopes. The reflected sun is included exactly once.
    vec3 tangent = normalize(cross(solar, vec3(0.0, 0.0, 1.0)));
    vec2 offset = abs(vec2(dot(d, tangent), dot(d, cross(solar, tangent))));
    vec2 width = max(0.5*pixelSize(), 2.5*sigma*vec2(1.0, max(0.53, abs(solar.y))));
    vec2 prob = smoothstep(-width, width, offset+SUN_RADIUS)-smoothstep(-width, width, offset-SUN_RADIUS);
    return sampleSky.rgb+sampleSky.a*solarDisc()*(prob.x*prob.y);
#elif defined(KV_END)
    float u = atan(d.z, d.x+1e-7)*0.159154943+0.5;
    return textureLod(environmentTex, vec2((1.0+u*510.0)/512.0, 0.5+asin(clamp(d.y, -1.0, 1.0))*0.318309886), 0.0).rgb;
#else
    return skyRadiance(d);
#endif
}
#include "/lib/water/waves.glsl"
#include "/lib/light/secondary.glsl"
float bedSupport(vec2 tc) {
    vec2 edge = min(tc, 1.0-tc)/pixelSize();
    return smoothstep(0.0, 2.0, min(edge.x, edge.y));
}
vec4 registeredBed(vec3 at) {
    vec3 pt = toScreen(at);
    if (pt.z <= 0.0 || any(greaterThanEqual(abs(pt.xy-0.5), vec2(0.5)))) return vec4(0.0);
    vec2 pixel = pt.xy/pixelSize()-0.5;
    ivec2 base = ivec2(floor(pixel));
    vec2 f = fract(pixel);
    float span = max(1e-6, pixelSpan(length(at)));
    vec4 sum = vec4(0.0);
    for (int i = 0; i<4; i++) {
        ivec2 delta = ivec2(i&1, i>>1);
        ivec2 tap = base+delta;
        if (any(greaterThanEqual(uvec2(tap), uvec2(renderSize())))) continue;
        vec3 surface;
        if (!surfaceAt((vec2(tap)+0.5)*pixelSize(), false, surface)) continue;
        vec2 w = mix(1.0-f, f, vec2(delta));
        float match = w.x*w.y*(1.0-smoothstep(1.0, 2.0, length(surface-at)/span));
        if (match>0.0) sum += match*vec4(texelFetch(colortex6, tap, 0).rgb, 1.0);
    }
    return vec4(sum.rgb/max(sum.a, 1e-6), min(1.0, sum.a)*bedSupport(pt.xy));
}
// The only input to secondary rays is opaque, unattenuated radiance.
// Validate depth against a ray segment rather than sampling a displaced UV.
// Keep the ray homogeneous during the walk. The scene depth is already
// projected. Reconstruct one world position at the accepted pixel only.
bool screenBehind(vec3 x, vec3 ndc, ivec2 pixel) {
    float z = texelFetch(depthtex1, pixel, 0).r;
    if (z<1.0) return ndc.z>z;
#ifdef VOXY
    z = texelFetch(vxDepthTexOpaque, pixel, 0).r;
    if (z>0.0 && z<1.0) {
        vec3 h = projectPoint(vxViewProjInv, vec3(ndc.xy-currentJitter(), z)*2.0-1.0);
        return dot(x-h, x)>0.0;
    }
#endif
    return false;
}

float screenRay(vec3 p, vec3 d, float reach, bool through, out vec2 tc, out float distanceHit) {
    distanceHit = 0.0;
    tc = vec2(0.0);
    vec4 a = gbufferProjection*(gbufferModelView*vec4(p, 1.0));
    vec4 b = gbufferProjection*(gbufferModelView*vec4(d, 0.0));
    vec3 bias = vec3(0.5+currentJitter(), 0.5);
    vec2 size = renderSize();
    float t = 0.045;
    float stride = max(0.078, length(p)*1.9/renderSize().y);
    for (int i = 0; i<KV_SSR_STEPS; i++) {
        float prev = t;
        t = min(t+stride, reach);
        vec4 clip = a+t*b;
        vec3 q = clip.xyz*(0.5/clip.w)+bias;
        if (clip.w <= 0.0 || any(greaterThanEqual(abs(q.xy-0.5), vec2(0.5)))) break;
        if (screenBehind(p+d*t, q, ivec2(q.xy*size))) {
            vec3 h;
            if (!surfaceAt(q.xy, false, h)) break;
            vec3 x = p+d*t;
            if (length(x)-length(h) >= max(0.18, 0.028*length(x)+stride)) break;
            for (int j = 0; j<5; j++) {
                float m = (prev+t)*0.5;
                vec4 c = a+m*b;
                vec3 z = c.xyz*(0.5/c.w)+bias;
                if (screenBehind(p+m*d, z, ivec2(z.xy*size))) t = m;
                else prev = m;
            }
            vec4 c = a+t*b;
            tc = (floor((c.xy*(0.5/c.w)+bias.xy)*size)+0.5)/size;
            if (any(greaterThanEqual(abs(tc-0.5), vec2(0.5))) || !surfaceAt(tc, false, h)) return 0.0;
            float travel = dot(h-p, d);
            if (travel<0.03 || travel>reach) return 0.0;
            distanceHit = travel;
            if (through) {
                float error = length(h-(p+travel*d));
                float tolerance = max(0.035, 1.25*pixelSpan(length(h)));
                return bedSupport(tc)*(1.0-smoothstep(0.65*tolerance, 1.25*tolerance, error))
                    *(1.0-smoothstep(0.8*reach, reach, travel));
            }
            // A front depth can be the back of an overhanging ledge
            // when seen in a reflection. Keep two-sided cutouts.
            vec4 face = texelFetch(colortex3, ivec2(tc*size), 0);
            int id = unpackSurfaceId(face);
            if (id != MAT_NONE && id != MAT_ENTITY && !isFoliage(id) && dot(octDecode(face.xy), d) >= 0.0) return 0.0;
            vec3 r = p+d*t;
            float tolerance = 0.095+0.013*length(r);
            vec2 edge = min(tc, 1.0-tc);
            return smoothstep(0.0, 0.07, min(edge.x, edge.y))*(1.0-smoothstep(tolerance, 2.0*tolerance, length(h-r)));
        }
        if (t >= reach) break;
        stride *= 1.0+5.6/float(KV_SSR_STEPS);
    }
    return 0.0;
}
// The screen, the secondary hit and the unobstructed pixel behind the
// surface are distinct ray endpoints. Beer attenuation precedes blending.
vec3 sceneRay(vec3 p, vec3 d, float openness, bool through, float sigma, vec3 continuation, float backDistance, out float travel) {
    WaterMedium medium;
    if (through) {
        vec3 k = keyDir();
        vec3 sun = keyLight()*shadowAt(p, k, 1)*openness*cloudShadow(p);
        medium = waterMedium(d, skyIrradiance()*openness, cellFlux(p), sun, k, viewerClimate());
    }
    vec2 tc = vec2(0.0);
    float r = 0.0;
    float trust = screenRay(p, d, through?40.0:96.0, through, tc, r);
    vec3 screenHit = vec3(0.0);
    if (trust>0.0) {
        screenHit = textureLod(colortex6, sceneUV(tc), 0.0).rgb;
        if (through) screenHit = waterPath(screenHit, r, medium);
        if (trust>0.998) { travel = r; return screenHit; }
    }
    OpticalHit hit;
    vec3 other;
    if (traceWorld(p, d, through?36.0:54.0, hit)) {
        travel = length(hit.point-p);
        vec4 camera = through ? registeredBed(hit.point) : vec4(0.0);
        other = camera.rgb;
        if (camera.a<0.999) {
            float depth = through?max(0.01, p.y-hit.point.y):0.0;
            other = mix(hitRadiance(hit, d, through, depth), other, camera.a);
        }
        if (through) other = waterPath(other, travel, medium);
    } else if (through) {
        travel = backDistance>0.0?backDistance:32.0;
        other = waterPath(backDistance>0.0?continuation:vec3(0.0), travel, medium);
    } else {
        travel = 1e4;
        other = reflectedSky(d, sigma)*smoothstep(0.0, 0.86, openness);
    }
    if (trust>0.0) travel = mix(travel, r, trust);
    return mix(other, screenHit, trust);
}
vec3 interfaceRadiance(vec3 hdr, vec3 p, vec3 d, vec3 normal, int id, float openness, vec4 glass, float backDistance, out float parallax) {
    bool water = id == MAT_WATER;
    bool inside = water && isEyeInWater == 1 && normal.y<-0.92;
    vec3 geometry = inside?-normal:normal;
    float sigma = 0.006;
    vec3 n = geometry;
    if (water && geometry.y>0.92) n = waveNormal(p, d, length(p), openness, geometry, sigma);
    if (inside) n = -n;
    float mu = saturate(-dot(n, d));
    vec3 airDir = inside?refract(d, n, 1.0/WATER_ETA):reflect(d, n);
    bool tir = inside && dot(airDir, airDir)<0.5;
    float F = water?(tir?1.0:waterFresnel(inside?saturate(-dot(n, airDir)):mu)):0.042+0.958*pow(1.0-mu, 5.0);
    float airWeight = inside?1.0-F:F;
    vec3 wet = hdr;
    float wetTravel = backDistance;
    if (water) {
        vec3 wetDir = inside?reflect(d, n):refract(d, n, WATER_ETA);
        if (geometry.y>0.92) wetDir.y = min(-0.002, wetDir.y);
        wet = sceneRay(p-0.01*geometry, normalize(wetDir), openness, true, sigma, hdr, inside?0.0:backDistance, wetTravel);
    } else {
        float density = id == MAT_TINTED_GLASS ? max(0.58, glass.a) : glass.a;
        wet *= mix(vec3(1.0), glass.rgb*glass.rgb, density);
        wet += glass.rgb*glass.rgb*density*(0.18*skyIrradiance()*openness+0.2*cellFlux(p));
    }
    float travel = 1e4;
    vec3 air = vec3(0.0);
    if (!tir) {
        if (water && geometry.y>0.92) airDir.y = max(0.002, airDir.y);
        airDir = normalize(airDir);
        air = sceneRay(p+geometry*0.015, airDir, openness, false, sigma, vec3(0.0), 0.0, travel);
    }
    bool below = luminance(wet)*(1.0-airWeight)>luminance(air)*airWeight;
    float dist = length(p);
    float ratio = dist/max(0.001, dist+(below?wetTravel:travel));
    parallax = (below != inside ? 1.0 : 0.0)+0.99*ratio;
    return mix(wet, air, airWeight);
}
vec3 gloss(vec3 hdr, vec3 p, vec3 d, vec4 face) {
    vec4 surface = textureLod(colortex1, sceneUV(uv), 0.0);
    vec3 n = octDecode(face.xy);
    vec3 ns = visibleNormal(n, octDecode(surface.xy), -d);
    vec4 response = texelFetch(colortex2, ivec2(gl_FragCoord.xy), 0);
    if (peak(response.rgb) <= 0.0) return hdr;
    float wet = response.a;
    if (wet>0.001 && n.y>0.9) {
        vec2 slope = rainPatch(eye+p, 2.0*length(p)/renderSize().y, false)[2].xz;
        ns = normalize(mix(ns, n, 0.7*wet)-vec3(slope.x, 0.0, slope.y)*wet);
    }
    vec3 reflected = reflect(d, ns);
    if (dot(n, reflected)<0.0) reflected = reflect(d, n);
    float travel;
    vec3 radiance = sceneRay(p+n*0.049, reflected, surface.w, false, 0.006, vec3(0.0), 0.0, travel);
    return hdr+response.rgb*response.rgb*radiance;
}
