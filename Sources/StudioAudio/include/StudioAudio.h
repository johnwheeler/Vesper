#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <AudioToolbox/AudioToolbox.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct VSStudio VSStudio;
typedef struct VSPlan VSPlan;
typedef struct VSPlugin VSPlugin;
typedef void (*VSResize)(void *parent, int32_t width, int32_t height);
// Only selected VST3 bundles are loaded. The Swift owner holds the instance for
// as long as the graph or an editor can reference it.
VSPlugin *VSPluginCreate(const char *path, const char *classID, bool effect, int32_t *failure);
void VSPluginDestroy(VSPlugin *);
bool VSPluginSave(VSPlugin *, void **bytes, int64_t *size);
bool VSPluginLoad(VSPlugin *, const void *bytes, int64_t size);
bool VSPluginView(VSPlugin *, void *parent, VSResize resize);
void VSPluginHide(VSPlugin *);
bool VSPluginPoll(VSPlugin *);
int32_t VSPluginParameterCount(VSPlugin *);
bool VSPluginParameter(VSPlugin *, int index, uint16_t *name, double *value);
bool VSPluginSetParameter(VSPlugin *, int index, double value);

typedef struct {
    double tick, rate, readyDelayMs, sampleTime;
    uint64_t sounding, noteOns, noteOffs, blocks, discontinuities, renderErrors;
    int32_t active, frames;
    bool playing;
} VSStatus;
typedef struct {
    int64_t tick, duration;
    int32_t lane, track, note, velocity;
} VSNote;
typedef struct {
    int64_t sample;
    int32_t track, note, velocity;
} VSTrace;
typedef struct {
    uint64_t overruns, longestSilent;
    double maximumMs, peak;
} VSDiagnostics;
void VSMeasure(VSStudio *, int slice);
VSDiagnostics VSDiagnosticsRead(VSStudio *);
VSStudio *VSCreate(double rate);
void VSDestroy(VSStudio *);
int32_t VSOpen(VSStudio *, uint32_t device, int frames);
int32_t VSStartOutput(VSStudio *);
void VSStopOutput(VSStudio *);
void VSClose(VSStudio *);
double VSRate(VSStudio *);
int32_t VSFrames(VSStudio *);
// Configure while stopped. Instruments use nonnegative persistent slots, master -1,
// shared returns -2 and -3. Live mixer parameters below are atomic.
void VSSetTracks(VSStudio *, const int32_t *slots, int count);
// Listen through a track without replacing or seeking the transport.
void VSPreviewNote(VSStudio *, int32_t track, int32_t note, int32_t velocity, bool hold);
void VSReleasePreview(VSStudio *, bool immediately);
void VSClearEffects(VSStudio *, int bus);
int32_t VSAppendEffect(VSStudio *, int bus, AudioUnit unit, VSPlugin *vst, int source);
bool VSCanSidechain(VSStudio *, int bus, int position);
void VSSetEffect(VSStudio *, int bus, int position, bool bypass, float mix);
bool VSLatencyChanged(VSStudio *);
int32_t VSPrepareAlignment(VSStudio *);
void VSSetMix(VSStudio *, int track, float gain, float pan, float sendA, float sendB);
float VSReadMeter(VSStudio *, int track);
// True if any output sample exceeded full scale since the last read.
bool VSTakeMasterOver(VSStudio *);
VSStatus VSReadStatus(VSStudio *);
void VSStop(VSStudio *, bool panic);
void VSCollect(VSStudio *);
int32_t VSConnectUnit(VSStudio *, int track, AudioUnit unit, VSPlugin *vst);
VSPlan *VSPrepare(const VSNote *, int count, int64_t length, double bpm, bool loop, int64_t origin,
                  int64_t phraseLength, int64_t sectionOffset);
void VSFreePlan(VSPlan *);
// startTick < 0 preserves phase. The render thread takes ownership.
void VSSubmit(VSStudio *, VSPlan *, uint64_t request, double startTick, bool play, bool quantize);
void VSProcess(VSStudio *, float *left, float *right, uint32_t frames);
int VSReadTrace(VSStudio *, VSTrace *out, int capacity);
void VSEnableTrace(VSStudio *, bool enabled);
#ifdef __cplusplus
}
#endif
