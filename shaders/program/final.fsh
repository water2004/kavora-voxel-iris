#include "/lib/view.glsl"
#include "/lib/targets.glsl"
#include "/lib/film.glsl"
in vec2 uv;
uniform sampler2D colortex10,colortex12;
layout(location=0) out vec4 color;
void main(){
    vec3 c=textureLod(colortex10,uv,0.).rgb;
#if KV_DEBUG == 0
    c+=KV_BLOOM*textureLod(colortex12,uv,0.).rgb;
    float outside=saturate(float(eyeBrightnessSmooth.y)/240.);
    float ev=-.44;
#ifdef KV_OVERWORLD
    float day=smoothstep(-.12,.48,sunDir().y);
    ev=mix(-.65,-1.53,day)*outside-.27*(1.-outside);
    float dusk=1.-smoothstep(.01,.31,abs(sunDir().y));
    c*=mix(vec3(.89,.97,1.12),vec3(1.07,1.,.93),day)+vec3(.22,-.035,-.14)*dusk*outside;
#endif
    c=film(c*exp2(ev+KV_EV+2.*nightVision));
    c=clamp((c-.21)*1.095+.21,0.,1.);
    c=mix(vec3(luminance(c)),c,KV_SATURATION*1.09);
#endif
    color=vec4(pow(clamp(c,0.,1.),vec3(1./2.2)),1.);
}
