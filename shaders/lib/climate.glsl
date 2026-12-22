#ifndef KV_CLIMATE
#define KV_CLIMATE
uniform float kvMarsh, kvDust, kvFrost, kvSea;
vec4 viewerClimate() {
#ifdef KV_OVERWORLD
    return KV_BIOMES*vec4(kvMarsh, kvDust, kvFrost, kvSea);
#else
    return vec4(0.);
#endif
}
// Spectral balance of the diffuse sky. Direct, emissive and local lights
// retain their own colour. Bright ground increases the return over snow.
vec3 skyReturn(vec4 c) {
    return vec3(1.)+c.x*vec3(-.17, .055, -.09)+c.y*vec3(.21, .065, -.13)
        +c.z*vec3(.08, .235, .37)+c.w*vec3(-.095, .05, .12);
}

vec3 hazeTint(vec4 c) {
    return vec3(1.)+c.x*vec3(-.12, .035, -.045)+c.y*vec3(.21, .01, -.22)
        +c.z*vec3(-.045, .025, .095)+c.w*vec3(-.12, .04, .105);
}

// Extinction at sea level in inverse blocks. The analytic continuation
// and the participating medium share the same background aerosol.
float hazeDensity(vec4 c, float rain) {
    return (.00072+dot(c, vec4(.00076, .00048, .00025, .00054)))
        +.0035*rain*(1.-.85*c.y+.24*c.z);
}

// Relative dissolved matter and suspended sediment. Vary in-scattering
// independently of absorption so deep swamp water does not turn neon.
vec3 waterAttenuation(vec4 c) {
    return (vec3(.153, .071, .047)+vec3(.028, .026, .128)*c.x*c.x
          +vec3(.049, .032, .054)*c.y-vec3(.037, .022, .014)*c.z
          -vec3(.012, .021, .012)*c.w)*KV_WATER_DENSITY;
}
float waterParticles(vec4 c) {
    return .0119*KV_WATER_DENSITY*(1.+dot(c, vec4(.86, .57, -.35, -.18)));
}
#endif
