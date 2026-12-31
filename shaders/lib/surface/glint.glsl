// Newer Iris versions expose the glint of combined item and armor draws.
// Match the game's SRC_COLOR, ONE blend in the linear overlay buffer.
vec3 inline_glint() {
#ifdef IRIS_INLINE_GLINT
    if (mc_hasGlint()) {
        vec3 glint_color = mc_sampleGlint();
        return glint_color * glint_color;
    }
#endif
    return vec3(0.0);
}
