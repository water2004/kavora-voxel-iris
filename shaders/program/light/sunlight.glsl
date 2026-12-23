#include "/lib/light/mobile.glsl"
#include "/lib/sky/weather.glsl"
#include "/lib/light/water_sun.glsl"

void main() {
    ivec3 q = gridInvocation();
    ivec3 cell = gridBase()+q;
    uvec2 data = worldLoad(cell);
    float open = skyAccess(data);
    vec3 trans = vec3(0.0);
    vec3 p = vec3(cell)+0.5;
    if (worldKind(data) == KV_WATER) {
        float path;
        vec3 sigma = waterAttenuation(viewerClimate());
        trans = waterSunlight(p, keyDir(), refractedSun(keyDir()), sigma, path);
    } else if (open > 0.0 && worldKind(data) != KV_SOLID) {
        vec3 dir = keyDir();
        trans = shadowAt(p-eyePoint(), dir, 1);
        if (dir.y>0.04 && any(greaterThan(trans, vec3(0.01)))) {
            trans *= cloudShadow(p-eyePoint());
        }
    }
    uvec2 entry = lampAt(cell);
    if (has_moving_lights() && worldKind(data) != KV_UNKNOWN && worldKind(data) != KV_SOLID) {
        vec3 first = vec3(0.0);
        vec3 unused = vec3(0.0);
        vec3 mobile = movingLight(p, vec3(0.0), true, diffuseOnly(), unused, first);
        vec3 local = energy(entry.y);
        entry = packDirect(trans, local+mobile, first+lampMoment(entry)*luminance(local));
    } else {
        entry.x = (entry.x&0xff000000u)|packUnorm4x8(vec4(trans, 0.0));
    }
    probeData[directBase+gridIndex(q)] = entry;
}
