#include "/lib/view.glsl"
in vec2 uv;
uniform sampler2D colortex3,colortex7,colortex10;
/* RENDERTARGETS: 10 */
layout(location=0) out vec4 history;
vec3 decorrelate(vec3 v){return vec3(dot(v,vec3(.25,.5,.25)),.5*(v.r-v.b),.5*v.g-.25*(v.r+v.b));}
vec3 rgb(vec3 v){return v.x+vec3(v.y-v.z,v.z,-v.y-v.z);}
void main(){
    ivec2 pixel=ivec2(gl_FragCoord.xy);
    vec4 now=texelFetch(colortex7,pixel,0);
    history=now;
#ifdef KV_TAA
    vec3 delta=cameraPosition-previousCameraPosition;
    if(frameCounter<2 || dot(delta,delta)>144.) return;
    bool sky=now.a==0.;
    vec3 ray=worldRay(uv);
    vec3 previous=sky?ray:ray*now.a+delta;
    vec4 q=gbufferPreviousProjection*gbufferPreviousModelView*vec4(previous,sky?0.:1.);
    if(q.w<=0.) return;
    vec2 before=.5+.5*q.xy/q.w+jitter(frameCounter-1)*pixelSize();
    uint id=uint(round(texelFetch(colortex3,pixel,0).z*255.));
    if(id==32u) before=uv+(jitter(frameCounter-1)-jitter(frameCounter))*pixelSize();
    if(any(greaterThan(abs(before-.5),vec2(.5)))) return;
    vec4 old=textureLod(colortex10,before,0.);
    if(any(isnan(old)) || any(isinf(old))) return;
    if(sky!=(old.a==0.)) return;
    float weight=sky?.62:.86;
    if(!sky) weight*=1.-smoothstep(.04,.18,abs(length(previous)-old.a)/max(1.,now.a));
    if(id==32u || id==16u) weight=min(.46,weight);
    vec3 lo=decorrelate(now.rgb),hi=lo;
    ivec2 edge=textureSize(colortex7,0)-1;
    for(int y=-1;y<=1;y++) for(int x=-1;x<=1;x++){
        vec3 c=decorrelate(texelFetch(colortex7,clamp(pixel+ivec2(x,y),ivec2(0),edge),0).rgb);
        lo=min(lo,c);
        hi=max(hi,c);
    }
    vec3 margin=(hi-lo)*.09+.00035;
    vec3 clipped=rgb(clamp(decorrelate(old.rgb),lo-margin,hi+margin));
    float f=weight*(1.+luminance(now.rgb));
    history.rgb=mix(now.rgb,max(vec3(0.),clipped),f/(f+(1.-weight)*(1.+luminance(clipped))));
#endif
}
