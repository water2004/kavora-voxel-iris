// All scene inputs stay unlit until composite. Only layer 8 uses hardware blending.
/* Iris reads the symbolic buffer formats before GLSL compilation.
const int colortex0Format = RGBA16F;  // albedo and AO, then camera radiance
const int colortex1Format = RGBA16;   // shading normal, block and sky light
const int colortex2Format = RGBA8;    // LabPBR bytes, then sharp energy and film
const int colortex3Format = RGBA16;   // face normal, surface class, emission
const int colortex4Format = RGBA8;    // front dielectric tint, opacity
const int colortex5Format = RGBA16;   // interface normal, class and depth source, skylight
const int colortex6Format = RGBA16F;  // unattenuated, opaque scene radiance
const int colortex7Format = RGBA16F;  // composed HDR
const int colortex8Format = RGBA16F;  // forward transparency
const int colortex9Format = RGBA16F;  // premultiplied cloud radiance and opacity
const int colortex10Format = RGBA16F; // history RGB and previous range
const int colortex11Format = RGBA16F;
const int colortex12Format = RGBA16F;
const int colortex13Format = RG16F;  // cloud mean range and receiver distance
const int colortex14Format = RGBA16F;
const int colortex15Format = RG16F;
*/
#ifdef KV_SR
/* Composite 4 exports current-to-previous UV and device depth to SR.
const int colortex16Format = RG16F;
const int colortex17Format = R32F;
*/
const bool colortex16Clear = false;
const bool colortex17Clear = false;
#endif
#if defined(KV_UPSCALE) && defined(KV_SSGI)
/* The SDK owns resolved RGB. Its output alpha carries no scene history.
const int colortex18Format = R16F;
*/
const bool colortex18Clear = false;
#endif
#ifdef KV_SSGI
/* Persistent half-resolution temporal SSGI history and reprojection metadata.
const int colortex19Format = RGBA16F;
const int colortex20Format = RGBA16F;
*/
const bool colortex19Clear = false;
const bool colortex20Clear = false;
#endif
const bool colortex14Clear = false;
const bool colortex15Clear = false;
const bool colortex13Clear = false;
const bool colortex10Clear = false;
const bool colortex6Clear = false;
const bool colortex7Clear = false;
const bool colortex9Clear = false;
const bool colortex11Clear = false;
const bool colortex12Clear = false;
const vec4 colortex0ClearColor = vec4(0.0, 0.0, 0.0, 0.0);
const vec4 colortex5ClearColor = vec4(0.0, 0.0, 0.0, 0.0);
const vec4 colortex8ClearColor = vec4(0.0, 0.0, 0.0, 0.0);
const vec4 shadowcolor0ClearColor = vec4(1.0, 1.0, 1.0, 1.0);
const bool shadowHardwareFiltering = false;
const int shadowMapResolution = 2048; // [1024 2048 3072 4096 6144 8192]
const float shadowDistance = 112.0;   // [64.0 80.0 96.0 112.0 128.0 144.0 160.0 192.0 256.0]
const float shadowIntervalSize = 2.0;
// Iris reads the option and its value list from a single line.
// clang-format off
const float sunPathRotation = -28.0; // [-60.0 -50.0 -40.0 -35.0 -30.0 -28.0 -25.0 -20.0 -15.0 -10.0 0.0 10.0 15.0 20.0 25.0 30.0 35.0 40.0 50.0 60.0]
// clang-format on
const float wetnessHalflife = 25.0;
const float drynessHalflife = 45.0;
