// Materials captured by the shadow stream. All coordinates refer to the
// current resource pack's atlas, including animated and non-square sprites.
uniform sampler2D blockAtlas, blockNormals, blockSpecular;
float pixelSpan(float distanceToEye) {
    return 2.0*length(gbufferProjectionInverse[1].xyz)*distanceToEye/renderSize().y;
}
uint faceReference(ivec3 c, vec3 n, bool sheet) {
    uint ref = directory[faceSlot(c, n)];
    if (ref == 0u) ref = directory[faceSlot(c, -n)];
    if (ref == 0u && sheet) {
        vec3 other = vec3(0.0, 0.0, 1.0);
        ref = directory[faceSlot(c, other)];
        if (ref == 0u) ref = directory[faceSlot(c, -other)];
        if (ref == 0u) ref = directory[faceSlot(c, vec3(1.0, 0.0, 0.0))];
        if (ref == 0u) ref = directory[faceSlot(c, vec3(-1.0, 0.0, 0.0))];
    }
    return ref;
}
struct OpticalHit {
    vec3 point;
    vec3 face;
    vec3 base;
    vec2 uv;
    float mip;
    vec3 tangent;
    vec3 bitangent;
    uvec2 cell;
    float maskFill;
};
bool sampleHit(ivec3 cell, uvec2 data, vec3 p, vec3 d, vec3 n, float t, bool sheet, out OpticalHit h) {
    vec3 point = p+d*t;
    vec3 local = cellSpace(point)-vec3(cell)-0.5;
    uint ref = faceReference(cell, n, sheet);
    if (ref == 0u) {
        h = OpticalHit(point, n, cellColor(data.x), vec2(0.0), -1.0, vec3(0.0), vec3(0.0), data, 0.0);
        return !sheet;
    }
    uvec2 rect = directoryPair(spriteSlot(ref&(spriteCount-1u)));
    vec2 size = textureSize(blockAtlas, 0);
    vec2 mid = unpackUnorm2x16(rect.x);
    vec2 halfTile = 0.5*unpackUnorm2x16(rect.y);
    vec2 lo = round((mid-halfTile)*size), hi = round((mid+halfTile)*size);
    if (any(lessThanEqual(hi, lo))) return false;
    vec3 tint = vec3((uvec3(ref)>>uvec3(28, 24, 20))&15u)/15.0;
    uint frame = (ref>>16u)&15u;
    vec3 T = vec3(0.0);
    T[(frame>>1u)&3u] = (frame&1u) != 0u?1.0:-1.0;
    vec3 B = cross(T, n)*((frame&8u) != 0u?1.0:-1.0);
    if (sheet) {
        T = vec3(n.z, 0.0, -n.x);
        B = vec3(0.0, -1.0, 0.0);
    } else if (worldKind(data) == KV_PARTIAL) {
        uvec3 m = modelAxes(data);
        vec3 a = vec3(findLSB(m))*0.125, b = vec3(findMSB(m))*0.125;
        local = (local+0.5-a)/max(b-a, vec3(0.125))-0.5;
    }
    vec2 f = 0.5+vec2(dot(T, local), dot(B, local));
    if (sheet && any(greaterThan(abs(f-0.5), vec2(0.5)))) return false;
    float span = pixelSpan(length(p)+t)*inversesqrt(max(0.001, abs(dot(d, n))));
    vec2 footprint = (hi-lo)*span;
    float mip = clamp(log2(max(1.0, max(footprint.x, footprint.y))), 0.0, float(textureQueryLevels(blockAtlas)-1));
    vec2 margin = min(0.5*(hi-lo), vec2(0.51*exp2(ceil(mip))));
    vec2 st = clamp(mix(lo, hi, f), lo+margin, hi-margin)/size;
    vec4 c = textureLod(blockAtlas, st, mip);
    if (c.a < 0.5 && (sheet || cellId(data.x) == MAT_LEAVES || worldEmission(data) > 0.0)) return false;
    vec3 color = mix(cellColor(data.x), c.rgb*tint, smoothstep(0.08, 0.6, c.a));
    h = OpticalHit(point, n, color, st, mip, T, B, data, worldEmission(data)>0.0 ? spriteMaskFill(rect) : 0.0);
    return true;
}

