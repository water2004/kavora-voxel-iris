#include "/lib/view.glsl"
uniform mat4 modelViewMatrix;
uniform mat4 projectionMatrix;
uniform mat4 textureMatrix = mat4(1.);
in vec3 vaPosition;
in vec2 vaUV0;
in vec4 vaColor;
#ifndef KV_BRIGHT
in ivec2 vaUV2;
#ifdef KV_ENTITY
uniform mat3 normalMatrix;
in vec3 vaNormal;
#endif
#include "/lib/light/daylight.glsl"
#include "/lib/weather.glsl"
// Match the world receiver's sky, daylight and cached local light. In
// particular a full sky light coordinate is also common at midnight.
vec3 forwardLight(vec3 p, vec2 lm) {
    vec3 n = vec3(0., 1., 0.);
    float cosine = .28;
#ifdef KV_ENTITY
    n = safeUnit(mat3(gbufferModelViewInverse) * normalMatrix * vaNormal);
    cosine = max(0., dot(n, keyDir()));
#endif
    vec3 point = cellSpace(p);
    ivec3 cell = ivec3(floor(point));
    vec3 edge = min(point, vec3(extent) - point);
    float trust = smoothstep(0., 6., min(edge.x, min(edge.y, edge.z)));
    vec3 local = mix(vec3(.48 * lm.x * lm.x * lm.x), lampEstimate(cell), trust);
    vec3 light = ambientSky(n, lm.y) + KV_LAMPS * local + vec3(.0035);
    if (lm.y > 0. && cosine > 0.)
        light += keyLight() * cosine * smoothstep(0., .64, lm.y) * shadowAt(p, n, 1) * cloudShadow(p);
#ifdef KV_PARTICLE
    if (lm.x >= 1.) light = max(light, vec3(1.));
#endif
    return light;
}
#endif
out vec4 illumination;
#ifdef KV_PARTICLE
#include "/lib/light/water_exit.glsl"

// Particles are blended over a background that already includes water fog.
// Reduce their coverage with distance so that they do not erase that fog.
vec4 particleTransport(vec3 p, vec3 incident) {
    bool eyeWet = isEyeInWater == 1;
    if (!eyeWet && p.y >= 0.) return vec4(incident, 1.);
    float range = max(.0001, length(p));
    // Trace from the wet side to the first interface.
    vec3 tint;
    float crossing = eyeWet ? beamLength(eye, p / range, range, tint)
                          : beamLength(cellSpace(p), -p / range, range, tint);
    if (!eyeWet && crossing < 0.) return vec4(incident, 1.);
    float path = crossing < 0. ? range : min(crossing, range);
    bool particleWet = !eyeWet || crossing < 0.;
    vec3 tr = exp(-waterAttenuation(viewerClimate()) * path);
    float opacity = 1.;
    if (particleWet) {
        // Match the near fade of suspended matter. Keep the surface
        // continuous for splashes as the submerged segment shrinks.
        opacity = mix(1., smoothstep(.28, .92, range) * .25, smoothstep(0., .28, path));
    }
    float coverage = peak(tr);
    return vec4(incident * tr / max(coverage, .0001), coverage * opacity);
}
#endif
out vec2 tex;
out vec4 tint;
void main() {
    tex = (textureMatrix * vec4(vaUV0, 0., 1.)).xy;
    tint = vaColor;
    illumination = vec4(1.);
    vec4 view = modelViewMatrix * vec4(vaPosition, 1.);
#ifndef KV_BRIGHT
    vec2 lm = clamp(vec2(vaUV2) / 240., 0., 1.);
    vec3 p = (gbufferModelViewInverse * view).xyz;
    illumination.rgb = forwardLight(p, lm);
#ifdef KV_PARTICLE
    illumination = particleTransport(p, illumination.rgb);
#endif
#endif
    gl_Position = sceneClip(projectionMatrix * view);
}
