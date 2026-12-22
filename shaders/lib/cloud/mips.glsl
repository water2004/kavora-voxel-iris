// Raw custom textures expose only level zero. Each authored mip has a
// one-texel periodic border. The mip tail is stacked along the final axis.
uniform sampler2D iceFields;
uniform sampler3D billowTex;
vec4 iceMip(vec3 uv, int i) {
    float size = float(1024>>i);
    float start = uv.z*2069.0+2048.0-2.0*size+float(2*i);
    return textureLod(iceFields, (fract(uv.xy)*size+vec2(1.0, start+1.0))/vec2(1026.0, 4138.0), 0.0);
}
vec4 iceField(vec3 uv, float lod) {
    int i = clamp(int(lod), 0, 10);
    vec4 a = iceMip(uv, i);
    if (i == 10 || lod <= 0.0) return a;
    return mix(a, iceMip(uv, i+1), fract(lod));
}
vec4 billowMip(vec3 uv, int i) {
    float size = float(128>>i);
    vec3 p = fract(uv)*size+vec3(1.0, 1.0, 257.0-2.0*size+float(2*i));
    return textureLod(billowTex, p/vec3(130.0, 130.0, 271.0), 0.0);
}
vec4 billow(vec3 uv, float lod) {
    int i = clamp(int(lod), 0, 7);
    vec4 a = billowMip(uv, i);
    if (i == 7 || lod <= 0.0) return a;
    return mix(a, billowMip(uv, i+1), fract(lod));
}
