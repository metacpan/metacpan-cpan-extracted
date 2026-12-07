// Include the C++ compatibility math header before perl.h: on Windows
// Perl defines isnan as _isnan, which would rewrite GCC's using std::isnan.
#include <cmath>
#include <math.h>
#include <RmlUi/Core.h>
#include "NativeWindow.h"
#include <RmlUi/Core/ObserverPtr.h>
#include <RmlUi/Core/EventListener.h>
#include <RmlUi/Core/SystemInterface.h>
#include <RmlUi/Core/Input.h>
#include <RmlUi/Core/Box.h>
#include <initializer_list>
#include <RmlUi/Core/Matrix4.h>
#include <RmlUi/Core/DecorationTypes.h>
#include <vector>
#include <unordered_map>
#include <atomic>
#include <utility>

#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

namespace {

// Native rendering resources are represented by dummy handles only.
// No window system, GPU, or event loop is required.
class HeadlessRenderer final : public Rml::RenderInterface {
public:
    Rml::CompiledGeometryHandle CompileGeometry(Rml::Span<const Rml::Vertex>,
        Rml::Span<const int>) override { return 1; }
    void RenderGeometry(Rml::CompiledGeometryHandle, Rml::Vector2f,
        Rml::TextureHandle) override {}
    void ReleaseGeometry(Rml::CompiledGeometryHandle) override {}
    Rml::TextureHandle LoadTexture(Rml::Vector2i& size,
        const Rml::String&) override { size = {0, 0}; return 0; }
    Rml::TextureHandle GenerateTexture(Rml::Span<const Rml::byte>,
        Rml::Vector2i) override { return 1; }
    void ReleaseTexture(Rml::TextureHandle) override {}
    void EnableScissorRegion(bool) override {}
    void SetScissorRegion(Rml::Rectanglei) override {}
};

enum class Kind { Context, Document, Element };

struct Handle {
    Kind kind;
    Rml::String context;
    UV generation;
    Rml::ObserverPtr<Rml::Element> element;
    SV* referent = nullptr; // borrowed identity; never dereferenced
};

static HeadlessRenderer renderer;
// The atomic claim prevents concurrent initialization. Only the owning
// thread can access native maps, callbacks and RmlUi itself.
static std::atomic<bool> initialized{false};
static thread_local bool owner_thread = false;
#ifdef MULTIPLICITY
static thread_local PerlInterpreter* owner_interp = nullptr;
#endif
static UV serial = 0;
static std::unordered_map<Rml::String, UV> contexts;
static std::unordered_map<UV, Handle> handles;
static unsigned callback_depth = 0;
static unsigned renderer_depth = 0;
static unsigned system_depth = 0;
static Rml::Event* active_event = nullptr;
static SV* active_event_snapshot = nullptr;
static bool shutting_down = false;
static SV* pending_error = nullptr;
static std::vector<UV> detached_listeners;

static bool owns_runtime(pTHX) {
    return owner_thread
#ifdef MULTIPLICITY
        && owner_interp == aTHX
#endif
        ;
}

static void require_runtime(pTHX) {
    if (!owns_runtime(aTHX))
        croak("RmlUi is not initialized in this interpreter");
    if (renderer_depth)
        croak("RmlUi cannot be entered from a renderer callback");
    if (system_depth)
        croak("RmlUi cannot be entered from a system callback");
}

static Rml::String text_string(pTHX_ SV* value) {
    STRLEN size;
    const char* data = SvPVutf8(value, size);
    return Rml::String(data, size);
}

static Rml::String path_string(pTHX_ SV* value) {
    STRLEN size;
    const char* data = SvPV(value, size);
    return Rml::String(data, size);
}

static SV* text_sv(pTHX_ const Rml::String& value) {
    SV* result = newSVpvn(value.data(), value.size());
    if (is_utf8_string(reinterpret_cast<const U8*>(value.data()), value.size()))
        SvUTF8_on(result);
    return result;
}

// Perl objects contain only monotonically allocated IDs, not C++ addresses.
static UV handle_id(pTHX_ SV* self) {
    if (!SvROK(self) || !sv_derived_from(self, "RmlUi::_Handle"))
        return 0;
    SV* inner = SvRV(self);
    return SvIOK(inner) ? SvUV(inner) : 0;
}

static SV* wrap(pTHX_ Handle handle, const char* package) {
    const UV id = ++serial;
    SV* object = newSV(0);
    sv_setref_uv(object, package, id);
    handle.referent = SvRV(object);
    SvREADONLY_on(handle.referent);
    handles.emplace(id, std::move(handle));
    return object;
}

// Validate identity even when a native object has already expired.
// A copied numeric ID must not allow a forged object to access or
// destroy another object's registry entry.
static auto owned_handle_entry(pTHX_ SV* self) -> decltype(handles.begin()) {
    auto it = handles.find(handle_id(aTHX_ self));
    if (it == handles.end() || !SvROK(self) || it->second.referent != SvRV(self))
        return handles.end();
    return it;
}

static Handle* find_handle(pTHX_ SV* self) {
    if (!owns_runtime(aTHX))
        return nullptr;
    auto it = owned_handle_entry(aTHX_ self);
    if (it == handles.end())
        return nullptr;
    Handle& h = it->second;
    auto ctx = contexts.find(h.context);
    if (ctx == contexts.end() || ctx->second != h.generation)
        return nullptr;
    if (h.kind != Kind::Context) {
        Rml::Element* e = h.element.get();
        if (!e)
            return nullptr;
        Rml::ElementDocument* doc = h.kind == Kind::Document
            ? static_cast<Rml::ElementDocument*>(e) : e->GetOwnerDocument();
        // UnloadDocument detaches the document before deferred destruction.
        if (!doc || !doc->GetParentNode())
            return nullptr;
    }
    return &h;
}

static Handle* checked(pTHX_ SV* self, Kind kind) {
    require_runtime(aTHX);
    Handle* h = find_handle(aTHX_ self);
    if (!h || (h->kind != kind &&
        !(kind == Kind::Element && h->kind == Kind::Document)))
        croak("Invalid or expired RmlUi handle");
    // Native DOM operations may allocate or release GL resources and
    // invoke global system callbacks, even outside Render().
    if (NativeWindow::Active() &&
        !NativeWindow::SelectContext(Rml::GetContext(h->context), callback_depth == 0))
        croak("Cannot select the RmlUi window (or enter another window during a callback)");
    return h;
}

static Rml::Context* checked_context(pTHX_ SV* self) {
    return Rml::GetContext(checked(aTHX_ self, Kind::Context)->context);
}
static Rml::Element* element(pTHX_ SV* self) {
    return checked(aTHX_ self, Kind::Element)->element.get();
}
static Rml::ElementDocument* document(pTHX_ SV* self) {
    return static_cast<Rml::ElementDocument*>(
        checked(aTHX_ self, Kind::Document)->element.get());
}

static SV* wrap_element(pTHX_ SV* source, Rml::Element* e, Kind kind) {
    if (!e)
        return newSV(0);
    Handle* h = find_handle(aTHX_ source);
    if (!h)
        return newSV(0);
    return wrap(aTHX_ Handle{kind, h->context, h->generation, e->GetObserverPtr()},
        kind == Kind::Document ? "RmlUi::Document" : "RmlUi::Element");
}

static void require_outside_callback(pTHX) {
    if (owns_runtime(aTHX) && (callback_depth || renderer_depth || system_depth))
        croak("RmlUi operation is not allowed during an event callback");
}

class PerlListener;
static std::unordered_map<UV, PerlListener*> listeners;

// Event objects are snapshots, never borrowed Event pointers.
static SV* event_element(pTHX_ const Rml::String& name, UV generation, Rml::Element* e) {
    if (!e)
        return newSV(0);
    auto* doc = e->GetOwnerDocument();
    if (!doc || !doc->GetParentNode())
        return newSV(0);
    const Kind kind = e == doc ? Kind::Document : Kind::Element;
    return wrap(aTHX_ Handle{kind, name, generation, e->GetObserverPtr()},
        kind == Kind::Document ? "RmlUi::Document" : "RmlUi::Element");
}

static SV* event_value(pTHX_ const Rml::Variant& value) {
    switch (value.GetType()) {
        case Rml::Variant::BOOL: return newSViv(value.Get<bool>() ? 1 : 0);
        case Rml::Variant::BYTE: return newSVuv(value.Get<Rml::byte>());
        case Rml::Variant::CHAR: return newSViv(value.Get<char>());
        case Rml::Variant::INT: return newSViv(value.Get<int>());
        case Rml::Variant::UINT: return newSVuv(value.Get<unsigned int>());
        case Rml::Variant::FLOAT: return newSVnv(value.Get<float>());
        case Rml::Variant::DOUBLE: return newSVnv(value.Get<double>());
        case Rml::Variant::STRING: return text_sv(aTHX_ value.Get<Rml::String>());
        // Do not expose pointer-valued or complex native variants.
        default: return newSV(0);
    }
}

class PerlListener final : public Rml::EventListener {
public:
    UV token;
    Rml::String context_name;
    UV generation;
    Rml::String type;
    bool capture;
    Rml::Element* attached;

