#include "/lib/view.glsl"
#include "/lib/targets.glsl"
#include "/lib/film.glsl"
#include "/lib/local_exposure.glsl"
#include "/lib/title.glsl"
const bool colortex12MipmapEnabled = true;
#include "/lib/climate.glsl"
#ifdef KV_OVERWORLD
#include "/lib/weather_pixels.glsl"
#endif
in vec2 uv;
uniform sampler2D colortex10,colortex12;
#ifdef KV_TITLE
layout(std430,binding=13) buffer TitlePixels { uint titlePixels[]; };
#endif
layout(std430,binding=1) readonly buffer Meter { vec4 exposure; float titleTime; };
layout(location=0) out vec4 pixel;
vec3 grade(vec3 color){
    float ev=KV_EV;
#ifdef KV_AUTO_EXPOSURE
    ev+=exposure.x;
#endif
    float gain=exp2(ev);
    if(KV_LOCAL_EXPOSURE>0.){
        vec3 guide=vec3(textureLod(colortex12,uv,1.).a,
                        textureLod(colortex12,uv,2.).a,
                        textureLod(colortex12,uv,3.).a);
        gain*=localExposure(vec4(logLight(color),guide),ev,KV_LOCAL_EXPOSURE);
    }
    bool immersed=isEyeInWater!=0;
#ifdef KV_OVERWORLD
    const bool terrestrial=true;
#else
    const bool terrestrial=false;
#endif
#ifdef KV_END
    const bool inEnd=true;
#else
    const bool inEnd=false;
#endif
    float s=sunDir().y;
    float warmth = KV_TWILIGHT*float(terrestrial)*smoothstep(-.086,.016,s)*(1.-smoothstep(.080,.30,s))*(1.-rainStrength);
    // Grade the chromaticity of the exposed light. A cool sky reflected
    // in water should not acquire the orange cast of a solar reflection.
    vec3 x = color*gain*exp2(vec3(.4,0.,-.4)*KV_WARMTH);
    float Y = luminance(x);
    float warm = smoothstep(-.14,.25,(x.r-x.b)/max(.01,x.r+x.b));
    vec3 direct = mix(vec3(-.32,.035,.25),vec3(1.30,-.045,-1.82),Y/(Y+.049));
    vec3 ambient = mix(vec3(-.32,.18,.13),vec3(.45,.51,-.52),Y/(Y+.055));
    vec3 tint = mix(ambient,direct,warm);
    vec3 wb = exp2((tint-warm*smoothstep(-1.7,1.2,log2(max(Y,1e-6)))*vec3(1.27,1.10,.29))*warmth);
    // A cool overcast surround leaves the lit tungsten and fire colours
    // intact. Fade the response with altitude as we rise above the storm.
    float overcast = terrestrial && !immersed ? rainStrength*(1.-smoothstep(720.,1580.,cameraPosition.y)) : 0.;
    float amber = smoothstep(.18,.77,(x.r-x.b)/max(.008,x.r+x.b));
    vec3 rainTint = mix(vec3(.744,1.048,1.31),vec3(1.04,.981,.914),amber);
    vec4 climate=viewerClimate();
    overcast*=(1.-.88*climate.y);
    vec3 graded = x*wb*mix(vec3(1.),rainTint,overcast);
    // Shape shadow colour without changing the exposure meter. Protect
    // hot highlights and saturated lamp light from the surround.
    if (!immersed && !inEnd) {
        vec3 lift = climate.x*vec3(-.03,.018,.006)+climate.y*vec3(.17,-.012,-.16)
                  +climate.z*vec3(-.11,.015,.19)+climate.w*vec3(-.09,.02,.09);
#ifdef KV_NETHER
        lift=KV_BIOMES*vec3(-.12,.08,.15)*smoothstep(.0,.22,fogColor.b-fogColor.r);
#endif
        float amount=(1.-.85*amber)*(.28+.72/(1.+6.*Y))*(1.-smoothstep(.7,2.2,Y));
        vec3 shift=1.+amount*lift;
        vec3 light=graded*shift;
        graded=light*((luminance(graded)+1e-5)/(luminance(light)+1e-5));
    }
    // Separate the blue of the shadow fill from warm low-angle sunlight.
    // Roll the bias off on exposed emissive highlights.
    float sunset = terrestrial && !immersed ? KV_TWILIGHT*(1.-smoothstep(.018,.31,abs(s))) : 0.;
    vec3 cool = mix(vec3(.992,1.004,1.012),vec3(.974,1.003,1.242),sunset);
    vec3 high = mix(vec3(1.022,1.002,.976),vec3(1.04,.956,1.03),sunset);
    float balance = smoothstep(.012,.225,luminance(graded));
    vec3 tone = mix(cool,high,balance);
    float strength = (1.-smoothstep(.9,2.8,luminance(graded)));
    vec3 mapped = film(graded*mix(vec3(1.),tone,strength));
    mapped = (mapped-.5)*KV_CONTRAST+.5;
    mapped = mix(vec3(luminance(mapped)),mapped,1.04*KV_SATURATION);
    return mix(mapped,sqrt(max(mapped,vec3(0.))),nightVision);
}
void main(){
    vec3 c=textureLod(colortex10,uv,0.).rgb;
#if KV_DEBUG == 0
    c+=KV_BLOOM*(textureLod(colortex12,uv,0.).rgb-bloomFlux(c));
#ifdef KV_OVERWORLD
    if(rainStrength>0.){
        ivec2 p=ivec2(gl_FragCoord.xy);
        vec4 drops=unpackUnorm4x8(weatherPixels[p.y*int(viewWidth)+p.x]);
        c=mix(c,4.*drops.rgb*drops.rgb,drops.a);
    }
#endif
    c=grade(c);
#ifdef KV_TITLE
    if(titleTime<5.45){
        uint dustPacked=0u;
        if(titleTime>=2.74){
            ivec2 tp=ivec2(gl_FragCoord.xy);
            int tidx=tp.y*int(viewWidth)+tp.x;
            dustPacked=titlePixels[tidx];
            if(dustPacked!=0u) titlePixels[tidx]=0u;
        }
        c=overlayTitle(c,uv,titleTime,dustPacked);
    }
#endif
    c+=(hash12(gl_FragCoord.xy)-.5)/255.;
#else
    c=pow(max(c,vec3(0.)),vec3(1./2.2));
#endif
    pixel=vec4(clamp(c,0.,1.),1.);
}
