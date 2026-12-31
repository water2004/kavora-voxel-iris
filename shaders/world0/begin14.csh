#version 430 core
#define KV_OVERWORLD
layout(local_size_x=8,local_size_y=8) in;
const ivec3 workGroups=ivec3(192,1,1);
const ivec2 scan_axis = ivec2(1, 0);
#include "/program/cloud/penumbra.glsl"
