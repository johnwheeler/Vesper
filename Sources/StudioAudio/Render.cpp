#include "StudioAudio.h"
#include "Channel.hpp"
#include <AudioUnit/AudioUnit.h>
#include <CoreAudio/CoreAudio.h>
#include <mach/mach_time.h>
#include <atomic>
#include <limits>
#include <cstring>

using namespace studio;
namespace {
struct Message {
    int64_t tick;
    int lane, track, note, velocity;
};
struct Stereo {
    UInt32 count;
    AudioBuffer buffers[2];
};
struct Context {
    double tick = 0, bpm = 124, rate = 48000, end = 0;
    bool playing = false, changed = false, loop = false;
};
OSStatus beat(void *ptr, double *b, double *tempo) {
    auto &s = *(Context *)ptr;
    if (b)
        *b = s.tick / 960;
    if (tempo)
        *tempo = s.bpm;
    return noErr;
}
OSStatus meter(void *ptr, UInt32 *delta, Float32 *num, UInt32 *den, double *down) {
    auto &s = *(Context *)ptr;
    if (num)
        *num = 4;
    if (den)
        *den = 4;
    if (down)
        *down = 4 * std::floor(s.tick / 3840);
    if (delta)
        *delta = UInt32((std::ceil(s.tick / 960) - s.tick / 960) * s.rate * 60 / s.bpm);
    return noErr;
}
OSStatus transport(void *ptr, Boolean *play, Boolean *changed, double *sample, Boolean *cycle, double *start,
                   double *end) {
    auto &s = *(Context *)ptr;
    if (play)
        *play = s.playing;
    if (changed)
        *changed = s.changed;
    if (sample)
        *sample = s.tick * s.rate * 60 / (s.bpm * 960);
    if (cycle)
        *cycle = s.loop;
    if (start)
        *start = 0;
    if (end)
        *end = s.end / 960;
    return noErr;
}
OSStatus transport2(void *ptr, Boolean *play, Boolean *record, Boolean *changed, double *sample, Boolean *cycle,
                    double *start, double *end) {
    if (record)
        *record = false;
    return transport(ptr, play, changed, sample, cycle, start, end);
}
AudioStreamBasicDescription stereo(double rate) {
    AudioStreamBasicDescription fmt{};
    fmt.mSampleRate = rate;
    fmt.mFormatID = kAudioFormatLinearPCM;
    fmt.mFormatFlags = UInt32(kAudioFormatFlagsNativeFloatPacked) | UInt32(kAudioFormatFlagIsNonInterleaved);
    fmt.mBytesPerPacket = fmt.mBytesPerFrame = sizeof(float);
    fmt.mFramesPerPacket = 1;
    fmt.mChannelsPerFrame = 2;
    fmt.mBitsPerChannel = 32;
    return fmt;
}
double wrap(double x, double length) {
    return x - length * std::floor(x / length);
}
} // namespace

struct VSPlan {
    std::vector<VSNote> notes;
    std::vector<Message> messages;
    int64_t length = 0, origin = 0, phraseLength = 0, sectionOffset = 0, longest = 0;
    double bpm = 0, startTick = 0;
    bool loop = true, play = false, quantize = false;
    uint64_t request = 0, submitted = 0;
    VSPlan *next = nullptr;
};

VSPlan *VSPrepare(const VSNote *notes, int count, int64_t length, double bpm, bool loop, int64_t origin,
                  int64_t phraseLength, int64_t sectionOffset) {
    if (length <= 0 || phraseLength <= 0 || bpm < 1)
        return nullptr;
    auto *p = new VSPlan;
    p->length = length;
    p->bpm = bpm;
    p->loop = loop;
    p->origin = origin;
    p->phraseLength = phraseLength;
    p->sectionOffset = sectionOffset;
    p->messages.reserve(2 * count);
    p->notes.reserve(count);
    for (int i = 0; i < count; i++) {
        auto n = notes[i];
        if (n.track < 0 || n.note < 0 || n.note > 127 || n.duration < 1 || n.tick < 0 || n.tick >= length)
            continue;
        if (n.lane < 0 || n.velocity < 1 || n.velocity > 127)
            continue;
        p->notes.push_back(n);
        p->longest = std::max(p->longest, n.duration);
        p->messages.push_back({n.tick, n.lane, n.track, n.note, n.velocity});
        p->messages.push_back({std::min(n.tick + n.duration, length), n.lane, n.track, n.note, 0});
    }
    std::sort(p->notes.begin(), p->notes.end(), [](const VSNote &a, const VSNote &b) { return a.tick < b.tick; });
    std::stable_sort(p->messages.begin(), p->messages.end(), [](const Message &a, const Message &b) {
        return a.tick == b.tick ? a.velocity < b.velocity : a.tick < b.tick;
    });
    return p;
}

