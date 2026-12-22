// NASA SVS Deep Star Maps 2020. See NOTICE.
uniform sampler2D galacticBand;

float stellarVisibility(vec3 d) {
    float night = (1.-smoothstep(-.25, -.055, sunDir().y))*(1.-rainStrength)*(1.-rainStrength);
    float elevation = smoothstep(.007, .21, d.y);
    float moon = smoothstep(-.99936, -.994, dot(d, sunDir()));
    return night*elevation*moon;
}

// Rotate both layers with Minecraft's celestial clock. The orientation at
// midnight is artistic. X points to the core, Y to the north galactic pole.
vec3 galacticDirection(vec3 d) {
    vec3 core = normalize(vec3(.98163, .488, .19081));
    vec3 east = normalize(vec3(-.19081, 0., .98163));
    vec3 north = normalize(cross(east, core)+.65*east);
    d.xy = mat2(-sunDir().y, -sunDir().x, sunDir().x, -sunDir().y)*d.xy;
    return vec3(dot(d, core), dot(d, north), dot(d, cross(core, north)));
}

vec3 milkyWay(vec3 g, float angle) {
    if (abs(g.y) >= .38268343) return vec3(0.);
    vec2 uv = .5+vec2(atan(g.z, g.x)*.159154943, -asin(g.y)*1.27323954);
    float edge = 1.-smoothstep(.28, .5, abs(uv.y-.5));
    // Angular footprint matches the source's 8192 samples per full circle.
    // Retrieve a broader band separately for a bounded local contrast boost.
    float lod = max(0., log2(1303.797*angle)-.46);
    vec2 pair = textureLod(galacticBand, uv, lod).rg;
    float middle = textureLod(galacticBand, uv, max(1.6, lod)).r;
    float wide = textureLod(galacticBand, uv, max(4.45, lod)).r;
    float l = .5*pair.x*pair.x;
    float ratio = clamp((middle+.037)/(wide+.037), .55, 1.53);
    float chroma = (pair.y-.28)/.45;
    vec3 colour = vec3(.83, .935, 1.22)+chroma*vec3(.89, -.13, -.76);
    float radiance = max(0., l-.002)*mix(.66, 1.41, smoothstep(.075, .37, middle));
    return max(vec3(.17), colour)*KV_GALAXY*edge*radiance*ratio/(1.+1.37*l);
}


uniform sampler2D stars;

// One cell stores a point, not a rasterized footprint. Project the subtexel
// offset onto the ray's tangent plane and integrate a small optical spot.
// Faces have a one-cell border so taps on either side see the same stars.
vec3 foregroundStars(vec3 g, float pixelAngle) {
    vec3 a = abs(g);
    int axis = a.x >= a.y && a.x >= a.z ? 0 : a.y >= a.z ? 1 : 2;
    vec3 q = axis == 0 ? g : axis == 1 ? g.yzx : g.zxy;
    int face = 2*axis+int(q.x<0.);
    int side = textureSize(stars, 0).x;
    float n = float(side-2)*.5;
    vec2 xy = clamp((q.yz/abs(q.x)+1.)*n, vec2(0.), vec2(n*2.-.0001));
    ivec2 cell = ivec2(xy);
    vec2 frac = fract(xy);
    float scale = abs(q.x)/(pixelAngle*n);
    vec3 sum = vec3(0.);
    for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
        ivec2 tap = cell+ivec2(1+i, face*side+1+j);
        vec4 hit = texelFetch(stars, tap, 0);
        if (hit.z == 0.) continue;
        vec2 delta = (vec2(i, j)+hit.xy-frac)*scale;
        float radial = dot(q.yz, delta);
        float r2 = max(0., dot(delta, delta)-radial*radial);
        float flux = hit.z*hit.z;
        float sigma = .42+(.04+.28*hit.z)*clamp(viewHeight/1080., .7, 2.5);
        float psf = exp(-.5*r2/(sigma*sigma))+.021*flux*exp(-.13*r2);
        vec3 c = vec3(.90, 1., 1.19)+(hit.w-.5)*vec3(1.22, -.15, -1.38);
        sum += c*(psf*flux*(1.26+1.83*hit.z));
    }
    return sum;
}
