#include "/lib/core/view.glsl"
#include "/lib/core/targets.glsl"
#include "/lib/post/film.glsl"
#include "/lib/post/local_exposure.glsl"
const bool colortex12MipmapEnabled = true;
#include "/lib/sky/climate.glsl"
#include "/lib/post/resolved.glsl"
#ifdef KV_OVERWORLD
#include "/lib/sky/weather_pixels.glsl"

vec3 weather_over_scene(uint sample_bits, vec2 uv, vec3 background) {
    if (sample_bits == 0u) return background;
    if ((sample_bits & arc_pixel) != 0u) {
        float power = uintBitsToFloat(sample_bits & ~arc_pixel);
        vec3 color = mix(arc_color, vec3(0.95, 0.97, 1.0), smoothstep(0.3, 4.0, power));
        return background + power * color;
    }
    float coverage = float(sample_bits >> 24u) / 127.0;
    vec3 color = vec3((uvec3(sample_bits) >> uvec3(0, 6, 12)) & 63u) / 63.0;
    vec3 light = color * color * 4.0;
    if ((sample_bits & lens_mask) != 0u) {
        vec2 refracted = uv + lens_offset(sample_bits) / displaySize();
        vec3 through = resolved_radiance(clamp(refracted, 0.0, 1.0));
        light = 0.67 * through + light;
    }
    return mix(background, light, coverage);
}
#endif

in vec2 uv;
// colortex12 combines the blurred RGB flux
// with a log-luminance guide in alpha, independent of the bloom strength.
uniform sampler2D colortex12;
layout(std430, binding = KV_BIND_METER) readonly buffer Meter {
    vec4 exposure;
};

// Final display-referred sRGB output written to the screen framebuffer.
layout(location = 0) out vec4 final_display_out;

vec3 expose_scene(vec3 linear_hdr) {
    // Both controls are in stops. The local correction is a gain applied
    // on top of that global exposure, never fed back into the meter.
    float ev_stops = KV_EV;
    if (enable_auto_exposure) ev_stops += exposure.x;
    float exposure_gain = exp2(ev_stops);
    if (KV_LOCAL_EXPOSURE > 0.0) {
        vec3 log_luma_mips = vec3(textureLod(colortex12, uv, 1.0).a, textureLod(colortex12, uv, 2.0).a,
                                  textureLod(colortex12, uv, 3.0).a);
        vec4 log_luma_pyramid = vec4(log_luminance(linear_hdr), log_luma_mips);
        exposure_gain *= local_exposure_gain(log_luma_pyramid, ev_stops, KV_LOCAL_EXPOSURE);
    }

    return linear_hdr * exposure_gain * exp2(vec3(0.4, 0.0, -0.4) * KV_WARMTH);
}

