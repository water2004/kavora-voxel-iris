#include "/lib/dimensions.glsl"
#include "/lib/light/field.glsl"
#include "/lib/cloud/state.glsl"
uniform sampler2D colortex3, colortex7, colortex8, colortex9, colortex10, colortex11;
#include "/lib/motion.glsl"
in vec2 uv;
#ifdef KV_SR
#include "/lib/sr_export.glsl"
#endif

#ifdef KV_UPSCALE
#ifdef KV_SSGI
/* RENDERTARGETS: 16,17,18 */
layout(location = 2) out float previousRange;
#else
/* RENDERTARGETS: 16,17 */
#endif

void main() {
    ivec2 p = ivec2(gl_FragCoord.xy);
    float tag = texelFetch(colortex7, p, 0).w;
    Reprojection motion = reprojectPixel(p, uv, tag);
    exportFrame(p, uv, motion);
#ifdef KV_SSGI
    float coverage = texelFetch(colortex8, p, 0).a;
    previousRange = (motion.sky || motion.actor || coverage>0.) ? 0. : min(60000., length(motion.position));
#endif
}
#else
#ifdef KV_SR
// Frame generation alone consumes motion and depth but leaves TAA to the pack.
/* RENDERTARGETS: 16,17,10 */
layout(location = 2) out vec4 resolved;
#else
/* RENDERTARGETS: 10 */
layout(location = 0) out vec4 resolved;
#endif
#ifdef KV_END
const bool inEnd = true;
#else
const bool inEnd = false;
#endif
const float FORWARD_HISTORY = -1.5;
bool editedBrick(ivec3 p) {
    return worldContains(p) && changes[brickIndex(p)] != 0u;
}

// Compact cubic reconstruction. The four diagonal corner products are
// small and positive. Renormalize the remaining five bilinear footprints.
vec3 historyCubic(vec2 uv) {
    vec2 res = vec2(viewWidth, viewHeight);
    vec2 p = uv*res-.5;
    vec2 f = fract(p);
    vec2 u = floor(p)+.5;
    vec2 w0 = -.5*f*(1.-f)*(1.-f);
    vec2 w3 = -.5*f*f*(1.-f);
    vec2 w2 = f*(.5+f*(2.-1.5*f));
    vec2 wm = 1.-w0-w3;
    vec2 at = (u+w2/wm)/res;
    vec2 a = (u-1.)/res, b = (u+2.)/res;
    // Interpolate in square-root light to avoid growing a halo by
    // repeatedly spreading a bright subpixel impulse into dark neighbours.
    // Decode before accumulating: colortex10, exposure and bloom remain linear.
    vec2 k = w2/wm;
    vec4 weights = vec4(1.-k.x, k.x, k.x, 1.-k.x)*vec4(k.y, k.y, 1.-k.y, 1.-k.y);
    vec2 center = u/res+.5/res;
    vec3 mid = vec3(dot(weights, sqrt(max(textureGather(colortex10, center, 0), 0.))),
                    dot(weights, sqrt(max(textureGather(colortex10, center, 1), 0.))),
                    dot(weights, sqrt(max(textureGather(colortex10, center, 2), 0.))));
    vec3 c = mid*(wm.x*wm.y)
        + wm.y*(w0.x*sqrt(max(textureLod(colortex10, vec2(a.x, at.y), 0.).rgb, 0.))
              + w3.x*sqrt(max(textureLod(colortex10, vec2(b.x, at.y), 0.).rgb, 0.)))
        + wm.x*(w0.y*sqrt(max(textureLod(colortex10, vec2(at.x, a.y), 0.).rgb, 0.))
              + w3.y*sqrt(max(textureLod(colortex10, vec2(at.x, b.y), 0.).rgb, 0.)));
    c = max(vec3(0.), c/(1.-(w0.x+w3.x)*(w0.y+w3.y)));
    return c*c;
}


