#include "/lib/light/daylight.glsl"
#include "/lib/sky/rain_field.glsl"
#include "/lib/sky/weather_pixels.glsl"
uniform sampler2D depthtex0;
layout(local_size_x=8,local_size_y=8) in;
const ivec3 workGroups=ivec3(37,37,1);

vec4 weatherNoise(ivec2 xz,uint i) {
    uint key = uint(xz.x)*0x9e3779b9u ^ uint(xz.y)*0x52c155d9u ^ i*0x85ebca6bu;
    uvec4 n = key ^ uvec4(0x1b873593u,0xc2b2ae35u,0x299f31d0u,0x24a19947u);
    n = (n^(n>>16u))*0x7feb352du;
    n = (n^(n>>15u))*0x846ca68bu;
    return vec4(n^(n>>16u))*exp2(-32.0);
}

void cover(ivec2 p,float z,uint rgb,float alpha) {
    if (alpha<0.002 || any(greaterThanEqual(uvec2(p),uvec2(displaySize())))) return;
    ivec2 scenePixel=ivec2((vec2(p)+0.5)*sceneScale());
    if (texelFetch(depthtex0,scenePixel,0).r<=z*0.5+0.5) return;
    atomicMax(weatherPixels[p.y*int(viewWidth)+p.x],rgb | (uint(round(saturate(alpha)*255.0))<<24u));
}

void streak(vec2 a,vec2 b,float z,uint rgb,float opacity) {
    vec2 d = b-a;
    bool swap = abs(d.x)>abs(d.y);
    vec2 u = swap ? a.yx : a;
    vec2 v = swap ? b.yx : b;
    if (v.y<u.y) { vec2 tmp=u; u=v; v=tmp; }
    float slope = (v.x-u.x)/max(0.001,v.y-u.y);
    int lo = int(floor(u.y)), hi = min(lo+92,int(ceil(v.y)));
    for (int y=lo;y<hi;y++) {
        float x = u.x+slope*(float(y)+0.5-u.y)-0.5;
        float edge = saturate(min(v.y-float(y),float(y+1)-u.y));
        ivec2 p = ivec2(floor(x),y);
        cover(swap ? p.yx : p,z,rgb,opacity*edge*(1.0-fract(x)));
        p.x++;
        cover(swap ? p.yx : p,z,rgb,opacity*edge*fract(x));
    }
}

void flake(vec2 center,float r,float z,uint rgb,float opacity) {
    int extent = int(ceil(r));
    for (int y=-extent;y<=extent;y++) for (int x=-extent;x<=extent;x++) {
        ivec2 p = ivec2(floor(center))+ivec2(x,y);
        float falloff = saturate(r+0.5-length(vec2(p)+0.5-center));
        cover(p,z,rgb,opacity*falloff);
    }
}


// A 16 m square scrolls in whole metres. Rebuild from the current time
// rather than advecting an image. An impact keeps its original world point.

const vec2 RAIN_WIND = vec2(1.25,0.5);

// One signed sum in each radix-65536 digit. Add signed x before casting
// to uint, and subtract the recovered low digit before unpacking y.
uint slopePair(vec2 slope,float scale) {
    ivec2 n = ivec2(round(slope*scale));
    return (uint(n.y)<<16u)+uint(n.x);
}

