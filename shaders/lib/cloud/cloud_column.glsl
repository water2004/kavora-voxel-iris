// A world-space weather column shared by liquid clouds, precipitation and lightning.
// Only the near rings need to store it. The far field and storms use the full-precision forecast.
struct CloudColumn {
    float moisture;
    float convection;
    float deck_base;       // metres above world zero
    float deck_thickness;  // metres
};

uvec2 pack_cloud_column(CloudColumn column) {
    return pack_half4(vec4(column.moisture, column.convection, column.deck_base, column.deck_thickness));
}

CloudColumn unpack_cloud_column(uvec2 packed_column) {
    vec4 values = unpack_half4(packed_column);
    return CloudColumn(values.x, values.y, values.z, values.w);
}

float deck_water(float coverage, float thickness) {
    return coverage * (0.39 - 0.14 * rainStrength + 0.085 * saturate(thunderStrength))
           * smoothstep(100.0, 480.0, thickness);
}

// The two grids share condensation and the layered rain deck. The near grid
// also carries the distance inside the cloud for erosion and self-shadowing.
vec4 develop_cloud_sample(CloudColumn column, float height_cell, vec4 formation, float interior_depth,
                          float coverage, float water) {
    // A strong updraft cannot grow a detached crown above a dry base.
    float height_factor = smoothstep(15.0, 78.0, height_cell);
    float upper_moisture = min(column.convection, column.moisture + 0.10);
    float moisture = mix(column.moisture, upper_moisture, 0.19 + 0.54 * height_factor);
    float onset = formation.a;
    float growth = smoothstep(max(0.0, onset - 0.17), onset + 0.075, moisture);
    vec4 material = vec4(formation.rgb, interior_depth) * growth;
    if (coverage == 0.0) return material;

    // Fill the space left between plumes. Keep water and erosion type
    // premultiplied by the fraction of the cell occupied by the deck.
    float height = cloud_altitude(height_cell) - column.deck_base;
    float thickness = column.deck_thickness;
    float inward = min(height, thickness - height);
    float condensate = water * smoothstep(0.0, min(168.0, thickness * 0.43), inward);
    float layer = condensate * (1.0 - material.r);
    float crest = smoothstep(0.45 * thickness, max(1.0, thickness), height);
    material.rgb += layer * vec3(1.0, 0.295 + 0.03 * rainStrength + 0.025 * saturate(thunderStrength),
                                 0.075 + 0.26 * column.convection + 0.42 * crest);
    material.a = max(material.a, coverage * clamp(inward / 128.0, 0.0, 1.0));
    return material;
}
