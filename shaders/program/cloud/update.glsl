#define UPDATE_CLIPMAP
#include "/lib/cloud/state.glsl"
const ivec3 workGroups=ivec3(1,1,1);
layout(local_size_x = 1, local_size_y = 1) in;
void main() {
#ifdef RESET_CLIPMAP
    validCloudState = 0;
#else
    const ivec4 pitch = ivec4(14, 36, 96, 224);
    bool reset = validCloudState == 0;
    // Integrate the timer across the Iris 3600 s wrap. A cut refreshes
    // lighting without throwing away still-resident convection templates.
    float dt = reset?0.0:mod(frameTimeCounter-lastTimer+1800.0, 3600.0)-1800.0;
    lastTimer = frameTimeCounter;
    simulationDelta = dt*KV_WIND;
    cloudClock = reset?frameTimeCounter*KV_WIND:cloudClock+simulationDelta;
    float t = cloudClock;
    vec2 drift = CLOUD_WIND*t;
    ivec2 origin = cameraPositionInt.xz-ivec2(floor(drift));
    vec2 residual = cameraPositionFract.xz-fract(drift);
    bool jump = reset;
    for (int i = 0; i<4; i++) {
        int period = pitch[i]*8;
        ivec2 remainder = ((origin%period)+period)%period;
        ivec2 center = ((origin-remainder)/period+ivec2(floor((vec2(remainder)+residual)/float(period)+0.5)))*8;
        ivec2 delta = reset?ivec2(256):clamp(center-cloudWindow[i].xy, -256, 256);
        jump = jump || any(greaterThanEqual(abs(delta), ivec2(32)));
        cloudWindow[i] = ivec4(center, delta);
        cloudResidual[i] = vec4(vec2(origin-center*pitch[i])+residual, pitch[i], 1.0/float(pitch[i]));
    }
    vec3 beam = keyDir();
    float change = reset?1.0:max(abs(lastWeather-rainStrength), abs(lastThunder-thunderStrength));
    cloudRelight = int(jump || distance(beam, previousLight.xyz)>0.03 || abs(simulationDelta)>2.0||change>0.06);
    responseMask = change>0.0021?0:change>0.00055?1:3;
    previousLight = vec4(beam, 0.0);
    lastWeather = rainStrength;
    lastThunder = thunderStrength;
    vec2 phase = vec2(origin%1000)+residual;
    cloudPhase = vec4(phase.x, mod(5.0*t, 2000.0), phase.y, 0.0);
    // Rotate in integer fifths to preserve the exact phase at the world border.
    ivec2 b = cameraPositionInt.xz;
    ivec2 axes = ivec2(4*b.x+3*b.y, -3*b.x+4*b.y);
    vec2 f = mat2(0.8, -0.6, 0.6, 0.8)*cameraPositionFract.xz;
    icePhaseUV = fract(vec4(vec2(axes%81920)*0.2+f-t*vec2(31.0, -2.0),
                          vec2(axes%491520)*0.2+f-t*vec2(18.0, 3.0))/vec4(16384.0, 16384.0, 98304.0, 98304.0));
    weatherDrift = fract(vec4(3.3, -1.4, -2.1, 2.8)*(t/32768.0));
    validCloudState = 1;
#endif
}
