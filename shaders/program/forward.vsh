#include "/lib/view.glsl"
#ifdef KV_PARTICLE
#include "/lib/light/daylight.glsl"
#include "/lib/light/water_exit.glsl"
out vec4 particleLight;

// Particles are blended over a background that already includes water fog.
// Reduce their coverage with distance so that they do not erase that fog.
vec4 particleTransport(vec3 p,vec2 lightmap){
    vec3 incident=vec3(.13+.55*lightmap.y+lightmap.x);
    bool eyeWet=isEyeInWater==1;
    if(!eyeWet && p.y>=0.) return vec4(incident,1.);
    float range=max(.0001,length(p));
    // Trace from the wet side to the first interface.
    vec3 tint;
    float crossing=eyeWet ? beamLength(eye,p/range,range,tint)
                          : beamLength(cellSpace(p),-p/range,range,tint);
    if(!eyeWet && crossing<0.) return vec4(incident,1.);
    float path=crossing<0.?range:min(crossing,range);
    bool particleWet=!eyeWet || crossing<0.;
    vec3 tr=exp(-waterAttenuation(viewerClimate())*path);
    float opacity=1.;
    if(particleWet){
        vec3 local=lampEstimate(ivec3(floor(cellSpace(p))));
        incident=.35*skyIrradiance()*lightmap.y+KV_LAMPS*local+vec3(lightmap.x*lightmap.x);
        // Match the near fade of suspended matter. Keep the surface
        // continuous for splashes as the submerged segment shrinks.
        opacity=mix(1.,smoothstep(.28,.92,range)*.25,smoothstep(0.,.28,path));
    }
    float coverage=peak(tr);
    return vec4(incident*tr/max(coverage,.0001),coverage*opacity);
}
#endif
out vec2 tex,lm;
out vec4 tint;
void main(){
    tex=(gl_TextureMatrix[0]*gl_MultiTexCoord0).xy;
    lm=clamp((gl_TextureMatrix[1]*gl_MultiTexCoord1).xy,0.,1.);
    tint=gl_Color;
#ifdef KV_PARTICLE
    particleLight=particleTransport((gbufferModelViewInverse*(gl_ModelViewMatrix*gl_Vertex)).xyz,lm);
#endif
    gl_Position=ftransform();
    gl_Position.xy+=2.*currentJitter()*gl_Position.w;
}
