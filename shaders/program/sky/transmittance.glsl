layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups=ivec3(32,12,1);
#include "/lib/sky/air_model.glsl"
layout(rgba16f) uniform writeonly image2D transOut;

void main() {
    ivec2 p = ivec2(gl_GlobalInvocationID.xy);
    ivec2 res = imageSize(transOut);
    if (any(greaterThanEqual(p, res))) return;
    vec2 uv = vec2(p)/vec2(res-1);
    float h = TOP*uv.y*uv.y;
    float last = sqrt(h*(2.0*PLANET+h)) + sqrt(TOP*(2.0*PLANET+TOP));
    float lengthKm = mix(TOP-h, last, uv.x);
    float q = (TOP-h)*(2.0*PLANET+TOP+h);
    float mu = (q-lengthKm*lengthKm)/max(0.000001, 2.0*(PLANET+h)*lengthKm);
    // Two-point quadrature on non-uniform segments resolves both the narrow
    // surface aerosol layer and long grazing paths from high altitude.
    vec3 column = vec3(0.0);
    float a = 0.0;
    for (int i = 1; i <= 32; ++i) {
        float t = float(i)/32.0;
        float b = t*t*lengthKm;
        vec2 s = a + (b-a)*vec2(0.211324865, 0.788675135);
        column += 0.5*(b-a)*(profiles(altitude(h, mu, s.x))+profiles(altitude(h, mu, s.y)));
        a = b;
    }
    // Storing the Mie column separately permits continuous weather changes.
    imageStore(transOut, p, vec4(exp(-airExtinction(column, 0.0)), column.y));
}
