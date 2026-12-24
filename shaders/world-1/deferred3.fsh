#version 430 core
#define KV_NETHER
/* RENDERTARGETS: 12 */
#define IRRADIANCE_INPUT colortex11
const int stride = 4;
#include "/program/light/diffuse_filter.fsh"