void ripple(vec2 point,float age,float energy) {
    // Short dispersive wave packet. Phase and group velocities are
    // distinct. Differentiate the moving envelope for optical motion.
    float t = clamp(age/0.65,0.0,1.0);
    float w = clamp(age/0.072,0.0,1.0);
    float attack = w*w*(3.0-2.0*w);
    float tail = (1.0-t)*(1.0-t);
    float a = energy*attack*tail;
    float da = energy*(6.0*w*(1.0-w)*tail/0.072-2.0*attack*(1.0-t)/0.65);
    float front = 0.027+age*0.23;
    vec2 center = (point-floor(eyePoint().xz))*32.0+256.0;
    ivec2 low = max(ivec2(0),ivec2(floor(center-32.0*(front+0.095))));
    ivec2 high = min(ivec2(511),ivec2(ceil(center+32.0*(front+0.095))));
    for (int j=low.y;j<=high.y;j++) for (int i=low.x;i<=high.x;i++) {
        vec2 delta = (vec2(i,j)+0.5-center)/32.0;
        float r = length(delta);
        float x = r-front;
        if (abs(x)>0.095) continue;
        float envelope = exp(-600.0*x*x);
        float phase = r*54.0-age*23.3;
        float s = sin(phase);
        vec2 radial = envelope*delta/max(0.018,r);
        vec2 slope = radial*(a*s);
        vec2 velocity = radial*((da+276.0*x*a)*s-23.3*a*cos(phase));
        atomicAdd(slopes[slopeIndex(ivec2(i,j))],slopePair(slope,16384.0));
        atomicAdd(slopes[slopeIndex(ivec2(i,j+512))],slopePair(velocity,1024.0));
    }
}

vec3 dropLight(ivec3 q,bool snow) {
    vec3 sky = skyIrradiance()+0.23*atmosphericBeam();
    vec3 lamps = lampEstimate(q);
    return sky*(snow ? 1.4 : 2.7)+lamps*(snow ? 0.88 : 0.65);
}

void splash(vec3 p,float age,ivec3 ground,vec4 seed) {
    float radius = float(columnRadius);
    float d = length(p-eyePoint());
    float fade = (1.0-smoothstep(0.67*radius,radius,d))*rainStrength;
    if (fade<=0.001) return;
    if (KV_RIPPLES>0.0 && seed.w>0.25 && d<8.0)
        ripple(p.xz,age,fade*mix(0.04,0.083,seed.w));
    if (KV_SPLASHES==0.0 || age>0.234 || d>7.0) return;
    float h = age*(1.15-4.905*age);
    vec2 side = vec2(cos(6.283*seed.z),sin(6.283*seed.z))*0.52*age;
    vec3 q = p-eyePoint()+vec3(side.x,h+0.012,side.y);
    vec4 clip = (gbufferProjection * gbufferModelView)*vec4(q,1.0);
    if (clip.w<0.3 || any(greaterThan(abs(clip.xy),vec2(1.06*clip.w)))) return;
    vec3 source = 1.58*dropLight(ground+ivec3(0,1,0),false);
    uint rgb = packUnorm4x8(vec4(sqrt(max(vec3(0.0),source*0.25)),0.0));
    float alpha = fade*0.39*(1.0-smoothstep(0.094,0.234,age));
    float size = clamp(0.003*viewHeight/clip.w,0.51,1.4);
    flake((clip.xy/clip.w*0.5+0.5)*displaySize(),size,clip.z/clip.w,rgb,alpha);
}

// Follow the trajectory back across the two most recent column edges.
// Reject contacts in the lee of a raised bank. This test must be based
// on the event, not on how far the wind has advanced since it happened.
bool intercepted(vec3 p,ivec2 column,int height,float speed) {
    vec2 edge = fract(p.xz)/RAIN_WIND;
    for (int i=0;i<2;i++) {
        int k = edge.x<edge.y ? 0 : 1;
        float rise = speed*edge[k];
        column[k]--;
        int h = precipitationAt(column).x;
        if (h>height && float(h)>p.y+rise) return true;
        edge[k] += 1.0/RAIN_WIND[k];
    }
    return false;
}

void impact(ivec2 cell,vec3 base,float clock,float speed,vec4 seed,uint lane) {
    if (lane>=36u) return;
    // During the .65 s shown after impact, both wind components move
    // less than one metre. Invert each candidate's height independently.
    for (int i=0;i<4;i++) {
        ivec2 column = cell-ivec2(i&1,i>>1);
        ivec2 hit = precipitationAt(column);
        float dt = clock-(base.y-float(hit.x))/speed;
        if (hit.y!=1 || dt<0.0 || dt>0.67) continue;
        ivec3 ground = ivec3(column.x,hit.x-1,column.y);
        uvec2 block = worldLoad(ground);
        bool water = worldKind(block)==3u;
        if (!water && (worldKind(block)!=2u || worldEmission(block)>0.0)) continue;
        float when = (base.y-float(hit.x)+(water ? 1.0/9.0 : 0.0))/speed;
        float age = clock-when;
        if (age<0.0 || age>=0.65) continue;
        vec3 p = base+when*vec3(RAIN_WIND.x,-speed,RAIN_WIND.y);
        if (any(notEqual(ivec2(floor(p.xz)),column))) continue;
        if (!intercepted(p,column,hit.x,speed)) splash(p,age,ground,seed);
    }
}

