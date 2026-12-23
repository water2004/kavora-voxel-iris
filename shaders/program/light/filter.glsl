#include "/lib/light/field.glsl"
// Bound a beam from every point in the receiving voxel to the whole
// source. A proof can skip detailed visibility rays per pixel.
// 1 = clear, 2 = opaque at one common depth, 3 = cubes only,
// 4 = dry geometry with partial or cutout surfaces.
// Unknown regions and all other cases (0) retain full material queries.
uint classifyBeam(ivec3 receiver, ivec3 target) {
    ivec3 delta = target-receiver;
    ivec3 ad = abs(delta);
    int count = max(ad.x, max(ad.y, ad.z));
    if (count <= 0) return 1u;
    int axis = ad.x == count ? 0 : ad.y == count ? 1 : 2;
    vec2 span = vec2(axis == 0 ? ad.yz : axis == 1 ? ad.xz : ad.xy);
    ivec3 stepDir = sign(delta);
    uint type = worldKind(worldLoad(target));
    // Inset of the source in its cell, including its offset along Y.
    float a = 0.499-emitterRadius(type)-emitterRise(type);
    float n = float(count);
    // Reflect all axes towards positive indices. At path fraction t,
    // each component falls between (delta+a)*t and 1+(delta-a)*t.
    // Clip this swept box to slab [i,i+1] along its longest axis.
    vec2 u = (span+a)/(n-a);
    vec2 v = max(vec2(0.0), span-a)/(n+a);
    bool open = true, cubes = true, dry = true;
    for (int i = 0; i <= count; i++) {
        ivec2 lo = ivec2(floor(u*float(max(0, i-1))+0.00001));
        ivec2 hi = min(ivec2(span), ivec2(ceil(v*float(i+1)-0.00001)));
        // At the single fraction i/n every ray is inside the slab.
        // Blocking this smaller rectangle proves a fully opaque beam.
        float t = float(i)/n;
        ivec2 fullLo = ivec2(floor((span+a)*t+0.00001));
        ivec2 fullHi = ivec2(ceil((span-a)*t-0.00001));
        bool blocked = i<count;
        for (int y = lo.y; y <= hi.y; y++) {
            for (int x = lo.x; x <= hi.x; x++) {
                ivec3 q = axis == 0 ? ivec3(i, x, y) : axis == 1 ? ivec3(x, i, y) : ivec3(x, y, i);
                if (q == ad) continue;
                uvec2 sampleCell = worldLoad(receiver+q*stepDir);
                uint k = worldKind(sampleCell);
                if (k == KV_UNKNOWN) return 0u;
                if ((k != KV_AIR && k != KV_THIN)) {
                    open = false;
                    if (k != KV_SOLID) cubes = false;
                }
                if (k == KV_WATER || k == KV_GLASS || k == KV_LEAVES) dry = false;
                if (k != KV_SOLID && x >= fullLo.x && x <= fullHi.x && y >= fullLo.y && y <= fullHi.y) blocked = false;
            }
        }
        if (blocked) return 2u;
    }
    return open ? 1u : cubes ? 3u : dry ? 4u : 0u;
}

uint lightMask(ivec3 cell) {
    int tile = lightTile(vec3(cell)+0.5);
    int count = int(lights[tile]);
    if (count == 0 || count>DETAIL_LIMIT) return 0u;
    vec3 origin = vec3(cell)+0.5-eyePoint();
    vec4 clip = gbufferProjection*gbufferModelView*vec4(origin, 1.0);
    if (max(abs(clip.x), abs(clip.y))>clip.w+2.9 || dot(origin, origin)>26.0*26.0) return 0u;
    // Deep air cells rarely host a surface. Omitting them, like
    // omitting off-screen cells, always retains the exact pixel path.
    if (dot(origin, origin)>25.0 && worldKind(worldLoad(cell)) == 1u) {
        int i = 0;
        for (; i<6; i++) {
            ivec3 stepDir = ivec3(0);
            stepDir[i>>1] = (i&1)*2-1;
            if (worldKind(worldLoad(cell+stepDir)) != 1u) break;
        }
        if (i == 6) return 0u;
    }
    uint bits = 0u;
    for (int i = 0; i<count; i++) {
        ivec3 lamp = emitterCell(tile, i);
        ivec3 r = abs(lamp-cell);
        if (dot(vec3(r), vec3(r))>15.0*15.0) continue;
        uint code = classifyBeam(cell, lamp);
        if (code != 0u) bits |= 1u << (i+8*(int(code)-1));
    }
    return bits;
}

// Share the angular integration between face-connected samples in the same
// medium. Do not cross a wall or a colored pane to find a brighter estimate.
void main() {
    ivec3 q = gridInvocation();
    ivec3 cell = gridBase()+q;
    int base = 3*gridIndex(q);
    uvec2 here = worldLoad(cell);
    uint center = worldKind(here);
    if (center == KV_UNKNOWN || center == KV_SOLID) {
        probeData[base] = probeData[base+1] = probeData[base+2] = uvec2(0);
        return;
    }
    int centerId = 3*draftIndex(cell);
    mat3 plus, minus;
    float sum = 2.0;
    for (int i = 0; i<3; i++) {
        uvec2 pair = draftLobe(centerId+i);
        plus[i] = sum*energy(pair.x);
        minus[i] = sum*energy(pair.y);
    }
    for (int i = 0; KV_GI_FILTER>0.0 && i<6; i++) {
        ivec3 d = ivec3(0);
        d[i>>1] = (i&1)*2-1;
        if (!inGrid(q+d)) continue;
        uvec2 there = worldLoad(cell+d);
        uint other = worldKind(there);
        if (other == KV_UNKNOWN || other == KV_SOLID || other == KV_GLASS || center == KV_GLASS) continue;
        bool sameMedium = (center == KV_WATER) == (other == KV_WATER) && (center == KV_LEAVES) == (other == KV_LEAVES);
        float w = KV_GI_FILTER*(sameMedium ? 1.0 : 0.16);
        w *= probeOpening(here, i)*probeOpening(there, i^1);
        if (w == 0.0) continue;
        int id = 3*draftIndex(cell+d);
        for (int a = 0; a<3; a++) {
            uvec2 pair = draftLobe(id+a);
            plus[a] += w*energy(pair.x);
            minus[a] += w*energy(pair.y);
        }
        sum += w;
    }
    uint bits = lightMask(cell);
    for (int i = 0; i<3; i++) {
        uvec2 extra = i == 0 ? uvec2(bits, bits>>8u) : i == 1 ? uvec2(bits>>16u, bits>>24u) : uvec2(0u);
        probeData[base+i] = uvec2(packEnergy(plus[i]/sum), packEnergy(minus[i]/sum)) | (extra<<24u);
    }
}
