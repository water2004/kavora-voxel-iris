// Shared with Voxy's JSON preprocessor. Keep this file free of GLSL declarations.
#if defined(SR_ENABLE) && SR_ENABLE == 1 && SR_CONFIG_SCHEMA_VERSION >= 3
#define KV_SR 1
#if SR_SHOULD_APPLY_SCALE == 1
#define KV_UPSCALE 1
#if SR_SHOULD_APPLY_JITTER == 1
#define KV_SR_JITTER 1
#endif
#endif
#endif

#define KV_TAA
#if defined(KV_TAA) && !defined(KV_UPSCALE)
#define KV_PACK_TAA 1
#endif
