// A slow orbit and axial precession. The gas giant is closer than
// the lensed sky. At conjunction it can occult part of the belt light.
const float RADIUS = 0.626;

// Interval coverage suppresses an unstable infinity of stripes towards the
// ring plane. The same extinction profile casts a soft shadow on the globe.
float ringDensity(float r, float span) {
    float w = clamp(span, 0.004, 0.35);
    float belt = smoothstep(1.13-w, 1.19+w, r)*(1.0-smoothstep(2.62-w, 2.78+w, r));
    float gap = smoothstep(1.67-w, 1.72+w, r)*(1.0-smoothstep(1.8-w, 1.83+w, r));
    float r0 = cloudNoise(vec3(r*6.0, 0.0, 77.0), 256, false);
    float r1 = cloudNoise(vec3(r*33.0, 0.0, 51.0), 256, false)-0.5;
    float r2 = cloudNoise(vec3(r*145.0, 0.0, 19.0), 512, false)-0.5;
    float depth = mix(r0, 0.5, smoothstep(0.05, 0.22, w));
    depth += 0.62*r1*(1.0-smoothstep(0.009, 0.04, w));
    depth += 0.42*r2*(1.0-smoothstep(0.001, 0.012, w));
    return 0.302*belt*(1.0-0.94*gap)*max(0.024, 0.06+depth*depth*0.69);
}

void planetFrame(out vec3 centre, out vec3 north) {
    float azimuth = (6.28318531/1024.0)*mod(frameTimeCounter, 1024.0);
    vec3 radial = vec3(sin(azimuth), 0.0, cos(azimuth));
    vec3 up = vec3(0.0, 1.0, 0.0);
    centre = normalize(radial+up*(-0.132+0.036*sin(2.0*azimuth)));
    north = normalize(up+0.138*cross(up, radial)+(0.103-0.24*radial.z)*radial);
}

vec3 satellite(vec3 d, vec3 light, float footprint, vec3 behind) {
    vec3 centre, north;
    planetFrame(centre, north);
    float forward = saturate(dot(centre, light));
    float a = dot(d, centre);
    float h = RADIUS*RADIUS+a*a-1.0;
    float nearT = 4.0;
    if (a>0.0 && h>-0.044) {
        float t = a-sqrt(max(0.0, h));
        vec3 n = normalize(t*d-centre);
        float limb = saturate(dot(-d, n));
        float mu = dot(n, light);
        float lat = dot(north, n);
        float weight = smoothstep(-footprint, footprint, h);
        vec3 p = (t*d-centre)/RADIUS;
        float warp = cloudBody(p*0.41).x-0.5;
        float band = cloudNoise(vec3(lat*25.0+warp, 1.0, 7.0), 256, false);
        vec3 albedo = mix(vec3(0.55, 0.3, 0.24), vec3(0.97, 0.78, 0.61), band);
        float shadow = 1.0;
        float nl = dot(north, light);
        if (nl*lat<0.0 && abs(nl)>0.0001) {
            float dist = -lat/nl;
            float tau = ringDensity(length(n+light*dist), dist*0.054);
            shadow = exp(-tau/abs(nl));
        }
        vec3 ambient = vec3(0.00032, 0.00021, 0.00083)*(0.7+band*band);
        float sun = 0.024*shadow*max(0.0, mu)/(0.27+limb+abs(mu));
        vec3 color = ambient+albedo*sun;
        color += vec3(0.017, 0.015, 0.019)*exp(-limb*4.0)*smoothstep(-0.23, 0.65, mu);
        behind = mix(behind, color, weight);
        float scale = max(0.0026, footprint);
        float halo = exp(-abs(h)/scale)*(0.0026/scale);
        // Grazing column of the upper atmosphere. Backlight is mostly
        // forward-scattered at conjunction, leaving a fine coloured rim.
        float hot = smoothstep(0.65, 0.98, forward);
        float phase = exp(-9.0*max(0.0, 1.0-dot(d, light)));
        vec3 lighting = vec3(0.14, 0.093, 0.057)*phase + vec3(0.008, 0.006, 0.025)*hot;
        behind += vec3(0.019, 0.017, 0.043)*halo*(0.36+2.5*saturate(mu));
        behind += lighting*(halo+0.18*exp(-108.0*abs(h)));
        behind += 0.17*exp(-140.0*abs(h))*min(behind, vec3(0.44));
        if (h>0.0) nearT = t;
    }
    // Clip a thin, finite layer to the visible segment. Even when
    // crossing the ring plane there is a continuous visible fraction.
    const float halfH = 0.0031;
    float u = dot(north, d);
    float slope = max(0.00001, abs(u));
    float centreT = dot(north, centre)*(u<0.0 ? -1.0 : 1.0)/slope;
    float begin = max(0.0, centreT-halfH/slope);
    float end = min(nearT, centreT+halfH/slope);
    if (end <= begin) return behind;
    float t = 0.5*(begin+end);
    vec3 p = (t*d-centre)/RADIUS;
    float r = length(p);
    if (r<1.02 || r>3.14) return behind;
    float span = (t*footprint/slope+0.087*(end-begin))/RADIUS;
    float fraction = min(1.0, (end-begin)*slope/(2.0*halfH));
    float depth = ringDensity(r, span)*fraction;
    float tau = depth/max(0.031, slope);
    float z = min(0.0, dot(p, light));
    float shadow = smoothstep(0.85, 1.15, length(p-z*light));
    // Integrate exp(-distance to the light - distance to the eye)
    // along the slant path through a homogeneous slab. Transmission
    // has a removable singularity at matching incident and exit angles.
    float nl = dot(north, light);
    float i = max(0.02, abs(nl)), v = max(0.031, slope);
    float T = exp(-tau), S = exp(-depth/i);
    float L = i/(i+v)*(1.0-S*T);
    if (u*nl>0.0)
        L = abs(i-v)<0.002 ? tau*T : (S-T)*i/(i-v);
    float mu = 1.0-clamp(dot(d, light), -1.0, 1.0);
    float phase = 0.48+0.083*pow(0.054+mu, -1.32);
    vec3 dust = vec3(0.163, 0.125, 0.098)*phase*(0.012+0.988*shadow);
    return behind*T+dust*(L+0.066*(1.0-T))+
        vec3(0.018, 0.007, 0.014)*(1.0-T)*(1.0-shadow);
}
