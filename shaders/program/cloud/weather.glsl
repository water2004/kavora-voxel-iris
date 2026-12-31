#include "/lib/cloud/weather_fft.glsl"

// A workgroup owns a whole column. The first FFT barrier completes
// its reads before any lane can overwrite the row transform in place.
void main() {
    int column = int(gl_WorkGroupID.x);
    for (int row = fft_lane(); row < FFT_SIZE; row += FFT_LANES)
        fft_samples[row] = imageLoad(weatherMap, ivec2(column, row));
    inverse_weather_line();
    for (int row = fft_lane(); row < FFT_SIZE; row += FFT_LANES) {
        vec4 weather = fft_result(row);
        vec2 humidity_lift = vec2(0.44, 0.47) + vec2(0.161, 0.191) * weather.xy;
        imageStore(weatherMap, ivec2(column, row), vec4(humidity_lift, 0.32 * weather.zw));
    }
}
