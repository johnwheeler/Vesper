#include "VSTBridge.hpp"
#include "VSTSupport.hpp"
#include <CoreFoundation/CoreFoundation.h>
#include <cstdlib>

using namespace Steinberg;
using namespace Steinberg::Vst;
using namespace studio::vst;

namespace {
// Bundle factories and NSViews are opened and released on the control thread.
// Each instance has an independent component, controller and state.
struct Module {
    CFBundleRef bundle = nullptr;
    IPluginFactory *factory = nullptr;
    bool entered = false;
    template <typename Fn> Fn function(CFStringRef name) {
        return reinterpret_cast<Fn>(CFBundleGetFunctionPointerForName(bundle, name));
    }
    bool open(const char *path) {
        auto url = CFURLCreateFromFileSystemRepresentation(nullptr, reinterpret_cast<const UInt8 *>(path),
                                                           CFIndex(strlen(path)), true);
        if (!url)
            return false;
        bundle = CFBundleCreate(nullptr, url);
        CFRelease(url);
        if (!bundle || !CFBundleLoadExecutable(bundle))
            return false;
        auto entry = function<bool (*)(CFBundleRef)>(CFSTR("bundleEntry"));
        auto create = function<IPluginFactory *(*)()>(CFSTR("GetPluginFactory"));
        if (!entry || !create || !entry(bundle))
            return false;
        entered = true;
        factory = create();
        return factory != nullptr;
    }
    ~Module() {
        drop(factory);
        if (entered) {
            if (auto exit = function<bool (*)()>(CFSTR("bundleExit")))
                exit();
        }
        if (bundle)
            CFRelease(bundle);
    }
    bool find(const char *cid, bool effect, TUID &out) {
        auto *v2 = ask<IPluginFactory2>(factory, IPluginFactory2_iid);
        bool found = false;
        for (int32 i = 0; i < factory->countClasses() && !found; ++i) {
            PClassInfo info{};
            if (factory->getClassInfo(i, &info) != kResultOk || strcmp(info.category, kVstAudioEffectClass))
                continue;
            if (cid && *cid) {
                char text[33]{};
                for (int j = 0; j < 16; ++j)
                    snprintf(text + j * 2, 3, "%02X", uint8_t(info.cid[j]));
                if (strcasecmp(cid, text))
                    continue;
            }
            PClassInfo2 ext{};
            if (v2 && v2->getClassInfo2(i, &ext) == kResultOk && ext.subCategories[0]) {
                bool synth = std::strstr(ext.subCategories, "Instrument") != nullptr;
                if (effect == synth)
                    continue;
            }
            std::memcpy(out, info.cid, sizeof(TUID));
            found = true;
        }
        drop(v2);
        return found;
    }
    template <typename Type> Type *create(const TUID id, const TUID iid) {
        void *unit = nullptr;
        return factory->createInstance(id, iid, &unit) == kResultOk ? static_cast<Type *>(unit) : nullptr;
    }
};
Application application;
std::map<std::string, std::weak_ptr<Module>> modules;
std::shared_ptr<Module> moduleFor(const char *path) {
    auto &weak = modules[path];
    if (auto existing = weak.lock())
        return existing;
    auto module = std::make_shared<Module>();
    if (!module->open(path))
        return {};
    if (auto *f = ask<IPluginFactory3>(module->factory, IPluginFactory3_iid)) {
        f->setHostContext(&application);
        f->release();
    }
    weak = module;
    return module;
}
} // namespace