    PerlListener(UV id, const Handle& h, Rml::String event_type,
        bool in_capture, Rml::Element* e)
        : token(id), context_name(h.context), generation(h.generation),
          type(std::move(event_type)), capture(in_capture), attached(e) {}

    void OnDetach(Rml::Element*) override {
        listeners.erase(token);
        detached_listeners.push_back(token);
        // No Perl refcounts are changed from inside native teardown.
        delete this;
    }

    void ProcessEvent(Rml::Event& event) override {
        if (shutting_down || pending_error)
            return;
#ifdef MULTIPLICITY
        dTHXa(owner_interp);
#else
        dTHX;
#endif
        dSP;
        ENTER;
        SAVETMPS;
        HV* snapshot = newHV();
        hv_stores(snapshot, "type", text_sv(aTHX_ event.GetType()));
        const char* phase = "none";
        switch (event.GetPhase()) {
            case Rml::EventPhase::Capture: phase = "capture"; break;
            case Rml::EventPhase::Target: phase = "target"; break;
            case Rml::EventPhase::Bubble: phase = "bubble"; break;
            default: break;
        }
        hv_stores(snapshot, "phase", newSVpv(phase, 0));
        hv_stores(snapshot, "target",
            event_element(aTHX_ context_name, generation, event.GetTargetElement()));
        hv_stores(snapshot, "current_target",
            event_element(aTHX_ context_name, generation, event.GetCurrentElement()));
        HV* parameters = newHV();
        for (const auto& pair : event.GetParameters()) {
            hv_store_ent(parameters, sv_2mortal(text_sv(aTHX_ pair.first)),
                event_value(aTHX_ pair.second), 0);
        }
        hv_stores(snapshot, "parameters", newRV_noinc(reinterpret_cast<SV*>(parameters)));
        PUSHMARK(SP);
        XPUSHs(sv_2mortal(newSVuv(token)));
        SV* event_object = sv_2mortal(newRV_noinc(reinterpret_cast<SV*>(snapshot)));
        sv_bless(event_object, gv_stashpv("RmlUi::Event", GV_ADD));
        XPUSHs(event_object);
        PUTBACK;
        auto* previous_event = active_event;
        auto* previous_snapshot = active_event_snapshot;
        active_event = &event;
        active_event_snapshot = reinterpret_cast<SV*>(snapshot);
        ++callback_depth;
        // The callback may remove this listener. Do not access any members
        // after calling Perl: OnDetach may already have deleted this object.
        call_pv("RmlUi::_invoke_event", G_DISCARD | G_EVAL);
        SPAGAIN;
        if (SvROK(ERRSV) || SvTRUE(ERRSV)) {
            if (!pending_error)
                pending_error = newSVsv(ERRSV);
            sv_setsv(ERRSV, &PL_sv_undef);
        }
        active_event = previous_event;
        active_event_snapshot = previous_snapshot;
        PUTBACK;
        FREETMPS;
        LEAVE;
        --callback_depth;
    }
};

static Rml::Event* checked_event(pTHX_ SV* self) {
    if (!owns_runtime(aTHX) || renderer_depth || system_depth || !active_event || !SvROK(self) ||
        SvRV(self) != active_event_snapshot)
        croak("RmlUi event is not active");
    return active_event;
}

static bool is_dom_child(Rml::Element* parent, Rml::Element* child) {
    for (int i = 0; i < parent->GetNumChildren(); ++i)
        if (parent->GetChild(i) == child)
            return true;
    return false;
}

// The adapter allocates IDs; the backend stores its own resources by ID.
// No GPU handles or native data pointers cross the Perl boundary.
static SV* number_array(pTHX_ std::initializer_list<double> values) {
    AV* array = newAV();
    for (double value : values)
        av_push(array, newSVnv(value));
    return newRV_noinc(reinterpret_cast<SV*>(array));
}

static SV* render_parameter(pTHX_ const Rml::Variant& value) {
    switch (value.GetType()) {
        case Rml::Variant::INT64:
            return newSViv(value.GetReference<int64_t>());
        case Rml::Variant::UINT64:
            return newSVuv(value.GetReference<uint64_t>());
        case Rml::Variant::VECTOR2: {
            const auto& v = value.GetReference<Rml::Vector2f>();
            return number_array(aTHX_ {v.x, v.y});
        }
        case Rml::Variant::VECTOR3: {
            const auto& v = value.GetReference<Rml::Vector3f>();
            return number_array(aTHX_ {v.x, v.y, v.z});
        }
        case Rml::Variant::VECTOR4: {
            const auto& v = value.GetReference<Rml::Vector4f>();
            return number_array(aTHX_ {v.x, v.y, v.z, v.w});
        }
        case Rml::Variant::COLOURB: {
            const auto& c = value.GetReference<Rml::Colourb>();
            return number_array(aTHX_ {double(c.red), double(c.green), double(c.blue), double(c.alpha)});
        }
        case Rml::Variant::COLOURF: {
            const auto& c = value.GetReference<Rml::Colourf>();
            return number_array(aTHX_ {c.red, c.green, c.blue, c.alpha});
        }
        case Rml::Variant::COLORSTOPLIST: {
            AV* stops = newAV();
            for (const auto& stop : value.GetReference<Rml::ColorStopList>()) {
                HV* row = newHV();
                hv_stores(row, "color", number_array(aTHX_ {
                    double(stop.color.red), double(stop.color.green),
                    double(stop.color.blue), double(stop.color.alpha)}));
                hv_stores(row, "position", newSVnv(stop.position.number));
                hv_stores(row, "unit", newSVuv(static_cast<UV>(stop.position.unit)));
                av_push(stops, newRV_noinc(reinterpret_cast<SV*>(row)));
            }
            return newRV_noinc(reinterpret_cast<SV*>(stops));
        }
        default:
            return event_value(aTHX_ value);
    }
}

static SV* render_parameters(pTHX_ const Rml::Dictionary& parameters) {
    HV* hash = newHV();
    for (const auto& pair : parameters)
        hv_store_ent(hash, sv_2mortal(text_sv(aTHX_ pair.first)),
            render_parameter(aTHX_ pair.second), 0);
    return newRV_noinc(reinterpret_cast<SV*>(hash));
}

class PerlRenderer final : public Rml::RenderInterface {
    UV next_id = 0;
    std::vector<UV> layers;

