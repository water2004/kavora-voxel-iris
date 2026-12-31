#ifndef IRIS_PARTICLE_PROPERTIES_SUPPORT
#include "/program/forward/lit.fsh"
#else
#include "/program/forward/particle_ids.glsl"
#include "/lib/surface/interface.glsl"

in vec2 texture_uv;
in vec2 sprite_position;
in vec4 vertex_tint;
in vec4 vertex_illumination;
flat in int particle_kind;
uniform sampler2D gtexture, depthtex1, colortex4, colortex5, colortex23;
uniform float alphaTestRef;

/* RENDERTARGETS: 8 */
layout(location = 0) out vec4 forward_layer_out;

// Use the game's quad size and dye, but evaluate the falloff continuously.
// The small flash sprite can span most of the screen at close range.
vec3 explosion_flash(float radius_squared) {
    vec3 dye = vertex_tint.rgb * vertex_tint.rgb;
    float peak = max(dye.r, max(dye.g, dye.b));
    vec3 hot = dye + vec3(0.32 * peak);
    float halo = exp2(-8.0 * radius_squared);
    float core = exp2(-58.0 * radius_squared);
    // Vanilla starts the billboard one tick before its expansion, with
    // negative size. Ignore that contracting copy of the flash.
    float pulse = (1.0 - smoothstep(0.52, 0.60, vertex_tint.a)) * smoothstep(0.12, 0.54, vertex_tint.a);
    return pulse * (0.32 * halo * dye + 2.50 * core * hot);
}

vec3 firework_spark(float radius_squared) {
    vec3 dye = vertex_tint.rgb * vertex_tint.rgb;
    float glow = exp2(-7.0 * radius_squared);
    float core = exp2(-40.0 * radius_squared);
    return vertex_tint.a * (0.4 * glow + 3.6 * core) * dye;
}

// Minecraft writes particle depth even where a spark only adds light.
// Reject hidden sparks at their real position and let visible sparks
// share the receiving surface depth instead of occluding each other.
float additive_depth(ivec2 pixel, float particle_depth, inout vec3 emission) {
    float surface = texelFetch(depthtex1, pixel, 0).r;
    if (particle_depth > surface) discard;

    int material = unpack_interface(texelFetch(colortex5, pixel, 0), true).material;
    if (material != MAT_NONE && material != MAT_HAND) {
        surface = uintBitsToFloat(packUnorm4x8(texelFetch(colortex23, pixel, 0)));
        if (particle_depth > surface) {
            // Approximate the first window as a single plate. The opaque
            // test above still hides a flash behind the wall beyond it.
            if (!is_window_glass(material)) discard;
            vec4 sprite = texelFetch(colortex4, pixel, 0);
            float coverage = window_print_coverage(sprite.a);
            emission *= window_print_transmission(coverage) * glass_unit_transmission(material, sprite.rgb);
        }
    }
    // Iris converts reversed Z to pack depth and back. A rounded value
    // can fall behind the same surface. Step one representable depth
    // toward the camera for the hardware test, keeping sky exactly 1.
    if (surface <= 0.0 || surface >= 1.0) return surface;
    return uintBitsToFloat(floatBitsToUint(surface) - 1u);
}

void main() {
    if (is_firework(particle_kind)) {
        float radius_squared = dot(sprite_position, sprite_position);
        if (radius_squared >= 1.0) discard;
        vec3 emission = particle_kind == FIREWORK_FLASH ? explosion_flash(radius_squared) : firework_spark(radius_squared);
        gl_FragDepth = additive_depth(ivec2(gl_FragCoord.xy), gl_FragCoord.z, emission);
        // Attenuate the emitted light once. It does not cover the sky behind it.
        forward_layer_out = vec4(emission * vertex_illumination.rgb * vertex_illumination.a, 0.0);
        return;
    }
    gl_FragDepth = gl_FragCoord.z;
    vec4 color = vertex_tint * texture(gtexture, texture_uv);
    if (color.a < max(0.001, alphaTestRef)) discard;
    float coverage = color.a * vertex_illumination.a;
    forward_layer_out = vec4(coverage * color.rgb * color.rgb * vertex_illumination.rgb, coverage);
}
#endif
