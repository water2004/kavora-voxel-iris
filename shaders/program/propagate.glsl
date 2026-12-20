#include "/lib/cell.glsl"
#include "/lib/storage.glsl"
layout(local_size_x=8,local_size_y=4,local_size_z=4) in;
const ivec3 workGroups=ivec3(16,16,32);
uniform usampler3D voxelScene;
#ifdef KV_INJECT
uniform sampler3D voxelLight;
layout(std430,binding=7) writeonly buffer VoxelStep { uvec2 scatter[]; };
#else
layout(std430,binding=7) readonly buffer VoxelStep { uvec2 scatter[]; };
layout(rgba16f) uniform writeonly image3D fluxOut;
#endif
const ivec3 steps[6]=ivec3[6](ivec3(1,0,0),ivec3(-1,0,0),ivec3(0,1,0),ivec3(0,-1,0),ivec3(0,0,1),ivec3(0,0,-1));
void main(){
    ivec3 p=ivec3(gl_GlobalInvocationID);
    ivec3 size=textureSize(voxelScene,0);
    if(!resident(p,size)) return;
    uint block=texelFetch(voxelScene,p,0).r;
    vec3 tr=transmission(block);
    vec3 sum=vec3(0.), maximum=vec3(0.);
    float sky=0.;
    if(any(greaterThan(tr,vec3(.0)))) {
        ivec3 old=p;
#ifdef KV_INJECT
        old+=ivec3(floor(cameraPosition)-floor(previousCameraPosition));
#endif
        for (int i=0;i<6;i++) {
            ivec3 q=old+steps[i];
            if(!resident(q,size)) continue;
#ifdef KV_INJECT
            if(frameCounter<2) continue;
            vec4 c=texelFetch(voxelLight,q,0);
#else
            vec4 c=loadHalf4(scatter[flatten(q,size.xy)]);
#endif
            sum+=c.rgb;
            maximum=max(maximum,c.rgb);
            sky+=c.a;
        }
    }
    vec3 spread=mix(sum/6.,maximum,.74)*tr*.72;
    float level=cellGlow(block);
    vec3 source=lampTint(cellId(block))*lampIntensity(level,0.)*.15;
    vec4 outFlux=vec4(max(source,spread),mix(sky*.151,1.,float(p.y==size.y-1))*tr.g);
#ifdef KV_INJECT
    scatter[flatten(p,size.xy)]=storeHalf4(outFlux);
#else
    imageStore(fluxOut,p,outFlux);
#endif
}