    bool invoke(const char* method, std::initializer_list<SV*> args,
        bool cleanup = false, Rml::Vector2i* dimensions = nullptr) {
        dTHX;
        if (pending_error && !cleanup) {
            for (SV* arg : args)
                SvREFCNT_dec(arg);
            return false;
        }
        dSP;
        ENTER;
        SAVETMPS;
        PUSHMARK(SP);
        XPUSHs(sv_2mortal(newSVpv(method, 0)));
        for (SV* arg : args)
            XPUSHs(sv_2mortal(arg));
        PUTBACK;
        bool result = false;
        {
            ++renderer_depth;
            int count = call_pv("RmlUi::_render_call", G_SCALAR | G_EVAL);
            SPAGAIN;
            if (SvROK(ERRSV) || SvTRUE(ERRSV)) {
                if (!pending_error)
                    pending_error = newSVsv(ERRSV);
                sv_setsv(ERRSV, &PL_sv_undef);
                if (count)
                    (void)POPs;
            } else if (count) {
                SV* value = POPs;
                if (dimensions) {
                    // The Perl dispatcher validates and copies this pair.
                    if (SvROK(value)) {
                        AV* pair = reinterpret_cast<AV*>(SvRV(value));
                        dimensions->x = int(SvIV(*av_fetch(pair, 0, 0)));
                        dimensions->y = int(SvIV(*av_fetch(pair, 1, 0)));
                        result = true;
                    }
                } else {
                    result = SvTRUE(value);
                }
            }
            --renderer_depth;
            PUTBACK;
        }
        FREETMPS;
        LEAVE;
        return result;
    }

public:
    Rml::CompiledGeometryHandle CompileGeometry(Rml::Span<const Rml::Vertex> vertices,
        Rml::Span<const int> indices) override {
        dTHX;
        const UV id = ++next_id;
        AV* verts = newAV();
        AV* inds = newAV();
        for (const auto& v : vertices) {
            AV* row = newAV();
            av_push(row, newSVnv(v.position.x));
            av_push(row, newSVnv(v.position.y));
            av_push(row, newSVuv(v.colour.red));
            av_push(row, newSVuv(v.colour.green));
            av_push(row, newSVuv(v.colour.blue));
            av_push(row, newSVuv(v.colour.alpha));
            av_push(row, newSVnv(v.tex_coord.x));
            av_push(row, newSVnv(v.tex_coord.y));
            av_push(verts, newRV_noinc(reinterpret_cast<SV*>(row)));
        }
        for (int index : indices)
            av_push(inds, newSViv(index));
        return invoke("compile_geometry", {newSVuv(id),
            newRV_noinc(reinterpret_cast<SV*>(verts)),
            newRV_noinc(reinterpret_cast<SV*>(inds))}) ? id : 0;
    }

    void RenderGeometry(Rml::CompiledGeometryHandle geometry,
        Rml::Vector2f translation, Rml::TextureHandle texture) override {
        dTHX;
        invoke("render_geometry", {newSVuv(geometry), newSVnv(translation.x),
            newSVnv(translation.y), newSVuv(texture)});
    }

    void ReleaseGeometry(Rml::CompiledGeometryHandle geometry) override {
        dTHX;
        invoke("release_geometry", {newSVuv(geometry)}, true);
    }

    Rml::TextureHandle LoadTexture(Rml::Vector2i& dimensions,
        const Rml::String& source) override {
        dTHX;
        const UV id = ++next_id;
        dimensions = {0, 0};
        return invoke("load_texture", {newSVuv(id), text_sv(aTHX_ source)},
            false, &dimensions) ? id : 0;
    }

    Rml::TextureHandle GenerateTexture(Rml::Span<const Rml::byte> bytes,
        Rml::Vector2i dimensions) override {
        dTHX;
        const UV id = ++next_id;
        return invoke("generate_texture", {newSVuv(id),
            newSVpvn(reinterpret_cast<const char*>(bytes.data()), bytes.size()),
            newSViv(dimensions.x), newSViv(dimensions.y)}) ? id : 0;
    }

    void ReleaseTexture(Rml::TextureHandle texture) override {
        dTHX;
        invoke("release_texture", {newSVuv(texture)}, true);
    }

    void EnableScissorRegion(bool enable) override {
        dTHX;
        invoke("enable_scissor_region", {newSViv(enable)}, !enable);
    }

    void SetScissorRegion(Rml::Rectanglei region) override {
        dTHX;
        invoke("set_scissor_region", {newSViv(region.Left()), newSViv(region.Top()),
            newSViv(region.Width()), newSViv(region.Height())});
    }

    void SetTransform(const Rml::Matrix4f* transform) override {
        dTHX;
        SV* data = newSV(0);
        if (transform) {
            AV* matrix = newAV();
            for (int r = 0; r < 4; ++r)
                for (int c = 0; c < 4; ++c)
                    av_push(matrix, newSVnv(transform->GetRow(r)[c]));
            SvREFCNT_dec(data);
            data = newRV_noinc(reinterpret_cast<SV*>(matrix));
        }
        invoke("set_transform", {data}, !transform);
    }

    void EnableClipMask(bool enable) override {
        dTHX;
        invoke("enable_clip_mask", {newSViv(enable)}, !enable);
    }

    void RenderToClipMask(Rml::ClipMaskOperation operation,
        Rml::CompiledGeometryHandle geometry, Rml::Vector2f translation) override {
        dTHX;
        invoke("render_to_clip_mask", {newSViv(static_cast<int>(operation)),
            newSVuv(geometry), newSVnv(translation.x), newSVnv(translation.y)});
    }

    Rml::LayerHandle PushLayer() override {
        dTHX;
        const UV id = ++next_id;
        const UV active = invoke("push_layer", {newSVuv(id)}) ? id : 0;
        // RmlUi balances every push with a pop even for its default
        // unsupported-layer handle (zero). Only pop successful backend pushes.
        layers.push_back(active);
        return active;
    }

    void CompositeLayers(Rml::LayerHandle source, Rml::LayerHandle destination,
        Rml::BlendMode blend, Rml::Span<const Rml::CompiledFilterHandle> filters) override {
        dTHX;
        AV* ids = newAV();
        for (auto filter : filters)
            av_push(ids, newSVuv(filter));
        invoke("composite_layers", {newSVuv(source), newSVuv(destination),
            newSViv(static_cast<int>(blend)), newRV_noinc(reinterpret_cast<SV*>(ids))});
    }

    void PopLayer() override {
        dTHX;
        if (layers.empty())
            return;
        const UV id = layers.back();
        layers.pop_back();
        if (id)
            invoke("pop_layer", {newSVuv(id)}, true);
    }

    Rml::TextureHandle SaveLayerAsTexture() override {
        dTHX;
        const UV id = ++next_id;
        return invoke("save_layer_as_texture", {newSVuv(id)}) ? id : 0;
    }

    Rml::CompiledFilterHandle SaveLayerAsMaskImage() override {
        dTHX;
        const UV id = ++next_id;
        return invoke("save_layer_as_mask_image", {newSVuv(id)}) ? id : 0;
    }

    Rml::CompiledFilterHandle CompileFilter(const Rml::String& name,
        const Rml::Dictionary& parameters) override {
        dTHX;
        const UV id = ++next_id;
        return invoke("compile_filter", {newSVuv(id), text_sv(aTHX_ name),
            render_parameters(aTHX_ parameters)}) ? id : 0;
    }

    void ReleaseFilter(Rml::CompiledFilterHandle filter) override {
        dTHX;
        invoke("release_filter", {newSVuv(filter)}, true);
    }

    Rml::CompiledShaderHandle CompileShader(const Rml::String& name,
        const Rml::Dictionary& parameters) override {
        dTHX;
        const UV id = ++next_id;
        return invoke("compile_shader", {newSVuv(id), text_sv(aTHX_ name),
            render_parameters(aTHX_ parameters)}) ? id : 0;
    }

    void RenderShader(Rml::CompiledShaderHandle shader,
        Rml::CompiledGeometryHandle geometry, Rml::Vector2f translation,
        Rml::TextureHandle texture) override {
        dTHX;
        invoke("render_shader", {newSVuv(shader), newSVuv(geometry),
            newSVnv(translation.x), newSVnv(translation.y), newSVuv(texture)});
    }

    void ReleaseShader(Rml::CompiledShaderHandle shader) override {
        dTHX;
        invoke("release_shader", {newSVuv(shader)}, true);
    }
};

static PerlRenderer perl_renderer;

class PerlSystem final : public Rml::SystemInterface {
    double last_elapsed = 0;

    // The Perl dispatcher returns a plain scalar, or undef to request
    // the native default. No Perl exception escapes the C++ callback.
    bool invoke(const char* method, std::initializer_list<SV*> args,
        Rml::String* text = nullptr, double* number = nullptr,
        bool cleanup = false) {
        dTHX;
        if (pending_error && !cleanup) {
            for (SV* arg : args)
                SvREFCNT_dec(arg);
            return false;
        }
        dSP;
        ENTER;
        SAVETMPS;
        PUSHMARK(SP);
        XPUSHs(sv_2mortal(newSVpv(method, 0)));
        for (SV* arg : args)
            XPUSHs(sv_2mortal(arg));
        PUTBACK;
        ++system_depth;
        const int count = call_pv("RmlUi::_system_call", G_SCALAR | G_EVAL);
        SPAGAIN;
        bool handled = false;
        if (SvROK(ERRSV) || SvTRUE(ERRSV)) {
            if (!pending_error)
                pending_error = newSVsv(ERRSV);
            sv_setsv(ERRSV, &PL_sv_undef);
            if (count)
                (void)POPs;
        } else if (count) {
            SV* value = POPs;
            if (SvOK(value)) {
                if (text)
                    *text = text_string(aTHX_ value);
                if (number)
                    *number = SvNV(value);
                handled = true;
            }
        }
        PUTBACK;
        FREETMPS;
        LEAVE;
        --system_depth;
        return handled;
    }

public:
    void reset() { last_elapsed = 0; }

