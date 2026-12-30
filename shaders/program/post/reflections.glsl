#include "/lib/core/gbuffer.glsl"
#include "/lib/core/scene_depth.glsl"
#include "/lib/light/lighting.glsl"
#include "/lib/sky/sky.glsl"
#include "/lib/sky/weather.glsl"

layout(local_size_x = 8, local_size_y = 8) in;
const vec2 workGroupsRender = vec2(1.0, 1.0);
uniform sampler2D colortex0, colortex2, colortex6;
layout(rgba16) uniform image2D colorimg1;
layout(rgba32f) uniform writeonly image2D colorimg22;

#include "/lib/water/air_path.glsl"
#include "/lib/water/ripple.glsl"
#include "/lib/water/overlay.glsl"

struct Reflection {
    vec3 origin;
    vec3 direction;
    vec3 weight;
};

Reflection glossy_reflection(vec3 surface_position, vec3 view_ray, vec4 face, vec4 surface, vec4 response) {
    vec3 face_normal = octDecode(face.xy);
    vec3 shading_normal = visible_normal(face_normal, octDecode(surface.xy), -view_ray);
    // The lighting pass stores sqrt(mirror energy) in RGB and wet film in alpha.
    float film_weight = response.a;
    if (film_weight > 0.001 && face_normal.y > 0.9) {
        float pixel_footprint = 2.0 * length(surface_position) / renderSize().y;
        vec2 slope = rainPatch(camera_to_grid(surface_position), pixel_footprint, false)[2].xz;
        shading_normal = normalize(mix(shading_normal, face_normal, 0.7 * film_weight)
                                   - vec3(slope.x, 0.0, slope.y) * film_weight);
    }
    vec3 reflected = reflect(view_ray, shading_normal);
    if (dot(face_normal, reflected) < 0.0) reflected = reflect(view_ray, face_normal);
    return Reflection(surface_position + face_normal * 0.049, reflected, response.rgb * response.rgb);
}

// Water already owns its Fresnel split. Every other visible reflector
// uses the same screen trace, world fallback and sky.
vec4 reflected_light(ivec2 pixel) {
    vec2 pixel_center = vec2(pixel) + 0.5;
    vec2 uv = pixel_center * pixelSize();
    SceneHit front = front_hit(uv);
    if (!front.found) return vec4(0.0);
    InterfaceLayer layer = visible_interface(pixel, front.near_depth);
    vec4 face = texelFetch(colortex3, pixel, 0);
    if (is_water_material(layer.material)) return vec4(0.0);
    if (unpack_surface_id(face) == MAT_HAND && layer.material != MAT_HAND) return vec4(0.0);

    vec3 view_ray = worldRay(uv);
    Reflection reflection;
    float sky_access = layer.sky;
    float spread = 0.006;
    if (layer.material == MAT_NONE) {
        float roughness = texelFetch(colortex0, pixel, 0).a;
        if (roughness >= mirror_roughness_limit || !opaque_hit(uv).found) return vec4(0.0);
        spread = gloss_core(roughness);
        vec4 response = texelFetch(colortex2, pixel, 0);
        if (peak(response.rgb) <= 0.0) return vec4(0.0);
        vec4 surface = imageLoad(colorimg1, pixel);
        sky_access = surface.w;
        reflection = glossy_reflection(front.position, view_ray, face, surface, response);
    } else {
        vec3 normal = octDecode(layer.normal);
        vec3 direction = reflect(view_ray, normal);
        vec3 weight;
        if (is_window_glass(layer.material)) {
            vec3 encoded = texelFetch(colortex2, pixel, 0).rgb;
            weight = encoded * encoded;
            if (peak(weight) <= 0.0) return vec4(0.0);
        } else {
            weight = vec3(overlay_reflectance(view_ray, normal));
            direction = normalize(direction);
        }
        reflection = Reflection(front.position + normal * 0.015, direction, weight);
    }
    OpticalPath reflected = trace_air(reflection.origin, reflection.direction, sky_access, spread, pixel_center);
    if (layer.material != MAT_NONE) {
        vec3 light = reflection.weight * reflected.radiance;
        bool window = is_window_glass(layer.material);
        bool moving_reflection = reflected.receiver.z > 0.0 && luminance(light) > 0.0;
        // Other translucent sheets transmit the original opaque pixel.
        if (layer.material != MAT_HAND && (!window || moving_reflection)) {
            vec4 receiver = window ? imageLoad(colorimg1, pixel) : texelFetch(colortex23, pixel, 0);
            if (moving_reflection) receiver.z = ACTOR_RECEIVER;
            imageStore(colorimg1, pixel, receiver);
        }
        return vec4(light, reflected.travel);
    }

    // Negative alpha identifies unweighted incident light. The same
    // rough surface can show both a sharp contact and a soft distant image.
    float fraction = reflected.travel / max(1e-6, length(front.position) + reflected.travel);
    return vec4(reflected.radiance, -max(1e-6, spread * fraction));
}

void main() {
    ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
    if (KV_DEBUG != 0 || !camera_ready() || any(greaterThanEqual(pixel, ivec2(renderSize())))) return;
    imageStore(colorimg22, pixel, reflected_light(pixel));
}
