uniform sampler2D swellTex,chopTex;
vec2 rainSlope(vec2 x,float footprint){
    if(rainStrength<.01 || footprint>.17) return vec2(0.);
    vec2 cell=floor(x*1.5);
    vec2 slope=vec2(0.);
    for(int y=-1;y<=1;y++) for(int i=-1;i<=1;i++) {
        vec2 id=cell+vec2(i,y);
        float t=frameTimeCounter*1.47+hash12(id);
        vec2 st=id+vec2(hash12(id+floor(t)),hash12(id.yx-17.-floor(t)));
        vec2 delta=x*1.5-st;
        float r=length(delta);
        float wave=r-.65*fract(t);
        float w=exp(-wave*wave*170.)*(1.-fract(t));
        slope+=delta*sin(wave*69.)*w/max(.05,r);
    }
    return slope*rainStrength*.13*(1.-smoothstep(.024,.17,footprint));
}
#ifndef WAVES_GLSL
#define WAVES_GLSL
float waveStrength(vec2 x) {
    float gust = .76+.16*sin(dot(x,vec2(.072,.053))-.45*frameTimeCounter)+.08*cos(dot(x,vec2(-.13,.22))-.68*frameTimeCounter);
    return (.69+1.05*rainStrength)*gust;
}
#endif

// Project the pixel onto the horizontal wave field. Filter more strongly
// along the long direction, retaining cross-wave detail at grazing angles.
vec4 filteredBand(sampler2D field,vec2 coord,vec2 axis,vec2 footprint,float period,float peak,out float retained) {
    vec2 uv = coord/period;
    vec4 center = textureLod(field,fract(uv),0.);
    float filterWidth = footprint.x/peak;
    retained = exp(-1.3*filterWidth*filterWidth-4.*pow(footprint.y/peak,2.));
    if (footprint.x*128.>period && retained>.002) {
        vec2 offset = axis*(.31*min(footprint.x,peak*.71)/period);
        vec4 sides = textureLod(field,fract(uv+offset),0.) + textureLod(field,fract(uv-offset),0.);
        center += (sides-2.*center)*(.28*smoothstep(1.,3.,footprint.x*128./period));
    }
    return center*retained;
}

vec3 waveNormal(vec3 pos,vec3 ray,float dist,float open,vec3 geometry,out float sigma) {
    vec2 x = cameraPosition.xz+pos.xz;
    float minor = length(gbufferProjectionInverse[1].xyz)*2.*dist/viewHeight;
    vec2 footprint = vec2(minor/max(.012,abs(dot(geometry,ray))),minor);
    vec2 axis = normalize(ray.xz+vec2(.000001));
    float longBand, shortBand;
    vec4 a = filteredBand(swellTex,x,axis,footprint,64.,9.,longBand);
    vec4 b = filteredBand(chopTex,x,axis,footprint,16.,2.2,shortBand);
    float wind = waveStrength(x)*mix(.22,1.,open);
    vec4 wave = (KV_SWELL*a+KV_CHOP*b)*wind;
    vec2 slope = wave.zw;
    if (geometry.y>.92) slope += rainSlope(x,footprint.x)*open;
    vec3 n = normalize(geometry-vec3(slope.x,0.,slope.y));
    sigma = .004+wind*.031*sqrt(max(0.,KV_SWELL*KV_SWELL*(1.-longBand*longBand)
            +KV_CHOP*KV_CHOP*(1.-shortBand*shortBand)));
    return n;
}
