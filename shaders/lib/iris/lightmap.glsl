// Iris supplies block light in x and sky light in y. Each Minecraft
// light level spans 16 units, so level 15 corresponds to 240.
in ivec2 vaUV2;
vec2 vertex_light_levels() {
    return clamp(vec2(vaUV2) / 240.0, 0.0, 1.0);
}
