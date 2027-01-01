#ifndef KV_SKY_VIEW_LAYOUT
#define KV_SKY_VIEW_LAYOUT

// Row zero is a table of linear light samples. The Overworld stores
// irradiance for the sun and moon, E/pi for diffuse terms and radiance
// for the atmospheric multiple-scattering source.
const int sun_at_eye = 0;
const int moon_at_eye = 1;
const int sun_at_deck = 2;
const int moon_at_deck = 3;
const int clear_sky_diffuse = 4;
const int air_multiple_scattering = 5;
const int all_sky_diffuse = 6;
const int lower_liquid_beam = 7;
const int upper_liquid_beam = 8;
// Two adjacent angles per light span a bank of high ice near the horizon.
const int ice_sun_pair = 9;
const int ice_moon_pair = 11;
// Filled after opaque terrain, once the depth of the horizon is known.
const int horizon_disc = ice_moon_pair + 2;
const int atmosphere_probe_count = horizon_disc + 1;

// Row one faces the ground. The tangent sample belongs to both mappings.
const int sky_ground_rows = 16;
const int sky_horizon_row = 1 + sky_ground_rows;

// The End uses the same image with a different basis. Store +/-X, +/-Y,
// +/-Z first, followed by the mean, key light and projected GI gradients.
const int end_mean_sky = 6;
const int end_key_beam = 7;
const int sky_gradient_base = end_key_beam + 1;

int end_axis_probe(int axis, bool negative) {
    return 2 * axis + int(negative);
}
#endif
