#include "/lib/dimensions.glsl"
#include "/lib/lighting.glsl"
in vec2 uv;
uniform sampler2D colortex6,colortex4,colortex5,colortex8;
/* RENDERTARGETS: 7 */
layout(location=0) out vec4 result;
void main(){
    vec3 hdr=textureLod(colortex6,uv,0.).rgb;
    vec4 glass=textureLod(colortex4,uv,0.);
    vec4 front=textureLod(colortex5,uv,0.);
    vec4 overlay=textureLod(colortex8,uv,0.);
    vec3 p;
    bool surface=surfaceAt(uv,true,p);
    if(surface && front.z>0.) {
        vec3 n=octDecode(front.xy);
        vec3 ray=normalize(p);
        float F=.02+.98*pow(1.-saturate(-dot(ray,n)),5.);
        hdr=mix(hdr*mix(vec3(1.),glass.rgb,glass.a),skyAir(reflect(ray,n),sunDir(),rainStrength),F);
    }
    result=vec4(hdr*(1.-overlay.a)+overlay.rgb,surface?length(p):0.);
}