struct VSStudio {
    double rate = 48000, msPerTime = 1;
    int frames = 256;
    AudioUnit output = nullptr;
    Context host;
    std::map<int, std::unique_ptr<Channel>> channels;
    Channel master, returnA, returnB;
    Input fxInput, keyInput;
    Block scratch;
    Channel *bus(int slot) {
        if (slot == -1)
            return &master;
        if (slot == -2)
            return &returnA;
        if (slot == -3)
            return &returnB;
        auto i = channels.find(slot);
        return i == channels.end() ? nullptr : i->second.get();
    }
    std::atomic<VSPlan *> incoming{nullptr}, retired{nullptr};
    std::atomic<int> stop{0};
    VSPlan *current = nullptr, *pending = nullptr;

    // All musical deadlines use a single unrounded sample anchor, even across loop wraps.
    double zero = 0, samplesPerTick = 1, stoppedAt = 0;
    int64_t samples = 0, changeAt = 0;
    size_t next = 0;
    bool playing = false, changed = false;
    double lastHardwareTime = -1;
    int lastFrames = 0;
    std::atomic<uint64_t> ons{0}, offs{0}, errors{0}, misses{0}, blocks{0}, sounding{0};
    std::atomic<int> activeCount{0};
    std::atomic<double> delayMs{0}, tick{0}, elapsed{0};
    std::atomic<bool> running{false}, masterOver{false};
    // The latest key wins. The UI never touches plug-ins or scheduled events.
    std::atomic<uint64_t> previewRequest{0};
    std::atomic<bool> held{false};
    struct Preview {
        int slot = -1;
        int note = -1;
        int64_t earliestOff = 0, latestOff = 0;
        bool matches(int track, int pitch) const { return slot == track && note == pitch; }
    } preview;
    bool tracing = false;
    int measure = 0;
    uint64_t silent = 0;
    std::atomic<uint64_t> overruns{0}, longestSilent{0};
    std::atomic<double> maximumMs{0}, maximumLevel{0};
    std::array<VSTrace, 32768> trace{};
    int traceCount = 0;

