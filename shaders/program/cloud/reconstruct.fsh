#include "/lib/cloud/screen.glsl"
in vec2 uv;
uniform sampler2D colortex14, colortex15, colortex9, colortex13;
/* RENDERTARGETS: 9,13,11 */
layout(location = 0) out vec4 history;
layout(location = 1) out vec2 guide;
// The first bloom target is free until the temporal resolve consumes it.
layout(location = 2) out vec4 lastLayer;
// Separable Catmull-Rom with the four small corner weights omitted.
// Renormalize, then clip overshoot against valid current samples below.
vec4 fetchCloudHistory(vec2 uv, vec2 res) {
    vec2 pos = uv*res-0.5;
    vec2 f = fract(pos);
    vec2 centre = floor(pos)+0.5;
    vec2 a = -0.5*f*(1.0-f)*(1.0-f);
    vec2 b = -0.5*f*f*(1.0-f);
    vec2 mid = 1.0-a-b;
    vec2 at = (centre+f*(0.5+f*(2.0-1.5*f))/mid)/res;
    vec2 left = (centre-1.0)/res;
    vec2 right = (centre+2.0)/res;
    vec4 c = textureLod(colortex9, at, 0.0)*(mid.x*mid.y);
    c += mid.y*(a.x*textureLod(colortex9, vec2(left.x, at.y), 0.0)
            +b.x*textureLod(colortex9, vec2(right.x, at.y), 0.0));
    c += mid.x*(a.y*textureLod(colortex9, vec2(at.x, left.y), 0.0)
            +b.y*textureLod(colortex9, vec2(at.x, right.y), 0.0));
    return c/(1.0-(a.x+b.x)*(a.y+b.y));
}

void main() {
    ivec2 size = textureSize(colortex9, 0);
    vec2 physical = uv+currentJitter();
    float stop = cloudEndpoint(physical);
    ivec2 extent = textureSize(colortex14, 0);
    vec2 samplePos = uv*vec2(extent)-0.5-cloudOffset();
    ivec2 cell = ivec2(floor(samplePos));
    vec2 f = fract(samplePos);
    // Trust the new measurement most when a ray landed near this
    // centre. The squared tent avoids filtering the entire history on
    // every fractional shift of the lattice.
    vec2 dxy = min(f, 1.0-f);
    float confidence = exp2(-9.0*dot(dxy, dxy));
    f = f*f/(f*f+(1.0-f)*(1.0-f));
    float sum = 0.0, moment = 0.0;
    vec4 value = vec4(0.0), lo = vec4(65504.0), hi = vec4(0.0);
    for (int i = 0; i<4; i++) {
        ivec2 d = ivec2(i&1, i>>1);
        ivec2 q = clamp(cell+d, ivec2(0), extent-1);
        vec2 m = texelFetch(colortex15, q, 0).xy;
        float valid = acceptEndpoint(stop, m);
        if (valid <= 0.0) continue;
        vec4 s = texelFetch(colortex14, q, 0);
        vec2 w = mix(1.0-f, f, vec2(d));
        float weight = max(0.001, w.x*w.y)*valid;
        value += s*weight;
        sum += weight;
        moment += m.x*s.a*weight;
        lo = min(lo, s);
        hi = max(hi, s);
    }
    float t = moment/max(0.000001, value.a);
    value /= max(sum, 0.0001);
    vec3 viewDelta = cameraPosition-previousCameraPosition;
    bool settled = dot(viewDelta, viewDelta)<1.0e-6 && abs(simulationDelta)<0.001;
    if (sum>0.001 && (hi.a>0.0001 || settled) && length(viewDelta)<12.0 && cloudRelight == 0 &&
            temporal_sampling_enabled && frameCounter>1) {
        vec3 dir = worldRay(physical);
        vec3 before = dir*max(1.0, t)+viewDelta;
        vec2 wind = cloudAdvection(cameraPosition.y+dir.y*t);
        before.xz -= wind*simulationDelta;
        vec4 clip = gbufferPreviousProjection*gbufferPreviousModelView*vec4(before, 1.0);
        vec2 oldUV = clip.xy/max(0.0001, clip.w)*0.5+0.5;
        if (clip.w>0.0 && all(greaterThan(oldUV, vec2(0.0))) && all(lessThan(oldUV, vec2(1.0)))) {
            vec2 last = textureLod(colortex13, oldUV, 0.0).rg;
            vec4 color = fetchCloudHistory(oldUV, vec2(size));
            float distance = length(before);
            float reject = smoothstep(0.13, 0.65, abs(last.x-distance)/max(distance, 32.0));
            // A thin, bright turret behind near mist can move the first
            // moment a long way between phases without moving its image.
            // Only reject a depth disagreement if it also causes parallax.
            vec3 relative = viewDelta-vec3(wind.x, 0.0, wind.y)*simulationDelta;
            float shift = length(relative)*viewHeight*viewMagnification()/max(32.0, min(distance, last.x));
            float moving = smoothstep(0.06, 0.64, shift);
            float endpoint = acceptEndpoint(stop, last);
            float trust = endpoint*(1.0-reject*moving);
            vec4 pad = 0.12*(hi-lo)+vec4(0.006, 0.006, 0.006, 0.012);
            vec4 clipped = clamp(color, max(vec4(0.0), lo-pad), hi+pad);
            clipped.a = min(1.0, clipped.a);
            float change = abs(value.a-clipped.a);
            float keep = trust*mix(0.925-0.35*confidence, 0.15, smoothstep(0.09, 0.51, change));
            // Keep accumulating independent subpixel samples. Near a
            // moving silhouette or after a change of occluder use fresh
            // data instead. A rotation still needs ordinary reprojection.
            vec2 flow = (oldUV-uv)*vec2(size);
            bool fixedRay = settled && dot(flow, flow)<0.0004;
            float stable = endpoint*(1.0-moving);
            if (fixedRay && endpoint>0.999) {
                clipped = color;
                keep = 0.982;
            } else if (stable>0.0) {
                vec4 margin = 0.48*(hi-lo)+vec4(0.016, 0.016, 0.016, 0.036);
                vec4 limited = clamp(color, max(vec4(0.0), lo-margin), hi+margin);
                float w = stable*(1.0-smoothstep(0.085, 0.38, abs(limited.a-value.a)));
                clipped = mix(clipped, limited, w);
                keep = mix(keep, 0.938-0.048*confidence, w);
            }
            clipped.a = clamp(clipped.a, 0.0, 1.0);
            if (clipped.a<0.0001) clipped.rgb = vec3(0.0);
            value = mix(value, clipped, keep);
        }
    }
    lastLayer = texelFetch(colortex9, ivec2(gl_FragCoord.xy), 0);
    history = value;
    guide = vec2(t, stop);
}
