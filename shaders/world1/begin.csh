#version 430 compatibility
#define KV_END
#include "/lib/void.glsl"
layout(local_size_x=8,local_size_y=8) in;
const ivec3 workGroups=ivec3(64,20,1);
layout(rgba16f) uniform writeonly image2D environmentImage;

void main() {
    ivec2 p=ivec2(gl_GlobalInvocationID.xy);
    if(frameCounter>1 && (p.y&3)!=(frameCounter&3)) return;
    vec2 res = imageSize(environmentImage);
    vec2 uv = (vec2(p)+vec2(-.5,.5))/(res-vec2(2.,0.));
    float phi = (uv.x-.5)*6.2831853;
    float a = (uv.y-.5)*3.14159265;
    vec3 dir = vec3(cos(phi)*cos(a),sin(a),sin(phi)*cos(a));
    imageStore(environmentImage,p,vec4(voidSky(dir,.015,false),1.));
}
