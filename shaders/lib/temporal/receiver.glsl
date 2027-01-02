#ifndef KV_TEMPORAL_RECEIVER
#define KV_TEMPORAL_RECEIVER
// colortex23 belongs to the opaque hit. Window and water passes forward
// the selected receiver into colortex1 at the interface pixel. XY carry
// normalized wind, Z identifies the receiver class, W tracks
// the changing fraction of the light. Both targets represent byte codes.
const float FIXED_RECEIVER = 0.0;
const float FOLIAGE_RECEIVER = 0.5;
const float ACTOR_RECEIVER = 1.0;
const vec4 static_receiver = vec4(128.0 / 255.0, 128.0 / 255.0, FIXED_RECEIVER, 0.0);

vec4 receiver_motion(int material, vec2 wind, float light_change) {
    vec4 receiver = static_receiver;
    receiver.w = light_change;
    if (material == MAT_ENTITY) receiver.z = ACTOR_RECEIVER;
    // Jitter still samples the holes in a leaf when wind is disabled.
    if (is_foliage(material)) {
        receiver.xy = (wind * 127.0 + 128.0) / 255.0;
        receiver.z = FOLIAGE_RECEIVER;
    }
    return receiver;
}

// UNORM storage may round the foliage code either side of 0.5.
bool receiver_is_actor(vec4 receiver) {
    return receiver.z > 0.5 * (FOLIAGE_RECEIVER + ACTOR_RECEIVER);
}

bool receiver_is_foliage(vec4 receiver) {
    return receiver.z > 0.5 * (FIXED_RECEIVER + FOLIAGE_RECEIVER) && !receiver_is_actor(receiver);
}

bool receiver_can_move(vec4 receiver) {
    return receiver_is_actor(receiver) || (KV_WAVING > 0.0 && receiver_is_foliage(receiver));
}

vec2 receiver_wind(vec4 receiver) {
    return (receiver.xy * 255.0 - 128.0) / 127.0;
}

// Never interpolate two classes or opposite plant velocities. Preserve
// moving silhouettes even when both the world and screen paths contribute.
vec4 combine_receivers(vec4 first, vec4 second, float second_weight) {
    if (second_weight <= 0.0) return first;
    if (second_weight >= 1.0) return second;
    bool take_second = second.z > first.z || (second.z == first.z && second_weight > 0.5);
    vec4 result = take_second ? second : first;
    result.w = mix(first.w, second.w, second_weight);
    return result;
}
#endif
