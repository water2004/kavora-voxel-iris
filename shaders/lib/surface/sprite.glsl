#ifndef KV_ATLAS_SPRITE
#define KV_ATLAS_SPRITE

// Live terrain supplies unquantized bounds. Only the captured face and
// emission tables store a packed center and full extent in atlas UVs.
struct AtlasSprite {
    vec2 center;
    vec2 half_extent;
};

uvec2 sprite_rectangle(vec2 center, vec2 extent_uv) {
    return uvec2(packUnorm2x16(center), packUnorm2x16(extent_uv));
}

AtlasSprite unpack_sprite(uvec2 rect) {
    return AtlasSprite(unpackUnorm2x16(rect.x), 0.5 * unpackUnorm2x16(rect.y));
}

// Round once in the target map's texel space. Upper is exclusive.
// Callers choose the mip and filter margin for that map.
void sprite_texel_bounds(AtlasSprite sprite, vec2 atlas_size, out vec2 lower, out vec2 upper) {
    lower = round((sprite.center - sprite.half_extent) * atlas_size);
    upper = round((sprite.center + sprite.half_extent) * atlas_size);
}

#endif
