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
// colortex10 = temporally resolved linear HDR image; colortex12 = blurred bloom + log-luminance mip pyramid.
uniform sampler2D colortex10, colortex12;
layout(std430, binding = KV_BIND_METER) readonly buffer Meter { vec4 exposure; };

// Final display-referred sRGB output written to the screen framebuffer.
layout(location = 0) out vec4 final_display_out;

// Applies exposure, local exposure compression, twilight/weather/biome color grading,
// filmic tone mapping (AgX or soft-shoulder), contrast, saturation, and night vision.
vec3 grade_and_tonemap(vec3 linear_hdr) {
    float ev_stops = KV_EV;
#ifdef KV_AUTO_EXPOSURE
    ev_stops += exposure.x;
#endif
    float exposure_gain = exp2(ev_stops);
    if (KV_LOCAL_EXPOSURE > 0.0) {
        vec3 log_luma_mips = vec3(
            textureLod(colortex12, uv, 1.0).a,
            textureLod(colortex12, uv, 2.0).a,
            textureLod(colortex12, uv, 3.0).a
        );
        exposure_gain *= localExposure(vec4(logLight(linear_hdr), log_luma_mips), ev_stops, KV_LOCAL_EXPOSURE);
    }

    bool is_underwater = isEyeInWater != 0;
#ifdef KV_OVERWORLD
    const bool is_overworld = true;
#else
    const bool is_overworld = false;
#endif
#ifdef KV_END
    const bool is_end = true;
#else
    const bool is_end = false;
#endif

    // Golden-hour / twilight warmth window around sunrise and sunset in clear Overworld weather.
    float sun_height = sunDir().y;
    float twilight_weight = KV_TWILIGHT * float(is_overworld)
                          * smoothstep(-0.086, 0.016, sun_height)
                          * (1.0 - smoothstep(0.080, 0.30, sun_height))
                          * (1.0 - rainStrength);

    vec3 exposed_rgb = linear_hdr * exposure_gain * exp2(vec3(0.4, 0.0, -0.4) * KV_WARMTH);
    float exposed_luma = luminance(exposed_rgb);
    float warmth_mask = smoothstep(-0.14, 0.25, (exposed_rgb.r - exposed_rgb.b) / max(0.01, exposed_rgb.r + exposed_rgb.b));
    vec3 direct_tint = mix(vec3(-0.32, 0.035, 0.25), vec3(1.30, -0.045, -1.82), exposed_luma / (exposed_luma + 0.049));
    vec3 ambient_tint = mix(vec3(-0.32, 0.18, 0.13), vec3(0.45, 0.51, -0.52), exposed_luma / (exposed_luma + 0.055));
    vec3 twilight_tint = mix(ambient_tint, direct_tint, warmth_mask);
    vec3 white_balance = exp2((twilight_tint - warmth_mask * smoothstep(-1.7, 1.2, log2(max(exposed_luma, 1e-6))) * vec3(1.27, 1.10, 0.29)) * twilight_weight);

    // Cool overcast grade during rain (fades out at high altitude above storms, preserves warm fire/lantern hues).
    float overcast_weight = is_overworld && !is_underwater
        ? rainStrength * (1.0 - smoothstep(720.0, 1580.0, cameraPosition.y))
        : 0.0;
    float amber_mask = smoothstep(0.18, 0.77, (exposed_rgb.r - exposed_rgb.b) / max(0.008, exposed_rgb.r + exposed_rgb.b));
    vec3 rain_tint = mix(vec3(0.744, 1.048, 1.31), vec3(1.04, 0.981, 0.914), amber_mask);
    vec4 climate = viewerClimate();
    overcast_weight *= (1.0 - 0.88 * climate.y);
    vec3 graded_rgb = exposed_rgb * white_balance * mix(vec3(1.0), rain_tint, overcast_weight);

    // Subtle biome shadow tint while keeping overall luminance and warm torch highlights unchanged.
    if (!is_underwater && !is_end) {
        vec3 shadow_lift = climate.x * vec3(-0.03, 0.018, 0.006)
                         + climate.y * vec3(0.17, -0.012, -0.16)
                         + climate.z * vec3(-0.11, 0.015, 0.19)
                         + climate.w * vec3(-0.09, 0.02, 0.09);
#ifdef KV_NETHER
        shadow_lift = KV_BIOMES * vec3(-0.12, 0.08, 0.15) * smoothstep(0.0, 0.22, fogColor.b - fogColor.r);
#endif
        float lift_amount = (1.0 - 0.85 * amber_mask)
                          * (0.28 + 0.72 / (1.0 + 6.0 * exposed_luma))
                          * (1.0 - smoothstep(0.7, 2.2, exposed_luma));
        vec3 tinted = graded_rgb * (1.0 + lift_amount * shadow_lift);
        graded_rgb = tinted * ((luminance(graded_rgb) + 1e-5) / (luminance(tinted) + 1e-5));
    }

    // Split-tone cool shadow fill vs warm highlights near sunrise/sunset.
    float sunset_weight = is_overworld && !is_underwater
        ? KV_TWILIGHT * (1.0 - smoothstep(0.018, 0.31, abs(sun_height)))
        : 0.0;
    vec3 cool_shadow_tone = mix(vec3(0.992, 1.004, 1.012), vec3(0.974, 1.003, 1.242), sunset_weight);
    vec3 warm_high_tone = mix(vec3(1.022, 1.002, 0.976), vec3(1.04, 0.956, 1.03), sunset_weight);
    float split_balance = smoothstep(0.012, 0.225, luminance(graded_rgb));
    vec3 split_tone = mix(cool_shadow_tone, warm_high_tone, split_balance);
    float split_strength = 1.0 - smoothstep(0.9, 2.8, luminance(graded_rgb));

    vec3 display_rgb = film(graded_rgb * mix(vec3(1.0), split_tone, split_strength));
    display_rgb = (display_rgb - 0.5) * KV_CONTRAST + 0.5;
    display_rgb = mix(vec3(luminance(display_rgb)), display_rgb, 1.04 * KV_SATURATION);
    return mix(display_rgb, sqrt(max(display_rgb, vec3(0.0))), nightVision);
}

void main() {
    vec3 hdr_color = textureLod(colortex10, uv, 0.0).rgb;
#if KV_DEBUG == 0
    hdr_color += KV_BLOOM * (textureLod(colortex12, uv, 0.0).rgb - bloomFlux(hdr_color));
#ifdef KV_OVERWORLD
    // Composite procedural raindrops/snowflakes recorded in weatherPixels SSBO.
    if (rainStrength > 0.0) {
        ivec2 pixel_coord = ivec2(gl_FragCoord.xy);
        vec4 rain_drop = unpackUnorm4x8(weatherPixels[pixel_coord.y * int(viewWidth) + pixel_coord.x]);
        hdr_color = mix(hdr_color, 4.0 * rain_drop.rgb * rain_drop.rgb, rain_drop.a);
    }
#endif
    hdr_color = grade_and_tonemap(hdr_color);
    // 8-bit triangular-like dither to prevent sky banding.
    hdr_color += (hash12(gl_FragCoord.xy) - 0.5) / 255.0;
#else
    hdr_color = pow(max(hdr_color, vec3(0.0)), vec3(1.0 / 2.2));
#endif
    final_display_out = vec4(clamp(hdr_color, 0.0, 1.0), 1.0);
}
