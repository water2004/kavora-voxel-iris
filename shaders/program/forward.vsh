#include "/lib/view.glsl"
out vec2 tex,lm;
out vec4 tint;
void main(){
    tex=(gl_TextureMatrix[0]*gl_MultiTexCoord0).xy;
    lm=clamp((gl_TextureMatrix[1]*gl_MultiTexCoord1).xy,0.,1.);
    tint=gl_Color;
    gl_Position=ftransform();
    gl_Position.xy+=2.*currentJitter()*gl_Position.w;
}
