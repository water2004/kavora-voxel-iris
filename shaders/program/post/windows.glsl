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
    if (KV_DEBUG != 0 || !camera_ready() || any(greaterThanEqual(pixel, ivec2(render_extent())))) return;
    vec2 uv = (vec2(pixel) + 0.5) * render_pixel_uv();
    float depth = front_depth(uv);
    InterfaceLayer layer = visible_interface(pixel, depth);
    if (!is_window_glass(layer.material)) return;

    SceneHit front = front_hit(uv, depth);
    int background_material = unpack_surface_id(texelFetch(colortex3, pixel, 0));
    if (!front.found || background_material == MAT_HAND) return;
    vec3 ray = world_view_ray(uv);
    vec3 normal = decode_octahedral(layer.normal);
    if (max(max(abs(normal.x), abs(normal.y)), abs(normal.z)) > 0.99999) normal = round(normal);
    WindowPane pane = WindowPane(front.position, normal, layer.material, layer.sky, imageLoad(colorimg4, pixel));
    WindowPath path = trace_window(pane, ray, opaque_hit(uv), pixel);

    // Pack the ray only after the last pane. The water pass replaces an
    // entry point with radiance and both axes with the chosen receiver.
    if (reaches_water(path.endpoint.target)) {
        vec4 axes = encode_water_axes(path.endpoint.target, path.water_direction, path.water_normal);
        imageStore(colorimg1, pixel, axes);
    } else {
        imageStore(colorimg1, pixel, path.receiver);
    }

    // No neighbouring pixel needs this sprite after the window pass.
    bool print_owns_motion = path.decoration.focus_distance > 0.0;
    imageStore(colorimg4, pixel, vec4(encode_window_print(path.decoration.radiance), float(print_owns_motion)));
    imageStore(colorimg18, pixel, vec4(path.glass.transmission, path.apparent_distance));
    imageStore(colorimg21, pixel, vec4(path.endpoint.payload, path.air_distance));
    imageStore(colorimg2, pixel, encode_window_reflection(path.glass.reflection, path.endpoint.target));
}
