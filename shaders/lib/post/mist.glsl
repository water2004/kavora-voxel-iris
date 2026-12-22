#include "/lib/post/fog.glsl"
#ifdef KV_OVERWORLD
#include "/lib/cloud/source.glsl"
#endif
// Integrate the first camera segment once. Reflections and refraction use
// unattenuated scene radiance and integrate their own paths.
vec3 cameraMedium(vec3 hdr, vec3 d, float reach, bool surface, float surfaceSky) {
    if (isEyeInWater == 2) return mix(hdr, vec3(0.95, 0.097, 0.017), 1.0-exp(-2.8*reach));
    if (isEyeInWater == 3) return mix(hdr, vec3(0.51, 0.64, 0.82), 1.0-exp(-0.48*reach));
    vec4 mist = fogAt(uv, reach);
    if (isEyeInWater == 1) return mist.rgb+hdr*exp(-waterAttenuation(viewerClimate())*reach);
#ifdef KV_OVERWORLD
    // Cloud and sky already carry their own distance-dependent airlight.
    // Suppress outdoor aerial perspective & solar Mie halo inside closed caves.
    float aerialOpen = smoothstep(0.02, 0.5, 0.5*(float(eyeBrightnessSmooth.y)/240.0+surfaceSky));
    if (surface && aerialOpen>0.0)
        hdr = mix(hdr, beyondFroxels(airPerspective(hdr, d, reach), d, reach, cameraPosition.y, false), aerialOpen);
#endif
    return mist.rgb+mist.a*hdr;
}
