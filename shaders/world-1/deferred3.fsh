#version 430 core
#define KV_NETHER
/* RENDERTARGETS: 11 */
#define IRRADIANCE_INPUT colortex12
const int stride = 4;
#include "/program/light/diffuse_filter.fsh"
