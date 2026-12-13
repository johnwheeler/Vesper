#pragma once
#include "pluginterfaces/base/ibstream.h"
#include "pluginterfaces/gui/iplugview.h"
#include "pluginterfaces/vst/ivstaudioprocessor.h"
#include "pluginterfaces/vst/ivsteditcontroller.h"
#include "pluginterfaces/vst/ivstevents.h"
#include "pluginterfaces/vst/ivstparameterchanges.h"
#include "pluginterfaces/vst/ivsthostapplication.h"
#include "pluginterfaces/vst/ivstmessage.h"
#include "pluginterfaces/vst/ivstprocesscontext.h"
#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstring>
#include <map>
#include <memory>
#include <string>
#include <utility>
#include <variant>
#include <vector>

namespace studio::vst {
using namespace Steinberg;
using namespace Steinberg::Vst;
inline bool same(FIDString a, FIDString b) {
    return !std::memcmp(a, b, sizeof(TUID));
}
template <typename Type> Type *ask(FUnknown *object, FIDString id) {
    void *out = nullptr;
    return object && object->queryInterface(id, &out) == kResultOk ? static_cast<Type *>(out) : nullptr;
}
template <typename Type> void drop(Type *&object) {
    if (object)
        std::exchange(object, nullptr)->release();
}

// The stream and render lists belong to their calling scope. Messages and
// attributes handed to a plug-in are independently reference counted.
template <typename Interface, const char *ID, bool owned = false> struct Service : Interface {
    std::atomic<uint32> refs{1};
    tresult queryInterface(const TUID id, void **result) override {
        if (!result)
            return kInvalidArgument;
        *result = nullptr;
        if (!same(id, FUnknown_iid) && !same(id, ID))
            return kNoInterface;
        *result = static_cast<Interface *>(this);
        addRef();
        return kResultOk;
    }
    uint32 addRef() override { return ++refs; }
    uint32 release() override {
        auto count = --refs;
        if constexpr (owned) {
            if (!count)
                delete this;
        }
        return count;
    }
    virtual ~Service() = default;
};
using Bytes = std::vector<uint8_t>;
struct Stream final : Service<IBStream, IBStream_iid> {
    static constexpr int64 capacity = 512LL << 20;
    Bytes bytes;
    int64 at = 0;
    Stream() = default;
    Stream(const uint8_t *start, size_t n) : bytes(start, start + n) {}
    tresult read(void *out, int32 n, int32 *done) override {
        if (done)
            *done = 0;
        if (!out || n < 0)
            return kInvalidArgument;
        const auto length = int32(std::clamp<int64>(int64(bytes.size()) - at, 0, n));
        if (length > 0)
            std::memcpy(out, bytes.data() + at, length);
        at += length;
        if (done)
            *done = length;
        // IBStream signals the end of the stream on the first empty read.
        // A final partial block still carries valid state bytes.
        return length > 0 || n == 0 ? kResultOk : kResultFalse;
    }
    tresult write(void *in, int32 n, int32 *done) override {
        if (done)
            *done = 0;
        if (n < 0 || !in || at + n > capacity)
            return kInvalidArgument;
        if (at + n > int64(bytes.size()))
            bytes.resize(at + n);
        if (n)
            std::memcpy(bytes.data() + at, in, n);
        at += n;
        if (done)
            *done = n;
        return kResultOk;
    }
    tresult seek(int64 pos, int32 mode, int64 *result) override {
        if (pos < -capacity || pos > capacity)
            return kInvalidArgument;
        if (mode == kIBSeekCur)
            pos += at;
        else if (mode == kIBSeekEnd)
            pos += int64(bytes.size());
        else if (mode != kIBSeekSet)
            return kInvalidArgument;
        if (pos < 0 || pos > capacity)
            return kInvalidArgument;
        at = pos;
        if (result)
            *result = pos;
        return kResultOk;
    }
    tresult tell(int64 *pos) override {
        if (!pos)
            return kInvalidArgument;
        *pos = at;
        return kResultOk;
    }
};

struct Attributes final : Service<IAttributeList, IAttributeList_iid, true> {
    using Text = std::basic_string<TChar>;
    std::map<std::string, std::variant<int64, double, Text, Bytes>> values;
    template <typename T> T *find(AttrID id) {
        auto item = values.find(id);
        return item == values.end() ? nullptr : std::get_if<T>(&item->second);
    }
    tresult setInt(AttrID id, int64 n) override {
        values[id] = n;
        return kResultOk;
    }
    tresult getInt(AttrID id, int64 &n) override {
        if (auto *v = find<int64>(id)) {
            n = *v;
            return kResultOk;
        }
        return kResultFalse;
    }
    tresult setFloat(AttrID id, double n) override {
        values[id] = n;
        return kResultOk;
    }
    tresult getFloat(AttrID id, double &n) override {
        if (auto *v = find<double>(id)) {
            n = *v;
            return kResultOk;
        }
        return kResultFalse;
    }
    tresult setString(AttrID id, const TChar *text) override {
        values[id] = Text(text);
        return kResultOk;
    }
    tresult getString(AttrID id, TChar *out, uint32 size) override {
        auto *v = find<Text>(id);
        if (!v || !out || size < sizeof(TChar))
            return kResultFalse;
        const auto n = std::min(v->size(), size / sizeof(TChar) - 1);
        std::copy_n(v->data(), n, out);
        out[n] = 0;
        return kResultOk;
    }
    tresult setBinary(AttrID id, const void *data, uint32 size) override {
        if (!data && size)
            return kInvalidArgument;
        const auto *raw = static_cast<const uint8_t *>(data);
        values[id] = size ? Bytes(raw, raw + size) : Bytes{};
        return kResultOk;
    }
    tresult getBinary(AttrID id, const void *&data, uint32 &size) override {
        auto *v = find<Bytes>(id);
        if (!v)
            return kResultFalse;
        data = v->data();
        size = uint32(v->size());
        return kResultOk;
    }
};
struct Message final : Service<IMessage, IMessage_iid, true> {
    std::string message;
    Attributes *attributes = new Attributes();
    ~Message() override { attributes->release(); }
    FIDString getMessageID() override { return message.c_str(); }
    void setMessageID(FIDString id) override { message = id ? id : ""; }
    IAttributeList *getAttributes() override { return attributes; }
};
struct Application final : Service<IHostApplication, IHostApplication_iid> {
    tresult getName(String128 name) override {
        const TChar host[] = u"Vesper";
        std::copy_n(host, 7, name);
        return kResultOk;
    }
    tresult createInstance(TUID cid, TUID iid, void **out) override {
        if (!out)
            return kInvalidArgument;
        *out = nullptr;
        if (same(cid, IMessage_iid) && same(iid, IMessage_iid))
            *out = static_cast<IMessage *>(new Message());
        if (same(cid, IAttributeList_iid) && same(iid, IAttributeList_iid))
            *out = static_cast<IAttributeList *>(new Attributes());
        return *out ? kResultOk : kNoInterface;
    }
};

struct Notes final : Service<IEventList, IEventList_iid> {
    std::array<Event, 512> notes{};
    int32 count = 0;
    int32 getEventCount() override { return count; }
    tresult getEvent(int32 i, Event &event) override {
        if (i < 0 || i >= count)
            return kInvalidArgument;
        event = notes[i];
        return kResultOk;
    }
    tresult addEvent(Event &event) override {
        if (count >= int32(notes.size()))
            return kResultFalse;
        notes[count++] = event;
        return kResultOk;
    }
};
struct Queue final : Service<IParamValueQueue, IParamValueQueue_iid> {
    ParamID id = 0;
    int offset = 0;
    double value = 0;
    bool valid = false;
    ParamID getParameterId() override { return id; }
    int32 getPointCount() override { return valid ? 1 : 0; }
    tresult getPoint(int32 index, int32 &time, ParamValue &v) override {
        if (!valid || index != 0)
            return kInvalidArgument;
        time = offset;
        v = value;
        return kResultOk;
    }
    tresult addPoint(int32 time, ParamValue v, int32 &index) override {
        offset = time;
        value = v;
        index = 0;
        valid = true;
        return kResultOk;
    }
};
struct Changes final : Service<IParameterChanges, IParameterChanges_iid> {
    int32 count = 0, capacity = 0;
    std::unique_ptr<Queue[]> entries;
    void prepare(int n) {
        capacity = std::max(1, n);
        entries = std::make_unique<Queue[]>(capacity);
    }
    int32 getParameterCount() override { return count; }
    IParamValueQueue *getParameterData(int32 i) override { return i >= 0 && i < count ? &entries[i] : nullptr; }
    IParamValueQueue *addParameterData(const ParamID &id, int32 &index) override {
        if (count >= capacity)
            return nullptr;
        index = count++;
        auto &q = entries[index];
        q.id = id;
        q.valid = false;
        return &q;
    }
};
// Coalesce UI changes to the latest value per parameter at block boundaries.
// The table is immutable after instantiation. No render-thread locks or allocations.
struct Parameter {
    ParamID id = 0;
    std::atomic<double> toProcessor{-1}, toEditor{-1};
};
} // namespace studio::vst
