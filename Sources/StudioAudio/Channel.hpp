#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <vector>
#include <atomic>
#include <memory>
#include "VSTBridge.hpp"
#include <AudioUnit/AudioUnit.h>
#include <map>

namespace dsp {
inline float clean(float sample) {
    return std::isfinite(sample) && std::abs(sample) > 1e-25f ? sample : 0.f;
}

// A float ramp can stall a few millionths short of the target. Land exactly at
// the endpoint when the next sample can no longer advance, including at hard pan.
inline float approach(float current, float target, float slew) {
    const float next = current + slew * (target - current);
    return (next == current || std::abs(next - target) < 1e-7f) ? target : next;
}
} // namespace dsp

namespace studio {
constexpr int maxBlock = 4096;
struct Key {
    int lane = 0, velocity = 0;
};
struct Block {
    float samples[2][maxBlock]{};
    float *operator[](int side) { return samples[side]; }
    void clear(int n) {
        for (auto &buffer : samples)
            std::fill_n(buffer, n, 0.f);
    }
};
struct Input {
    Block storage;
    int frames = 0, channels = 2;
    double start = 0;
    static OSStatus pull(void *ref, AudioUnitRenderActionFlags *, const AudioTimeStamp *time, UInt32, UInt32 count,
                         AudioBufferList *data) {
        Input &self = *static_cast<Input *>(ref);
        int offset =
            time && (time->mFlags & kAudioTimeStampSampleTimeValid) ? int(time->mSampleTime - self.start) : 0;
        if (!data || data->mNumberBuffers != UInt32(self.channels) || offset < 0 || offset + int(count) > self.frames)
            return kAudio_ParamError;
        for (int i = 0; i < self.channels; ++i) {
            auto &b = data->mBuffers[i];
            float *from = self.storage[i] + offset;
            if (b.mData) {
                if (b.mDataByteSize < count * sizeof(float))
                    return kAudio_ParamError;
                std::copy_n(from, count, static_cast<float *>(b.mData));
            } else {
                b.mData = from;
            }
            b.mNumberChannels = 1;
            b.mDataByteSize = count * sizeof(float);
        }
        return noErr;
    }
};

inline bool hasKeyBus(AudioUnit unit) {
    if (!unit)
        return false;
    UInt32 count = 0, bytes = sizeof(count);
    return AudioUnitGetProperty(unit, kAudioUnitProperty_ElementCount, kAudioUnitScope_Input, 0, &count, &bytes) ==
               noErr &&
           count > 1;
}

inline void disconnect(AudioUnit unit, bool effect) {
    if (!unit)
        return;
    AudioUnitUninitialize(unit);
    if (effect) {
        AURenderCallbackStruct callback{};
        AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback,
                             sizeof(callback));
        if (hasKeyBus(unit))
            AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 1, &callback,
                                 sizeof(callback));
    }
    HostCallbackInfo info{};
    AudioUnitSetProperty(unit, kAudioUnitProperty_HostCallbacks, kAudioUnitScope_Global, 0, &info, sizeof(info));
}

// Whole-sample compensation for a plug-in's reported processing delay.
// No storage changes while the output callback runs. Reset invalidates history
// without having to clear the ring during a jump or a panic.
class Alignment {
    std::vector<std::array<float, 2>> history;
    size_t position = 0;
    size_t valid = 0;

  public:
    void reset() { position = valid = 0; }
    void prepare(int frames) {
        if (history.size() != size_t(frames))
            history = std::vector<std::array<float, 2>>(frames);
        reset();
    }
    void process(Block &block, int count) {
        if (history.empty())
            return;
        for (int i = 0; i < count; ++i) {
            auto &slot = history[position];
            float l = block[0][i], r = block[1][i];
            block[0][i] = valid < history.size() ? 0 : slot[0];
            block[1][i] = valid < history.size() ? 0 : slot[1];
            slot = {l, r};
            valid = std::min(history.size(), valid + 1);
            if (++position == history.size())
                position = 0;
        }
    }
};

inline int latency(AudioUnit unit, double rate) {
    if (!unit)
        return 0;
    Float64 seconds = 0;
    UInt32 length = sizeof(seconds);
    if (AudioUnitGetProperty(unit, kAudioUnitProperty_Latency, kAudioUnitScope_Global, 0, &seconds, &length) ||
        !std::isfinite(seconds) || seconds <= 0 || seconds > 10)
        return 0;
    return int(std::round(rate * seconds));
}

