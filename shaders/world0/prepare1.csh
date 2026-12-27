#version 430 core
#define KV_OVERWORLD
layout(local_size_x=8,local_size_y=8,local_size_z=4) in;
const ivec3 workGroups=ivec3(16,16,8);
#include "/program/light/lamps.glsl"
