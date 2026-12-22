#include "/lib/caustic.glsl"
#include "/lib/wave_strength.glsl"
float focusAt(vec3 uv) {
    vec3 at = vec3(fract(uv.xy)*128., uv.z*8.)-.5;
    ivec3 p = ivec3(floor(at));
    vec3 f = fract(at);
    float sum = 0.;
    for (int i = 0; i<8; i++) {
        ivec3 offset = (ivec3(i)>>ivec3(0, 1, 2))&1;
        vec3 w = mix(1.-f, f, vec3(offset));
        ivec3 cell = p+offset;
        cell.z = clamp(cell.z, 0, 7);
        sum += w.x*w.y*w.z*filteredFocus(focusIndex(cell));
    }
    return sum;
}
float causticGain(vec3 p, vec3 light, vec3 bent, float path) {
    if (path <= 0.) return 1.;
    float depth = path*bent.y;
    vec2 at = cameraPosition.xz + ((p-eye)+path*bent).xz;
    float wind = waveStrength(at);
    // The swell changes the entry point over a longer period. Apply its
    // displacement to the short band without tiling it four times as fast.
    vec2 tilt = textureLod(swellTex, fract(at/64.), 0.).zw*wind*KV_SWELL;
    vec2 origin = at-depth*deflection(tilt, light, bent);
    float plane = depth*wind*KV_CHOP/(FOCUS_DEPTH*FOCUS_WIND);
    vec3 uv = vec3(origin/16., clamp(plane-.5, .5, 7.5)/8.);
    float gain = focusAt(uv);
    float visible = smoothstep(.075, .44, light.y)*(1.-.58*rainStrength);
    visible *= 1.-smoothstep(28., 49., depth);
    return max(0., mix(1., gain, KV_CAUSTICS*visible*min(1., plane)));
}