struct VSPlugin final : IComponentHandler, IComponentHandler2, IPlugFrame {
    std::shared_ptr<Module> module;
    IComponent *component = nullptr;
    IAudioProcessor *processor = nullptr;
    IEditController *controller = nullptr;
    IConnectionPoint *processorPort = nullptr, *controllerPort = nullptr;
    IPlugView *view = nullptr;
    void *parent = nullptr;
    VSResize resize = nullptr;
    bool resizing = false, effect = false, initialized = false, controllerReady = false, active = false,
         processing = false;
    std::atomic<uint32> refs{1};
    std::atomic<bool> dirty{false}, hasInput{false}, hasOutput{false}, refreshParameters{false};
    int count = 0;
    std::unique_ptr<Parameter[]> parameters;
    std::map<ParamID, int> byID;
    Changes input, output;
    Notes notes, outNotes;
    std::vector<AudioBusBuffers> inputs, outputs;
    int keyBus = -1, keyChannels = 0;
    double rate = 48000;
    int32 maximum = 0;
    uint32 addRef() override { return ++refs; }
    uint32 release() override { return --refs; }
    tresult queryInterface(const TUID id, void **out) override {
        if (!out)
            return kInvalidArgument;
        *out = nullptr;
        if (same(id, FUnknown_iid) || same(id, IComponentHandler_iid))
            *out = static_cast<IComponentHandler *>(this);
        else if (same(id, IComponentHandler2_iid))
            *out = static_cast<IComponentHandler2 *>(this);
        else if (same(id, IPlugFrame_iid))
            *out = static_cast<IPlugFrame *>(this);
        else
            return kNoInterface;
        addRef();
        return kResultOk;
    }
    tresult beginEdit(ParamID) override { return kResultOk; }
    tresult endEdit(ParamID) override { return kResultOk; }
    tresult performEdit(ParamID id, ParamValue value) override {
        const auto &table = byID;
        auto pos = table.find(id);
        if (pos == table.end() || !std::isfinite(value))
            return kInvalidArgument;
        parameters[pos->second].toProcessor.store(std::clamp(value, 0., 1.));
        hasInput = true;
        dirty = true;
        return kResultOk;
    }
    tresult restartComponent(int32 flags) override {
        if (flags & kParamValuesChanged) {
            refreshParameters = true;
            dirty = true;
        }
        return kResultOk;
    }
    tresult setDirty(TBool value) override {
        if (value)
            dirty = true;
        return kResultOk;
    }
    tresult requestOpenEditor(FIDString) override { return kNotImplemented; }
    tresult startGroupEdit() override { return kResultOk; }
    tresult finishGroupEdit() override { return kResultOk; }
    tresult resizeView(IPlugView *target, ViewRect *rect) override {
        if (!parent || !rect || !resize || target != view || rect->getWidth() <= 0 || rect->getHeight() <= 0)
            return kInvalidArgument;
        if (!resizing) {
            resizing = true;
            resize(parent, rect->getWidth(), rect->getHeight());
            view->onSize(rect);
            resizing = false;
        }
        return kResultOk;
    }
    int setup(const char *path, const char *cid, bool asEffect) {
        effect = asEffect;
        module = moduleFor(path);
        if (!module)
            return 1;
        TUID componentID{};
        if (!module->find(cid, effect, componentID))
            return 2;
        component = module->create<IComponent>(componentID, IComponent_iid);
        if (!component || component->initialize(&application) != kResultOk)
            return 3;
        initialized = true;
        processor = ask<IAudioProcessor>(component, IAudioProcessor_iid);
        if (!processor || processor->canProcessSampleSize(kSample32) != kResultTrue)
            return 4;
        const int ins = component->getBusCount(kAudio, kInput);
        const int outs = component->getBusCount(kAudio, kOutput);
        if ((effect && ins < 1) || (!effect && component->getBusCount(kEvent, kInput) < 1))
            return 2;
        if (outs < 1 || ins < 0 || ins > 512 || outs > 512)
            return 4;
        if (effect) {
            for (int i = 1; i < ins; ++i) {
                BusInfo info{};
                if (component->getBusInfo(kAudio, kInput, i, info) == kResultOk && info.busType == kAux) {
                    keyBus = i;
                    break;
                }
            }
        }
        inputs.resize(ins);
        outputs.resize(outs);
        controller = ask<IEditController>(component, IEditController_iid);
        if (!controller) {
            TUID controlID{};
            if (component->getControllerClassId(controlID) == kResultOk) {
                controller = module->create<IEditController>(controlID, IEditController_iid);
                if (controller) {
                    if (controller->initialize(&application) != kResultOk)
                        return 3;
                    controllerReady = true;
                    processorPort = ask<IConnectionPoint>(component, IConnectionPoint_iid);
                    controllerPort = ask<IConnectionPoint>(controller, IConnectionPoint_iid);
                    if (processorPort && controllerPort) {
                        processorPort->connect(controllerPort);
                        controllerPort->connect(processorPort);
                    }
                }
            }
        }
        if (controller) {
            controller->setComponentHandler(this);
            Stream initial;
            if (component->getState(&initial) == kResultOk) {
                initial.at = 0;
                controller->setComponentState(&initial);
            }
            count = controller->getParameterCount();
            if (count < 0 || count > 262144)
                return 3;
            parameters = std::make_unique<Parameter[]>(count);
            for (int i = 0; i < count; ++i) {
                ParameterInfo info{};
                if (controller->getParameterInfo(i, info) != kResultOk)
                    continue;
                parameters[i].id = info.id;
                byID[info.id] = i;
            }
        }
        input.prepare(count);
        output.prepare(count);
        dirty = false;
        return 0;
    }
    void stop() {
        if (processing)
            processor->setProcessing(false);
        if (active)
            component->setActive(false);
        active = processing = false;
        notes.count = 0;
    }
    bool start() {
        if (component->setActive(true) != kResultOk)
            return false;
        active = true;
        auto r = processor->setProcessing(true);
        if (r != kResultOk && r != kNotImplemented) {
            stop();
            return false;
        }
        processing = true;
        return true;
    }
    ~VSPlugin() {
        VSPluginHide(this);
        stop();
        if (processorPort && controllerPort) {
            processorPort->disconnect(controllerPort);
            controllerPort->disconnect(processorPort);
        }
        drop(processorPort);
        drop(controllerPort);
        if (controller) {
            controller->setComponentHandler(nullptr);
            if (controllerReady)
                controller->terminate();
            drop(controller);
        }
        drop(processor);
        if (initialized)
            component->terminate();
        drop(component);
    }
};
VSPlugin *VSPluginCreate(const char *path, const char *cid, bool effect, int32_t *failure) {
    if (!path || !failure)
        return nullptr;
    *failure = 3;
    try {
        auto unit = std::make_unique<VSPlugin>();
        *failure = unit->setup(path, cid, effect);
        if (!*failure)
            return unit.release();
    } catch (...) {
    }
    return nullptr;
}
void VSPluginDestroy(VSPlugin *v) {
    delete v;
}
bool VSPluginView(VSPlugin *v, void *parent, VSResize resize) {
    if (!v || !v->controller || !parent || !resize || v->view)
        return false;
    v->view = v->controller->createView(ViewType::kEditor);
    if (!v->view)
        return false;
    auto *view = v->view;
    if (view->isPlatformTypeSupported(kPlatformTypeNSView) != kResultTrue) {
        drop(v->view);
        return false;
    }
    v->parent = parent;
    v->resize = resize;
    view->setFrame(v);
    ViewRect rect{};
    if (view->getSize(&rect) == kResultOk && rect.getWidth() > 0 && rect.getHeight() > 0)
        resize(parent, rect.getWidth(), rect.getHeight());
    if (view->attached(parent, kPlatformTypeNSView) != kResultOk) {
        view->setFrame(nullptr);
        drop(v->view);
        v->parent = nullptr;
        return false;
    }
    if (view->getSize(&rect) == kResultOk)
        v->resizeView(view, &rect);
    view->onFocus(true);
    return true;
}
void VSPluginHide(VSPlugin *v) {
    if (!v || !v->view)
        return;
    v->view->onFocus(false);
    v->view->removed();
    v->view->setFrame(nullptr);
    drop(v->view);
    v->parent = nullptr;
    v->resize = nullptr;
}
bool VSPluginSave(VSPlugin *v, void **bytes, int64_t *size) {
    if (!v || !bytes || !size)
        return false;
    Stream component, controller;
    if (v->component->getState(&component) != kResultOk)
        return false;
    if (v->controller && v->controller->getState(&controller) != kResultOk)
        controller.bytes.clear();
    uint64_t header[] = {component.bytes.size(), controller.bytes.size()};
    *size = sizeof(header) + header[0] + header[1];
    auto *out = static_cast<uint8_t *>(std::malloc(*size));
    if (!out)
        return false;
    *bytes = out;
    std::memcpy(out, header, sizeof(header));
    if (header[0])
        std::memcpy(out + sizeof(header), component.bytes.data(), header[0]);
    if (header[1])
        std::memcpy(out + sizeof(header) + header[0], controller.bytes.data(), header[1]);
    return true;
}
bool VSPluginLoad(VSPlugin *v, const void *bytes, int64_t size) {
    uint64_t header[2];
    if (!v || !bytes || size < int64_t(sizeof(header)) || v->processing)
        return false;
    std::memcpy(header, bytes, sizeof(header));
    if (header[0] > Stream::capacity || header[1] > Stream::capacity ||
        sizeof(header) + header[0] + header[1] != uint64_t(size))
        return false;
    auto *data = static_cast<const uint8_t *>(bytes) + sizeof(header);
    Stream component(data, header[0]);
    if (v->component->setState(&component) != kResultOk)
        return false;
    if (v->controller) {
        component.at = 0;
        v->controller->setComponentState(&component);
        if (header[1]) {
            Stream controller(data + header[0], header[1]);
            if (v->controller->setState(&controller) != kResultOk)
                return false;
        }
    }
    v->dirty = false;
    return true;
}
int32_t VSPluginParameterCount(VSPlugin *v) {
    return v ? v->count : 0;
}
bool VSPluginParameter(VSPlugin *v, int index, uint16_t *name, double *value) {
    if (!v || index < 0 || index >= v->count || !value || !name)
        return false;
    ParameterInfo info{};
    if (v->controller->getParameterInfo(index, info) != kResultOk || (info.flags & ParameterInfo::kIsReadOnly))
        return false;
    std::copy_n(info.title, 127, name);
    name[127] = 0;
    *value = v->controller->getParamNormalized(info.id);
    return true;
}
bool VSPluginSetParameter(VSPlugin *v, int index, double value) {
    if (!v || index < 0 || index >= v->count || !std::isfinite(value) || value < 0 || value > 1)
        return false;
    auto id = v->parameters[index].id;
    if (v->controller->setParamNormalized(id, value) != kResultOk)
        return false;
    return v->performEdit(id, value) == kResultOk;
}
bool VSPluginPoll(VSPlugin *v) {
    if (!v || !v->controller)
        return false;
    bool refresh = v->refreshParameters.exchange(false);
    bool output = v->hasOutput.exchange(false);
    if (output || refresh) {
        for (int i = 0; i < v->count; ++i) {
            auto &param = v->parameters[i];
            auto value = param.toEditor.exchange(-1);
            if (refresh) {
                ParameterInfo info{};
                if (v->controller->getParameterInfo(i, info) == kResultOk &&
                    !(info.flags & ParameterInfo::kIsReadOnly))
                    v->performEdit(param.id, v->controller->getParamNormalized(param.id));
            } else if (value >= 0 && value <= 1)
                v->controller->setParamNormalized(param.id, value);
        }
    }
    return v->dirty.exchange(false);
}

