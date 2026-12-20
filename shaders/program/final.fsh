#include "/lib/view.glsl"
#include "/lib/targets.glsl"
#include "/lib/film.glsl"
in vec2 uv;
uniform sampler2D colortex7;
layout(location=0) out vec4 color;
void main(){
    vec3 c=textureLod(colortex7,uv,0.).rgb;
    c=film(c*exp2(KV_EV));
    c=mix(vec3(luminance(c)),c,KV_SATURATION);
    color=vec4(pow(clamp(c,0.,1.),vec3(1./2.2)),1.);
}