    VSStudio(double sr) : rate(sr) {
        mach_timebase_info_data_t tb;
        mach_timebase_info(&tb);
        msPerTime = double(tb.numer) / tb.denom / 1e6;
    }
    void retire(VSPlan *p) {
        if (!p)
            return;
        p->next = retired.load(std::memory_order_relaxed);
        while (!retired.compare_exchange_weak(p->next, p, std::memory_order_release, std::memory_order_relaxed)) {
        }
    }
    void dispatch(Channel &channel, int offset, int track, int note, int velocity) {
        if (velocity) {
            ons++;
            activeCount++;
        } else {
            offs++;
            activeCount--;
        }
        if (channel.vst) {
            if (!vstNote(channel.vst, offset, note, velocity))
                errors++;
        } else if (channel.instrument) {
            if (MusicDeviceMIDIEvent(channel.instrument, velocity ? 0x90 : 0x80, note, velocity, offset))
                errors++;
        }
        if (tracing && traceCount < int(trace.size()))
            trace[traceCount++] = {samples + offset, track, note, velocity};
    }
    // Timeline keys and the audition key share one MIDI port. Never turn off
    // a note still owned by playback when a piano key is released.
    void endPreview(int offset) {
        if (preview.slot < 0)
            return;
        auto *channel = bus(preview.slot);
        if (channel && !channel->active[preview.note].velocity)
            dispatch(*channel, offset, preview.slot, preview.note, 0);
        preview = {};
    }
    void updatePreview() {
        const auto command = previewRequest.exchange(0, std::memory_order_acquire);
        if (command ||
            (preview.slot >= 0 && (samples >= preview.latestOff ||
                                   (samples >= preview.earliestOff && !held.load(std::memory_order_relaxed)))))
            endPreview(0);
        if (!command || command == UINT64_MAX)
            return;
        const int track = int(command >> 16), note = int(command >> 8) & 127, velocity = int(command & 127);
        auto *channel = bus(track);
        if (!channel || (!channel->vst && !channel->instrument))
            return;
        if (channel->active[note].velocity)
            dispatch(*channel, 0, track, note, 0);
        dispatch(*channel, 0, track, note, velocity);
        // Let quick clicks sound, and cap a lost key-up even after focus loss.
        const bool pressed = (command & 128) != 0;
        preview = {track, note, samples + int64_t(rate * (pressed ? .08 : .24)), samples + int64_t(rate * 15)};
    }
    void send(int offset, int track, int lane, int note, int velocity) {
        auto *channel = bus(track);
        if (!channel)
            return;
        auto &key = channel->active[note];
        if (!velocity && !key.velocity)
            return;
        if (velocity && key.velocity)
            send(offset, track, key.lane, note, 0);
        if (preview.matches(track, note)) {
            if (!velocity) {
                key = {};
                return;
            }
            endPreview(offset);
        }
        key = {lane, velocity};
        dispatch(*channel, offset, track, note, velocity);
    }
    void release(int offset, bool hard) {
        endPreview(offset);
        for (auto &[slot, channel] : channels) {
            for (int i = 0; i < 128; ++i)
                if (channel->active[i].velocity)
                    send(offset, slot, channel->active[i].lane, i, 0);
        }
        if (hard) {
            master.reset();
            returnA.reset();
            returnB.reset();
            for (auto &[slot, channel] : channels) {
                channel->reset();
                if (auto unit = channel->instrument) {
                    MusicDeviceMIDIEvent(unit, 0xb0, 123, 0, offset);
                    MusicDeviceMIDIEvent(unit, 0xb0, 120, 0, offset);
                }
            }
        }
    }
    void reconcile(int offset, double at) {
        for (auto &[slot, channel] : channels)
            channel->wanted.fill({});
        // Starts exactly at 'at' are dispatched by the normal block iterator.
        auto first = std::lower_bound(current->notes.begin(), current->notes.end(), at - current->longest,
                                      [](const VSNote &n, double x) { return n.tick < x; });
        for (auto it = first; it != current->notes.end() && it->tick < at; ++it) {
            if (it->tick + it->duration > at)
                if (auto *channel = bus(it->track))
                    channel->wanted[it->note] = {it->lane, it->velocity};
        }
        for (auto &[slot, channel] : channels) {
            for (int i = 0; i < 128; ++i) {
                auto &active = channel->active[i];
                auto &wanted = channel->wanted[i];
                if (active.velocity && (active.velocity != wanted.velocity || active.lane != wanted.lane))
                    send(offset, slot, active.lane, i, 0);
            }
        }
        for (auto &[slot, channel] : channels)
            for (int i = 0; i < 128; ++i) {
                auto &wanted = channel->wanted[i];
                if (wanted.velocity && !channel->active[i].velocity)
                    send(offset, slot, wanted.lane, i, wanted.velocity);
            }
    }
    double position(int64_t frame) const {
        return playing ? std::max(0., (frame - zero) / samplesPerTick) : stoppedAt;
    }
    int64_t when(double t) const { return std::llround(zero + t * samplesPerTick); }
    void install(int offset) {
        int64_t frame = samples + offset;
        auto *p = pending;
        pending = nullptr;
        double pos = p->startTick;
        bool jump = pos >= 0;
        if (!jump) {
            pos = position(frame);
            if (current && p->quantize)
                pos = std::round(pos / 240.) * 240.;
            if (current && (current->origin != p->origin || current->length != p->length)) {
                double local = wrap(pos + current->origin - p->origin, p->phraseLength);
                pos = local + p->sectionOffset;
                if (pos >= p->length)
                    pos = 0;
            }
        }
        pos = wrap(pos, p->length);
        if (jump || !p->play)
            release(offset, jump);
        // Preserve the fractional sample error when switching at a rounded grid point.
        double anchor = double(frame);
        if (!jump && p->quantize && playing)
            anchor = zero + std::round(position(frame) / 240.) * 240. * samplesPerTick;
        retire(current);
        current = p;
        samplesPerTick = rate * 60. / (960 * p->bpm);
        zero = anchor - pos * samplesPerTick;
        playing = p->play;
        stoppedAt = pos;
        changed = true;
        next = std::lower_bound(p->messages.begin(), p->messages.end(), pos,
                                [](const Message &m, double t) { return m.tick < t; }) -
               p->messages.begin();
        if (playing)
            reconcile(offset, pos);
        double since = (mach_absolute_time() - p->submitted) * msPerTime;
        delayMs.store(since + 1000. * offset / rate);
    }
    void advance(int64_t end) {
        if (!playing || !current)
            return;
        while (playing) {
            while (next < current->messages.size()) {
                auto &m = current->messages[next];
                auto frame = when(m.tick);
                if (frame >= end)
                    return;
                send(int(std::max<int64_t>(0, frame - samples)), m.track, m.lane, m.note, m.velocity);
                ++next;
            }
            auto boundary = when(current->length);
            if (boundary >= end)
                return;
            if (!current->loop) {
                playing = false;
                stoppedAt = 0;
                changed = true;
                release(int(std::max<int64_t>(0, boundary - samples)), false);
                if (pending)
                    changeAt = boundary;
                return;
            }
            zero += current->length * samplesPerTick;
            next = 0;
        }
    }
    void process(float *left, float *right, int count);
};