    double GetElapsedTime() override {
        double elapsed = 0;
        if (!invoke("get_elapsed_time", {}, nullptr, &elapsed))
            elapsed = Rml::SystemInterface::GetElapsedTime();
        // Never let a faulty or replaced clock move native time backwards.
        if (std::isfinite(elapsed) && elapsed >= last_elapsed)
            last_elapsed = elapsed;
        return last_elapsed;
    }

    int TranslateString(Rml::String& translated, const Rml::String& input) override {
        dTHX;
        if (invoke("translate_string", {text_sv(aTHX_ input)}, &translated))
            return translated == input ? 0 : 1;
        return Rml::SystemInterface::TranslateString(translated, input);
    }

    void JoinPath(Rml::String& result, const Rml::String& document_path,
        const Rml::String& path) override {
        dTHX;
        if (!invoke("join_path", {text_sv(aTHX_ document_path),
            text_sv(aTHX_ path)}, &result))
            Rml::SystemInterface::JoinPath(result, document_path, path);
    }

    bool LogMessage(Rml::Log::Type type, const Rml::String& message) override {
        dTHX;
        if (invoke("log_message", {newSViv(type), text_sv(aTHX_ message)}))
            return true;
        return Rml::SystemInterface::LogMessage(type, message);
    }

    void SetMouseCursor(const Rml::String& cursor_name) override {
        dTHX;
        if (!invoke("set_mouse_cursor", {text_sv(aTHX_ cursor_name)}))
            Rml::SystemInterface::SetMouseCursor(cursor_name);
    }

    void SetClipboardText(const Rml::String& text) override {
        dTHX;
        if (!invoke("set_clipboard_text", {text_sv(aTHX_ text)}))
            Rml::SystemInterface::SetClipboardText(text);
    }

    void GetClipboardText(Rml::String& text) override {
        if (!invoke("get_clipboard_text", {}, &text))
            Rml::SystemInterface::GetClipboardText(text);
    }

    void ActivateKeyboard(Rml::Vector2f position, float line_height) override {
        dTHX;
        if (!invoke("activate_keyboard", {newSVnv(position.x),
            newSVnv(position.y), newSVnv(line_height)}))
            Rml::SystemInterface::ActivateKeyboard(position, line_height);
    }

    void DeactivateKeyboard() override {
        if (!invoke("deactivate_keyboard", {}, nullptr, nullptr, true))
            Rml::SystemInterface::DeactivateKeyboard();
    }
};

static PerlSystem perl_system;

static SV* shutdown_runtime() {
    shutting_down = true;
    // Drop all observer references before RmlUi shuts down its pools.
    handles.clear();
    contexts.clear();
    NativeWindow::RemoveAllContexts();
    Rml::Shutdown();
    NativeWindow::Close();
    detached_listeners.clear();
    shutting_down = false;
    owner_thread = false;
#ifdef MULTIPLICITY
    owner_interp = nullptr;
#endif
    SV* error = pending_error;
    pending_error = nullptr;
    initialized.store(false);
    return error;
}

static void validate_dimensions(pTHX_ int width, int height) {
    if (width <= 0 || height <= 0)
        croak("RmlUi context dimensions must be positive");
}

} // namespace

MODULE = RmlUi PACKAGE = RmlUi

PROTOTYPES: DISABLE

bool
_valid_elapsed_time(value)
    double value
    CODE:
        RETVAL = std::isfinite(value) && value >= 0;
    OUTPUT:
        RETVAL

SV *
version()
    CODE:
        RETVAL = text_sv(aTHX_ Rml::GetVersion());
    OUTPUT:
        RETVAL

bool
initialize(use_renderer = false, use_system = false)
    bool use_renderer
    bool use_system
    CODE:
        if (owns_runtime(aTHX)) {
            require_runtime(aTHX);
            RETVAL = true;
        } else {
            bool unclaimed = false;
            if (!initialized.compare_exchange_strong(unclaimed, true))
                croak("RmlUi is already owned by another interpreter");
            Rml::SetRenderInterface(use_renderer ? static_cast<Rml::RenderInterface*>(&perl_renderer) : &renderer);
            perl_system.reset();
            Rml::SetSystemInterface(use_system ? &perl_system : nullptr);
            RETVAL = Rml::Initialise();
            if (RETVAL) {
                owner_thread = true;
#ifdef MULTIPLICITY
                owner_interp = aTHX;
#endif
            } else {
                SV* error = pending_error;
                pending_error = nullptr;
                initialized.store(false);
                if (error)
                    croak_sv(sv_2mortal(error));
            }
        }
    OUTPUT:
        RETVAL

void
_initialize_window(title, width, height, resizable, borderless, hidden, positioned, x, y)
    SV* title
    int width
    int height
    bool resizable
    bool borderless
    bool hidden
    bool positioned
    int x
    int y
    CODE:
        validate_dimensions(aTHX_ width, height);
        if (initialized)
            croak("RmlUi is already initialized");
        {
            SV* failure = nullptr;
            {
                const auto name = text_string(aTHX_ title);
                if (name.find('\0') != Rml::String::npos) {
                    failure = newSVpv("Window title contains a NUL byte", 0);
                } else {
                    bool unclaimed = false;
                    if (!initialized.compare_exchange_strong(unclaimed, true)) {
                        failure = newSVpv("RmlUi is already owned by another interpreter", 0);
                    } else {
                        Rml::String error;
                        if (!NativeWindow::Open(name.c_str(), width, height, resizable,
                                borderless, hidden, positioned, x, y, error)) {
                            initialized.store(false);
                            failure = text_sv(aTHX_ error);
                        } else {
                            NativeWindow::InstallInterfaces();
                            if (Rml::Initialise()) {
                                owner_thread = true;
#ifdef MULTIPLICITY
                                owner_interp = aTHX;
#endif
                            } else {
                                Rml::SetRenderInterface(nullptr);
                                Rml::SetSystemInterface(nullptr);
                                Rml::SetTextInputHandler(nullptr);
                                NativeWindow::Close();
                                initialized.store(false);
                                failure = newSVpv("RmlUi initialization failed", 0);
                            }
                        }
                    }
                }
            }
            if (failure)
                croak_sv(sv_2mortal(failure));
        }

void
_window_set_visible(visible)
    bool visible
    CODE:
        require_runtime(aTHX);
        require_outside_callback(aTHX);
        if (!NativeWindow::Active())
            croak("No native window");
        if (!(visible ? NativeWindow::Show() : NativeWindow::Hide()))
            croak("SDL window visibility request failed: %s", NativeWindow::Error());

bool
_window_visible()
    CODE:
        require_runtime(aTHX);
        require_outside_callback(aTHX);
        if (!NativeWindow::Active())
            croak("No native window");
        RETVAL = NativeWindow::Visible();
    OUTPUT:
        RETVAL

bool
_window_borderless()
    CODE:
        require_runtime(aTHX);
        require_outside_callback(aTHX);
        if (!NativeWindow::Active())
            croak("No native window");
        RETVAL = NativeWindow::Borderless();
    OUTPUT:
        RETVAL

void
_window_position()
    PPCODE:
        require_runtime(aTHX);
        require_outside_callback(aTHX);
        if (!NativeWindow::Active())
            croak("No native window");
        {
            int x = 0, y = 0;
            if (!NativeWindow::Position(x, y))
                croak("SDL window position query failed: %s", NativeWindow::Error());
            EXTEND(SP, 2);
            PUSHs(sv_2mortal(newSViv(x)));
            PUSHs(sv_2mortal(newSViv(y)));
        }

void
_window_size()
    PPCODE:
        require_runtime(aTHX);
        require_outside_callback(aTHX);
        if (!NativeWindow::Active())
            croak("No native window");
        {
            int w = 0, h = 0;
            if (!NativeWindow::Size(w, h))
                croak("SDL window size query failed: %s", NativeWindow::Error());
            EXTEND(SP, 2);
            PUSHs(sv_2mortal(newSViv(w)));
            PUSHs(sv_2mortal(newSViv(h)));
        }