// Test both cutout sheets, retaining the closest opaque texel. Entering
// a cell does not imply hitting a leaf or a blade of grass.
bool crossHit(ivec3 c, uvec2 data, vec3 p, vec3 d, float enter, float leave, out OpticalHit h) {
    bool found = false;
    vec3 center = vec3(c)+0.5-cellSpace(p);
    for (int i = 0; i<2; i++) {
        vec3 n = vec3(0.70710678, 0.0, i == 0?0.70710678:-0.70710678);
        float cosine = dot(n, d);
        if (abs(cosine)<1e-5) continue;
        float t = dot(center, n)/cosine;
        if (t<enter || t >= leave) continue;
        OpticalHit candidate;
        if (sampleHit(c, data, p, d, -sign(cosine)*n, t, true, candidate)) {
            found = true;
            h = candidate;
            leave = t;
        }
    }
    return found;
}
bool traceWorld(vec3 p, vec3 d, float reach, out OpticalHit h) {
    vec3 o = cellSpace(p);
    ivec3 c = ivec3(floor(o));
    ivec3 stepDir = ivec3(sign(d));
    vec3 stride = 1.0/max(abs(d), vec3(1e-6));
    vec3 inv = mix(-stride, stride, greaterThanEqual(d, vec3(0.0)));
    vec3 side = mix(fract(o), 1.0-fract(o), greaterThanEqual(d, vec3(0.0)))*stride;
    vec3 n = vec3(0.0);
    float enter = 0.0;
    while (enter<reach && worldContains(c)) {
        float leave = min(side.x, min(side.y, side.z));
        uvec2 data = worldLoad(c);
        uint kind = worldKind(data);
        int id = cellId(data.x);
        if (id == MAT_FOLIAGE || crystal(id) || coral(id)) {
            if (crossHit(c, data, p, d, enter, min(leave, reach), h)) return true;
        } else if (enter > 0.0 && data.x != 0u && kind != KV_WATER && id != MAT_GLASS && id != MAT_STAINED) {
            float t = enter;
            vec3 face = n;
            bool hit = true;
            if (kind == KV_PARTIAL || kind == KV_THIN) {
                hit = shapeHit(data, o-vec3(c), inv, enter, min(leave, reach), face, t);
                t = max(enter, t);
            }
            if (hit && sampleHit(c, data, p, d, safeUnit(face), t, false, h)) return true;
        }
        ivec3 stepCell = ivec3(lessThanEqual(side, vec3(leave)));
        n = -vec3(stepCell*stepDir);
        c += stepCell*stepDir;
        side += vec3(stepCell)*stride;
        enter = leave;
    }
    return false;
}
vec3 hitRadiance(OpticalHit h, vec3 d, bool water, float depth) {
    vec4 spec = vec4(0.0);
    float ao = 1.0;
    vec3 n = h.face;
    if (h.mip >= 0.0) {
        int level = min(int(round(h.mip)), textureQueryLevels(blockSpecular)-1);
        ivec2 size = textureSize(blockSpecular, level);
        spec = texelFetch(blockSpecular, clamp(ivec2(h.uv*size), ivec2(0), size-1), level);
        vec3 normal = textureLod(blockNormals, h.uv, h.mip).xyz;
        vec2 xy = (normal.xy*255.0-128.0)/127.0;
        if (dot(xy, xy)<1.04) {
            xy *= KV_NORMAL;
            n = safeUnit(h.tangent*xy.x+h.bitangent*xy.y+h.face*sqrt(max(0.001, 1.0-dot(xy, xy))));
            ao = normal.b;
        }
    }
    Receiver hit = Receiver(h.point, h.face, n, h.base, spec, cellId(h.cell.x), ao, 1.0,
        skyAccess(h.cell), cellGlow(h.cell.x), 0.0, depth, h.maskFill, vec4(0.0));
    // Secondary receivers reuse the cached per-light visibility. They
    // never need a second integration over the area of every emitter.
    return shadeSurface(hit, -d, true, water).outgoing;
}
