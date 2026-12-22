#include "/lib/water/water_motion.glsl"
// Distances are camera-relative metres. Motion is current -> previous in
// unjittered render pixels. Keep the original history UV to avoid rounding
// through a second normalize when sampling at a silhouette.
struct Reprojection {
    vec3 position;
    vec3 previous;
    vec2 historyUV;
    vec2 pixels;
    float optical;
    float pom;
    bool inFront;
    bool sky;
    bool actor;
    bool tracked;
    bool liquid;
};

Reprojection reprojectPixel(ivec2 p, vec2 uv, float tag) {
    // History lives at unjittered output centres. Cancel the two raster
    // sample offsets before evaluating velocity or filtering the old image.
    vec3 pos;
    bool sky = !surfaceAt(uv, true, pos) || tag<0.0;
    bool actor = tag == 0.5;
    bool liquid = tag>1.5 && tag<4.0;
    vec3 d = worldRay(uv);
    vec4 faceMeta = texelFetch(colortex3, p, 0);
    float pomDist = !sky && !actor && !liquid && tag != 4.0 ? unpackPomDist(faceMeta) : 0.0;
    if (pomDist>0.0) pos += d*pomDist;
    vec3 before = sky ? d : pos+(cameraPosition-previousCameraPosition);
    bool directional = sky;
#ifdef KV_OVERWORLD
    if (sky && tag< -1.0) {
        vec3 relative = d*(4096.0/(-1.0-tag));
        before = relative+cameraPosition-previousCameraPosition;
        before.xz -= cloudAdvection(cameraPosition.y+relative.y)*simulationDelta;
        directional = false;
    }
#endif
    float optical = 1.0;
    if (liquid && abs(octDecode(interfaceAt(uv).normal).y)>0.9)
        before.xz += opticalOffset(pos, tag-2.0, optical);
    vec4 oldClip = gbufferPreviousProjection*gbufferPreviousModelView*vec4(before, directional?0.0:1.0);
    vec2 oldUV = oldClip.xy/max(0.0001, oldClip.w)*0.5+0.5;
    bool hand = actor && unpackSurfaceId(faceMeta) == MAT_HAND;
    if (hand) {
        oldUV = uv;
        before = pos;
    }
    return Reprojection(pos, before, oldUV, (oldUV-uv)*renderSize(), optical, pomDist,
                        oldClip.w>0.0, sky, actor, hand, liquid);
}