void
_window_set_position(x, y)
    int x
    int y
    CODE:
        require_runtime(aTHX);
        require_outside_callback(aTHX);
        if (!NativeWindow::Active())
            croak("No native window");
        if (!NativeWindow::SetPosition(x, y))
            croak("SDL window position request failed: %s", NativeWindow::Error());

void
_window_set_size(width, height)
    int width
    int height
    CODE:
        require_runtime(aTHX);
        require_outside_callback(aTHX);
        if (!NativeWindow::Active())
            croak("No native window");
        validate_dimensions(aTHX_ width, height);
        if (!NativeWindow::SetSize(width, height))
            croak("SDL window size request failed: %s", NativeWindow::Error());

SV *
_window_native_handle()
    CODE:
        require_runtime(aTHX);
        require_outside_callback(aTHX);
        if (!NativeWindow::Active())
            croak("No native window");
        {
            const char* platform = NativeWindow::Platform();
            HV* info = newHV();
            hv_stores(info, "platform", newSVpv(platform ? platform : "", 0));
            if (platform && strcmp(platform, "x11") == 0) {
                const auto xid = NativeWindow::X11Window();
                const int screen = NativeWindow::X11Screen();
                if (xid) hv_stores(info, "window", newSVuv(static_cast<UV>(xid)));
                if (screen >= 0) hv_stores(info, "screen", newSViv(screen));
            }
            RETVAL = newRV_noinc(reinterpret_cast<SV*>(info));
        }
    OUTPUT:
        RETVAL

bool
is_initialized()
    CODE:
        RETVAL = owns_runtime(aTHX);
    OUTPUT:
        RETVAL

SV *
shutdown()
    CODE:
        RETVAL = nullptr;
        if (initialized) {
            require_runtime(aTHX);
            require_outside_callback(aTHX);
            RETVAL = shutdown_runtime();
        }
        if (!RETVAL)
            RETVAL = newSV(0);
    OUTPUT:
        RETVAL

void
_shutdown_at_end()
    CODE:
        if (owns_runtime(aTHX) && !renderer_depth && !callback_depth && !system_depth) {
            SV* error = shutdown_runtime();
            if (error)
                SvREFCNT_dec(error);
        }

SV *
create_context(name, width, height)
    SV* name
    int width
    int height
    CODE:
        require_runtime(aTHX);
        require_outside_callback(aTHX);
        validate_dimensions(aTHX_ width, height);
        {
            auto n = text_string(aTHX_ name);
            const Rml::Vector2i size(width, height);
            Rml::Context* context = nullptr;
            if (!n.empty() && !contexts.count(n)) {
                if (NativeWindow::Active()) {
                    if (!NativeWindow::SelectPrimary())
                        croak("Cannot select the primary native window");
                    if (NativeWindow::SelectedContext())
                        croak("The primary native window already has a context");
                    context = NativeWindow::CreateContext(n, size);
                } else {
                    context = Rml::CreateContext(n, size);
                }
            }
            if (!context) RETVAL = newSV(0);
            else {
                const UV generation = ++serial;
                contexts.emplace(n, generation);
                RETVAL = wrap(aTHX_ Handle{Kind::Context, n, generation, {}}, "RmlUi::Context");
            }
        }
    OUTPUT:
        RETVAL

SV *
_create_window_context(name, title, width, height, resizable, borderless, hidden, positioned, x, y)
    SV* name
    SV* title
    int width
    int height
    bool resizable
    bool borderless
    bool hidden
    bool positioned
    int x
    int y
    CODE:
        require_runtime(aTHX);
        require_outside_callback(aTHX);
        validate_dimensions(aTHX_ width, height);
        if (!NativeWindow::Active())
            croak("create_window requires an open native runtime");
        {
            SV* failure = nullptr;
            {
                const auto n = text_string(aTHX_ name);
                const auto t = text_string(aTHX_ title);
                if (n.empty() || n.find('\0') != Rml::String::npos || contexts.count(n)) {
                    failure = newSVpv("Invalid or duplicate context name", 0);
                } else if (t.find('\0') != Rml::String::npos) {
                    failure = newSVpv("Window title contains a NUL byte", 0);
                } else {
                    Rml::String error;
                    if (!NativeWindow::Add(t.c_str(), width, height, resizable, borderless,
                            hidden, positioned, x, y, error)) {
                        failure = text_sv(aTHX_ error);
                    } else if (!NativeWindow::CreateContext(n, {width, height})) {
                        Rml::ReleaseRenderManagers();
                        NativeWindow::DestroySelected();
                        failure = newSVpv("Native context creation failed", 0);
                    } else {
                        const UV generation = ++serial;
                        contexts.emplace(n, generation);
                        RETVAL = wrap(aTHX_ Handle{Kind::Context, n, generation, {}}, "RmlUi::Context");
                    }
                }
            }
            if (failure) croak_sv(sv_2mortal(failure));
        }
    OUTPUT:
        RETVAL

bool
_window_exists(id)
    UV id
    CODE:
        RETVAL = owns_runtime(aTHX) && NativeWindow::Exists(id);
    OUTPUT:
        RETVAL

UV
_window_count()
    CODE:
        require_runtime(aTHX);
        RETVAL = static_cast<UV>(NativeWindow::Count());
    OUTPUT:
        RETVAL

void
_select_window(id)
    UV id
    CODE:
        require_runtime(aTHX);
        require_outside_callback(aTHX);
        if (!NativeWindow::Select(id))
            croak("Cannot select native window");

bool
_window_running()
    CODE:
        require_runtime(aTHX);
        RETVAL = NativeWindow::Running();
    OUTPUT:
        RETVAL

void
_close_selected_window()
    CODE:
        require_runtime(aTHX);
        require_outside_callback(aTHX);
        if (NativeWindow::Count() <= 1)
            croak("Use shutdown to close the last native window");
        {
            auto* context = NativeWindow::SelectedContext();
            if (context) {
                const auto name = context->GetName();
                NativeWindow::DetachContext(context);
                Rml::RemoveContext(name);
                contexts.erase(name);
            }
            // This releases unused managers, including shared font resources.
            // Every renderer switches to its own GL context for GPU releases.
            Rml::ReleaseRenderManagers();
            NativeWindow::DestroySelected();
        }

void
_take_detached_listeners()
    PPCODE:
        if (owns_runtime(aTHX)) {
            EXTEND(SP, detached_listeners.size());
            for (UV token : detached_listeners)
                PUSHs(sv_2mortal(newSVuv(token)));
            detached_listeners.clear();
        }

SV *
_take_event_error()
    CODE:
        RETVAL = newSV(0);
        if (owns_runtime(aTHX) && pending_error) {
            SvREFCNT_dec(RETVAL);
            RETVAL = pending_error;
            pending_error = nullptr;
        }
    OUTPUT:
        RETVAL

bool
load_font_face(path, fallback = false, face_index = 0)
    SV* path
    bool fallback
    int face_index
    CODE:
        require_runtime(aTHX);
        require_outside_callback(aTHX);
        if (face_index < 0)
            croak("Font face index must be nonnegative");
        RETVAL = Rml::LoadFontFace(path_string(aTHX_ path), fallback,
            Rml::Style::FontWeight::Auto, face_index);
    OUTPUT:
        RETVAL

bool
set_image_rgba(name, width, height, rgba)
    SV* name
    int width
    int height
    SV* rgba
    CODE:
        require_runtime(aTHX);
        require_outside_callback(aTHX);
        if (!NativeWindow::SelectPrimary())
            croak("RGBA images require the native window backend");
        if (!SvOK(name) || SvROK(name) || !SvOK(rgba) || SvROK(rgba))
            croak("Expected image name and RGBA byte string");
        {
            STRLEN length;
            const auto* pixels = reinterpret_cast<const unsigned char*>(SvPVbyte(rgba, length));
            auto image_name = text_string(aTHX_ name);
            RETVAL = NativeWindow::SetImage(image_name, width, height, pixels, length);
        }
    OUTPUT:
        RETVAL

bool
remove_image(name)
    SV* name
    CODE:
        require_runtime(aTHX);
        require_outside_callback(aTHX);
        if (!NativeWindow::SelectPrimary())
            croak("RGBA images require the native window backend");
        RETVAL = NativeWindow::RemoveImage(text_string(aTHX_ name));
    OUTPUT:
        RETVAL

