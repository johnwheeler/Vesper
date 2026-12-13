#pragma once
#include "StudioAudio.h"

// Graph changes and resets run only while audio is suspended.
bool vstHasSidechain(VSPlugin *);
int vstSidechainChannels(VSPlugin *);
bool vstPrepare(VSPlugin *, double rate, int maxFrames, bool key = false);
void vstSuspend(VSPlugin *);
void vstReset(VSPlugin *);
int vstLatency(VSPlugin *, double rate);
// The following run on the render thread with preallocated buffers.
bool vstNote(VSPlugin *, int offset, int note, int velocity);
bool vstProcess(VSPlugin *, float *inL, float *inR, float *outL, float *outR, int frames, int64_t sample, double tick,
                double tempo, double end, bool playing, bool looping, float *keyL, float *keyR);