void VSStudio::process(float *left, float *right, int count) {
    if (count > maxBlock) {
        std::fill_n(left, count, 0);
        std::fill_n(right, count, 0);
        errors++;
        return;
    }
    for (auto &[slot, channel] : channels)
        channel->block.clear(count);
    master.block.clear(count);
    returnA.block.clear(count);
    returnB.block.clear(count);
    if (auto *p = incoming.exchange(nullptr, std::memory_order_acquire)) {
        retire(pending);
        pending = p;
        changeAt = samples;
        if (playing && current && p->quantize && p->startTick < 0) {
            double grid = (std::floor(position(samples) / 240.) + 1) * 240.;
            changeAt = std::max(samples, when(grid));
        }
    }
    if (int action = stop.exchange(0)) {
        retire(pending);
        pending = nullptr;
        playing = false;
        stoppedAt = 0;
        changed = true;
        release(0, action == 2);
    }
    auto end = samples + count;
    if (pending && changeAt <= samples)
        install(0);
    updatePreview();
    host = {position(samples), current ? current->bpm : 124, rate, current ? double(current->length) : 0, playing,
            changed,           current && current->loop};
    changed = false;
    if (pending && changeAt < end) {
        advance(changeAt);
        install(int(std::max<int64_t>(0, changeAt - samples)));
    }
    advance(end);
    std::fill_n(left, count, 0);
    std::fill_n(right, count, 0);
    float smooth = 1.f - std::exp(-1.f / float(rate * .004));
    auto renderUnit = [&](AudioUnit unit, Block &destination) {
        Stereo buf{2, {{1, UInt32(count * 4), destination[0]}, {1, UInt32(count * 4), destination[1]}}};
        AudioTimeStamp time{};
        time.mSampleTime = double(samples);
        time.mFlags = kAudioTimeStampSampleTimeValid;
        AudioUnitRenderActionFlags flags = 0;
        if (AudioUnitRender(unit, &flags, &time, 0, count, reinterpret_cast<AudioBufferList *>(&buf))) {
            ++errors;
            destination.clear(count);
            return false;
        }
        if (flags & kAudioUnitRenderAction_OutputIsSilence)
            destination.clear(count);
        return true;
    };
    auto renderVST = [&](VSPlugin *plugin, Block *source, Block &destination) {
        if (vstProcess(plugin, source ? (*source)[0] : nullptr, source ? (*source)[1] : nullptr, destination[0],
                       destination[1], count, samples, host.tick, host.bpm, host.end, host.playing, host.loop,
                       keyInput.storage[0], keyInput.storage[1]))
            return true;
        ++errors;
        destination.clear(count);
        return false;
    };
    auto processChain = [&](Channel &channel) {
        bool loaded = false;
        for (auto &effect : channel.chain) {
            if (!effect->unit && !effect->vst)
                continue; // Keep a missing plug-in's slot and dry audio.
            fxInput.start = double(samples);
            fxInput.frames = count;
            for (int ch = 0; ch < 2; ++ch)
                std::copy_n(channel.block[ch], count, fxInput.storage[ch]);
            if (effect->source >= 0) {
                keyInput.start = fxInput.start;
                keyInput.frames = count;
                keyInput.channels = effect->keyChannels;
                if (auto *source = bus(effect->source)) {
                    for (int ch = 0; ch < 2; ++ch)
                        std::copy_n(source->tap[ch], count, keyInput.storage[ch]);
                } else {
                    keyInput.storage.clear(count);
                }
                effect->keyAlignment.process(keyInput.storage, count);
                if (effect->keyChannels == 1)
                    for (int i = 0; i < count; ++i)
                        keyInput.storage[0][i] = (keyInput.storage[0][i] + keyInput.storage[1][i]) * .5f;
            }
            effect->dry.process(channel.block, count);
            if (effect->vst ? !renderVST(effect->vst, &fxInput.storage, scratch) : !renderUnit(effect->unit, scratch))
                continue;
            loaded = true;
            effect->blend(channel.block, scratch, count);
        }
        return loaded;
    };
    // Tap every requested source before processing ANY inserts. The sidechain
    // stays independent of faders, mute, solo, effects and visual track order.
    for (auto &[slot, channel] : channels) {
        if (channel->vst)
            renderVST(channel->vst, nullptr, channel->block);
        else if (channel->instrument)
            renderUnit(channel->instrument, channel->block);
        channel->sourceAlignment.process(channel->block, count);
        if (channel->tapped)
            for (int ch = 0; ch < 2; ++ch)
                std::copy_n(channel->block[ch], count, channel->tap[ch]);
    }
    for (auto &[slot, channel] : channels) {
        if (!channel->vst && !channel->instrument) {
            channel->peak.store(0.f, std::memory_order_relaxed);
            continue;
        }
        processChain(*channel);
        channel->alignment.process(channel->block, count);
        channel->mixInto(master.block[0], master.block[1], count, smooth, &returnA.block, &returnB.block);
    }
    master.alignment.process(master.block, count);
    for (auto *aux : {&returnA, &returnB}) {
        // An empty or unavailable return must never double the direct mix.
        if (!processChain(*aux)) {
            aux->peak.store(0.f, std::memory_order_relaxed);
            aux->alignment.reset();
            continue;
        }
        aux->alignment.process(aux->block, count);
        aux->mixInto(master.block[0], master.block[1], count, smooth);
    }
    processChain(master);
    // Report overloads without reshaping the stereo output.
    if (master.mixInto(left, right, count, smooth) > 1.f)
        masterOver.store(true, std::memory_order_relaxed);
    samples = end;
    tick.store(position(samples));
    elapsed.store(double(samples));
    running.store(playing);
    blocks++;
    // Acknowledging the request is the publication barrier for its first block.
    // Otherwise the UI can mistake the old stopped flag for an immediate song end.
    if (current)
        sounding.store(current->request, std::memory_order_release);
}

