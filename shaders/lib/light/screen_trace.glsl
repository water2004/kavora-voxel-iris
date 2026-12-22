#ifndef KV_SCREEN_TRACE
#define KV_SCREEN_TRACE
#include "/lib/core/view.glsl"

// Short-range screen-space contact shadow along a local light ray using depthtex1.
// Catches sub-voxel geometry (grass blades, flowers, fences, modded shapes)
// uniformly for all local lights without per-block special cases.
float screenContactShadow(vec3 worldP, vec3 n, vec3 dir, float maxDist) {
#ifdef KV_CONTACT_SHADOW
#ifdef KV_DIMENSIONS
    float camDist = length(worldP);
    float fade = 1.0-smoothstep(18.0, 28.0, camDist);
    if (fade <= 0.0 || maxDist <= 0.06) return 1.0;

    vec3 vPos = (gbufferModelView*vec4(worldP, 1.0)).xyz;
    vec3 vDir = mat3(gbufferModelView)*dir;
    vec3 vNorm = mat3(gbufferModelView)*n;
    vec3 origin = vPos+vNorm*(0.004+0.001*camDist);

    const int STEPS = 10;
    float j = hash12(gl_FragCoord.xy+float(frameCounter&63)*vec2(17.13, 31.71));
    vec2 cj = currentJitter();
    float pz = gbufferProjectionInverse[2].z, p3z = gbufferProjectionInverse[3].z;
    float pw = gbufferProjectionInverse[2].w, p3w = gbufferProjectionInverse[3].w;

    for (int i = 0; i<STEPS; i++) {
        float t = (float(i)+0.25+0.75*j)/float(STEPS);
        float dist = mix(t, t*t, 0.45)*maxDist;
        vec3 sampleView = origin+vDir*dist;
        if (sampleView.z >= -0.05) break;
        vec4 clip = gbufferProjection*vec4(sampleView, 1.0);
        vec2 tc = clip.xy/max(clip.w, 1e-5)*0.5+0.5+cj;
        if (any(lessThan(tc, vec2(0.0))) || any(greaterThan(tc, vec2(1.0)))) break;
        float z = textureLod(depthtex1, sceneUV(tc), 0.0).r;
        if (z >= 1.0 || z<0.56) continue;
        float ndcZ = z*2.0-1.0;
        float hitZ = (pz*ndcZ+p3z)/(pw*ndcZ+p3w);
        float diff = hitZ-sampleView.z;
        float thickness = 0.09+0.06*dist+0.01*camDist;
        if (diff>0.006 && diff<thickness) {
            float edge = 1.0-smoothstep(0.7, 1.0, t);
            return 1.0-fade*edge;
        }
    }
#endif
#endif
    return 1.0;
}
#endif