struct Insert {
    Alignment dry, keyAlignment;
    int reported = 0, source = -1, keyChannels = 0;
    bool allowsKey = false;
    std::atomic<float> mix{1};
    std::atomic<bool> bypass{false};
    float wet = -1;
    const float slew;
    AudioUnit unit = nullptr;
    VSPlugin *vst = nullptr;
    explicit Insert(double rate) : slew(float(1 - std::exp(-1 / (.006 * rate)))) {}
    void blend(Block &signal, Block &processed, int count) {
        const float target = bypass.load(std::memory_order_relaxed) ? 0 : mix.load(std::memory_order_relaxed);
        if (wet < 0)
            wet = target;
        if (wet == 0 && target == 0)
            return;
        for (int i = 0; i < count; ++i) {
            wet = dsp::approach(wet, target, slew);
            for (int side = 0; side < 2; ++side) {
                const float sample = dsp::clean(processed[side][i]);
                float &input = signal[side][i];
                input = wet == 1 ? sample : input + (sample - input) * wet;
            }
        }
    }
    ~Insert() {
        disconnect(unit, true);
        vstSuspend(vst);
    }
};
struct Channel {
    Alignment alignment, sourceAlignment;
    bool tapped = false;
    Block tap;
    int reported = 0, instrumental = 0;
    AudioUnit instrument = nullptr;
    VSPlugin *vst = nullptr;
    Block block;
    std::array<Key, 128> active{}, wanted{};
    std::atomic<float> gain{.65f}, pan{0}, sendA{0}, sendB{0}, peak{0};
    float level = .65f, balance = 0, amountA = 0, amountB = 0;
    std::vector<std::unique_ptr<Insert>> chain;
    ~Channel() {
        disconnect(instrument, false);
        vstSuspend(vst);
    }
    void reset() {
        alignment.reset();
        sourceAlignment.reset();
        for (auto &fx : chain) {
            fx->wet = -1;
            fx->dry.reset();
            fx->keyAlignment.reset();
        }
    }
    bool latencyChanged(double rate) const {
        if ((vst ? vstLatency(vst, rate) : latency(instrument, rate)) != instrumental)
            return true;
        for (auto &fx : chain)
            if ((fx->vst ? vstLatency(fx->vst, rate) : latency(fx->unit, rate)) != fx->reported)
                return true;
        return false;
    }
    int prepareAlignment(double rate) {
        instrumental = (vst ? vstLatency(vst, rate) : latency(instrument, rate));
        reported = instrumental;
        for (auto &fx : chain) {
            fx->reported = (fx->vst ? vstLatency(fx->vst, rate) : latency(fx->unit, rate));
            fx->dry.prepare(fx->reported);
            reported += fx->reported;
        }
        return reported;
    }
    void alignKeys(int offset) {
        for (auto &fx : chain) {
            fx->keyAlignment.prepare(fx->source >= 0 ? offset : 0);
            offset += fx->reported;
        }
    }
    float mixInto(float *left, float *right, int count, float slew, Block *a = nullptr, Block *b = nullptr) {
        float volume = gain.load(std::memory_order_relaxed);
        float targetPan = pan.load(std::memory_order_relaxed);
        float targetA = sendA.load(std::memory_order_relaxed);
        float targetB = sendB.load(std::memory_order_relaxed);
        float maximum = 0;
        for (int i = 0; i < count; ++i) {
            level = dsp::approach(level, volume, slew);
            balance = dsp::approach(balance, targetPan, slew);
            float l = dsp::clean(block[0][i] * level * (1 - std::max(0.f, balance)));
            float r = dsp::clean(block[1][i] * level * (1 + std::min(0.f, balance)));
            if (a && b) {
                amountA = dsp::approach(amountA, targetA, slew);
                amountB = dsp::approach(amountB, targetB, slew);
                (*a)[0][i] += l * amountA;
                (*a)[1][i] += r * amountA;
                (*b)[0][i] += l * amountB;
                (*b)[1][i] += r * amountB;
            }
            left[i] += l;
            right[i] += r;
            maximum = std::max({maximum, std::abs(l), std::abs(r)});
        }
        peak.store(std::max(maximum, peak.load(std::memory_order_relaxed) * .94f), std::memory_order_relaxed);
        return maximum;
    }
};
} // namespace studio
