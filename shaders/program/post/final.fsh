#include "/lib/core/view.glsl"
#include "/lib/core/targets.glsl"
#include "/lib/post/film.glsl"
#include "/lib/post/local_exposure.glsl"
const bool colortex12MipmapEnabled = true;
#include "/lib/sky/climate.glsl"
#ifdef KV_OVERWORLD
#include "/lib/sky/weather_pixels.glsl"
#endif

in vec2 uv;
uniform sampler2D colortex10, colortex12;
layout(std430, binding = KV_BIND_METER) readonly buffer Meter { vec4 exposure; };
layout(location = 0) out vec4 pixel;

vec3 grade(vec3 color) {
    float ev = KV_EV;
#ifdef KV_AUTO_EXPOSURE
    ev += exposure.x;
#endif
    float gain = exp2(ev);
    if (KV_LOCAL_EXPOSURE > 0.0) {
        vec3 guide = vec3(
            textureLod(colortex12, uv, 1.0).a,
            textureLod(colortex12, uv, 2.0).a,
            textureLod(colortex12, uv, 3.0).a
        );
        gain *= localExposure(vec4(logLight(color), guide), ev, KV_LOCAL_EXPOSURE);
    }

    bool immersed = isEyeInWater != 0;
#ifdef KV_OVERWORLD
    const bool terrestrial = true;
#else
    const bool terrestrial = false;
#endif
#ifdef KV_END
    const bool inEnd = true;
#else
    const bool inEnd = false;
#endif

    float sunY = sunDir().y;
    float warmth = KV_TWILIGHT * float(terrestrial)
                 * smoothstep(-0.086, 0.016, sunY) * (1.0 - smoothstep(0.080, 0.30, sunY))
                 * (1.0 - rainStrength);

    // Grade the chromaticity of the exposed light. A cool sky reflected
    // in water should not acquire the orange cast of a solar reflection.
    vec3 exposed = color * gain * exp2(vec3(0.4, 0.0, -0.4) * KV_WARMTH);
    float luma = luminance(exposed);
    float warm = smoothstep(-0.14, 0.25, (exposed.r - exposed.b) / max(0.01, exposed.r + exposed.b));
    vec3 direct = mix(vec3(-0.32, 0.035, 0.25), vec3(1.30, -0.045, -1.82), luma / (luma + 0.049));
    vec3 ambient = mix(vec3(-0.32, 0.18, 0.13), vec3(0.45, 0.51, -0.52), luma / (luma + 0.055));
    vec3 tint = mix(ambient, direct, warm);
    vec3 wb = exp2((tint - warm * smoothstep(-1.7, 1.2, log2(max(luma, 1e-6))) * vec3(1.27, 1.10, 0.29)) * warmth);

    // A cool overcast surround leaves the lit tungsten and fire colours
    // intact. Fade the response with altitude as we rise above the storm.
    float overcast = terrestrial && !immersed
        ? rainStrength * (1.0 - smoothstep(720.0, 1580.0, cameraPosition.y)) : 0.0;
    float amber = smoothstep(0.18, 0.77, (exposed.r - exposed.b) / max(0.008, exposed.r + exposed.b));
    vec3 rainTint = mix(vec3(0.744, 1.048, 1.31), vec3(1.04, 0.981, 0.914), amber);
    vec4 climate = viewerClimate();
    overcast *= (1.0 - 0.88 * climate.y);
    vec3 graded = exposed * wb * mix(vec3(1.0), rainTint, overcast);

    // Shape shadow colour without changing the exposure meter. Protect
    // hot highlights and saturated lamp light from the surround.
    if (!immersed && !inEnd) {
        vec3 lift = climate.x * vec3(-0.03, 0.018, 0.006) + climate.y * vec3(0.17, -0.012, -0.16)
                  + climate.z * vec3(-0.11, 0.015, 0.19) + climate.w * vec3(-0.09, 0.02, 0.09);
#ifdef KV_NETHER
        lift = KV_BIOMES * vec3(-0.12, 0.08, 0.15) * smoothstep(0.0, 0.22, fogColor.b - fogColor.r);
#endif
        float amount = (1.0 - 0.85 * amber) * (0.28 + 0.72 / (1.0 + 6.0 * luma)) * (1.0 - smoothstep(0.7, 2.2, luma));
        vec3 light = graded * (1.0 + amount * lift);
        graded = light * ((luminance(graded) + 1e-5) / (luminance(light) + 1e-5));
    }

    // Separate the blue of the shadow fill from warm low-angle sunlight.
    // Roll the bias off on exposed emissive highlights.
    float sunset = terrestrial && !immersed ? KV_TWILIGHT * (1.0 - smoothstep(0.018, 0.31, abs(sunY))) : 0.0;
    vec3 cool = mix(vec3(0.992, 1.004, 1.012), vec3(0.974, 1.003, 1.242), sunset);
    vec3 high = mix(vec3(1.022, 1.002, 0.976), vec3(1.04, 0.956, 1.03), sunset);
    float balance = smoothstep(0.012, 0.225, luminance(graded));
    vec3 tone = mix(cool, high, balance);
    float strength = 1.0 - smoothstep(0.9, 2.8, luminance(graded));

    vec3 mapped = film(graded * mix(vec3(1.0), tone, strength));
    mapped = (mapped - 0.5) * KV_CONTRAST + 0.5;
    mapped = mix(vec3(luminance(mapped)), mapped, 1.04 * KV_SATURATION);
    return mix(mapped, sqrt(max(mapped, vec3(0.0))), nightVision);
}

void main() {
    vec3 color = textureLod(colortex10, uv, 0.0).rgb;
#if KV_DEBUG == 0
    color += KV_BLOOM * (textureLod(colortex12, uv, 0.0).rgb - bloomFlux(color));
#ifdef KV_OVERWORLD
    if (rainStrength > 0.0) {
        ivec2 px = ivec2(gl_FragCoord.xy);
        vec4 drops = unpackUnorm4x8(weatherPixels[px.y * int(viewWidth) + px.x]);
        color = mix(color, 4.0 * drops.rgb * drops.rgb, drops.a);
    }
#endif
    color = grade(color);
    color += (hash12(gl_FragCoord.xy) - 0.5) / 255.0;
#else
    color = pow(max(color, vec3(0.0)), vec3(1.0 / 2.2));
#endif
    pixel = vec4(clamp(color, 0.0, 1.0), 1.0);
}
