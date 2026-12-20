#version 430 compatibility
#define KV_OVERWORLD
#include "/lib/light/scene.glsl"
#include "/lib/rain_field.glsl"
layout(local_size_x=6,local_size_y=6) in;
const ivec3 workGroups=ivec3(20,20,1);
vec4 weatherNoise(ivec2 xz,uint i) {
    uint key = uint(xz.x)*0x9e3779b9u ^ uint(xz.y)*0x52c155d9u ^ i*0x85ebca6bu;
    uvec4 n = key ^ uvec4(0x1b873593u,0xc2b2ae35u,0x299f31d0u,0x24a19947u);
    n = (n^(n>>16u))*0x7feb352du;
    n = (n^(n>>15u))*0x846ca68bu;
    return vec4(n^(n>>16u))*exp2(-32.);
}

const vec2 RAIN_WIND = vec2(1.25,.5);

// One signed sum in each radix-65536 digit. Add signed x before casting
// to uint, and subtract the recovered low digit before unpacking y.
uint slopePair(vec2 slope,float scale) {
    ivec2 n = ivec2(round(slope*scale));
    return (uint(n.y)<<16u)+uint(n.x);
}

void ripple(vec2 point,float age,float energy) {
    // Short dispersive wave packet. Phase and group velocities are
    // distinct. Differentiate the moving envelope for optical motion.
    float t = clamp(age/.65,0.,1.);
    float w = clamp(age/.072,0.,1.);
    float attack = w*w*(3.-2.*w);
    float tail = (1.-t)*(1.-t);
    float a = energy*attack*tail;
    float da = energy*(6.*w*(1.-w)*tail/.072-2.*attack*(1.-t)/.65);
    float front = .027+age*.23;
    vec2 center = (point-floor(eye.xz))*32.+256.;
    ivec2 low = max(ivec2(0),ivec2(floor(center-32.*(front+.095))));
    ivec2 high = min(ivec2(511),ivec2(ceil(center+32.*(front+.095))));
    for (int j=low.y;j<=high.y;j++) for (int i=low.x;i<=high.x;i++) {
        vec2 delta = (vec2(i,j)+.5-center)/32.;
        float r = length(delta);
        float x = r-front;
        if (abs(x)>.095) continue;
        float envelope = exp(-600.*x*x);
        float phase = r*54.-age*23.3;
        float s = sin(phase);
        vec2 radial = envelope*delta/max(.018,r);
        vec2 slope = radial*(a*s);
        vec2 velocity = radial*((da+276.*x*a)*s-23.3*a*cos(phase));
        atomicAdd(slopes[slopeIndex(ivec2(i,j))],slopePair(slope,16384.));
        atomicAdd(slopes[slopeIndex(ivec2(i,j+512))],slopePair(velocity,1024.));
    }
}



void impact(ivec2 cell,vec3 base,float clock,float speed,vec4 seed) {
    // During the .65 s shown after impact, both wind components move
    // less than one metre. Invert each candidate's height independently.
    for (int i=0;i<4;i++) {
        ivec2 column = cell-ivec2(i&1,i>>1);
        int top=topAt(column);
        float dt = clock-(base.y-float(top))/speed;
        if (top<0 || dt<0. || dt>.67) continue;
        ivec3 ground = ivec3(column.x,top-1,column.y);
        uvec2 block = worldLoad(ground);
        bool water = worldKind(block)==3u;
        if (!water && (worldKind(block)!=2u || worldEmission(block)>0.)) continue;
        float when = (base.y-float(top)+(water ? 1./9. : 0.))/speed;
        float age = clock-when;
        if (age<0. || age>=.65) continue;
        vec3 p = base+when*vec3(RAIN_WIND.x,-speed,RAIN_WIND.y);
        if (any(notEqual(ivec2(floor(p.xz)),column))) continue;
        if(seed.w>.25 && length(p-eye)<8.)
            ripple(p.xz,age,rainStrength*mix(.04,.083,seed.w));
    }
}
void main(){
    if(rainStrength<=0. || KV_RIPPLES<=0.) return;
    const int rainRadius=8;
    const vec2 wind=RAIN_WIND;
    int cycle=int(floor(frameTimeCounter/64.));
    float clock=mod(frameTimeCounter,64.);
    vec2 frame = eye.xz-wind*clock;
    ivec2 offset = ivec2(gl_WorkGroupID.xy)-rainRadius-2;
    ivec2 patchBase = ivec2(floor(frame))+offset;
    ivec2 site = (viewOrigin.xz+patchBase-cycle*ivec2(80,32))&65535;
    uint lane = gl_LocalInvocationIndex;
    vec4 seed = weatherNoise(site,lane);
    vec2 launch = vec2(patchBase)+seed.xy;
    vec2 xz = launch+wind*clock-eye.xz;

    ivec2 cell=ivec2(floor(eye.xz+xz));
    float speed=(19.+floor(seed.w*11.))*.5;
    float first=32.*seed.z-float(viewOrigin.y&31);
    float base=first-32.*floor((first-speed*clock-eye.y+16.)/32.);
    impact(cell,vec3(launch.x,base,launch.y),clock,speed,seed);
}
