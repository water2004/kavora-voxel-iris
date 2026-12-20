#version 430 compatibility
#define KV_OVERWORLD
layout(local_size_x=8,local_size_y=8) in;
const ivec3 workGroups=ivec3(16,16,4);
#include "/program/cloud/light.glsl"
