// colortex7.a describes the visible layer in THIS frame. It is never a depth.
// Water stores the optical displacement used for motion. Clouds store a
// brightness-weighted inverse distance so thin wisps follow the sky.
const float SKY_TAG = -1.0;
const float TRANSLUCENT_HAND_TAG = 0.125;
const float HAND_TAG = 0.25;
const float ACTOR_TAG = 0.5;
const float EMISSIVE_SHEET_TAG = 0.75;
const float OPAQUE_TAG = 1.0;
const float FOLIAGE_TAG = 1.25;
const float WATER_TAG = 2.0;
const float GLASS_TAG = 4.0;
// Both intervals carry the same parallax ratio. A printed rim can be
// on a second pane, so its motion cannot be inferred from the ratio.
const float GLASS_PRINT_TAG = 6.0;
const float CLOUD_DISTANCE_SCALE = 4096.0;

bool is_terrain_tag(float tag) {
    return tag == OPAQUE_TAG || tag == FOLIAGE_TAG;
}

bool is_glass_print(float tag) {
    return tag >= GLASS_PRINT_TAG;
}

bool is_glass_tag(float tag) {
    return tag >= GLASS_TAG;
}

bool is_water_tag(float tag) {
    return tag >= WATER_TAG && tag < GLASS_TAG;
}

bool is_sky_tag(float tag) {
    return tag < 0.0;
}

// A delta below half a binary16 step at -1 would decode as clear sky.
// Keep the original surface in that case, especially over terrain.
float cloud_tag(float distance_metres, float contribution, float surface_tag) {
    float tag = SKY_TAG - CLOUD_DISTANCE_SCALE * contribution / max(distance_metres, 1.0);
    return SKY_TAG - tag > 0.0005 ? tag : surface_tag;
}

float cloud_distance(float tag) {
    return CLOUD_DISTANCE_SCALE / (SKY_TAG - tag);
}

// The integer bit selects transmission. Reserve a gap at the next integer
// so a half-float round trip cannot turn reflection into transmission.
float water_tag(bool transmitted, float distance_ratio) {
    return WATER_TAG + (transmitted ? 1.0 : 0.0) + 0.99 * distance_ratio;
}

bool water_transmitted(float tag) {
    return tag >= WATER_TAG + 1.0;
}

float water_distance_ratio(float tag) {
    return min(0.999, fract(tag) / 0.99);
}

// A print on the front pane has zero displacement. A transmitted
// background moves progressively less as its apparent depth increases.
float glass_tag(float front_distance, float apparent_distance, bool printed) {
    float base = printed ? GLASS_PRINT_TAG : GLASS_TAG;
    return base + 1.0 - clamp(front_distance / max(0.001, apparent_distance), 0.0, 1.0);
}

// The front distance divided by the apparent receiver distance scales
// translation and wind by exactly the same amount.
float receiver_distance_ratio(float tag) {
    if (is_water_tag(tag)) return water_distance_ratio(tag);
    if (!is_glass_tag(tag)) return 1.0;
    float base = is_glass_print(tag) ? GLASS_PRINT_TAG : GLASS_TAG;
    return 1.0 - (tag - base);
}
