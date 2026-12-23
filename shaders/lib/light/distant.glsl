#ifndef KV_DISTANT_LAMPS
#define KV_DISTANT_LAMPS
#include "/lib/light/field.glsl"
// Keep all lamp stencils inside the fine window. The transition depends on
// the eye, not on the 8 m recentering of the voxel storage.
float lampCoverage(vec3 p) {
    return (1.0-smoothstep(37.0, 46.0, length(p.xz)))*(1.0-smoothstep(10.0, 15.0, abs(p.y)));
}
float regionalCoverage(vec3 p) {
    return (1.0-smoothstep(192.0, 224.0, max(abs(p.x), abs(p.z))))
         * (1.0-smoothstep(76.0, 104.0, abs(p.y)));
}

// The game light level constrains the visibility of each distant source.
// When no source is resident its scalar value carries no colour information.
vec3 regionalLighting(vec3 p, ivec3 owner, vec3 n, float blockLight) {
    vec3 fallback = vec3(0.42, 0.25, 0.11)*blockLight*blockLight*blockLight;
    float cover = regionalCoverage(p);
    if (cover <= 0.0) return fallback;
    vec3 independent = vec3(0.0);
    vec3 q = p+cameraPositionFract+vec3(cameraPositionInt-sectionOrigin()*16);
    float radius = (blockLight>0.0?LAMP_RADIUS:NEAR_LAMP_RADIUS)+1.0;
    ivec3 lo = max(ivec3(0), ivec3(floor((q-radius)/16.0)));
    ivec3 hi = min(sections-1, ivec3(floor((q+radius)/16.0)));
    vec3 sum = vec3(0.0);
    float nearest = 1e6, moltenDistance = 1e6;
    for (int y = lo.y; y <= hi.y; y++) for (int z = lo.z; z <= hi.z; z++) for (int x = lo.x; x <= hi.x; x++) {
        ivec3 s = ivec3(x, y, z);
        int page = sectionIndex(s);
        uvec2 mask = blockLight>0.0 ? activeBricks[page] : extraBricks[page];
        if ((mask.x|mask.y) == 0u) continue;
        vec3 base = vec3(s*16)-q;
        while ((mask.x|mask.y) != 0u) {
            int b = worldTakeBit(mask);
            vec3 brick = base+vec3(worldOffset4(b)*4);
            vec3 edge = max(abs(brick+2.0)-2.0, vec3(0.0));
            if (dot(edge, edge) >= radius*radius) continue;
            LampBrick lamps = loadLampBrick(page*64+b);
            uvec2 cells = uvec2(lamps.low, lamps.high);
            // Adjacent lava cells form one radiating medium. Integrate its
            // nearest visible surface once rather than summing the volume.
            if (((lamps.representative>>12u)&255u) == 15u) {
                float d2 = dot(edge, edge);
                moltenDistance = min(moltenDistance, d2);
                continue;
            }
            int brickCount = bitCount(cells.x)+bitCount(cells.y);
            float crowding = inversesqrt(float(max(1, brickCount)));
            while ((cells.x|cells.y) != 0u) {
                int index = worldTakeBit(cells);
                vec3 delta = brick+vec3(worldOffset4(index))+0.5;
                if (ivec3(floor(cellSpace(p)+delta)) == owner) { nearest = 0.0; continue; }
                float r2 = dot(delta, delta);
                if (r2 >= radius*radius) continue;
                nearest = min(nearest, r2);
                uint hash = lampHash(lampTag(page*64+b, index));
                uint entry = directory[tagSlot(hash)];
                uint code = (entry&255u) == (hash>>18u) ? entry>>8u : lamps.representative;
                float power = float(code>>20u);
                int id = int((code>>12u)&255u);
                vec3 paint = vec3((uvec3(code)>>uvec3(8, 4, 0))&15u)/15.0;
                vec3 color = useSpriteColour(id) ? spriteTint(paint) : lampFlux(id);
                if (coral(id) || id == MAT_WARM_LIGHT || id == MAT_SOUL_LIGHT || id == MAT_END_ROD) delta.y += emitterRise(KV_THIN);
                r2 = dot(delta, delta);
                float detour = nativeLevel(id, power)-15.0*blockLight-dot(abs(delta), vec3(1.0));
                float vis = 1.0-smoothstep(1.0, 3.0, detour);
                float cosine = max(0.0, dot(n, delta))*inversesqrt(max(0.0001, r2));
                vec3 energy = color*(cosine*crowding*lampIntensity(power/15.0, r2, panelLight(id)));
                if (defaultMask(id)>0.0) independent += energy*vis*nearLampWeight(r2);
                else sum += energy*vis;
            }
        }
    }
    if (moltenDistance<radius*radius) {
        float d = max(0.77, 12.075*(1.0-blockLight)-0.205);
        sum += lampFlux(15)*lampIntensity(1.0, d*d);
    } else if (nearest >= radius*radius) return fallback;
    vec3 direct = independent+sum*smoothstep(0.0, 0.12, blockLight);
    return mix(fallback, direct, cover);
}
#endif
