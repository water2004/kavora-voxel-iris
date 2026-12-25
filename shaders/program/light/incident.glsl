// The grid moves by eight blocks. Blend over one scroll step inside its
// guaranteed footprint so a scroll cannot change a ray's support abruptly.
float voxel_support(vec3 position) {
    vec3 room = vec3(extent) * 0.5 - 4.0 - abs(position);
    return smoothstep(0.0, 8.0, min(room.x, min(room.y, room.z)));
}

// The environment texture contains clouds but no solar disc. Direct sunlight
// has its own shadow query. Below the horizon use the distant ground estimate.
vec3 diffuse_boundary(vec3 direction, float skylight, float sky_escape) {
    if (is_nether) return vec3(0.0);
    vec3 dome = environment_sample(direction).rgb * KV_SKY;
    if (is_end) return dome;
    vec3 ground = ambientSky(vec3(0.0, -1.0, 0.0), skylight);
    // A ray that escapes the top of the captured scene already accounted
    // for the window or canopy. The lightmap estimates unresolved visibility.
    float access = mix(skylight * skylight, 1.0, sky_escape * smoothstep(0.0, 0.33, skylight));
    return mix(ground, dome * skyReturn(viewerClimate()) * access,
               smoothstep(-0.12, 0.12, direction.y));
}

// Analytic lights own the near field. Beyond their reach, the same
// cosine ray that carries reflected light also integrates visible emission.
// No extra emitter draw, inverse probability or second visibility test.
float traced_emission(uvec2 cell, vec3 displacement) {
    if (!indexed_lamp(cell.x)) return 1.0;
    float reach = lamp_reach(cellGlow(cell.x));
    return smoothstep(0.25, 1.0, dot(displacement, displacement) / (reach * reach));
}

vec3 world_incident(vec3 origin, vec3 direction, float skylight, float support, out float hit_distance_squared) {
    hit_distance_squared = dot(vec3(extent), vec3(extent));
    vec3 transmission = vec3(1.0);
    float sky_escape = 0.0;
    if (support > 0.0) {
        OpticalHit hit;
        if (traceWorld(origin, direction, length(vec3(extent)), hit, transmission)) {
            float weight = min(support, voxel_support(hit.point));
            Shading shaded = shade_hit(hit, direction, 0.0);
            vec3 displacement = hit.point - origin;
            hit_distance_squared = dot(displacement, displacement);
            float share = traced_emission(hit.cell, displacement);
            vec3 outgoing = shaded.outgoing - (1.0 - share) * shaded.emitted;
            vec3 incoming = transmission * outgoing;
            if (weight < 1.0) incoming = mix(diffuse_boundary(direction, skylight, 0.0), incoming, weight);
            return incoming;
        }
        vec3 room = vec3(extent) * 0.5 - sign(direction) * origin;
        vec3 distance_to_edge = room / max(abs(direction), vec3(1e-6));
        if (direction.y > 0.0 && distance_to_edge.y < min(distance_to_edge.x, distance_to_edge.z))
            sky_escape = support;
    }
    vec3 environment = diffuse_boundary(direction, skylight, sky_escape);
    return mix(vec3(1.0), transmission, support) * environment;
}