bool vstHasSidechain(VSPlugin *v) {
    return v && v->keyBus >= 1;
}
int vstSidechainChannels(VSPlugin *v) {
    return v ? v->keyChannels : 0;
}
bool vstPrepare(VSPlugin *v, double rate, int frames, bool key) {
    if (!v)
        return false;
    v->stop();
    auto *c = v->component;
    auto *p = v->processor;
    const int ins = int(v->inputs.size()), outs = int(v->outputs.size());
    std::vector<SpeakerArrangement> in(ins, SpeakerArr::kEmpty), out(outs, SpeakerArr::kEmpty);
    if (v->effect)
        in[0] = SpeakerArr::kStereo;
    out[0] = SpeakerArr::kStereo;
    if (key && !vstHasSidechain(v))
        return false;
    v->keyChannels = 0;
    for (auto &input : v->inputs)
        input = AudioBusBuffers{};
    if (key)
        in[v->keyBus] = SpeakerArr::kStereo;
    p->setBusArrangements(in.data(), ins, out.data(), outs);
    SpeakerArrangement channels = 0;
    if (key) {
        auto width = [&] {
            SpeakerArrangement aux = 0;
            return p->getBusArrangement(kInput, v->keyBus, aux) == kResultOk ? int(SpeakerArr::getChannelCount(aux))
                                                                             : 0;
        };
        v->keyChannels = width();
        if (v->keyChannels != 1 && v->keyChannels != 2) {
            in[v->keyBus] = SpeakerArr::kMono;
            p->setBusArrangements(in.data(), ins, out.data(), outs);
            v->keyChannels = width();
        }
        if (v->keyChannels != 1 && v->keyChannels != 2)
            return false;
    }
    if (p->getBusArrangement(kOutput, 0, channels) != kResultOk || SpeakerArr::getChannelCount(channels) != 2)
        return false;
    if (v->effect &&
        (p->getBusArrangement(kInput, 0, channels) != kResultOk || SpeakerArr::getChannelCount(channels) != 2))
        return false;
    for (int i = 0; i < ins; ++i) {
        const bool external = key && i == v->keyBus;
        const auto result = c->activateBus(kAudio, kInput, i, (i == 0 && v->effect) || external);
        if (external && result != kResultOk)
            return false;
    }
    for (int i = 0; i < outs; ++i)
        c->activateBus(kAudio, kOutput, i, i == 0);
    for (int i = 0; i < c->getBusCount(kEvent, kInput); ++i)
        c->activateBus(kEvent, kInput, i, i == 0 && !v->effect);
    for (int i = 0; i < c->getBusCount(kEvent, kOutput); ++i)
        c->activateBus(kEvent, kOutput, i, false);
    ProcessSetup setup{kRealtime, kSample32, frames, rate};
    if (p->setupProcessing(setup) != kResultOk)
        return false;
    v->rate = rate;
    v->maximum = frames;
    return v->start();
}
void vstSuspend(VSPlugin *v) {
    if (v)
        v->stop();
}
void vstReset(VSPlugin *v) {
    if (!v || !v->processing)
        return;
    v->stop();
    v->start();
}
int vstLatency(VSPlugin *v, double rate) {
    if (!v)
        return 0;
    const auto frames = v->processor->getLatencySamples();
    return frames <= rate * 10 ? int(frames) : 0;
}
bool vstNote(VSPlugin *v, int offset, int note, int velocity) {
    Event e{};
    e.sampleOffset = offset;
    e.busIndex = 0;
    e.type = velocity ? Event::kNoteOnEvent : Event::kNoteOffEvent;
    if (velocity) {
        e.noteOn.pitch = int16(note);
        e.noteOn.velocity = float(velocity) / 127;
        e.noteOn.noteId = note;
    } else {
        e.noteOff.pitch = int16(note);
        e.noteOff.noteId = note;
    }
    return v->notes.addEvent(e) == kResultOk;
}
bool vstProcess(VSPlugin *v, float *inL, float *inR, float *outL, float *outR, int frames, int64_t sample,
                double tick, double tempo, double end, bool playing, bool looping, float *keyL, float *keyR) {
    if (!v || !v->processing || frames > v->maximum)
        return false;
    ProcessContext context{};
    context.state = ProcessContext::kProjectTimeMusicValid | ProcessContext::kBarPositionValid |
                    ProcessContext::kTempoValid | ProcessContext::kTimeSigValid | ProcessContext::kContTimeValid;
    if (playing)
        context.state |= ProcessContext::kPlaying;
    if (looping && end > 0)
        context.state |= ProcessContext::kCycleValid | ProcessContext::kCycleActive;
    context.sampleRate = v->rate;
    context.projectTimeMusic = tick / 960.;
    context.projectTimeSamples = std::llround(context.projectTimeMusic * 60 * v->rate / tempo);
    context.continousTimeSamples = sample;
    context.tempo = tempo;
    context.barPositionMusic = 4 * std::floor(context.projectTimeMusic / 4);
    context.cycleEndMusic = end / 960.;
    context.timeSigNumerator = 4;
    context.timeSigDenominator = 4;
    for (int i = 0; i < v->notes.count; ++i) {
        Event &e = v->notes.notes[i];
        e.sampleOffset = std::clamp(e.sampleOffset, 0, frames - 1);
        e.ppqPosition = context.projectTimeMusic + e.sampleOffset * tempo / (60 * v->rate);
    }
    v->input.count = v->output.count = v->outNotes.count = 0;
    if (v->hasInput.exchange(false)) {
        for (int i = 0; i < v->count; ++i) {
            auto &param = v->parameters[i];
            auto value = param.toProcessor.exchange(-1);
            if (value >= 0) {
                int32 index = 0;
                if (auto *queue = v->input.addParameterData(param.id, index))
                    queue->addPoint(0, value, index);
            }
        }
    }
    ProcessData data{};
    data.processMode = kRealtime;
    data.symbolicSampleSize = kSample32;
    data.processContext = &context;
    data.numSamples = frames;
    data.inputParameterChanges = &v->input;
    data.outputParameterChanges = &v->output;
    data.inputEvents = &v->notes;
    data.outputEvents = &v->outNotes;
    data.numInputs = int32(v->inputs.size());
    data.inputs = v->inputs.data();
    data.numOutputs = int32(v->outputs.size());
    data.outputs = v->outputs.data();
    float *inputs[] = {inL, inR}, *outputs[] = {outL, outR};
    if (v->effect) {
        data.inputs[0].numChannels = 2;
        data.inputs[0].silenceFlags = 0;
        data.inputs[0].channelBuffers32 = inputs;
    }
    float *keyChannels[] = {keyL, keyR};
    if (v->keyChannels) {
        auto &key = data.inputs[v->keyBus];
        key.numChannels = v->keyChannels;
        key.channelBuffers32 = keyChannels;
        key.silenceFlags = 0;
    }
    data.outputs[0].numChannels = 2;
    data.outputs[0].silenceFlags = 0;
    data.outputs[0].channelBuffers32 = outputs;
    const bool ok = v->processor->process(data) == kResultOk;
    v->notes.count = 0;
    for (int side = 0; side < 2; ++side)
        if (!ok || (data.outputs[0].silenceFlags & (1u << side)))
            std::fill_n(outputs[side], frames, 0.f);
    if (v->output.count) {
        const auto &table = v->byID;
        for (int i = 0; i < v->output.count; ++i) {
            auto &q = v->output.entries[i];
            auto item = table.find(q.id);
            if (q.valid && item != table.end())
                v->parameters[item->second].toEditor.store(q.value);
        }
        v->hasOutput = true;
    }
    return ok;
}
