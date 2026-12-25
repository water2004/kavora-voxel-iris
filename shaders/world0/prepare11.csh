#version 430 core
#define KV_OVERWORLD
#define KV_WORLD_GATHER
layout(local_size_x = 32) in;
const ivec3 workGroups = ivec3(64, 40, 64);
#include "/program/light/face_gather.glsl"
