#ifndef KV_CLIMATE
#define KV_CLIMATE
uniform float kvMarsh, kvDust, kvFrost, kvSea;
vec4 viewerClimate() {
#ifdef KV_OVERWORLD
    return KV_BIOMES*vec4(kvMarsh, kvDust, kvFrost, kvSea);
#else
    return vec4(0.0);
#endif
}
// Spectral balance of the diffuse sky. Direct, emissive and local lights
// retain their own colour. Bright ground increases the return over snow.
vec3 skyReturn(vec4 c) {
    return vec3(1.0)+c.x*vec3(-0.17, 0.055, -0.09)+c.y*vec3(0.21, 0.065, -0.13)
        +c.z*vec3(0.08, 0.235, 0.37)+c.w*vec3(-0.095, 0.05, 0.12);
}

vec3 hazeTint(vec4 c) {
    return vec3(1.0)+c.x*vec3(-0.12, 0.035, -0.045)+c.y*vec3(0.21, 0.01, -0.22)
        +c.z*vec3(-0.045, 0.025, 0.095)+c.w*vec3(-0.12, 0.04, 0.105);
}

// Extinction at sea level in inverse blocks. The analytic continuation
// and the participating medium share the same background aerosol.
float hazeDensity(vec4 c, float rain) {
    return (0.00072+dot(c, vec4(0.00076, 0.00048, 0.00025, 0.00054)))
        +0.0035*rain*(1.0-0.85*c.y+0.24*c.z);
}

// Relative dissolved matter and suspended sediment. Vary in-scattering
// independently of absorption so deep swamp water does not turn neon.
vec3 waterAttenuation(vec4 c) {
    return (vec3(0.153, 0.071, 0.047)+vec3(0.028, 0.026, 0.128)*c.x*c.x
          +vec3(0.049, 0.032, 0.054)*c.y-vec3(0.037, 0.022, 0.014)*c.z
          -vec3(0.012, 0.021, 0.012)*c.w)*KV_WATER_DENSITY;
}
float waterParticles(vec4 c) {
    return 0.0119*KV_WATER_DENSITY*(1.0+dot(c, vec4(0.86, 0.57, -0.35, -0.18)));
}
#endif
