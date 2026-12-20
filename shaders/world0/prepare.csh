#version 430 compatibility
#define KV_OVERWORLD
#define KV_GRID_COMPUTE
layout(local_size_x=8,local_size_y=8) in;
const ivec3 workGroups=ivec3(32,16,32);
#include "/program/light/bricks.glsl"
