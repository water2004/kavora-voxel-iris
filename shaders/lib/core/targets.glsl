// All scene inputs stay unlit until composite. Only layer 8 uses hardware blending.
/* Iris reads the symbolic buffer formats before GLSL compilation.
const int colortex0Format = RGBA16F;  // albedo and material AO, then camera radiance and roughness
const int colortex1Format = RGBA16;   // normal, light, corner AO and relief, then optical receiver at interfaces
const int colortex2Format = RGBA8;    // LabPBR, then sharp energy and puddle coverage or window reflectance
const int colortex3Format = RGBA16;   // face normal, surface class, emission
const int colortex4Format = RGBA8;    // interface color, then window print
const int colortex5Format = RGBA16;   // interface normal, class, depth source, emission, skylight
const int colortex6Format = RGBA16F;  // outgoing radiance and signed range (negative for lamp surfaces)
const int colortex7Format = RGBA16F;  // surface HDR and motion tag, excluding air in-scattering
const int colortex8Format = RGBA16F;  // forward transparency
const int colortex9Format = RGBA16F;  // premultiplied cloud radiance and opacity
const int colortex10Format = RGBA16F; // history RGB and previous range
const int colortex11Format = RGBA16F; // diffuse sample, then previous cloud layer, then horizontal bloom
const int colortex12Format = RGBA16F; // diffuse receiver, then vertical bloom and log luminance
const int colortex13Format = RG16F;  // cloud mean range and receiver distance
const int colortex14Format = RGBA16F; // fresh cloud radiance and opacity
const int colortex15Format = RG16F;  // fresh cloud range and terrain stop
*/
#ifdef KV_SR
/* Composite 4 exports current-to-previous UV and device depth to SR.
const int colortex16Format = RG16F;
const int colortex17Format = R32F;
*/
const bool colortex16Clear = false;
const bool colortex17Clear = false;
#endif
/* Regional lighting, opaque gloss and window transport, then current-frame air in-scattering.
const int colortex18Format = RGBA16F;
*/
const bool colortex18Clear = false;
/* Projected irradiance and angular moment, then window endpoints and resolved water. No history or filtering.
const int colortex21Format = RGBA32F;
*/
const bool colortex21Clear = false;
/* Solar transmission until lighting, then reflection and signed optical footprint.
const int colortex22Format = RGBA32F;
*/
const bool colortex22Clear = false;
/* Interface depth during particle drawing, then receiver motion, history class and light changes.
const int colortex23Format = RGBA8;
*/
const bool colortex23Clear = false;
#ifdef KV_DIFFUSE_TRACE
/* Half-resolution diffuse histories:
   19 = incident RGB and estimated standard error.
   20 = plane offset, geometric normal (oct), and effective sample count.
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
// Iris safe_zone uses shadowDistance as its outer box. Retain casters
// up to the 32-chunk terrain limit even at low sun angles.
const float shadowDistance = 512.0;
// Regional light queries reach 224 blocks, plus a 14-block light radius
// and the cell footprint. Keep those 15 sections in every direction.
const float voxelDistance = 240.0;
const float shadowIntervalSize = 2.0;
// Iris reads the option and its value list from a single line.
// clang-format off
const float sunPathRotation = -28.0; // [-60.0 -50.0 -40.0 -35.0 -30.0 -28.0 -25.0 -20.0 -15.0 -10.0 0.0 10.0 15.0 20.0 25.0 30.0 35.0 40.0 50.0 60.0]
// clang-format on
const float wetnessHalflife = 25.0;
const float drynessHalflife = 45.0;
