// The environment texture contains clouds but no solar disc. Direct sunlight
// has its own shadow query. Below the horizon use the distant ground estimate.
vec3 diffuse_boundary(vec3 direction, float skylight, float sky_escape) {
    if (is_nether) return vec3(0.0);
    vec3 dome = ambient_environment(direction).rgb * KV_SKY;
    if (is_end) return dome;
    vec3 ground = ambient_sky(vec3(0.0, -1.0, 0.0), skylight);
    // A ray that escapes the top of the captured scene already accounted
    // for the window or canopy. The lightmap estimates unresolved visibility.
    float access = mix(skylight * skylight, 1.0, sky_escape * smoothstep(0.0, 0.33, skylight));
    return mix(ground, dome * biome_sky_tint(viewer_climate()) * access,
               smoothstep(-0.12, 0.12, direction.y));
}

// Analytic lights own the near field. Beyond their reach, the same
// cosine ray that carries reflected light also integrates visible emission.
// No extra emitter draw, inverse probability or second visibility test.
float traced_emission(uvec2 cell, vec3 displacement) {
    if (!indexed_lamp(cell.x)) return 1.0;
    float reach = lamp_reach(cell_light_fraction(cell.x));
    return smoothstep(0.25, 1.0, dot(displacement, displacement) / (reach * reach));
}

// Surface traversal skips water interiors. Attenuate only the incident
// segment up to the water surface or the first solid, whichever is nearer.
// Refraction separately attenuates the receiver-to-camera segment.
vec3 diffuse_transmission(WaterColumn water, float elevation, float reach) {
    if (water.depth <= 0.0) return vec3(1.0);
    float travel = min(reach, water.depth / max(1e-5, elevation));
    return exp(-water.extinction * travel);
}

vec3 world_incident(vec3 origin, vec3 direction, float skylight, float support, WaterColumn water) {
    vec3 transmission = vec3(1.0);
    float sky_escape = 0.0;
    if (support > 0.0) {
        float reach = length(vec3(voxel_extent));
        OpticalHit hit;
        if (trace_world_ray(origin, direction, reach, hit, transmission)) {
            float weight = min(support, voxel_support(hit.point));
            Shading shaded = shade_hit(hit, direction, DRY, diffuse_return);
            vec3 displacement = hit.point - origin;
            float share = traced_emission(hit.cell, displacement);
            vec3 outgoing = shaded.outgoing - (1.0 - share) * shaded.emitted;
            vec3 incoming = transmission * diffuse_transmission(water, direction.y, length(displacement)) * outgoing;
            if (weight < 1.0) incoming = mix(diffuse_boundary(direction, skylight, 0.0), incoming, weight);
            return incoming;
        }
        vec3 room = vec3(voxel_extent) * 0.5 - sign(direction) * origin;
        vec3 distance_to_edge = room / max(abs(direction), vec3(1e-6));
        if (direction.y > 0.0 && distance_to_edge.y < min(distance_to_edge.x, distance_to_edge.z))
            sky_escape = support;
        transmission *= diffuse_transmission(water, direction.y, reach);
    }
    vec3 environment = diffuse_boundary(direction, skylight, sky_escape);
    return mix(vec3(1.0), transmission, support) * environment;
}
