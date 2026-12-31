#ifndef KV_WAVE_SPECTRUM
#define KV_WAVE_SPECTRUM

// The FFT, slope sampling and caustic projection must agree in world units.
// Resolution also sets the image dimensions in shaders.properties.
const int wave_resolution = 128;
struct WaveBand {
    float period;          // repeating tile width in blocks
    float peak_wavelength;
};
const WaveBand swell_band = WaveBand(64.0, 9.0);
const WaveBand chop_band = WaveBand(16.0, 2.2);

#endif
