#include "/lib/core/gbuffer.glsl"
#include "/lib/temporal/surface_tag.glsl"
#include "/lib/core/scene_depth.glsl"
#include "/lib/light/lighting.glsl"
#include "/lib/sky/sky.glsl"
#include "/lib/sky/weather.glsl"

layout(local_size_x = 8, local_size_y = 8) in;
const vec2 workGroupsRender = vec2(1.0, 1.0);
layout(rgba16) uniform image2D colorimg1;
uniform sampler2D colortex0, colortex2, colortex4, colortex6;
layout(rgba32f) uniform image2D colorimg21;
layout(rgba16f) uniform image2D colorimg18;

#include "/lib/water/window_path.glsl"
#include "/lib/water/optics.glsl"

// Every invocation owns its pixel. The water path replaces the entry
// point from the previous dispatch without touching any neighbour's data.
void main() {
    ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
    if (KV_DEBUG != 0 || !camera_ready() || any(greaterThanEqual(pixel, ivec2(renderSize())))) return;
    vec2 uv = (vec2(pixel) + 0.5) * pixelSize();
    float depth = front_depth(uv);
    InterfaceLayer layer = visible_interface(pixel, depth);
    bool through_glass = is_window_glass(layer.material);
    if (!through_glass && !is_water_material(layer.material)) return;
    if (unpack_surface_id(texelFetch(colortex3, pixel, 0)) == MAT_HAND) return;

    WaterEntry water;
    float air_distance = 0.0;
    if (through_glass) {
        int target = int(round(texelFetch(colortex2, pixel, 0).a * 255.0));
        if (!reaches_water(target)) return;
        vec4 endpoint = imageLoad(colorimg21, pixel);
        air_distance = endpoint.a;
        vec4 axes = imageLoad(colorimg1, pixel);
        vec3 direction = octDecode(axes.xy);
        vec3 normal = target == window_water ? octDecode(axes.zw) : vec3(0.0);
        ivec3 cell = ivec3(floor(camera_to_grid(endpoint.xyz) + 0.0005 * direction));
        uvec2 voxel = load_voxel(cell);
        water = WaterEntry(endpoint.xyz, direction, normal, voxel_sky_access(voxel), voxel_water_extinction(voxel.x));
    } else {
        SceneHit front = front_hit(uv, depth);
        if (!front.found) return;
        water = WaterEntry(front.position, worldRay(uv), octDecode(layer.normal), layer.sky,
                           water_extinction(layer.material, texelFetch(colortex4, pixel, 0).rgb));
    }

    SceneHit opaque = opaque_hit(uv);
    vec3 to_bed = opaque.position - water.position;
    bool behind = opaque.found && dot(to_bed, water.direction) > 0.0 && dot(to_bed, water.normal) <= 0.0;
    vec3 bed_radiance = texelFetch(colortex0, pixel, 0).rgb;
    vec4 receiver = behind ? texelFetch(colortex23, pixel, 0) : static_receiver;
    OpticalPath background = OpticalPath(bed_radiance, behind ? length(to_bed) : 0.0, receiver);
    float motion_tag;
    OpticalPath liquid = shade_water(background, water, vec2(pixel) + 0.5, motion_tag);
    if (through_glass) {
        // Keep glass as the visible layer. A printed face owns its own
        // motion, otherwise track the apparent distance through the water.
        vec4 transmission = imageLoad(colorimg18, pixel);
        if (texelFetch(colortex4, pixel, 0).a <= 0.5 && transmission.a > 0.0) {
            transmission.a += liquid.travel * WATER_ETA;
            imageStore(colorimg18, pixel, transmission);
        }
    }
    imageStore(colorimg1, pixel, liquid.receiver);
    imageStore(colorimg21, pixel, vec4(liquid.radiance, through_glass ? air_distance : motion_tag));
}