void main() {
    if (rainStrength<=0.0) return;
    int rain_radius = int(columnRadius);
    if (rain_radius==0 || any(greaterThanEqual(gl_WorkGroupID.xy,uvec2(2*rain_radius+5)))) return;
    const vec2 wind = RAIN_WIND;
    // All speeds are half-integers and wrap after 64 s in a 32 m slab.
    // Preserve fractional travel late in a game and at large world x/z.
    int cycle = int(floor(frameTimeCounter/64.0));
    float clock = mod(frameTimeCounter,64.0);
    vec2 frame = eyePoint().xz-wind*clock;
    ivec2 offset = ivec2(gl_WorkGroupID.xy)-rain_radius-2;
    ivec2 patchBase = ivec2(floor(frame))+offset;
    ivec2 site = (cellOrigin().xz+patchBase-cycle*ivec2(80,32))&65535;
    uint lane = gl_LocalInvocationIndex;
    vec4 seed = weatherNoise(site,lane);
    vec2 launch = vec2(patchBase)+seed.xy;
    vec2 xz = launch+wind*clock-eyePoint().xz;
    ivec2 cell = ivec2(floor(eyePoint().xz+xz));
    ivec2 column=precipitationAt(cell);
    uint kind=uint(column.y);
    if (kind==0u) return;
    bool snow = kind==2u;
    if (snow && lane>=32u) return;
    float speed = (snow ? 1.0+floor(seed.w*3.0) : 19.0+floor(seed.w*11.0))*0.5;
    float first = 32.0*seed.z-float(cellOrigin().y&31);
    float base = first-32.0*floor((first-speed*clock-eyePoint().y+16.0)/32.0);
    float y = base-speed*clock-eyePoint().y;
    float top = float(column.x);
    vec3 start = vec3(xz.x,y,xz.y);
    if (!snow && (KV_SPLASHES!=0.0 || KV_RIPPLES>0.0)) impact(cell,vec3(launch.x,base,launch.y),clock,speed,seed,lane);
    if (eyePoint().y+y<top) return;
    float dist = length(start);
    float radius = float(columnRadius);
    if (dist>=radius || dist<0.42) return;
    vec4 clip = (gbufferProjection * gbufferModelView)*vec4(start,1.0);
    if (clip.w<0.20 || any(greaterThan(abs(clip.xy),vec2(1.18*clip.w)))) return;
    vec2 a = (clip.xy/clip.w*0.5+0.5)*displaySize();
    vec3 end = start+vec3(wind.x,-speed,wind.y)*min(0.012,(eyePoint().y+y-top)/speed);
    vec4 last = (gbufferProjection * gbufferModelView)*vec4(end,1.0);
    if (last.w<=0.12) return;
    vec2 b = (last.xy/last.w*0.5+0.5)*displaySize();
    float fade = smoothstep(0.42,1.5,dist)*(1.0-smoothstep(0.66*radius,radius,dist));
    float pixel = 0.5*viewHeight/(clip.w*length(gbufferProjectionInverse[1].xyz));
    ivec3 q = ivec3(floor(eyePoint()+start));
    vec3 source = dropLight(q,snow);
    uint rgb = packUnorm4x8(vec4(sqrt(max(vec3(0.0),source*0.25)),0.0));
    float weight = rainStrength*fade*(snow ? KV_SNOW_OPACITY : KV_RAIN_OPACITY);
    if (snow) flake(a,clamp(pixel*0.012,0.55,4.0),clip.z/clip.w,rgb,0.7*weight);
    else streak(a,b,clip.z/clip.w,rgb,weight*min(0.54,pixel*(0.00056+0.00065*seed.w)));
}
