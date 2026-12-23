#ifndef KV_INTERFACE
#define KV_INTERFACE
// colortex5 is RGBA16 UNORM. The depth attachment belongs to the
// producer, so the material and its depth source must travel together.
const uint DISTANT_INTERFACE = 1u << 8u;
vec4 packInterface(vec2 normal, uint material, float sky, bool distant) {
    uint code = material | (distant ? DISTANT_INTERFACE : 0u);
    return vec4(normal, float(code) / 65535.0, sky);
}

struct InterfaceLayer {
    vec2 normal;
    int material;
    float sky;
};

#endif