static OSStatus render(void *ptr, AudioUnitRenderActionFlags *, const AudioTimeStamp *time, UInt32, UInt32 frames,
                       AudioBufferList *data) {
    auto *s = static_cast<VSStudio *>(ptr);
    if (!data || data->mNumberBuffers < 2)
        return kAudio_ParamError;
    if (time->mFlags & kAudioTimeStampSampleTimeValid) {
        double stamp = time->mSampleTime;
        if (s->lastHardwareTime >= 0 && std::abs(stamp - s->lastHardwareTime - s->lastFrames) > .5)
            s->misses++;
        s->lastHardwareTime = stamp;
        s->lastFrames = frames;
    }
    auto l = static_cast<float *>(data->mBuffers[0].mData);
    auto r = static_cast<float *>(data->mBuffers[1].mData);
    if (s->measure <= 0) {
        s->process(l, r, int(frames));
        return noErr;
    }
    uint64_t began = mach_absolute_time();
    for (int offset = 0; offset < int(frames); offset += s->measure) {
        int n = std::min(s->measure, int(frames) - offset);
        s->process(l + offset, r + offset, n);
        double maximum = s->maximumLevel.load();
        auto longest = s->longestSilent.load();
        for (int j = offset; j < offset + n; ++j) {
            double a = std::max(std::abs(l[j]), std::abs(r[j]));
            maximum = std::max(maximum, a);
            if (s->playing && a < 1e-6)
                longest = std::max(longest, ++s->silent);
            else
                s->silent = 0;
            l[j] = r[j] = 0;
        }
        s->maximumLevel = maximum;
        s->longestSilent = longest;
    }
    double spent = (mach_absolute_time() - began) * s->msPerTime;
    s->maximumMs = std::max(s->maximumMs.load(), spent);
    if (spent > 1000. * frames / s->rate)
        s->overruns++;
    return noErr;
}

