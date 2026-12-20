#include "/lib/light/daylight.glsl"
#include "/lib/weather.glsl"
void main(){
    ivec3 q=gridInvocation();
    vec3 p=vec3(gridBase()+q)+.5-eye;
    vec3 tr=shadowAt(p,keyDir(),1)*cloudShadow(p);
    solarCells[gridIndex(q)]=packUnorm4x8(vec4(tr,0.));
}
