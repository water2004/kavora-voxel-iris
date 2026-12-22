// Iris custom images have clamp samplers. The horizontal coordinates
// of the material, sun and weather tori need periodic linear filtering.
bvec2 orSeams(vec2 p, vec2 size) {return greaterThan(abs(p+0.5-0.5*size), 0.5*size-0.5); }
vec4 periodic3D(sampler3D field, vec3 uv) {
    vec2 size = vec2(textureSize(field, 0).xy);
    vec2 p = fract(uv.xy)*size-0.5;
    vec2 f = fract(p);
    bvec2 seam = orSeams(p, size);
    if (!any(seam)) return textureLod(field, vec3(fract(uv.xy), uv.z), 0.0);
    vec2 l = (mod(floor(p), size)+0.5)/size;
    vec2 r = (mod(floor(p)+1.0, size)+0.5)/size;
    return mix(mix(textureLod(field, vec3(l, uv.z), 0.0), textureLod(field, vec3(r.x, l.y, uv.z), 0.0), f.x),
               mix(textureLod(field, vec3(l.x, r.y, uv.z), 0.0), textureLod(field, vec3(r, uv.z), 0.0), f.x), f.y);
}
vec4 periodic2D(sampler2D field, vec2 uv) {
    ivec2 size = textureSize(field, 0);
    vec2 p = fract(uv)*vec2(size)-0.5;
    if (!any(orSeams(p, vec2(size)))) return textureLod(field, fract(uv), 0.0);
    ivec2 a = ivec2(floor(p));
    vec2 f = fract(p);
    return mix(mix(texelFetch(field, a&(size-1), 0), texelFetch(field, (a+ivec2(1, 0))&(size-1), 0), f.x),
               mix(texelFetch(field, (a+ivec2(0, 1))&(size-1), 0), texelFetch(field, (a+1)&(size-1), 0), f.x), f.y);
}
