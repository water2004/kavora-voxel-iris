#ifndef KV_EMITTER_MATERIAL
#define KV_EMITTER_MATERIAL
#include "/lib/core/settings.glsl"
bool crystal(int id) {return id >= 49 && id <= 52; }
bool coral(int id) {return id >= 53 && id <= 62; }
float defaultMask(int id) {
#ifdef KV_CORAL_GLOW
    if (coral(id)) return 0.035;
#endif
#ifdef KV_AMETHYST_GLOW
    if (crystal(id)) return vec4(0.025, 0.032, 0.04, 0.05)[id-49];
#endif
    return 0.0;
}
float nativeLevel(int id, float game) {
    if (coral(id)) return 0.0;
    if (crystal(id)) return float(id-48+(id >= 51 ? 1 : 0));
    return clamp(game, 0.0, 15.0);
}
bool panelLight(int id) {
    return id == 42 || id == 44 || id == 63 || id == 47;
}
float maskLevel(int id) {
    return crystal(id) ? float(id-41) : 9.0;
}
#endif
