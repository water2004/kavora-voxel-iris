// The camera and sun displace the same vertices. Voxel capture stays
// anchored to the undeformed block model.
vec2 windOffset(vec3 player, int id, float midY, float sky) {
    vec3 q = cameraPosition+player;
    float f = id == MAT_LEAVES ? 0.3 : smoothstep(0.0, 0.9, 0.5 - midY / 64.0);
    vec2 motion = vec2(sin(q.x*0.51+q.z*0.27+frameTimeCounter*2.1),
                     cos(q.z*0.51+frameTimeCounter*1.46));
    return motion*f*(0.026+0.042*rainStrength)*sky*KV_WAVING;
}
