#include "/lib/cloud_bounds.glsl"
layout(local_size_x=8,local_size_y=8) in;
const ivec3 workGroups=ivec3(33,33,10);
uniform sampler3D thermals;
layout(rgba8) uniform writeonly image3D cloudOut;
const float CLOUD_BASE=96., CLOUD_EXTENT=3072., HEIGHT_SCALE=1.6;
float cloudHeight(float cell){return CLOUD_BASE+cell*(12.+.09375*cell);}

// Bake the Voxel convection templates at pack load. Two border columns
// make trilinear sampling periodic even with clamped Iris image samplers.
uint randomBits(uint x) {
    x^=x>>16;
    x*=0x7feb352du;
    x^=x>>15;
    x*=0x846ca68bu;
    return x^(x>>16);
}

vec4 random4(uint key) {
    return vec4((uvec4(key)>>uvec4(0,8,16,24))&255u)/255.;
}

// One globally deterministic placement per power-of-two cell, with
// independent seed streams for each family. The full horizontal diagonal
// plus centre jitter fits inside the explicitly visited 3 by 3 patch.
void bank(ivec2 b,int shift,int first,inout vec4 field[8]) {
    int period=1<<shift;
    ivec2 cell=b>>shift;
    vec2 point=vec2(b&(period-1))-.5*float(period);
    float bottom=cloudHeight((float(first)+.5)*HEIGHT_SCALE);
    float top=cloudHeight((float(first)+7.5)*HEIGHT_SCALE);
    int family=shift-9;
    if (family==0 && bottom>560.) return;
    if (family==1 && bottom>1500.) return;
    if (family==2 && bottom>2200.) return;
    // A single uniform scale in world space leaves overhangs, pockets
    // and shear from the fluid simulation intact. XZ rotation and an
    // optional reflection in the cross-wind direction add variation.
    const vec4 minScale=vec4(.81,.88,.86,.80);
    const vec4 maxScale=vec4(1.04,1.31,1.16,1.11);
    const vec4 minBase=vec4(151.,238.,264.,232.);
    const vec4 maxBase=vec4(238.,365.,392.,330.);
    const vec4 minMoist=vec4(.46,.14,.25,.44);
    const vec4 maxMoist=vec4(.84,.57,.78,.90);
    for (int j=-1;j<=1;j++) for (int i=-1;i<=1;i++) {
        ivec2 offset=ivec2(i,j);
        uvec2 id=uvec2((cell+offset)&((8192>>shift)-1));
        uint key=randomBits(id.x*0x9e3779b9u+id.y*0xb5297a4du+uint(shift)*193357u+158912u);
        vec4 a=random4(key);
        vec2 q=point-float(period)*(vec2(offset)+.73*(a.xy-.5));
        if (dot(q,q)>1.24*float(period*period)) continue;
        vec4 m=random4(randomBits(key^0x3c6ef372u));
        float base=mix(minBase[family],maxBase[family],m.x);
        int asset=family*8+int(randomBits(key^0xb3f661d9u)>>29);
        vec4 box=CLOUD_BOX[asset];
        float scale=mix(minScale[family],maxScale[family],a.w);
        scale=min(scale,(CLOUD_BASE+CLOUD_EXTENT-base-16.)/(box.z-box.w));
        box*=scale;
        float floorY=base-box.w;
        if (top<=floorY || bottom>=floorY+box.z) continue;
        float angle=.34906585+(m.y-.5)*(family==3 ? 1.31 : 4.73);
        vec2 axis=vec2(cos(angle),sin(angle));
        vec2 uv=mat2(axis.x,-axis.y,axis.y,axis.x)*q/box.xy;
        if (max(abs(uv.x),abs(uv.y))>=.5) continue;
        if (m.w<.5) uv.y=-uv.y;
        float threshold=mix(minMoist[family],maxMoist[family],a.z);
        vec3 tile=vec3(asset&3,(asset>>2)&3,asset>>4);
        float lod=0.;
        vec3 safe=vec3(4./96.,4./64.,4./96.);
        for (int s=0;s<8;s++) {
            float h=(cloudHeight((float(first+s)+.5)*HEIGHT_SCALE)-floorY)/box.z;
            if (h<=0. || h>=1.) continue;
            vec3 st=vec3(uv+.5,h);
            vec3 tc=(tile+clamp(st,safe,1.-safe))*vec3(.25,.25,.5);
            vec4 voxel=textureLod(thermals,tc,lod);
            float hull=voxel.r;
            if (hull<.002) continue;

            // Each atlas sample already stores P, P*W and P*K. Applying
            // the profile a second time here would remove fine shoulders.
            float rh=threshold+(family>1?.13:.08)*(h-.44);
            vec4 cloud=vec4(voxel.rgb,hull*rh);
            vec4 old=field[s];
            float joined=max(old.r,hull)+.19*min(old.r,hull)*(1.-max(old.r,hull));
            field[s]=(old*old.r+cloud*hull)*(joined/(old.r*old.r+hull*hull));
        }
    }
}
void main(){
    ivec3 p=ivec3(gl_GlobalInvocationID);
    if(any(greaterThanEqual(p.xy,imageSize(cloudOut).xy))) return;
    ivec2 block=(p.xy-1)*32+16;
    int first=p.z*8;
    vec4 field[8];
    for(int i=0;i<8;i++) field[i]=vec4(0.);
    bank(block,10,first,field);
    bank(block,11,first,field);
    bank(block,12,first,field);
    bank(block,9,first,field);
    for(int i=0;i<8;i++) imageStore(cloudOut,ivec3(p.xy,first+i),field[i]);
}
