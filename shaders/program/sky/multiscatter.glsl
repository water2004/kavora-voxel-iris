layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups=ivec3(8,4,1);
#include "/lib/sky/air_model.glsl"
layout(rgba16f) uniform writeonly image2D multiOut;

// Isotropic higher orders after Hillaire 2020. Average the direct single-scatter
// source and the response to unit isotropic illumination on the same directions.
void main() {
    ivec2 p = ivec2(gl_GlobalInvocationID.xy);
    ivec2 res = imageSize(multiOut);
    if (any(greaterThanEqual(p, res))) return;
    int width = res.x/2;
    float rain = float(p.x/width);
    vec2 uv = vec2(p.x%width, p.y)/vec2(width-1, res.y-1);
    float h = TOP*uv.y*uv.y;
    float q = (uv.x*31.0-12.0)/19.0;
    float lightMu = q*abs(q);
    float lightX = sqrt(max(0.0, 1.0-lightMu*lightMu));
    vec3 source = vec3(0.0), feedback = vec3(0.0);
    // Integrate uniformly in solid angle, concentrating nodes near the horizon.
    // Reflection symmetry halves the required azimuth range.
    float horizon = tangentMu(h);
    for (int j = 0; j<16; ++j) {
        float w = (float(j)+0.5)/8.0-1.0;
        bool ground = w<0.0;
        float side = ground ? 1.0+horizon : 1.0-horizon;
        float mu = horizon + w*abs(w)*side;
        float weight = abs(w)*side/(8.0*4.0);
        float span = ground ? groundDistance(h, mu) : topDistance(h, mu);
        vec4 c = mu*lightMu + lightX*sqrt(1.0-mu*mu)*vec4(0.9238795, 0.3826834, -0.3826834, -0.9238795);
        vec3 tr = vec3(1.0);
        float a = 0.0;
        for (int k = 1; k <= 20; ++k) {
            float u = float(k)/20.0;
            float b = span*(ground ? u*(2.0-u) : u*u);
            float s = 0.5*(a+b);
            float z = altitude(h, mu, s);
            vec3 density = profiles(z);
            vec3 tau = airExtinction(density, rain)*(b-a);
            vec3 stepT = exp(-tau);
            vec3 kappa = tr*airScattering(density, rain)*stepWeight(tau, stepT, b-a);
            vec4 local = ((PLANET+h)*lightMu+s*c)/(PLANET+z);
            vec3 incident = vec3(0.0);
            for (int i = 0; i<4; ++i) incident += pathToLight(z, local[i], rain, 0.00465);
            source += weight*kappa*incident*(0.25/AIR_PI);
            feedback += weight*4.0*kappa;
            tr *= stepT;
            a = b;
        }
        if (ground) {
            vec4 local = ((PLANET+h)*lightMu+span*c)/PLANET;
            for (int i = 0; i<4; ++i) {
                float cosine = max(local[i], 0.0);
                source += weight*tr*(ALBEDO/AIR_PI)*cosine*pathToLight(0.0, local[i], rain, 0.00465);
            }
            feedback += weight*4.0*tr*ALBEDO;
        }
    }
    float peak = max(feedback.x, max(feedback.y, feedback.z));
    imageStore(multiOut, p, vec4(source/max(1.0-feedback, vec3(0.001)), peak));
}