void main() {
    ivec2 screen = textureSize(colortex7, 0);
    ivec2 p = ivec2(gl_FragCoord.xy);
    vec4 current = texelFetch(colortex7, p, 0);
#if defined(KV_SR) || (defined(KV_PACK_TAA) && KV_DEBUG == 0)
    Reprojection motion = reprojectPixel(p, uv, current.w);
#endif
#ifdef KV_SR
    exportFrame(p, uv, motion);
#endif
#if !defined(KV_PACK_TAA) || KV_DEBUG != 0
    resolved = current;
#else
    float coverage = texelFetch(colortex8, p, 0).a;
    vec2 oldUV = motion.historyUV;
    float velocity = length(motion.pixels);
    float translation = length(cameraPosition-previousCameraPosition);
    // Camera metres alone cannot measure the footprint of a distant rod.
    // Translation only matters through projected velocity and parallax.
    float moving = smoothstep(.035, .82, velocity);
    vec3 lo = current.rgb, hi = lo;
    bool pureSky = motion.sky;
    bool allWater = motion.liquid;
    vec3 mean = vec3(0.);
    float weight = 0.;
    for (int i = -1; i <= 1; i++) for (int j = -1; j <= 1; j++) {
        vec4 pix = texelFetch(colortex7, clamp(p+ivec2(i, j), ivec2(0), screen-1), 0);
        vec3 tap = pix.rgb;
        pureSky = pureSky && pix.w<0.;
        allWater = allWater && pix.w>1.5 && pix.w<4.;
        lo = min(lo, tap);
        hi = max(hi, tap);
        vec2 d = vec2(i, j)+jitter(frameCounter);
        float w = exp2(-4.5*dot(d, d))/(1.+.5*luminance(tap));
        mean += w*tap;
        weight += w;
    }
    // End sky pixels are integrated at the display centre. Reusing
    // a static direction would drag the planet and its moving rings.
    // Retain ordinary subpixel coverage along real raster silhouettes.
    if (inEnd && pureSky && coverage == 0.) {
        resolved = vec4(current.rgb, -1.);
        return;
    }
    vec3 color = mix(current.rgb, mean/weight, .93*moving);
    if (frameCounter>1 && translation<12. && motion.inFront && all(lessThan(abs(oldUV-.5), vec2(.5)))) {
        vec3 prev = moving>.01 ? historyCubic(oldUV) : textureLod(colortex10, oldUV, 0.).rgb;
        // A rotation produces the same flow at different depths. A depth
        // discontinuity invalidates history only when parallax separates it.
        if (any(isnan(prev)) || any(isinf(prev))) prev = current.rgb;
        float z = motion.sky ? 1e4 : max(length(motion.previous), .1);
        // Classify the nearest sample. Filtering signed depth tags would
        // otherwise mix moving entities with static surfaces or the sky.
        float tag = texelFetch(colortex10, clamp(ivec2(oldUV*screen), ivec2(0), screen-1), 0).w;
        bool wasActor = tag < -1.5;
        bool wasSky = tag<0. && !wasActor;
        float prevZ = wasActor ? max(.1, -tag-2.) : wasSky ? 1e4 : max(tag, .1);
        float depthError = motion.sky != wasSky ? 1. : abs(prevZ-z)/z;
        float focal = .5*float(screen.y)/length(gbufferProjectionInverse[1].xyz);
        float parallax = translation*abs(1./z-1./prevZ)*focal;
        float separated = smoothstep(.02, .09, depthError)*smoothstep(.05, .90, parallax);
        float keep = 1.-separated;
        // Test the old receiver as well, so breaking a block immediately
        // uncovers its background. Adjacent pages retain strict clipping
        // on the edit frame for changes in indirect and cast light.
        bool localEdit = false;
        if (!motion.sky && frameCounter>1) {
            ivec3 receiver = ivec3(floor(eye+motion.position));
            ivec3 prior = ivec3(floor(eye+normalize(motion.position)*prevZ));
            localEdit = editedBrick(receiver) || (!wasSky && editedBrick(prior));
            if (localEdit && depthError>.025) keep = 0.;
        }
        // A hand source can light a stationary wall while the view turns.
        // Use the current neighbourhood to bound this radiance change.
        float response = hasMovingLights && !motion.sky ? 1.-smoothstep(2., 14., z) : 0.;
        keep *= 1.-.35*response;
        if (motion.actor != wasActor) keep = 0.;
        else if (motion.actor) keep *= (motion.tracked ? .94 : .24)*(1.-smoothstep(.025, .12, depthError));

        // A moving translucent foreground can unveil detail much faster
        // than the motion of the background. Read coverage at the prior
        // position of the background. Require some camera translation
        // before treating a change in cloud coverage as parallax.
#if defined(KV_OVERWORLD) && defined(KV_CLOUDS) && KV_DEBUG == 0
        float reveal = smoothstep(.018, .24, translation);
        if (reveal>0. && isEyeInWater != 1 && !motion.actor && !wasActor && coverage == 0.) {
            vec4 oldCloud = textureLod(colortex11, oldUV, 0.);
            vec4 cloud = textureLod(colortex9, uv, 0.);
            float a = abs(oldCloud.a-cloud.a);
            float L = luminance(oldCloud.rgb);
            float M = luminance(cloud.rgb);
            float delta = max(a, .31*abs(L-M)/(.045+L+M));
            float reactive = reveal*smoothstep(.018, .14, delta);
            float reuse = 0.;
            if (reactive>0. && !motion.liquid && current.w != 4. &&
                (!motion.sky || pureSky) && wasSky == motion.sky) {
                // The old pixel already contains its cloud foreground. Preserve
                // the terrain AA by transferring only its observable remainder.
                float prior = 1.-oldCloud.a;
                float currentT = 1.-cloud.a;
                float ratio = currentT/max(prior, .04);
                vec3 adjusted = cloud.rgb+ratio*max(vec3(0.), prev-oldCloud.rgb);
                float valid = smoothstep(.09, .38, prior)*(1.-smoothstep(1.28, 2.20, ratio));
                float parallax = moving*(1.-smoothstep(.25, 1., velocity));
                reuse = .88*valid*(1.-.15*parallax);
                prev = mix(prev, clamp(adjusted, lo, hi), reactive*valid);
            }
            keep *= 1.-reactive*(1.-reuse);
        }
#endif
        // Parallel subpixel edges can vanish from the entire 3x3 footprint
        // at one jitter phase. The current range is not a bound on integrated
        // coverage. A stationary optical path can also integrate coverage
        // inside a water surface. Keep the hard clip at its outline.
        vec3 bounded = clamp(prev, lo, hi);
        bool geometry = !motion.actor && !wasActor && !motion.liquid && (!pureSky || !wasSky);
        if (localEdit) geometry = false;
        float support = geometry ? (1.-separated)/(1.+.5*velocity) : 0.;
        if (motion.pom>0. && translation>1e-4) {
            float pomSlip = smoothstep(.0005, .015, translation)*smoothstep(.012, .06, abs(prevZ-z));
            support *= 1.-pomSlip;
            keep *= 1.-.45*pomSlip;
        }
        float stableWater = allWater && !localEdit && !wasActor && !wasSky
            ? (1.-moving)*motion.optical*(1.-smoothstep(.005, .025, depthError)) : 0.;
        support = max(support, stableWater);
        support *= 1.-response;
        bounded = mix(bounded, prev, support);
        float contrast = abs(luminance(bounded-color))/(.06+luminance(color)+luminance(bounded));
        keep *= mix(.926, mix(.85, .68, smoothstep(1., 28., velocity)), moving);
        keep /= 1.+.86*moving*contrast*(1.-support);
        // The cloud pass already accumulates subpixel history. Do not
        // accumulate it twice at full strength. Keep silhouette AA.
        if (pureSky && current.a < -1.) keep *= .65;
        if (motion.liquid) {
            float shift = translation*float(screen.y)/z;
            float retention = mix(.70, mix(.63, .24, smoothstep(5., 16., shift)), moving);
            keep *= motion.optical*mix(retention, 1., stableWater);
        }
        if (tag == FORWARD_HISTORY || coverage>0.) {
            // Previous layer depth may belong to the background. Only reuse
            // locally supported colors, never a trail over a newly clear pixel.
            bounded = clamp(prev, lo, hi);
            keep *= tag == FORWARD_HISTORY && coverage>0. ? 1.-coverage : 0.;
        }
        color = mix(color, bounded, keep*KV_TAA_HISTORY);
    }
    float depth = min(60000., length(motion.position));
    resolved = vec4(color, coverage>0. ? FORWARD_HISTORY : motion.sky ? -1. : motion.actor ? -(2.+depth) : depth);
#endif
}
#endif
