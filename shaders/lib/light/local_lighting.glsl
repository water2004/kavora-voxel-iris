vec3 diffuseField(vec3 camera_relative_position, ivec3 emitter_cell, vec3 face_normal, float sky_access,
                  float block_light, Highlight highlight, vec3 albedo, vec3 broad_specular_fraction, bool secondary,
                  out vec3 specular, out vec3 incoming) {
    vec3 voxel_position = cellSpace(camera_relative_position) + face_normal * 0.026;
    ivec3 receiver = ivec3(floor(voxel_position));
    float grid_weight = lampCoverage(camera_relative_position);
    float ambient_access = is_overworld ? sky_access : 1.0;
    incoming = ambientSky(face_normal, ambient_access);
    vec3 regional_light = grid_weight < 1.0 ? regionalLighting(camera_relative_position + face_normal * 0.026,
                                                               emitter_cell, face_normal, block_light)
                                            : vec3(0.0);
    vec3 local = regional_light;
    specular = vec3(0.0);
    if (grid_weight > 0.0) {
        float ambient_occlusion;
        vec3 bounce;
        vec3 distant = sampleLight(cellSpace(camera_relative_position) + face_normal * 0.499, face_normal,
                                   ambient_access, bounce, ambient_occlusion)
                           .rgb;
        incoming = mix(incoming, bounce * ambient_occlusion, grid_weight);
        vec3 direct = localRadiance(voxel_position, emitter_cell, face_normal, distant,
                                    lampTail(highlight, broad_specular_fraction), albedo,
                                    0.01 + peak(incoming * albedo), secondary, specular);
        vec3 unused_light = vec3(0.0);
        // The traced lobe sees the luminous geometry. Hand lights have no
        // matching world geometry and keep the complete highlight.
        specular *= broad_specular_fraction;
        if (!secondary)
            direct += movingLight(voxel_position, face_normal, false, highlight, specular, unused_light);
        else if (has_moving_lights()) {
            ivec3 cell = receiver - gridBase();
            if (inGrid(cell))
                direct += max(vec3(0.0), lampIrradiance(receiver, face_normal)
                                             - cosineResponse(lampAt(receiver), face_normal));
        }
        local = mix(regional_light, direct, grid_weight);
        specular *= grid_weight * KV_LAMPS;
    }
    return local * KV_LAMPS;
}
