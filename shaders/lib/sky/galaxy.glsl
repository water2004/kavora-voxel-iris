// NASA SVS Deep Star Maps 2020. See NOTICE.
uniform sampler2D galacticBand;

float stellar_visibility(vec3 view_direction) {
    float sky_visibility = 1.0 - overhead_rain();
    float night = (1.0 - smoothstep(-0.25, -0.055, world_sun_direction().y)) * sky_visibility * sky_visibility;
    float elevation = smoothstep(0.007, 0.21, view_direction.y);
    float moon = smoothstep(-0.99936, -0.994, dot(view_direction, world_sun_direction()));
    return night * elevation * moon;
}

// Rotate both layers with Minecraft's celestial clock. The orientation at
// midnight is artistic. X points to the core, Y to the north galactic pole.
vec3 galactic_view_direction(vec3 view_direction) {
    vec3 core = normalize(vec3(0.98163, 0.488, 0.19081));
    vec3 east = normalize(vec3(-0.19081, 0.0, 0.98163));
    vec3 north = normalize(cross(east, core) + 0.65 * east);
    vec2 sun = world_sun_direction().xy;
    view_direction.xy = mat2(-sun.y, -sun.x, sun.x, -sun.y) * view_direction.xy;
    return vec3(dot(view_direction, core), dot(view_direction, north), dot(view_direction, cross(core, north)));
}

vec3 milky_way(vec3 galactic_direction, float angle) {
    if (abs(galactic_direction.y) >= 0.38268343) return vec3(0.0);
    vec2 uv = 0.5
              + vec2(atan(galactic_direction.z, galactic_direction.x) * 0.159154943,
                     -asin(galactic_direction.y) * 1.27323954);
    float edge = 1.0 - smoothstep(0.28, 0.5, abs(uv.y - 0.5));
    // Angular footprint matches the source's 8192 samples per full circle.
    // Retrieve a broader band separately for a bounded local contrast boost.
    float lod = max(0.0, log2(1303.797 * angle) - 0.46);
    vec2 pair = textureLod(galacticBand, uv, lod).rg;
    float middle = textureLod(galacticBand, uv, max(1.6, lod)).r;
    float wide = textureLod(galacticBand, uv, max(4.45, lod)).r;
    float stellar_luminance = 0.5 * pair.x * pair.x;
    float ratio = clamp((middle + 0.037) / (wide + 0.037), 0.55, 1.53);
    float chroma = (pair.y - 0.28) / 0.45;
    vec3 colour = vec3(0.83, 0.935, 1.22) + chroma * vec3(0.89, -0.13, -0.76);
    float radiance = max(0.0, stellar_luminance - 0.002) * mix(0.66, 1.41, smoothstep(0.075, 0.37, middle));
    return max(vec3(0.17), colour) * KV_GALAXY * edge * radiance * ratio / (1.0 + 1.37 * stellar_luminance);
}

uniform sampler2D stars;

// One cell stores a point, not a rasterized footprint. Project the subtexel
// offset onto the ray's tangent plane and integrate a small optical spot.
// Faces have a one-cell border so taps on either side see the same stars.
vec3 foreground_stars(vec3 galactic_direction) {
    vec3 absolute_direction = abs(galactic_direction);
    int axis = absolute_direction.x >= absolute_direction.y && absolute_direction.x >= absolute_direction.z ? 0
               : absolute_direction.y >= absolute_direction.z                                               ? 1
                                                                                                            : 2;
    vec3 face_direction = axis == 0   ? galactic_direction
                          : axis == 1 ? galactic_direction.yzx
                                      : galactic_direction.zxy;
    int face = 2 * axis + int(face_direction.x < 0.0);
    int side = textureSize(stars, 0).x;
    float half_extent = float(side - 2) * 0.5;
    vec2 xy = clamp((face_direction.yz / abs(face_direction.x) + 1.0) * half_extent, vec2(0.0),
                    vec2(half_extent * 2.0 - 0.0001));
    ivec2 cell = ivec2(xy);
    vec2 cell_fraction = fract(xy);
    // Both the core and halo are specified in display pixels. Upscaling
    // changes the sample spacing but must not enlarge either profile.
    float pixels_per_cell = abs(face_direction.x) / (display_pixel_angle() * half_extent);
    float height_scale = clamp(display_extent().y / 1080.0, 0.7, 2.5);
    vec3 sum = vec3(0.0);
    for (int offset_y = -1; offset_y <= 1; offset_y++)
        for (int offset_x = -1; offset_x <= 1; offset_x++) {
            ivec2 tap = cell + ivec2(1 + offset_x, face * side + 1 + offset_y);
            vec4 hit = texelFetch(stars, tap, 0);
            if (hit.z == 0.0) continue;
            vec2 delta = (vec2(offset_x, offset_y) + hit.xy - cell_fraction) * pixels_per_cell;
            float radial = dot(face_direction.yz, delta);
            float radial_distance_squared = max(0.0, dot(delta, delta) - radial * radial);
            float flux = hit.z * hit.z;
            float sigma = 0.42 + (0.04 + 0.28 * hit.z) * height_scale;
            float psf = exp(-0.5 * radial_distance_squared / (sigma * sigma))
                        + 0.021 * flux * exp(-0.13 * radial_distance_squared);
            vec3 star_color = vec3(0.90, 1.0, 1.19) + (hit.w - 0.5) * vec3(1.22, -0.15, -1.38);
            sum += star_color * (psf * flux * (1.26 + 1.83 * hit.z));
        }
    return sum;
}
