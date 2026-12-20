#ifndef KV_EMITTER_MATERIAL
#define KV_EMITTER_MATERIAL
#include "/lib/settings.glsl"
// Plants and fans have distinct sprites. Wall fans use the same art as fans.
const int firstMask=49, maskCount=14;
bool crystal(int id){return id>=49 && id<=52;}
bool coral(int id){return id>=53 && id<=62;}
float defaultMask(int id){
#ifdef KV_CORAL_GLOW
    if(coral(id)) return .14;
#endif
#ifdef KV_AMETHYST_GLOW
    if(crystal(id)) return vec4(.08,.10,.13,.17)[id-49];
#endif
    return 0.;
}
float nativeLevel(int id,float game){
    if(coral(id)) return 0.;
    if(crystal(id)) return float(id-48+(id>=51 ? 1 : 0));
    return clamp(game,0.,15.);
}
float maskLevel(int id){
    return crystal(id) ? float(id-41) : 9.;
}
#endif
