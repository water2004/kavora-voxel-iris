#include "/lib/cloud/screen.glsl"
uniform sampler2D colortex9, colortex13;
vec4 resolveCloud(vec2 uv, out float t) {
    float stop = cloudEndpoint(uv);
    vec2 raster = uv-currentJitter();
    // Open sky has no raster silhouette. Its cloud history already lies
    // on display centres, so adding raster jitter here shakes the outline.
    if (stop<CLOUD_SKY) uv = raster;
    vec2 meta = textureLod(colortex13, uv, 0.0).xy;
    t = meta.x;
    vec4 layer = textureLod(colortex9, uv, 0.0);
    // A bilinear endpoint different from this pixel means the footprint
    // straddles at least two surfaces. Gather and renormalize only here.
    if (abs(stop-meta.y)>0.025*stop+1.0) {
        ivec2 extent = textureSize(colortex13, 0);
        vec2 q = uv*vec2(extent)-0.5;
        vec2 f = fract(q);
        float total = 0.0, moment = 0.0;
        layer = vec4(0.0);
        for (int i = 0; i<4; i++) {
            ivec2 corner = ivec2(i&1, i>>1);
            ivec2 tc = clamp(ivec2(floor(q))+corner, ivec2(0), extent-1);
            vec2 m = texelFetch(colortex13, tc, 0).xy;
            vec2 w = mix(1.0-f, f, vec2(corner));
            float weight = w.x*w.y*acceptEndpoint(stop, m);
            vec4 s = texelFetch(colortex9, tc, 0);
            layer += s*weight;
            total += weight;
            moment += s.a*m.x*weight;
        }
        t = moment/max(0.000001, layer.a);
        layer /= max(total, 0.0001);
    }
    return layer;
}