UV
pump_events(max_events = 256)
    double max_events
    CODE:
        require_runtime(aTHX);
        require_outside_callback(aTHX);
        if (!NativeWindow::Active())
            croak("pump_events requires a native window");
        if (!std::isfinite(max_events) || max_events < 1 || max_events > 4096 ||
            std::floor(max_events) != max_events)
            croak("Event budget must be an integer from 1 to 4096");
        RETVAL = 0;
        while (RETVAL < static_cast<UV>(max_events) && !pending_error && NativeWindow::PumpOne())
            ++RETVAL;
    OUTPUT:
        RETVAL

double
next_update_delay()
    CODE:
        require_runtime(aTHX);
        require_outside_callback(aTHX);
        if (!NativeWindow::Active())
            croak("next_update_delay requires a native window");
        RETVAL = NativeWindow::NextUpdateDelay();
    OUTPUT:
        RETVAL

SV *
event_fd()
    CODE:
        require_runtime(aTHX);
        require_outside_callback(aTHX);
        if (!NativeWindow::Active())
            croak("event_fd requires a native window");
        {
            const int fd = NativeWindow::EventFd();
            RETVAL = fd >= 0 ? newSViv(fd) : newSV(0);
        }
    OUTPUT:
        RETVAL

double
elapsed_time()
    CODE:
        require_runtime(aTHX);
        RETVAL = Rml::GetSystemInterface()->GetElapsedTime();
    OUTPUT:
        RETVAL

void
set_clipboard_text(text)
    SV* text
    CODE:
        require_runtime(aTHX);
        Rml::GetSystemInterface()->SetClipboardText(text_string(aTHX_ text));

SV *
get_clipboard_text()
    CODE:
        require_runtime(aTHX);
        {
            Rml::String text;
            Rml::GetSystemInterface()->GetClipboardText(text);
            RETVAL = text_sv(aTHX_ text);
        }
    OUTPUT:
        RETVAL

MODULE = RmlUi PACKAGE = RmlUi::_Handle

bool
is_valid(self)
    SV* self
    CODE:
        RETVAL = find_handle(aTHX_ self) != nullptr;
    OUTPUT:
        RETVAL

void
DESTROY(self)
    SV* self
    CODE:
        if (owns_runtime(aTHX)) {
            auto it = owned_handle_entry(aTHX_ self);
            if (it != handles.end())
                handles.erase(it);
        }

MODULE = RmlUi PACKAGE = RmlUi::Context

UV
_native_window_id(self)
    SV* self
    CODE:
        RETVAL = static_cast<UV>(NativeWindow::IdForContext(checked_context(aTHX_ self)));
    OUTPUT:
        RETVAL

SV *
name(self)
    SV* self
    CODE:
        RETVAL = text_sv(aTHX_ checked_context(aTHX_ self)->GetName());
    OUTPUT:
        RETVAL

void
dimensions(self)
    SV* self
    PPCODE:
        {
            auto size = checked_context(aTHX_ self)->GetDimensions();
            EXTEND(SP, 2);
            PUSHs(sv_2mortal(newSViv(size.x)));
            PUSHs(sv_2mortal(newSViv(size.y)));
        }

void
set_dimensions(self, width, height)
    SV* self
    int width
    int height
    CODE:
        require_outside_callback(aTHX);
        validate_dimensions(aTHX_ width, height);
        checked_context(aTHX_ self)->SetDimensions({width, height});

SV *
load_document(self, path)
    SV* self
    SV* path
    CODE:
        require_outside_callback(aTHX);
        {
            auto* ctx = checked_context(aTHX_ self);
            RETVAL = wrap_element(aTHX_ self, ctx->LoadDocument(path_string(aTHX_ path)), Kind::Document);
        }
    OUTPUT:
        RETVAL

SV *
load_document_from_string(self, rml, source_url = &PL_sv_undef)
    SV* self
    SV* rml
    SV* source_url
    CODE:
        require_outside_callback(aTHX);
        {
            auto* ctx = checked_context(aTHX_ self);
            auto source = SvOK(source_url) ? path_string(aTHX_ source_url) : Rml::String();
            RETVAL = wrap_element(aTHX_ self,
                ctx->LoadDocumentFromMemory(text_string(aTHX_ rml), source), Kind::Document);
        }
    OUTPUT:
        RETVAL

bool
update(self)
    SV* self
    CODE:
        require_outside_callback(aTHX);
        RETVAL = checked_context(aTHX_ self)->Update();
    OUTPUT:
        RETVAL

bool
render(self)
    SV* self
    CODE:
        require_outside_callback(aTHX);
        {
            auto* context = checked_context(aTHX_ self);
            RETVAL = NativeWindow::Active() ? NativeWindow::Render(context) : context->Render();
        }
    OUTPUT:
        RETVAL

SV *
_test_render_pixel(self, x, y)
    SV* self
    int x
    int y
    CODE:
        require_outside_callback(aTHX);
        {
            auto* context = checked_context(aTHX_ self);
            unsigned char rgba[4] = {};
            if (!NativeWindow::Active() || !NativeWindow::Render(context, x, y, rgba))
                croak("Cannot sample native window backbuffer");
            RETVAL = newSVpvn(reinterpret_cast<const char*>(rgba), 4);
        }
    OUTPUT:
        RETVAL

bool
_test_push_event(self, type)
    SV* self
    SV* type
    CODE:
        require_outside_callback(aTHX);
        {
            auto* context = checked_context(aTHX_ self);
            RETVAL = NativeWindow::Active() && NativeWindow::PushTestEvent(context, text_string(aTHX_ type));
        }
    OUTPUT:
        RETVAL

bool
_set_root_font(self, family)
    SV* self
    SV* family
    CODE:
        require_outside_callback(aTHX);
        RETVAL = checked_context(aTHX_ self)->GetRootElement()->SetProperty("font-family", text_string(aTHX_ family));
    OUTPUT:
        RETVAL

bool
process_events(self, wait_ms = 0)
    SV* self
    double wait_ms
    CODE:
        require_outside_callback(aTHX);
        {
            auto* context = checked_context(aTHX_ self);
            if (!NativeWindow::Active())
                croak("process_events requires a native window");
            if (!std::isfinite(wait_ms) || wait_ms < 0 || wait_ms > 2147483647 ||
                std::floor(wait_ms) != wait_ms)
                croak("Event wait must be a nonnegative integer in milliseconds");
            // RmlUi reports the next animation, caret or layout deadline.
            // Limit only the first wait; remaining events are drained without blocking.
            const double delay = NativeWindow::NextUpdateDelay();
            if (std::isfinite(delay) && delay <= wait_ms / 1000.0)
                wait_ms = delay > 0 ? std::ceil(delay * 1000.0) : 0;
            RETVAL = true;
            // Bound work per call; propagate Perl callback errors before
            // consuming any more native input.
            for (int i = 0; i < 256 && !pending_error; ++i) {
                const int result = NativeWindow::Poll(context, i == 0 ? static_cast<int>(wait_ms) : 0);
                if (result < 0) RETVAL = false;
                if (result <= 0) break;
            }
        }
    OUTPUT:
        RETVAL

void
close(self)
    SV* self
    CODE:
        require_outside_callback(aTHX);
        {
            auto* h = checked(aTHX_ self, Kind::Context);
            // Native destruction may invoke Perl callbacks, which may
            // release handles. Never retain a registry entry across it.
            const auto name = h->context;
            NativeWindow::DetachContext(Rml::GetContext(name));
            Rml::RemoveContext(name);
            contexts.erase(name);
        }

double
density_independent_pixel_ratio(self)
    SV* self
    CODE:
        RETVAL = checked_context(aTHX_ self)->GetDensityIndependentPixelRatio();
    OUTPUT:
        RETVAL

void
set_density_independent_pixel_ratio(self, ratio)
    SV* self
    float ratio
    CODE:
        require_outside_callback(aTHX);
        if (!std::isfinite(ratio) || ratio <= 0)
            croak("Density-independent pixel ratio must be finite and positive");
        checked_context(aTHX_ self)->SetDensityIndependentPixelRatio(ratio);

