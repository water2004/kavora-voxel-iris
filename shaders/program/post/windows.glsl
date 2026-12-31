#include "/lib/core/gbuffer.glsl"
#include "/lib/core/scene_depth.glsl"
#include "/lib/light/lighting.glsl"
#include "/lib/light/secondary.glsl"
#include "/lib/world/screen_trace.glsl"

layout(local_size_x = 8, local_size_y = 8) in;
const vec2 workGroupsRender = vec2(1.0, 1.0);
uniform sampler2D colortex0, colortex23;
#include "/lib/temporal/receiver.glsl"
layout(rgba8) uniform image2D colorimg4;
layout(rgba16f) uniform writeonly image2D colorimg18;
layout(rgba32f) uniform writeonly image2D colorimg21;
layout(rgba8) uniform writeonly image2D colorimg2;
layout(rgba16) uniform writeonly image2D colorimg1;

#include "/lib/world/receiver.glsl"
#include "/lib/water/window_path.glsl"
#include "/lib/water/window.glsl"

void main() {
    ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
    if (KV_DEBUG != 0 || !camera_ready() || any(greaterThanEqual(pixel, ivec2(renderSize())))) return;
    vec2 uv = (vec2(pixel) + 0.5) * pixelSize();
    float depth = front_depth(uv);
    InterfaceLayer layer = visible_interface(pixel, depth);
    if (!is_window_glass(layer.material)) return;

    SceneHit front = front_hit(uv, depth);
    int background_material = unpack_surface_id(texelFetch(colortex3, pixel, 0));
    if (!front.found || background_material == MAT_HAND) return;
    vec3 ray = worldRay(uv);
    vec3 normal = octDecode(layer.normal);
    if (max(max(abs(normal.x), abs(normal.y)), abs(normal.z)) > 0.99999) normal = round(normal);
    vec4 sprite = imageLoad(colorimg4, pixel);
    vec3 background = texelFetch(colortex0, pixel, 0).rgb;
    vec4 receiver = texelFetch(colortex23, pixel, 0);
    WindowPath path = trace_window(front.position, ray, normal, layer, sprite, opaque_hit(uv), background,
                                   receiver);
    if (reaches_water(path.target)) {
        vec2 boundary = path.target == window_water ? octEncode(path.boundary) : vec2(0.5);
        imageStore(colorimg1, pixel, vec4(octEncode(path.direction), boundary));
    } else {
        imageStore(colorimg1, pixel, receiver);
    }
    // All five stores are private to this pixel. No neighbor samples its
    // original sprite after this point. Store the print in bounded RGB.
    imageStore(colorimg4, pixel, vec4(encode_window_print(path.print_light), float(path.on_print)));
    imageStore(colorimg18, pixel, vec4(path.glass.transmission, path.apparent_distance));
    imageStore(colorimg21, pixel, vec4(path.endpoint, path.air_distance));
    imageStore(colorimg2, pixel, encode_window_reflection(path.glass.reflection, path.target));
}