vec3 environmental_grade(vec3 exposed_rgb) {
    bool eye_in_medium = isEyeInWater != 0;

    // Golden-hour / twilight warmth window around sunrise and sunset in clear Overworld weather.
    float sun_height = sunDir().y;
    float twilight_weight = KV_TWILIGHT * float(is_overworld) * smoothstep(-0.086, 0.016, sun_height)
                            * (1.0 - smoothstep(0.080, 0.30, sun_height)) * (1.0 - rainStrength);

    float exposed_luma = luminance(exposed_rgb);
    float red_minus_blue = exposed_rgb.r - exposed_rgb.b;
    float red_plus_blue = exposed_rgb.r + exposed_rgb.b;
    float warmth_mask = smoothstep(-0.14, 0.25, red_minus_blue / max(0.01, red_plus_blue));
    vec3 direct_tint =
        mix(vec3(-0.32, 0.035, 0.25), vec3(1.30, -0.045, -1.82), exposed_luma / (exposed_luma + 0.049));
    vec3 ambient_tint =
        mix(vec3(-0.32, 0.18, 0.13), vec3(0.45, 0.51, -0.52), exposed_luma / (exposed_luma + 0.055));
    vec3 twilight_tint = mix(ambient_tint, direct_tint, warmth_mask);
    vec3 white_balance =
        exp2((twilight_tint
              - warmth_mask * smoothstep(-1.7, 1.2, log2(max(exposed_luma, 1e-6))) * vec3(1.27, 1.10, 0.29))
             * twilight_weight);

    // Cool overcast grade during rain (fades out at high altitude above storms, preserves warm fire/lantern hues).
    float overcast_weight =
        is_overworld && !eye_in_medium ? rainStrength * (1.0 - smoothstep(720.0, 1580.0, cameraPosition.y)) : 0.0;
    float amber_mask = smoothstep(0.18, 0.77, red_minus_blue / max(0.008, red_plus_blue));
    vec3 rain_tint = mix(vec3(0.744, 1.048, 1.31), vec3(1.04, 0.981, 0.914), amber_mask);
    vec4 climate = viewerClimate();
    overcast_weight *= (1.0 - 0.88 * climate.y);
    vec3 graded_rgb = exposed_rgb * white_balance * mix(vec3(1.0), rain_tint, overcast_weight);

    // Subtle biome shadow tint while keeping overall luminance and warm torch highlights unchanged.
    if (!eye_in_medium && !is_end) {
        vec3 shadow_lift = climate.x * vec3(-0.03, 0.018, 0.006) + climate.y * vec3(0.17, -0.012, -0.16)
                           + climate.z * vec3(-0.11, 0.015, 0.19) + climate.w * vec3(-0.09, 0.02, 0.09);
        if (is_nether) {
            shadow_lift = KV_BIOMES * vec3(-0.12, 0.08, 0.15) * smoothstep(0.0, 0.22, fogColor.b - fogColor.r);
        }
        float lift_amount = (1.0 - 0.85 * amber_mask) * (0.28 + 0.72 / (1.0 + 6.0 * exposed_luma))
                            * (1.0 - smoothstep(0.7, 2.2, exposed_luma));
        vec3 tinted = graded_rgb * (1.0 + lift_amount * shadow_lift);
        graded_rgb = tinted * ((luminance(graded_rgb) + 1e-5) / (luminance(tinted) + 1e-5));
    }

    // Split-tone cool shadow fill vs warm highlights near sunrise/sunset.
    float sunset_weight =
        is_overworld && !eye_in_medium ? KV_TWILIGHT * (1.0 - smoothstep(0.018, 0.31, abs(sun_height))) : 0.0;
    vec3 cool_shadow_tone = mix(vec3(0.992, 1.004, 1.012), vec3(0.974, 1.003, 1.242), sunset_weight);
    vec3 warm_high_tone = mix(vec3(1.022, 1.002, 0.976), vec3(1.04, 0.956, 1.03), sunset_weight);
    float graded_luma = luminance(graded_rgb);
    float split_balance = smoothstep(0.012, 0.225, graded_luma);
    vec3 split_tone = mix(cool_shadow_tone, warm_high_tone, split_balance);
    float split_strength = 1.0 - smoothstep(0.9, 2.8, graded_luma);

    return graded_rgb * mix(vec3(1.0), split_tone, split_strength);
}

vec3 display_transform(vec3 graded_rgb) {
    vec3 display_rgb = film(graded_rgb);
    display_rgb = (display_rgb - 0.5) * KV_CONTRAST + 0.5;
    display_rgb = mix(vec3(luminance(display_rgb)), display_rgb, 1.04 * KV_SATURATION);
    return mix(display_rgb, sqrt(max(display_rgb, vec3(0.0))), nightVision);
}

void main() {
    vec3 hdr_color = resolved_radiance(uv);
#if KV_DEBUG == 0
    // Redistribute bright flux instead of adding a second highlight.
    hdr_color += KV_BLOOM * (textureLod(colortex12, uv, 0.0).rgb - bloom_flux(hdr_color));
#ifdef KV_OVERWORLD
    // Rain and lightning share a sparse display-resolution layer.
    if (rainStrength > 0.0 || flash_active()) {
        uint weather = weatherPixels[weather_index(ivec2(gl_FragCoord.xy))];
        hdr_color = weather_over_scene(weather, uv, hdr_color);
    }
#endif
    vec3 exposed = expose_scene(hdr_color);
    vec3 graded = environmental_grade(exposed);
    hdr_color = display_transform(graded);
    // 8-bit dither to prevent sky banding.
    hdr_color += (hash12(gl_FragCoord.xy) - 0.5) / 255.0;
#else
    hdr_color = pow(max(hdr_color, vec3(0.0)), vec3(1.0 / 2.2));
#endif
    final_display_out = vec4(clamp(hdr_color, 0.0, 1.0), 1.0);
}
