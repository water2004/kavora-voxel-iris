// colortex7.a describes the visible layer in THIS frame. It is never a depth.
// Water stores the optical displacement used for motion. Clouds store a
// brightness-weighted inverse distance so thin wisps follow the sky.
const float SKY_TAG = -1.0;
const float ACTOR_TAG = 0.5;
const float OPAQUE_TAG = 1.0;
const float WATER_TAG = 2.0;
const float GLASS_TAG = 4.0;
const float CLOUD_DISTANCE_SCALE = 4096.0;
bool is_water_tag(float tag) {
    return tag > 1.5 && tag < GLASS_TAG;
}

bool is_sky_tag(float tag) {
    return tag < 0.0;
}

float cloud_tag(float distance_metres, float contribution) {
    return SKY_TAG - CLOUD_DISTANCE_SCALE * contribution / max(distance_metres, 1.0);
}

float cloud_distance(float tag) {
    return CLOUD_DISTANCE_SCALE / (SKY_TAG - tag);
}
