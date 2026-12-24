#version 430 core
#define KV_END
/* RENDERTARGETS: 12 */
#define IRRADIANCE_INPUT colortex19
const int stride = 1;
#include "/program/light/diffuse_filter.fsh"
