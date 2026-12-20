#include "/lib/medium.glsl"
// The shadow mesh contains the surface of the water. Interior blocks have
// no faces, so search all three axes for the exit instead of testing air.
float beamLength(vec3 p,vec3 d,out vec3 tint){
    tint=vec3(1.);
    ivec3 c=ivec3(floor(p)),stepDir=ivec3(sign(d));
    vec3 inv=1./max(abs(d),vec3(.000001));
    vec3 next=mix(fract(p),1.-fract(p),greaterThanEqual(d,vec3(0.)))*inv;
    while(worldContains(c)){
        float b=min(next.x,min(next.y,next.z));
        uvec2 data=worldLoad(c);
        uint kind=worldKind(data);
        if(kind==KV_SOLID) return -1.;
        if(kind==KV_WATER) return b;
        if(kind==KV_LEAVES || kind==KV_GLASS) tint*=transmission(data.x);
        ivec3 crossed=ivec3(lessThanEqual(next,vec3(b)));
        c+=stepDir*crossed;
        next+=vec3(crossed)*inv;
    }
    return -1.;
}

// The shadow atlas accumulates extinction along the straight air beam.
// Query it at the interface. Only the bent segment below it absorbs water.
vec3 waterSunlight(vec3 p,vec3 air,vec3 bent,vec3 sigma,out float path) {
    vec3 tint;
    path = beamLength(p,bent,tint);
    if (path<0.) return vec3(0.);
    vec3 q = p+bent*(path+.012);
    vec3 trans = shadowAt(q-eye,air,1);
    if (air.y>.04) trans *= cloudShadow(q-eye);
    return tint*trans*waterBeamThrough(air,bent,path,sigma);
}
