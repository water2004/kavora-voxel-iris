#include "/lib/water/wave_strength.glsl"
#include "/lib/water/ripple.glsl"

// Partial derivatives of a bilinear patch in metres. Gather order is
// (01,11,10,00). The two frequency bands are sampled in world coordinates.
vec2 patchDerivative(vec4 values, vec2 f) {
    vec2 a = vec2(values.z, values.x)-values.w;
    return a+f.yx*(values.y+values.w-values.x-values.z);
}

mat3 wavePatch(sampler2D field, vec2 p, float size, float peak, float footprint) {
    vec2 uv = fract(p/size);
    vec2 f = fract(uv*128.0-0.5);
    float scale = 128.0/size;
    vec2 dx = scale*patchDerivative(textureGather(field, uv, 2), f);
    vec2 dz = scale*patchDerivative(textureGather(field, uv, 3), f);
    vec2 speed = scale*patchDerivative(textureGather(field, uv, 1), f);
    vec2 slope = textureLod(field, uv, 0.0).zw;
    // Row y stores the spatial gradient of vertical speed = time
    // derivative of slope. Only rows xz carry spatial slope derivatives.
    return mat3(vec3(dx.x, speed.x, dz.x), vec3(dx.y, speed.y, dz.y), vec3(slope.x, 0.0, slope.y))*
        exp(-1.3*footprint*footprint/(peak*peak));
}

vec3 orthogonal(vec3 v, vec3 axis) { return v-axis*dot(v, axis); }

// The derivative of either Snell branch, eta=1 and a negative outgoing
// cosine for reflection. du and dn are changes of unit-length directions.
vec3 lobeSlope(vec3 v, vec3 n, float eta, float k, float dk, vec3 du, vec3 dn) {
    return eta*du + k*dn - n*(dk*(dot(du, n)+dot(dn, v)));
}

// Find the horizontal displacement of the water point whose outgoing ray
// still intersects the same object from the previous camera. Minimize the
// angular residual in the tangent plane with damping for folded highlights.
vec2 opticalOffset(vec3 p, float code, out float confidence) {
    bool transmitted = code >= 1.0;
    float q = min(0.999, fract(code)/0.99);
    float d = length(p);
    vec3 v = p/d;
    vec2 x = cameraPosition.xz+p.xz;
    float footprint = length(gbufferProjectionInverse[1].xyz)*2.0*d/renderSize().y/max(0.012, abs(v.y));
    mat3 wave = (KV_SWELL*wavePatch(swellTex, x, 64.0, 9.0, footprint)
               +KV_CHOP*wavePatch(chopTex, x, 16.0, 2.2, footprint))*waveStrength(x);
    wave += rainPatch(eyePoint()+p, footprint, true);
    vec3 axis = vec3(0, 1, 0)-wave[2];
    float inv = inversesqrt(dot(axis, axis));
    vec3 n = axis*inv;
    if ((isEyeInWater == 1)) { n = -n; inv = -inv; }
    float mu = max(0.005, -dot(v, n));
    float eta = transmitted ? ((isEyeInWater == 1) ? 1.333 : 1.0/1.333) : 1.0;
    float outCos = transmitted ? sqrt(max(0.0004, 1.0-eta*eta*(1.0-mu*mu))) : -mu;
    float k = eta*mu-outCos, dk = eta-eta*eta*mu/outCos;
    vec3 dir = eta*v+k*n;
    // At the previous time the slope was grad(h)-dt*grad(dh/dt).
    vec3 advect = d*frameTime*inv*orthogonal(vec3(wave[0].y, 0.0, wave[1].y), n);
    vec3 rhs = (1.0-q)*lobeSlope(v, n, eta, k, dk, orthogonal(cameraPosition-previousCameraPosition, v), advect);
    vec3 a[2];
    for (int i = 0; i<2; i++) {
        vec3 dx = i == 0 ? vec3(1, 0, 0) : vec3(0, 0, 1);
        vec3 du = orthogonal(dx, v);
        vec3 dn = -d*inv*orthogonal(wave[i]*vec3(1, 0, 1), n);
        a[i] = (1.0-q)*lobeSlope(v, n, eta, k, dk, du, dn)+q*orthogonal(dx, dir);
    }
    float h = dot(a[0], a[0])+0.013, m = dot(a[0], a[1]), r = dot(a[1], a[1])+0.013;
    vec2 b = vec2(dot(a[0], rhs), dot(a[1], rhs));
    vec2 stepXZ = vec2(b.y*m-b.x*r, b.x*m-b.y*h)/max(0.0001, h*r-m*m);
    float lengthXZ = length(stepXZ);
    vec3 residual = rhs+a[0]*stepXZ.x+a[1]*stepXZ.y;
    float error = length(residual)*renderSize().y/d;
    confidence = 1.0-0.8*smoothstep(0.4, 3.0, error+lengthXZ*6.0);
    return stepXZ*min(1.0, 0.24/max(0.0001, lengthXZ));
}
