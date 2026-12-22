in vec2 tex;
in vec4 tint;
#ifdef KV_ENTITY
#include "/lib/surface/glint.glsl"
#endif
in vec4 illumination;
uniform sampler2D gtexture;
uniform float alphaTestRef;
uniform vec4 entityColor;
/* RENDERTARGETS: 8 */
layout(location = 0) out vec4 layer;
void main() {
    vec4 c = tint;
#ifndef KV_UNTEXTURED
    c *= texture(gtexture, tex);
#endif
    if (c.a<max(0.001, alphaTestRef)) discard;
#ifdef KV_ENTITY
    c.rgb = mix(c.rgb, entityColor.rgb, entityColor.a);
#endif
#ifdef KV_GLINT
    layer = vec4(c.rgb*tint.a, 0.0);
#elif defined(KV_BRIGHT)
    layer = vec4(c.rgb*c.rgb*1.45, c.a);
#else
    layer = vec4(c.rgb*c.rgb*illumination.rgb, c.a*illumination.a);
#ifdef KV_ENTITY
    layer.rgb += inlineGlint();
#endif
#endif
}
