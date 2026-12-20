#include "/lib/dimensions.glsl"
#include "/lib/lighting.glsl"
#include "/lib/clouds.glsl"
in vec2 uv;
/* RENDERTARGETS: 9 */
layout(location=0) out vec4 layer;
void main(){
    vec3 p;
    float limit=surfaceAt(uv,false,p)?length(p):1e6;
    layer=cloudRay(cameraPosition,worldRay(uv),limit,KV_CLOUD_STEPS);
}
