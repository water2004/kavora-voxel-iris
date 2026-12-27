#version 430 core
#define KV_OVERWORLD
#include "/lib/world/shape_pool.glsl"
const uint terrain_layer = cutout_layer;
#include "/program/shadow/terrain.vsh"
