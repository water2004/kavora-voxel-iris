// Assigned by particle.properties. Only Iris builds with particle IDs use these.
const int RAIN_SPLASH = 1;
const int FIREWORK_FLASH = 2;
const int FIREWORK_SPARK = 3;

bool is_firework(int kind) {
    return kind == FIREWORK_FLASH || kind == FIREWORK_SPARK;
}
