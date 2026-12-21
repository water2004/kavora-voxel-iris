#include "/lib/light/daylight.glsl"
#include "/lib/screen_trace.glsl"
uniform vec3 heldBlockLightColor,heldBlockLightColor2;

vec3 movingVisibility(vec3 p,vec3 delta,vec3 d,float radius) {
    vec3 axis=abs(d.y)<.9 ? vec3(0.,1.,0.) : vec3(1.,0.,0.);
    vec3 a=normalize(cross(d,axis))*radius;
    vec3 b=cross(d,a);
    float angle=hash12(p.xz*19.3+p.y*7.1+float(frameCounter&63)*vec2(13.7,29.3))*6.2831853;
    vec3 tr=vec3(0.);
    for (int i=0;i<4;i++) {
        float phi=angle+float(i)*1.5707963;
        float r=sqrt((float(i)+.5)*.25);
        vec3 sampleDelta=delta+(cos(phi)*a+sin(phi)*b)*r;
        tr+=lampSegment(p,sampleDelta,ivec3(-1));
    }
    return tr*.25;
}

// Probes need one finite segment and an incident first moment. Primary
// surfaces integrate the source footprint and its specular lobe directly.
vec3 movingLight(vec3 p,vec3 n,bool probe,Highlight h,inout vec3 specular,inout vec3 first) {
    vec3 sum=vec3(0.);
    if (!hasMovingLights) return sum;
    for (int hand=0;hand<2;hand++) {
        int id=hand==0 ? heldItemId : heldItemId2;
        float level=opticalLevel(id,float(hand==0 ? heldBlockLightValue : heldBlockLightValue2))/15.;
        if (level<=0.) continue;
        // Iris exposes the two items and the eye transform. Use HeldLights'
        // resting pose when the animated item transform isn't available.
        vec3 forward=-gbufferModelViewInverse[2].xyz;
        vec3 side=gbufferModelViewInverse[0].xyz;
        vec3 rest=.28*forward+side*(hand==0 ? .32 : -.32)-vec3(0.,.32,0.);
        vec3 tint=hand==0 ? heldBlockLightColor : heldBlockLightColor2;
        vec4 power=vec4(id>0 ? lampFlux(id) : tint,.083);
        vec3 delta=eye+rest-p;
        float r2=dot(delta,delta);
        float intensity=lampIntensity(level,r2);
        if (intensity<=0.) continue;
        vec3 d=delta*inversesqrt(max(.000001,r2));
        float factor=probe ? .25 : dot(n,d);
        if (factor<=0.) continue;
        vec3 trans=probe ? lampSegment(p,delta,ivec3(-1)) : movingVisibility(p,delta,d,power.w);
        if(!probe && peak(trans)>.01)
            trans*=screenContactShadow(p-eye,n,d,min(sqrt(r2)-.18,.95));
        vec3 source=KV_HELD*power.rgb*intensity*trans;
        sum+=source*factor;
        if (probe) first+=d*(luminance(source)*factor);
        if (h.alpha2>0.) specular+=source*max(0.,dot(h.normal,d))*ggx(h,d,power.w*power.w/(r2+power.w*power.w));
    }
    return sum;
}
