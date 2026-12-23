// Equal-area quadrature used both by the block probes and by the sky
// integral. Adjacent world cells alternate among eight orientations.
int probePairs() {
    return KV_GI_RAYS / 2;
}

vec3 probeDirection(int layer, int direction_index) {
    float height = (float(direction_index / 4) + 0.32 + 0.36 * float(layer & 1)) / float(probePairs() / 4);
    float phi =
        0.28 + float(layer) * 0.589049 + float(direction_index / 4) * 2.40 + float(direction_index % 4) * 1.5707963;
    return vec3(cos(phi) * sqrt(1.0 - height * height), height, sin(phi) * sqrt(1.0 - height * height));
}
