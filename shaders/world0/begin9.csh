#version 430 core
#define KV_OVERWORLD
layout(local_size_x=8,local_size_y=8) in;
const ivec3 workGroups=ivec3(8,8,4);
#include "/program/cloud/vertical_clearance.glsl"
