// Newer Iris versions expose the glint of combined item and armor draws.
// Match the game's SRC_COLOR, ONE blend in the linear overlay buffer.
vec3 inlineGlint() {
#ifdef IRIS_INLINE_GLINT
    if (mc_hasGlint()) {
        vec3 c = mc_sampleGlint();
        return c*c;
    }
#endif
    return vec3(0.0);
}