VSStudio *VSCreate(double rate) {
    return new VSStudio(rate);
}
void VSCollect(VSStudio *s) {
    auto p = s->retired.exchange(nullptr, std::memory_order_acquire);
    while (p) {
        auto next = p->next;
        delete p;
        p = next;
    }
}
void VSDestroy(VSStudio *s) {
    if (!s)
        return;
    VSClose(s);
    VSCollect(s);
    delete s->current;
    delete s->pending;
    delete s->incoming.load();
    delete s;
}
int32_t VSOpen(VSStudio *s, uint32_t device, int frames) {
    VSClose(s);
    if (!device) {
        AudioObjectPropertyAddress address{kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal,
                                           kAudioObjectPropertyElementMain};
        UInt32 size = sizeof(device);
        if (auto err = AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, nullptr, &size, &device))
            return err;
    }
    AudioComponentDescription desc{kAudioUnitType_Output, kAudioUnitSubType_HALOutput, kAudioUnitManufacturer_Apple,
                                   0, 0};
    auto component = AudioComponentFindNext(nullptr, &desc);
    if (!component)
        return kAudio_ParamError;
    if (auto err = AudioComponentInstanceNew(component, &s->output))
        return err;
    auto unit = s->output;
    if (auto err = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                        &device, sizeof(device)))
        return err;
    AudioObjectPropertyAddress buf{kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeGlobal,
                                   kAudioObjectPropertyElementMain};
    UInt32 num = 0, sz = sizeof(num);
    AudioObjectGetPropertyData(device, &buf, 0, nullptr, &sz, &num);
    if (frames > 0 && num != UInt32(frames)) {
        UInt32 requested = UInt32(frames);
        if (auto err = AudioObjectSetPropertyData(device, &buf, 0, nullptr, sz, &requested))
            return err;
        AudioObjectGetPropertyData(device, &buf, 0, nullptr, &sz, &num);
    }
    s->frames = int(num);
    AudioStreamBasicDescription hw{};
    sz = sizeof(hw);
    if (auto err = AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &hw, &sz))
        return err;
    s->rate = hw.mSampleRate;
    auto format = stereo(s->rate);
    if (auto err = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &format,
                                        sizeof(format)))
        return err;
    AURenderCallbackStruct callback{render, s};
    if (auto err = AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0,
                                        &callback, sizeof(callback)))
        return err;
    return AudioUnitInitialize(unit);
}
int32_t VSStartOutput(VSStudio *s) {
    s->lastHardwareTime = -1;
    return s->output ? AudioOutputUnitStart(s->output) : kAudio_ParamError;
}
void VSStopOutput(VSStudio *s) {
    if (s->output)
        AudioOutputUnitStop(s->output);
    s->previewRequest.store(0, std::memory_order_relaxed);
    s->held.store(false, std::memory_order_relaxed);
    s->release(0, true);
    auto reset = [](Channel &channel) {
        if (channel.instrument)
            AudioUnitReset(channel.instrument, kAudioUnitScope_Global, 0);
        vstReset(channel.vst);
        for (auto &effect : channel.chain) {
            if (effect->unit)
                AudioUnitReset(effect->unit, kAudioUnitScope_Global, 0);
            vstReset(effect->vst);
        }
    };
    for (auto &[slot, channel] : s->channels)
        reset(*channel);
    reset(s->master);
    reset(s->returnA);
    reset(s->returnB);
    s->playing = false;
    s->running = false;
    s->stoppedAt = 0;
    delete s->pending;
    s->pending = nullptr;
    delete s->incoming.exchange(nullptr);
    s->stop = 0;
}
void VSClose(VSStudio *s) {
    VSStopOutput(s);
    if (s->output) {
        AudioUnitUninitialize(s->output);
        AudioComponentInstanceDispose(s->output);
        s->output = nullptr;
    }
}
double VSRate(VSStudio *s) {
    return s->rate;
}
int32_t VSFrames(VSStudio *s) {
    return s->frames;
}
void VSPreviewNote(VSStudio *s, int32_t track, int32_t note, int32_t velocity, bool hold) {
    if (track < 0 || note < 0 || note > 127 || velocity < 1 || velocity > 127)
        return;
    const auto request = (uint64_t(track) << 16) | (uint64_t(note) << 8) | (hold ? 128u : 0u) | uint64_t(velocity);
    s->held.store(hold, std::memory_order_relaxed);
    s->previewRequest.store(request, std::memory_order_release);
}
void VSReleasePreview(VSStudio *s, bool immediately) {
    s->held.store(false, std::memory_order_release);
    if (immediately)
        s->previewRequest.store(UINT64_MAX, std::memory_order_release);
}
void VSSetTracks(VSStudio *s, const int32_t *slots, int count) {
    // Build on the control thread. The render callback only looks up preallocated slots.
    std::map<int, std::unique_ptr<Channel>> next;
    for (int i = 0; i < count; ++i) {
        const auto slot = slots[i];
        if (slot < 0)
            continue;
        auto channel = std::move(s->channels[slot]);
        if (!channel)
            channel = std::make_unique<Channel>();
        next[slot] = std::move(channel);
    }
    s->channels.swap(next);
}
bool VSLatencyChanged(VSStudio *s) {
    for (auto &[slot, channel] : s->channels)
        if (channel->latencyChanged(s->rate))
            return true;
    return s->returnA.latencyChanged(s->rate) || s->returnB.latencyChanged(s->rate) ||
           s->master.latencyChanged(s->rate);
}
// Tracks meet before the send split. Both returns then meet the direct
// signal before the master inserts. All paths have the same total delay.
int32_t VSPrepareAlignment(VSStudio *s) {
    int slowest = 0, instrumentDelay = 0;
    bool keyed = false;
    for (auto &[slot, channel] : s->channels) {
        channel->tapped = false;
        channel->prepareAlignment(s->rate);
        instrumentDelay = std::max(instrumentDelay, channel->instrumental);
    }
    auto registerKeys = [&](const Channel &bus) {
        for (auto &fx : bus.chain)
            if (fx->source >= 0)
                if (auto *source = s->bus(fx->source)) {
                    source->tapped = true;
                    keyed = true;
                }
    };
    for (auto &[slot, channel] : s->channels)
        registerKeys(*channel);
    registerKeys(s->returnA);
    registerKeys(s->returnB);
    registerKeys(s->master);
    // With key inputs, align instruments at the tap, then compensate
    // previous inserts independently for each destination's detector.
    for (auto &[slot, channel] : s->channels) {
        const int lead = keyed ? instrumentDelay - channel->instrumental : 0;
        channel->sourceAlignment.prepare(lead);
        channel->alignKeys(0);
        channel->reported += lead;
        slowest = std::max(slowest, channel->reported);
    }
    for (auto &[slot, channel] : s->channels)
        channel->alignment.prepare(slowest - channel->reported);
    const int returns = std::max(s->returnA.prepareAlignment(s->rate), s->returnB.prepareAlignment(s->rate));
    for (auto *aux : {&s->returnA, &s->returnB}) {
        aux->alignment.prepare(returns - aux->reported);
        aux->alignKeys(slowest - instrumentDelay);
    }
    s->master.alignment.prepare(returns);
    const int masterDelay = s->master.prepareAlignment(s->rate);
    s->master.alignKeys(slowest - instrumentDelay + returns);
    return slowest + returns + masterDelay;
}
void VSSetMix(VSStudio *s, int slot, float gain, float pan, float sendA, float sendB) {
    if (auto *channel = s->bus(slot)) {
        channel->gain.store(std::clamp(gain, 0.f, 1.5f));
        channel->pan.store(std::clamp(pan, -1.f, 1.f));
        channel->sendA.store(std::clamp(sendA, 0.f, 1.f));
        channel->sendB.store(std::clamp(sendB, 0.f, 1.f));
    }
}
void VSSetEffect(VSStudio *s, int slot, int position, bool bypass, float mix) {
    auto *channel = s->bus(slot);
    if (!channel || position < 0 || size_t(position) >= channel->chain.size())
        return;
    auto &fx = *channel->chain[position];
    fx.bypass.store(bypass);
    fx.mix.store(std::clamp(mix, 0.f, 1.f));
}
bool VSTakeMasterOver(VSStudio *s) {
    return s->masterOver.exchange(false, std::memory_order_relaxed);
}
float VSReadMeter(VSStudio *s, int slot) {
    if (auto *channel = s->bus(slot))
        return channel->peak.load();
    return 0;
}
VSStatus VSReadStatus(VSStudio *s) {
    auto request = s->sounding.load(std::memory_order_acquire);
    return {s->tick.load(),        s->rate,        s->delayMs.load(), s->elapsed.load(), request,
            s->ons.load(),         s->offs.load(), s->blocks.load(),  s->misses.load(),  s->errors.load(),
            s->activeCount.load(), s->frames,      s->running.load()};
}
void VSStop(VSStudio *s, bool panic) {
    VSReleasePreview(s, true);
    s->stop.store(panic ? 2 : 1);
}
static OSStatus connect(VSStudio *s, AudioUnit unit, bool effect, int *keyChannels = nullptr) {
    AudioUnitUninitialize(unit);
    UInt32 block = maxBlock;
    AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &block,
                         sizeof(block));
    auto format = stereo(s->rate);
    if (auto err = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &format,
                                        sizeof(format)))
        return err;
    if (effect) {
        if (auto err = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &format,
                                            sizeof(format)))
            return err;
        AURenderCallbackStruct callback{Input::pull, &s->fxInput};
        if (auto err = AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0,
                                            &callback, sizeof(callback)))
            return err;
    }
    if (keyChannels) {
        if (!hasKeyBus(unit)) {
            disconnect(unit, effect);
            return kAudioUnitErr_InvalidElement;
        }
        auto input = format;
        OSStatus err = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &input,
                                            sizeof(input));
        if (err != noErr) {
            input.mChannelsPerFrame = 1;
            err = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &input,
                                       sizeof(input));
        }
        AURenderCallbackStruct callback{Input::pull, &s->keyInput};
        if (err == noErr)
            err = AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 1,
                                       &callback, sizeof(callback));
        if (err != noErr) {
            disconnect(unit, effect);
            return err;
        }
        *keyChannels = int(input.mChannelsPerFrame);
    }
    HostCallbackInfo cb{&s->host, beat, meter, transport, transport2};
    AudioUnitSetProperty(unit, kAudioUnitProperty_HostCallbacks, kAudioUnitScope_Global, 0, &cb, sizeof(cb));
    if (auto err = AudioUnitInitialize(unit)) {
        disconnect(unit, effect);
        return err;
    }
    return noErr;
}
int32_t VSConnectUnit(VSStudio *s, int track, AudioUnit unit, VSPlugin *vst) {
    auto *channel = s->bus(track);
    if (track < 0 || !channel)
        return kAudio_ParamError;
    disconnect(channel->instrument, false);
    channel->instrument = nullptr;
    vstSuspend(channel->vst);
    channel->vst = nullptr;
    if (vst) {
        if (!vstPrepare(vst, s->rate, maxBlock))
            return kAudioUnitErr_FormatNotSupported;
        channel->vst = vst;
    } else if (unit) {
        if (auto err = connect(s, unit, false))
            return err;
        channel->instrument = unit;
    }
    return noErr;
}
void VSClearEffects(VSStudio *s, int slot) {
    if (auto *channel = s->bus(slot))
        channel->chain.clear();
}
bool VSCanSidechain(VSStudio *s, int slot, int index) {
    auto *channel = s->bus(slot);
    return channel && index >= 0 && size_t(index) < channel->chain.size() && channel->chain[index]->allowsKey;
}
int32_t VSAppendEffect(VSStudio *s, int slot, AudioUnit unit, VSPlugin *vst, int source) {
    auto *channel = s->bus(slot);
    if (!channel || (unit && vst))
        return kAudio_ParamError;
    auto effect = std::make_unique<Insert>(s->rate);
    OSStatus result = noErr;
    const bool key = source >= 0;
    if (key && (source == slot || !s->bus(source))) {
        result = kAudio_ParamError;
    } else if (vst) {
        effect->allowsKey = vstHasSidechain(vst);
        if (vstPrepare(vst, s->rate, maxBlock, key)) {
            effect->vst = vst;
            effect->keyChannels = vstSidechainChannels(vst);
        } else {
            result = kAudioUnitErr_FormatNotSupported;
        }
    } else if (unit) {
        effect->allowsKey = hasKeyBus(unit);
        result = connect(s, unit, true, key ? &effect->keyChannels : nullptr);
        if (result == noErr)
            effect->unit = unit;
    }
    if (effect->unit || effect->vst)
        effect->source = source;
    channel->chain.push_back(std::move(effect));
    return result;
}
void VSFreePlan(VSPlan *p) {
    delete p;
}
void VSSubmit(VSStudio *s, VSPlan *p, uint64_t request, double startTick, bool play, bool quantize) {
    if (!p)
        return;
    p->request = request;
    p->startTick = startTick;
    p->play = play;
    p->quantize = quantize;
    p->submitted = mach_absolute_time();
    s->stop.store(0);
    delete s->incoming.exchange(p, std::memory_order_acq_rel);
    VSCollect(s);
}
void VSProcess(VSStudio *s, float *left, float *right, uint32_t frames) {
    s->process(left, right, int(frames));
}
int VSReadTrace(VSStudio *s, VSTrace *out, int capacity) {
    int count = std::min(capacity, s->traceCount);
    std::copy_n(s->trace.begin(), count, out);
    s->traceCount = 0;
    return count;
}
void VSEnableTrace(VSStudio *s, bool enabled) {
    s->tracing = enabled;
    s->traceCount = 0;
}

void VSMeasure(VSStudio *s, int slice) {
    s->measure = slice;
}
VSDiagnostics VSDiagnosticsRead(VSStudio *s) {
    return {s->overruns.load(), s->longestSilent.load(), s->maximumMs.load(), s->maximumLevel.load()};
}
