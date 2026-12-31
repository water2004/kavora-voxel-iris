// Stable integer noise for procedural placement. Keep the choice of world
// coordinates, periods and independent streams at the call site.
uint mix_seed(uint seed) {
    seed = (seed ^ (seed >> 16)) * 0x7feb352du;
    seed = (seed ^ (seed >> 15)) * 0x846ca68bu;
    return seed ^ (seed >> 16);
}

float random_fraction(uint seed) {
    return float(mix_seed(seed)) * exp2(-32.0);
}
