in vec2 tex,lm;
in vec4 tint;
#ifdef KV_ENTITY
#include "/lib/glint.glsl"
#endif
#ifdef KV_PARTICLE
in vec4 particleLight;
#endif
uniform sampler2D gtexture;
uniform float alphaTestRef;
uniform vec4 entityColor;
/* RENDERTARGETS: 8 */
layout(location=0) out vec4 layer;
void main(){
    vec4 c=tint;
#ifndef KV_UNTEXTURED
    c*=texture(gtexture,tex);
#endif
    if(c.a<max(.001,alphaTestRef)) discard;
#ifdef KV_ENTITY
    c.rgb=mix(c.rgb,entityColor.rgb,entityColor.a);
#endif
#ifdef KV_PARTICLE
    layer=vec4(c.rgb*c.rgb*particleLight.rgb,c.a*particleLight.a);
#elif defined(KV_GLINT)
    layer=vec4(c.rgb*tint.a,0.);
#elif defined(KV_BRIGHT)
    layer=vec4(c.rgb*c.rgb*1.45,c.a);
#else
    layer=vec4(c.rgb*c.rgb*(.13+.55*lm.y+lm.x),c.a);
#ifdef KV_ENTITY
    layer.rgb+=inlineGlint();
#endif
#endif
}
