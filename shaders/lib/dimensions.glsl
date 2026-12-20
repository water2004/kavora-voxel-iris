#ifndef KV_DIMENSIONS
#define KV_DIMENSIONS
#include "/lib/view.glsl"
#ifdef VOXY
uniform sampler2D vxDepthTexOpaque, vxDepthTexTrans;
uniform mat4 vxViewProjInv;
#endif
uniform sampler2D depthtex0,depthtex1;
bool surfaceAt(vec2 coord, bool front, out vec3 point){
    float z=front?textureLod(depthtex0,coord,0.).r:textureLod(depthtex1,coord,0.).r;
    if(z<1.){
        point=playerPoint(coord,z);
        return true;
    }
#ifdef VOXY
    z=front?textureLod(vxDepthTexTrans,coord,0.).r:textureLod(vxDepthTexOpaque,coord,0.).r;
    if(z<1. && z>0.) {
        point=projectPoint(vxViewProjInv,vec3(coord-currentJitter(),z)*2.-1.);
        return true;
    }
#endif
    point=vec3(0.);
    return false;
}
#endif