double
next_update_delay(self)
    SV* self
    CODE:
        RETVAL = checked_context(aTHX_ self)->GetNextUpdateDelay();
    OUTPUT:
        RETVAL

bool
is_mouse_interacting(self)
    SV* self
    CODE:
        RETVAL = checked_context(aTHX_ self)->IsMouseInteracting();
    OUTPUT:
        RETVAL

SV *
focus_element(self)
    SV* self
    CODE:
        {
            auto* h = checked(aTHX_ self, Kind::Context);
            RETVAL = event_element(aTHX_ h->context, h->generation,
                checked_context(aTHX_ self)->GetFocusElement());
        }
    OUTPUT:
        RETVAL

SV *
hover_element(self)
    SV* self
    CODE:
        {
            auto* h = checked(aTHX_ self, Kind::Context);
            RETVAL = event_element(aTHX_ h->context, h->generation,
                checked_context(aTHX_ self)->GetHoverElement());
        }
    OUTPUT:
        RETVAL

bool
process_mouse_move(self, x, y, modifiers = 0)
    SV* self
    int x
    int y
    int modifiers
    CODE:
        require_outside_callback(aTHX);
        if (modifiers < 0 || modifiers > 127)
            croak("Invalid RmlUi modifier mask");
        RETVAL = checked_context(aTHX_ self)->ProcessMouseMove(x, y, modifiers);
    OUTPUT:
        RETVAL

bool
process_mouse_button_down(self, button, modifiers = 0)
    SV* self
    int button
    int modifiers
    CODE:
        require_outside_callback(aTHX);
        if (button < 0 || button > 2)
            croak("Mouse button must be 0, 1 or 2");
        if (modifiers < 0 || modifiers > 127)
            croak("Invalid RmlUi modifier mask");
        RETVAL = checked_context(aTHX_ self)->ProcessMouseButtonDown(button, modifiers);
    OUTPUT:
        RETVAL

bool
process_mouse_button_up(self, button, modifiers = 0)
    SV* self
    int button
    int modifiers
    CODE:
        require_outside_callback(aTHX);
        if (button < 0 || button > 2)
            croak("Mouse button must be 0, 1 or 2");
        if (modifiers < 0 || modifiers > 127)
            croak("Invalid RmlUi modifier mask");
        RETVAL = checked_context(aTHX_ self)->ProcessMouseButtonUp(button, modifiers);
    OUTPUT:
        RETVAL

bool
process_mouse_wheel(self, x, y, modifiers = 0)
    SV* self
    float x
    float y
    int modifiers
    CODE:
        require_outside_callback(aTHX);
        if (!std::isfinite(x) || !std::isfinite(y))
            croak("Mouse wheel deltas must be finite");
        if (modifiers < 0 || modifiers > 127)
            croak("Invalid RmlUi modifier mask");
        RETVAL = checked_context(aTHX_ self)->ProcessMouseWheel(Rml::Vector2f{x, y}, modifiers);
    OUTPUT:
        RETVAL

bool
process_mouse_leave(self)
    SV* self
    CODE:
        require_outside_callback(aTHX);
        RETVAL = checked_context(aTHX_ self)->ProcessMouseLeave();
    OUTPUT:
        RETVAL

bool
process_key_down(self, key, modifiers = 0)
    SV* self
    int key
    int modifiers
    CODE:
        require_outside_callback(aTHX);
        if (key < 0 || key > Rml::Input::KI_LAST_CUSTOM_KEY)
            croak("Invalid RmlUi key identifier");
        if (modifiers < 0 || modifiers > 127)
            croak("Invalid RmlUi modifier mask");
        RETVAL = checked_context(aTHX_ self)->ProcessKeyDown(static_cast<Rml::Input::KeyIdentifier>(key), modifiers);
    OUTPUT:
        RETVAL

bool
process_key_up(self, key, modifiers = 0)
    SV* self
    int key
    int modifiers
    CODE:
        require_outside_callback(aTHX);
        if (key < 0 || key > Rml::Input::KI_LAST_CUSTOM_KEY)
            croak("Invalid RmlUi key identifier");
        if (modifiers < 0 || modifiers > 127)
            croak("Invalid RmlUi modifier mask");
        RETVAL = checked_context(aTHX_ self)->ProcessKeyUp(static_cast<Rml::Input::KeyIdentifier>(key), modifiers);
    OUTPUT:
        RETVAL

bool
process_text_input(self, text)
    SV* self
    SV* text
    CODE:
        require_outside_callback(aTHX);
        RETVAL = checked_context(aTHX_ self)->ProcessTextInput(text_string(aTHX_ text));
    OUTPUT:
        RETVAL

MODULE = RmlUi PACKAGE = RmlUi::Document

void
show(self)
    SV* self
    CODE:
        require_outside_callback(aTHX);
        document(aTHX_ self)->Show();

void
hide(self)
    SV* self
    CODE:
        require_outside_callback(aTHX);
        document(aTHX_ self)->Hide();

void
close(self)
    SV* self
    CODE:
        require_outside_callback(aTHX);
        document(aTHX_ self)->Close();

MODULE = RmlUi PACKAGE = RmlUi::Element

SV *
get_element_by_id(self, id)
    SV* self
    SV* id
    CODE:
        {
            auto* e = element(aTHX_ self);
            RETVAL = wrap_element(aTHX_ self, e->GetElementById(text_string(aTHX_ id)), Kind::Element);
        }
    OUTPUT:
        RETVAL

SV *
tag_name(self)
    SV* self
    CODE:
        RETVAL = text_sv(aTHX_ element(aTHX_ self)->GetTagName());
    OUTPUT:
        RETVAL

SV *
id(self)
    SV* self
    CODE:
        RETVAL = text_sv(aTHX_ element(aTHX_ self)->GetId());
    OUTPUT:
        RETVAL

bool
is_visible(self)
    SV* self
    CODE:
        RETVAL = element(aTHX_ self)->IsVisible(true);
    OUTPUT:
        RETVAL

SV *
get_attribute(self, name)
    SV* self
    SV* name
    CODE:
        {
            auto* e = element(aTHX_ self);
            const auto* value = e->GetAttribute(text_string(aTHX_ name));
            RETVAL = value ? text_sv(aTHX_ value->Get<Rml::String>()) : newSV(0);
        }
    OUTPUT:
        RETVAL

void
set_attribute(self, name, value)
    SV* self
    SV* name
    SV* value
    CODE:
        require_outside_callback(aTHX);
        {
            auto* e = element(aTHX_ self);
            e->SetAttribute(text_string(aTHX_ name), text_string(aTHX_ value));
        }

void
remove_attribute(self, name)
    SV* self
    SV* name
    CODE:
        require_outside_callback(aTHX);
        {
            auto* e = element(aTHX_ self);
            e->RemoveAttribute(text_string(aTHX_ name));
        }

SV *
get_property(self, name)
    SV* self
    SV* name
    CODE:
        {
            auto* e = element(aTHX_ self);
            const auto* value = e->GetProperty(text_string(aTHX_ name));
            RETVAL = value ? text_sv(aTHX_ value->ToString()) : newSV(0);
        }
    OUTPUT:
        RETVAL

bool
set_property(self, name, value)
    SV* self
    SV* name
    SV* value
    CODE:
        {
            auto* e = element(aTHX_ self);
            RETVAL = e->SetProperty(text_string(aTHX_ name), text_string(aTHX_ value));
        }
    OUTPUT:
        RETVAL

void
remove_property(self, name)
    SV* self
    SV* name
    CODE:
        {
            auto* e = element(aTHX_ self);
            e->RemoveProperty(text_string(aTHX_ name));
        }

SV *
get_inner_rml(self)
    SV* self
    CODE:
        RETVAL = text_sv(aTHX_ element(aTHX_ self)->GetInnerRML());
    OUTPUT:
        RETVAL

void
set_inner_rml(self, rml)
    SV* self
    SV* rml
    CODE:
        require_outside_callback(aTHX);
        {
            auto* e = element(aTHX_ self);
            e->SetInnerRML(text_string(aTHX_ rml));
        }


void
_add_event_listener(self, type, token, capture = false)
    SV* self
    SV* type
    UV token
    bool capture
    CODE:
        require_outside_callback(aTHX);
        {
            auto* h = checked(aTHX_ self, Kind::Element);
            auto* e = h->element.get();
            auto name = text_string(aTHX_ type);
            if (!name.empty() && !listeners.count(token)) {
                auto* listener = new PerlListener(token, *h, std::move(name), capture, e);
                listeners.emplace(token, listener);
                e->AddEventListener(listener->type, listener, capture);
            }
        }
        if (!listeners.count(token))
            croak("Invalid RmlUi event listener");

