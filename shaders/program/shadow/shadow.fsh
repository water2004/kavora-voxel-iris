in vec2 tex;
in vec4 vertexColor;
flat in int material;
uniform sampler2D gtexture;
layout(location = 0) out vec4 attenuation;
/* RENDERTARGETS: 0 */
void main() {
    vec4 c = texture(gtexture, tex)*vertexColor;
    if (c.a<0.1) discard;
    vec3 tr = material == MAT_WATER ? vec3(0.74, 0.9, 0.96) : mix(vec3(1.0), c.rgb * c.rgb, c.a);
    attenuation = vec4(tr, 1.0);
}
