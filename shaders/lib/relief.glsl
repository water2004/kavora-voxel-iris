#ifdef KV_PARALLAX
#if defined(KV_TERRAIN) && !defined(KV_TRANSPARENT)
// Once individual columns are smaller than a pixel, retain the light
// horizon of the filtered relief. March in tile space, stopping at its
// boundary. A subpixel shadow fades according to its projected length.
float filteredShadow(ivec4 rect, vec2 size, vec2 st, vec2 sun, vec2 dx, vec2 dy, float lod) {
    float area=dx.x*dy.y-dx.y*dy.x;
    if(abs(area)<1e-20) return 0.;
    vec2 slope=vec2(sun.x*dy.y-sun.y*dy.x,sun.y*dx.x-sun.x*dx.y)/area;
    float px=length(slope);
    if(px<.5) return 0.;
    vec2 extent=vec2(rect.zw);
    vec2 margin=min(vec2(.5),vec2(.5*exp2(ceil(lod)))/extent);
    vec2 origin=vec2(rect.xy);
    float height=textureLod(normals,(origin+clamp(st,margin,1.-margin)*extent)/size,lod).a;
    float reach=1.-height;
    vec2 boundary=(step(vec2(0.),sun)-st)*sign(sun)/max(abs(sun),vec2(1e-12));
    if(sun.x!=0.) reach=min(reach,boundary.x);
    if(sun.y!=0.) reach=min(reach,boundary.y);
    float span=reach*px;
    if(span<.5) return 0.;
    const int samples=8;
    float occlusion=0.;
    for(int i=0;i<samples;++i) {
        float t=float(i+1)/float(samples);
        float rise=mix(.5/px,reach,t*t);
        vec2 sampleUV=st+sun*rise;
        float h=textureLod(normals,(origin+clamp(sampleUV,margin,1.-margin)*extent)/size,lod).a;
        occlusion=max(occlusion,(h-height-rise)*px);
        if(occlusion>=1.) break;
    }
    return smoothstep(.5,2.,span)*smoothstep(.04,1.,occlusion);
}

bool labTrace(ivec4 rect, vec3 start, vec2 slope, float limit, bool shadow,
              out vec3 hit, out vec2 wall, out ivec2 cell) {
    vec2 delta=slope*vec2(rect.zw);
    ivec2 stepDir=ivec2(sign(delta));
    vec2 stride=1./max(abs(delta),vec2(1e-20));
    vec2 edge=mix(fract(start.xy),1.-fract(start.xy),greaterThanEqual(delta,vec2(0.)))*stride;
    float enter=0.;
    wall=vec2(0.);
    cell=ivec2(floor(start.xy));
    // Monotone traversal ends at the sprite edge or the measured height bound.
    while (all(greaterThanEqual(cell,ivec2(0))) && all(lessThan(cell,rect.zw))) {
        ivec2 pixel=rect.xy+cell;
        float depth=1.-texelFetch(normals,pixel,0).a;
        float leave=min(edge.x,edge.y);
        if (shadow) {
            if (start.z-enter>depth+1e-6) return true;
        } else if (depth<=leave) {
            // A raised column can be entered through its side before the ray
            // reaches the floor of the previous cell.
            if (depth>=enter) wall=vec2(0.);
            float t=max(enter,depth);
            hit=vec3(start.xy+delta*t,t);
            return true;
        }
        if (leave>=limit) break;
        bvec2 axes=lessThanEqual(edge,vec2(leave));
        ivec2 stepCell=ivec2(axes)*stepDir;
        cell+=stepCell;
        wall=-vec2(stepCell);
        edge+=mix(vec2(0.),stride,axes);
        enter=leave;
    }
    return false;
}
#endif
#endif

vec2 relief(vec2 st,mat3 tbn,vec2 dx,vec2 dy,out vec3 side,out float visibility) {
    side=vec3(0.);
    visibility=1.;
#ifdef KV_PARALLAX
#if defined(KV_TERRAIN) && !defined(KV_TRANSPARENT)
    if(material==2 || material==10 || dot(tbn[0],tbn[0])<.5) return st;
    vec2 size=vec2(textureSize(normals,0));
    float footprint=max(length(dx*size),length(dy*size));
    float weight=1.-smoothstep(.5,1.5,footprint);
    vec3 v=player*tbn;
    if(v.z>=0.) return st;
    // Both the tile boundary and pixel grid belong to the active Iris atlas.
    // The quad can represent a cropped face. Never step into a neighbour.
    ivec2 lo=max(ivec2(0),ivec2(round((mid-halfTile)*size)));
    ivec2 hi=min(ivec2(size),ivec2(round((mid+halfTile)*size)));
    ivec4 rect=ivec4(lo,hi-lo);
    if(any(lessThanEqual(rect.zw,ivec2(0)))) return st;
    vec2 q=st*size-vec2(lo);
    if(any(lessThan(q,vec2(0.))) || any(greaterThanEqual(q,vec2(rect.zw)))) return st;
    vec3 light=keyDir()*tbn;
    vec2 sun=KV_HEIGHT*light.xy/max(1e-7,light.z);
    vec2 coord=st*size;
    if(weight>0.) {
        vec2 slope=KV_HEIGHT*weight*v.xy/max(abs(v.z),1e-7);
        vec3 hit;
        vec2 wall;
        ivec2 cell;
        if(labTrace(rect,vec3(q,0.),slope,1.,false,hit,wall,cell)){
            coord=vec2(lo)+hit.xy;
            if(any(notEqual(wall,vec2(0.)))){
                side=weight*normalize(tbn*vec3(wall,0.));
                coord=vec2(lo+cell)+.5;
            }
            coord=clamp(coord,vec2(lo)+.5,vec2(hi)-.5);
            if(light.z>0. && hit.z>1e-6){
                vec3 blocker;
                vec2 edge;
                hit.xy+=wall*1e-4;
                if(labTrace(rect,hit,sun,hit.z,true,blocker,edge,cell)) visibility-=weight;
            }
        }
    }
    if(weight<1. && light.z>0.) {
        vec2 span=vec2(rect.zw);
        float lod=min(log2(max(1.,footprint)),float(textureQueryLevels(normals)-1));
        visibility-=(1.-weight)*filteredShadow(rect,size,(coord-vec2(lo))/span,sun,dx*size/span,dy*size/span,lod);
    }
    return coord/size;
#endif
#endif
    return st;
}