bool
remove_event_listener(self, token)
    SV* self
    UV token
    CODE:
        {
            auto* e = element(aTHX_ self);
            auto it = listeners.find(token);
            RETVAL = it != listeners.end() && it->second->attached == e;
            if (RETVAL) {
                auto* listener = it->second;
                // RemoveEventListener calls OnDetach, which deletes listener.
                auto type = listener->type;
                e->RemoveEventListener(type, listener, listener->capture);
            }
        }
    OUTPUT:
        RETVAL

bool
_dispatch_event(self, type, parameters)
    SV* self
    SV* type
    HV* parameters
    CODE:
        require_outside_callback(aTHX);
        {
            auto* e = element(aTHX_ self);
            auto name = text_string(aTHX_ type);
            Rml::Dictionary values;
            hv_iterinit(parameters);
            while (HE* entry = hv_iternext(parameters)) {
                SV* key = hv_iterkeysv(entry);
                SV* value = hv_iterval(parameters, entry);
                values.emplace(text_string(aTHX_ key),
                    Rml::Variant(text_string(aTHX_ value)));
            }
            RETVAL = e->DispatchEvent(name, values);
        }
    OUTPUT:
        RETVAL


bool
focus(self, visible = false)
    SV* self
    bool visible
    CODE:
        require_outside_callback(aTHX);
        RETVAL = element(aTHX_ self)->Focus(visible);
    OUTPUT:
        RETVAL

void
blur(self)
    SV* self
    CODE:
        require_outside_callback(aTHX);
        element(aTHX_ self)->Blur();

void
bounding_box(self)
    SV* self
    PPCODE:
        {
            auto* e = element(aTHX_ self);
            auto position = e->GetAbsoluteOffset(Rml::BoxArea::Border);
            auto size = e->GetBox().GetSize(Rml::BoxArea::Border);
            EXTEND(SP, 4);
            PUSHs(sv_2mortal(newSVnv(position.x)));
            PUSHs(sv_2mortal(newSVnv(position.y)));
            PUSHs(sv_2mortal(newSVnv(size.x)));
            PUSHs(sv_2mortal(newSVnv(size.y)));
        }

void
client_size(self)
    SV* self
    PPCODE:
        {
            auto* e = element(aTHX_ self);
            EXTEND(SP, 2);
            PUSHs(sv_2mortal(newSVnv(e->GetClientWidth())));
            PUSHs(sv_2mortal(newSVnv(e->GetClientHeight())));
        }

void
scroll_size(self)
    SV* self
    PPCODE:
        {
            auto* e = element(aTHX_ self);
            EXTEND(SP, 2);
            PUSHs(sv_2mortal(newSVnv(e->GetScrollWidth())));
            PUSHs(sv_2mortal(newSVnv(e->GetScrollHeight())));
        }

void
scroll_offset(self)
    SV* self
    PPCODE:
        {
            auto* e = element(aTHX_ self);
            EXTEND(SP, 2);
            PUSHs(sv_2mortal(newSVnv(e->GetScrollLeft())));
            PUSHs(sv_2mortal(newSVnv(e->GetScrollTop())));
        }

void
set_scroll_offset(self, x, y)
    SV* self
    float x
    float y
    CODE:
        require_outside_callback(aTHX);
        if (!std::isfinite(x) || !std::isfinite(y))
            croak("Scroll offsets must be finite");
        {
            auto* e = element(aTHX_ self);
            e->SetScrollLeft(x);
            e->SetScrollTop(y);
        }


SV *
parent_element(self)
    SV* self
    CODE:
        {
            auto* h = checked(aTHX_ self, Kind::Element);
            RETVAL = event_element(aTHX_ h->context, h->generation,
                h->element->GetParentNode());
        }
    OUTPUT:
        RETVAL

int
child_count(self)
    SV* self
    CODE:
        RETVAL = element(aTHX_ self)->GetNumChildren();
    OUTPUT:
        RETVAL

SV *
child(self, index)
    SV* self
    int index
    CODE:
        {
            auto* e = element(aTHX_ self);
            RETVAL = index >= 0 && index < e->GetNumChildren()
                ? wrap_element(aTHX_ self, e->GetChild(index), Kind::Element)
                : newSV(0);
        }
    OUTPUT:
        RETVAL

SV *
append_element(self, tag)
    SV* self
    SV* tag
    CODE:
        require_outside_callback(aTHX);
        {
            auto* e = element(aTHX_ self);
            auto node = e->GetOwnerDocument()->CreateElement(text_string(aTHX_ tag));
            RETVAL = node ? wrap_element(aTHX_ self,
                e->AppendChild(std::move(node)), Kind::Element) : newSV(0);
        }
    OUTPUT:
        RETVAL

SV *
insert_element_before(self, tag, before)
    SV* self
    SV* tag
    SV* before
    CODE:
        require_outside_callback(aTHX);
        {
            auto* e = element(aTHX_ self);
            auto* adjacent = element(aTHX_ before);
            if (!is_dom_child(e, adjacent))
                croak("Reference element must be a direct DOM child");
            auto node = e->GetOwnerDocument()->CreateElement(text_string(aTHX_ tag));
            RETVAL = node ? wrap_element(aTHX_ self,
                e->InsertBefore(std::move(node), adjacent), Kind::Element) : newSV(0);
        }
    OUTPUT:
        RETVAL

SV *
append_text(self, text)
    SV* self
    SV* text
    CODE:
        require_outside_callback(aTHX);
        {
            auto* e = element(aTHX_ self);
            auto node = e->GetOwnerDocument()->CreateTextNode(text_string(aTHX_ text));
            RETVAL = node ? wrap_element(aTHX_ self,
                e->AppendChild(std::move(node)), Kind::Element) : newSV(0);
        }
    OUTPUT:
        RETVAL

void
move_child(self, child, before = &PL_sv_undef)
    SV* self
    SV* child
    SV* before
    CODE:
        require_outside_callback(aTHX);
        {
            auto* dest = element(aTHX_ self);
            auto* node = element(aTHX_ child);
            auto* source = node->GetParentNode();
            auto* adjacent = SvOK(before) ? element(aTHX_ before) : nullptr;
            if (node == node->GetOwnerDocument() || !source ||
                !is_dom_child(source, node))
                croak("Only attached DOM children can be moved");
            if (node->GetOwnerDocument() != dest->GetOwnerDocument())
                croak("Cannot move elements between documents");
            if (adjacent && !is_dom_child(dest, adjacent))
                croak("Reference element must be a direct DOM child");
            for (auto* ancestor = dest; ancestor; ancestor = ancestor->GetParentNode())
                if (ancestor == node)
                    croak("Cannot move an element into its own subtree");
            if (node != adjacent) {
                auto owned = source->RemoveChild(node);
                if (owned) {
                    if (adjacent)
                        dest->InsertBefore(std::move(owned), adjacent);
                    else
                        dest->AppendChild(std::move(owned));
                }
            }
        }

bool
remove_child(self, child)
    SV* self
    SV* child
    CODE:
        require_outside_callback(aTHX);
        {
            auto* e = element(aTHX_ self);
            auto* node = element(aTHX_ child);
            RETVAL = is_dom_child(e, node);
            if (RETVAL) {
                // The returned ElementPtr destroys the detached subtree.
                auto removed = e->RemoveChild(node);
            }
        }
    OUTPUT:
        RETVAL

MODULE = RmlUi PACKAGE = RmlUi::Event

bool
is_active(self)
    SV* self
    CODE:
        RETVAL = owns_runtime(aTHX) && active_event && SvROK(self)
            && SvRV(self) == active_event_snapshot;
    OUTPUT:
        RETVAL

bool
is_interruptible(self)
    SV* self
    CODE:
        RETVAL = checked_event(aTHX_ self)->IsInterruptible();
    OUTPUT:
        RETVAL

void
stop_propagation(self)
    SV* self
    CODE:
        checked_event(aTHX_ self)->StopPropagation();

void
stop_immediate_propagation(self)
    SV* self
    CODE:
        checked_event(aTHX_ self)->StopImmediatePropagation();
