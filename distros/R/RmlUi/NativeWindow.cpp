#include "NativeWindow.h"
#include "RmlUi_Platform_SDL.h"
#include "RmlUi_Renderer_GL3.h"
#include <RmlUi/Core/Core.h>
#include <RmlUi/Core/Context.h>
#include <RmlUi/Core/FileInterface.h>
#include <memory>
#include <vector>
#include <unordered_map>
#include <map>
#include <limits>
#include <algorithm>
#include <cstring>

// Match Xlib's opaque Display type without requiring X11 headers.
struct _XDisplay;

// Private, memory-only decoder. No extra native library is required.
#define STB_IMAGE_STATIC
#define STB_IMAGE_IMPLEMENTATION
#define STBI_NO_STDIO
#define STBI_NO_HDR
#define STBI_NO_LINEAR
#define STBI_ONLY_PNG
#define STBI_ONLY_JPEG
#define STBI_ONLY_BMP
#define STBI_ONLY_TGA
#define STBI_ONLY_GIF
#define STBI_MAX_DIMENSIONS 8192
#include "third_party/stb_image.h"

namespace {
constexpr size_t max_image_file = 64u * 1024u * 1024u;
constexpr size_t max_image_pixels = 32u * 1024u * 1024u;

struct OpenImage {
    Rml::FileInterface* file;
    Rml::FileHandle handle;
    ~OpenImage() { if (handle) file->Close(handle); }
};

bool ValidImageSize(int width, int height) {
    return width > 0 && height > 0 && width <= STBI_MAX_DIMENSIONS &&
        height <= STBI_MAX_DIMENSIONS &&
        size_t(width) * size_t(height) <= max_image_pixels;
}

constexpr char image_prefix[] = "?rmlui-image:";
bool ValidImageName(const Rml::String& name) {
    if (name.empty() || name.size() > 64) return false;
    for (unsigned char c : name) {
        if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
              (c >= '0' && c <= '9') || c == '-' || c == '_')) return false;
    }
    return true;
}

// Resource callbacks can run while another window is active, e.g. when
// RmlUi releases shared font resources. Restore the caller's GL context
// afterwards rather than leaving a different window current.
class ScopedGL {
    SDL_Window* previous_window = SDL_GL_GetCurrentWindow();
    SDL_GLContext previous_gl = SDL_GL_GetCurrentContext();
    bool switched = false;
    bool ok = false;
public:
    ScopedGL(SDL_Window* window, SDL_GLContext gl) {
        if (previous_window == window && previous_gl == gl) {
            ok = true;
        } else {
            ok = SDL_GL_MakeCurrent(window, gl);
            switched = ok;
            if (!ok) SDL_LogError(SDL_LOG_CATEGORY_RENDER, "RmlUi GL activation: %s", SDL_GetError());
        }
    }
    ~ScopedGL() {
        if (switched && !SDL_GL_MakeCurrent(previous_window, previous_gl))
            SDL_LogError(SDL_LOG_CATEGORY_RENDER, "RmlUi GL restoration: %s", SDL_GetError());
    }
    explicit operator bool() const { return ok; }
};

class WindowRenderer final : public RenderInterface_GL3 {
    SDL_Window* owner_window;
    SDL_GLContext owner_gl;
    struct Image {
        Rml::Vector2i size;
        std::vector<stbi_uc> pixels;
    };
    std::unordered_map<Rml::String, Image> images;
public:
    WindowRenderer(SDL_Window* window, SDL_GLContext gl) : owner_window(window), owner_gl(gl) {}

    Rml::CompiledGeometryHandle CompileGeometry(Rml::Span<const Rml::Vertex> vertices,
        Rml::Span<const int> indices) override {
        ScopedGL guard(owner_window, owner_gl);
        return guard ? RenderInterface_GL3::CompileGeometry(vertices, indices) : Rml::CompiledGeometryHandle{};
    }
    void ReleaseGeometry(Rml::CompiledGeometryHandle geometry) override {
        ScopedGL guard(owner_window, owner_gl);
        if (guard) RenderInterface_GL3::ReleaseGeometry(geometry);
    }
    Rml::TextureHandle GenerateTexture(Rml::Span<const Rml::byte> pixels,
        Rml::Vector2i size) override {
        ScopedGL guard(owner_window, owner_gl);
        return guard ? RenderInterface_GL3::GenerateTexture(pixels, size) : Rml::TextureHandle{};
    }
    void ReleaseTexture(Rml::TextureHandle texture) override {
        ScopedGL guard(owner_window, owner_gl);
        if (guard) RenderInterface_GL3::ReleaseTexture(texture);
    }

    bool SetImage(const Rml::String& name, int width, int height,
        const unsigned char* data, size_t length) {
        if (!ValidImageName(name) || !ValidImageSize(width, height) ||
            length != size_t(width) * size_t(height) * 4) return false;
        Rml::String source = Rml::String(image_prefix) + name;
        Image image{{width, height}, std::vector<stbi_uc>(data, data + length)};
        // GL3 expects premultiplied alpha; callers supply straight RGBA.
        for (size_t i = 0; i < length; i += 4) {
            auto* p = image.pixels.data() + i;
            for (int channel = 0; channel < 3; ++channel)
                p[channel] = static_cast<stbi_uc>((unsigned(p[channel]) * p[3] + 127) / 255);
        }
        images.insert_or_assign(source, std::move(image));
        Rml::ReleaseTexture(source, this);
        return true;
    }

    bool RemoveImage(const Rml::String& name) {
        if (!ValidImageName(name)) return false;
        Rml::String source = Rml::String(image_prefix) + name;
        auto it = images.find(source);
        if (it == images.end()) return false;
        Rml::ReleaseTexture(source, this);
        images.erase(it);
        return true;
    }

    Rml::TextureHandle LoadTexture(Rml::Vector2i& size, const Rml::String& source) override {
        size = {0, 0};
        if (source.compare(0, sizeof(image_prefix) - 1, image_prefix) == 0) {
            auto it = images.find(source);
            if (it == images.end()) return {};
            const auto& image = it->second;
            const auto texture = GenerateTexture(
                {image.pixels.data(), image.pixels.size()}, image.size);
            if (texture) size = image.size;
            return texture;
        }
        std::vector<stbi_uc> bytes;
        {
            // Respect RmlUi's file interface and its resolved asset paths.
            auto* file = Rml::GetFileInterface();
            if (!file) return {};
            OpenImage input{file, file->Open(source)};
            if (!input.handle || !file->Seek(input.handle, 0, SEEK_END)) return {};
            const size_t length = file->Tell(input.handle);
            if (!length || length > max_image_file ||
                !file->Seek(input.handle, 0, SEEK_SET)) return {};
            bytes.resize(length);
            if (file->Read(bytes.data(), length, input.handle) != length) return {};
        }

        int width = 0, height = 0, channels = 0;
        const int length = static_cast<int>(bytes.size());
        if (!stbi_info_from_memory(bytes.data(), length, &width, &height, &channels) ||
            !ValidImageSize(width, height)) return {};
        std::unique_ptr<stbi_uc, decltype(&stbi_image_free)> pixels(
            stbi_load_from_memory(bytes.data(), length, &width, &height, &channels, STBI_rgb_alpha),
            &stbi_image_free);
        if (!pixels || !ValidImageSize(width, height)) return {};

        // RmlUi blends premultiplied RGBA. stb_image supplies straight RGBA.
        const size_t length_rgba = size_t(width) * size_t(height) * 4;
        for (size_t i = 0; i < length_rgba; i += 4) {
            auto* p = pixels.get() + i;
            for (int channel = 0; channel < 3; ++channel)
                p[channel] = static_cast<stbi_uc>((unsigned(p[channel]) * p[3] + 127) / 255);
        }
        const auto texture = GenerateTexture({pixels.get(), length_rgba}, {width, height});
        if (texture) size = {width, height};
        return texture;
    }
};

// SDL video, the GL loader and the SystemInterface belong to the runtime.
// Each window owns its own GL context, renderer and RmlUi text input handler.
struct RuntimeState {
    bool sdl_started = false;
    bool gl_loaded = false;
    std::unique_ptr<SystemInterface_SDL> system_interface;
};

struct WindowState {
    NativeWindow::WindowId id = 0;
    SDL_Window* window = nullptr;
    SDL_GLContext gl = nullptr;
    Rml::Context* context = nullptr; // borrowed; detached before RemoveContext
    bool running = true;
    std::unique_ptr<WindowRenderer> renderer;
    std::unique_ptr<TextInputMethodEditor_SDL> ime;
};

RuntimeState runtime;
std::map<NativeWindow::WindowId, std::unique_ptr<WindowState>> windows;
NativeWindow::WindowId next_id = 0;
WindowState* selected = nullptr;

bool MakeCurrent(WindowState& state) {
    return (SDL_GL_GetCurrentWindow() == state.window && SDL_GL_GetCurrentContext() == state.gl)
        || SDL_GL_MakeCurrent(state.window, state.gl);
}

void DestroyState(WindowState& state) {
    // Never destroy GL objects while a different context is current.
    if (state.renderer && !MakeCurrent(state)) {
        SDL_LogError(SDL_LOG_CATEGORY_RENDER, "RmlUi GL destruction: %s", SDL_GetError());
        // A lost context cannot safely run the GL renderer destructor.
        // SDL destroys its GL objects with the context.
        state.renderer.release();
    } else {
        state.renderer.reset();
    }
    state.ime.reset();
    if (state.gl) SDL_GL_DestroyContext(state.gl);
    if (state.window) SDL_DestroyWindow(state.window);
}

void DispatchEvent(SDL_Event& event) {
    if (event.type == SDL_EVENT_QUIT) {
        for (auto& entry : windows) entry.second->running = false;
        return;
    }
    auto* window = SDL_GetWindowFromEvent(&event);
    if (!window) return;
    for (auto& entry : windows) {
        auto& state = *entry.second;
        if (state.window != window) continue;
        if (event.type == SDL_EVENT_WINDOW_CLOSE_REQUESTED) {
            state.running = false;
        } else if (state.running && state.context && NativeWindow::Select(state.id)) {
            if (event.type == SDL_EVENT_TEXT_EDITING)
                state.ime->HandleEdit(event.edit);
            else
                RmlSDL::InputEventHandler(state.context, state.window, event);
        }
        return;
    }
}
}

namespace NativeWindow {
bool Active() { return selected != nullptr; }
bool Exists(WindowId id) { return windows.count(id) != 0; }
size_t Count() { return windows.size(); }

bool Select(WindowId id) {
    const auto it = windows.find(id);
    if (it == windows.end() || !MakeCurrent(*it->second)) return false;
    selected = it->second.get();
    if (runtime.system_interface) runtime.system_interface->SetWindow(selected->window);
    return true;
}
bool SelectPrimary() { return !windows.empty() && Select(windows.begin()->first); }
WindowId IdForContext(Rml::Context* context) {
    if (context) for (const auto& entry : windows)
        if (entry.second->context == context) return entry.first;
    return 0;
}
bool SelectContext(Rml::Context* context, bool allow_switch) {
    const auto id = IdForContext(context);
    return id && (allow_switch || (selected && selected->id == id)) && Select(id);
}
Rml::Context* SelectedContext() { return selected ? selected->context : nullptr; }
Rml::Context* CreateContext(const Rml::String& name, Rml::Vector2i fallback) {
    if (!selected || selected->context) return nullptr;
    auto size = Dimensions();
    if (size.x <= 0 || size.y <= 0) size = fallback;
    selected->context = Rml::CreateContext(name, size, selected->renderer.get(), selected->ime.get());
    if (selected->context)
        selected->context->SetDensityIndependentPixelRatio(DisplayScale());
    return selected->context;
}
void DetachContext(Rml::Context* context) {
    const auto id = IdForContext(context);
    if (id) windows.at(id)->context = nullptr;
}
void RemoveAllContexts() {
    for (auto& entry : windows) {
        auto& state = *entry.second;
        if (state.context) {
            Select(state.id);
            const auto name = state.context->GetName();
            state.context = nullptr;
            Rml::RemoveContext(name);
        }
    }
}
bool Running() { return selected && selected->running; }
double NextUpdateDelay() {
    double delay = std::numeric_limits<double>::infinity();
    for (const auto& entry : windows) {
        const auto& state = *entry.second;
        if (state.running && state.context)
            delay = std::min(delay, state.context->GetNextUpdateDelay());
    }
    return delay;
}

bool SetImage(const Rml::String& name, int width, int height,
    const unsigned char* data, size_t length) {
    return Active() && selected->renderer->SetImage(name, width, height, data, length);
}
bool RemoveImage(const Rml::String& name) {
    return Active() && selected->renderer->RemoveImage(name);
}
void DestroySelected() {
    // The caller has removed this context and released its RenderManager.
    if (!selected) return;
    const auto id = selected->id;
    auto state = std::move(windows.at(id));
    windows.erase(id);
    selected = nullptr;
    if (runtime.system_interface) runtime.system_interface->SetWindow(nullptr);
    DestroyState(*state);
    if (SelectPrimary()) InstallInterfaces();
}
void Close() {
    // RmlUi has already destroyed its contexts and render managers.
    selected = nullptr;
    if (runtime.system_interface) runtime.system_interface->SetWindow(nullptr);
    for (auto& entry : windows) DestroyState(*entry.second);
    windows.clear();
    runtime.system_interface.reset();
    if (runtime.gl_loaded) RmlGL3::Shutdown();
    runtime.gl_loaded = false;
    if (runtime.sdl_started) SDL_QuitSubSystem(SDL_INIT_VIDEO);
    runtime.sdl_started = false;
}

WindowId Add(const char* title, int width, int height, bool resizable, bool borderless, bool hidden,
    bool positioned, int x, int y, Rml::String& error) {
    auto state = std::make_unique<WindowState>();
    const WindowId previous = selected ? selected->id : 0;
    auto fail = [&](const char* what) -> WindowId {
        error = Rml::String(what) + ": " + SDL_GetError();
        DestroyState(*state);
        if (previous) Select(previous);
        return 0;
    };
    const SDL_PropertiesID props = SDL_CreateProperties();
    if (!props) return fail("SDL window properties creation failed");
    const bool configured =
        SDL_SetStringProperty(props, SDL_PROP_WINDOW_CREATE_TITLE_STRING, title) &&
        SDL_SetNumberProperty(props, SDL_PROP_WINDOW_CREATE_WIDTH_NUMBER, width) &&
        SDL_SetNumberProperty(props, SDL_PROP_WINDOW_CREATE_HEIGHT_NUMBER, height) &&
        SDL_SetBooleanProperty(props, SDL_PROP_WINDOW_CREATE_OPENGL_BOOLEAN, true) &&
        SDL_SetBooleanProperty(props, SDL_PROP_WINDOW_CREATE_HIGH_PIXEL_DENSITY_BOOLEAN, true) &&
        SDL_SetBooleanProperty(props, SDL_PROP_WINDOW_CREATE_RESIZABLE_BOOLEAN, resizable) &&
        SDL_SetBooleanProperty(props, SDL_PROP_WINDOW_CREATE_BORDERLESS_BOOLEAN, borderless) &&
        SDL_SetBooleanProperty(props, SDL_PROP_WINDOW_CREATE_HIDDEN_BOOLEAN, hidden) &&
        (!positioned ||
            (SDL_SetNumberProperty(props, SDL_PROP_WINDOW_CREATE_X_NUMBER, x) &&
             SDL_SetNumberProperty(props, SDL_PROP_WINDOW_CREATE_Y_NUMBER, y)));
    if (configured) state->window = SDL_CreateWindowWithProperties(props);
    SDL_DestroyProperties(props);
    if (!state->window) return fail("SDL window creation failed");
    state->gl = SDL_GL_CreateContext(state->window);
    if (!state->gl || !MakeCurrent(*state))
        return fail("OpenGL context creation failed");
    SDL_GL_SetSwapInterval(1);
    if (!runtime.gl_loaded) {
        if (!RmlGL3::Initialize(&error)) {
            DestroyState(*state);
            return 0;
        }
        runtime.gl_loaded = true;
    }
    state->renderer.reset(new WindowRenderer(state->window, state->gl));
    if (!*state->renderer) return fail("OpenGL renderer initialization failed");
    state->ime.reset(new TextInputMethodEditor_SDL);
    state->id = ++next_id;
    const auto id = state->id;
    selected = state.get();
    windows.emplace(id, std::move(state));
    if (!runtime.system_interface)
        runtime.system_interface.reset(new SystemInterface_SDL(selected->window));
    else
        runtime.system_interface->SetWindow(selected->window);
    return id;
}

bool Open(const char* title, int width, int height, bool resizable, bool borderless, bool hidden,
    bool positioned, int x, int y, Rml::String& error) {
    auto fail = [&](const char* what) {
        error = Rml::String(what) + ": " + SDL_GetError();
        Close();
        return false;
    };
    if (!SDL_InitSubSystem(SDL_INIT_VIDEO))
        return fail("SDL video initialization failed");
    runtime.sdl_started = true;
    SDL_GL_ResetAttributes();
    if (!SDL_GL_SetAttribute(SDL_GL_CONTEXT_PROFILE_MASK, SDL_GL_CONTEXT_PROFILE_CORE) ||
        !SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, 3) ||
        !SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, 3) ||
        !SDL_GL_SetAttribute(SDL_GL_DOUBLEBUFFER, 1) ||
        !SDL_GL_SetAttribute(SDL_GL_SHARE_WITH_CURRENT_CONTEXT, 0))
        return fail("OpenGL attribute setup failed");
#ifdef __APPLE__
    if (!SDL_GL_SetAttribute(SDL_GL_CONTEXT_FLAGS, SDL_GL_CONTEXT_FORWARD_COMPATIBLE_FLAG))
        return fail("OpenGL context flag setup failed");
#endif
    SDL_SetHint(SDL_HINT_IME_IMPLEMENTED_UI, "composition");
    SDL_SetHint(SDL_HINT_TOUCH_MOUSE_EVENTS, "0");
    if (Add(title, width, height, resizable, borderless, hidden, positioned, x, y, error))
        return true;
    Close();
    return false;
}

void InstallInterfaces() {
    Rml::SetRenderInterface(selected->renderer.get());
    Rml::SetSystemInterface(runtime.system_interface.get());
    Rml::SetTextInputHandler(selected->ime.get());
}
Rml::Vector2i Dimensions() {
    int w = 0, h = 0;
    SDL_GetWindowSizeInPixels(selected->window, &w, &h);
    return {w, h};
}
float DisplayScale() {
    const float scale = SDL_GetWindowDisplayScale(selected->window);
    return scale > 0 ? scale : 1.f;
}

bool Show() { return SDL_ShowWindow(selected->window); }
bool Hide() { return SDL_HideWindow(selected->window); }
bool Visible() { return !(SDL_GetWindowFlags(selected->window) & SDL_WINDOW_HIDDEN); }
bool Borderless() { return (SDL_GetWindowFlags(selected->window) & SDL_WINDOW_BORDERLESS) != 0; }
bool Position(int& x, int& y) { return SDL_GetWindowPosition(selected->window, &x, &y); }
bool Size(int& width, int& height) { return SDL_GetWindowSize(selected->window, &width, &height); }
bool SetPosition(int x, int y) { return SDL_SetWindowPosition(selected->window, x, y); }
bool SetSize(int width, int height) { return SDL_SetWindowSize(selected->window, width, height); }
const char* Platform() { return SDL_GetCurrentVideoDriver(); }
unsigned long long X11Window() {
    return static_cast<unsigned long long>(SDL_GetNumberProperty(
        SDL_GetWindowProperties(selected->window), SDL_PROP_WINDOW_X11_WINDOW_NUMBER, 0));
}
int X11Screen() {
    return static_cast<int>(SDL_GetNumberProperty(
        SDL_GetWindowProperties(selected->window), SDL_PROP_WINDOW_X11_SCREEN_NUMBER, -1));
}
const char* Error() { return SDL_GetError(); }

int EventFd() {
#if defined(__linux__) || defined(__FreeBSD__)
    // SDL owns the X11 connection. Use only a public window property and
    // Xlib's public function; do not consume X events or close its fd.
    const char* platform = SDL_GetCurrentVideoDriver();
    if (!selected || !platform || std::strcmp(platform, "x11") != 0) return -1;
    auto* display = static_cast<_XDisplay*>(SDL_GetPointerProperty(
        SDL_GetWindowProperties(selected->window), SDL_PROP_WINDOW_X11_DISPLAY_POINTER, nullptr));
    if (!display) return -1;
    for (const auto& entry : windows) {
        if (SDL_GetPointerProperty(SDL_GetWindowProperties(entry.second->window),
                SDL_PROP_WINDOW_X11_DISPLAY_POINTER, nullptr) != display)
            return -1; // Do not claim one fd covers multiple displays.
    }
    auto* xlib = SDL_LoadObject("libX11.so.6");
    if (!xlib) return -1;
    using ConnectionNumber = int (*)(_XDisplay*);
    auto connection_number = reinterpret_cast<ConnectionNumber>(SDL_LoadFunction(xlib, "XConnectionNumber"));
    const int fd = connection_number ? connection_number(display) : -1;
    SDL_UnloadObject(xlib);
    return fd;
#else
    return -1;
#endif
}

bool PumpOne() {
    if (!selected) return false;
    const auto previous = selected->id;
    SDL_Event event;
    if (!SDL_PollEvent(&event)) return false;
    DispatchEvent(event);
    Select(previous);
    return true;
}

int Poll(Rml::Context* context, int wait_ms) {
    if (!SelectContext(context) || !selected->running) return -1;
    const auto requested = selected->id;
    SDL_Event event;
    const bool received = wait_ms > 0 ? SDL_WaitEventTimeout(&event, wait_ms) : SDL_PollEvent(&event);
    if (!received) return 0;
    DispatchEvent(event);
    if (!Select(requested)) return -1;
    return selected->running ? 1 : -1;
}

bool PushTestEvent(Rml::Context* context, const Rml::String& type) {
    if (!SelectContext(context)) return false;
    SDL_Event event{};
    const auto window_id = SDL_GetWindowID(selected->window);
    if (type == "keydown" || type == "keyup") {
        event.type = type == "keydown" ? SDL_EVENT_KEY_DOWN : SDL_EVENT_KEY_UP;
        event.key.windowID = window_id;
        event.key.key = SDLK_A;
        event.key.scancode = SDL_SCANCODE_A;
        event.key.down = type == "keydown";
    } else if (type == "edit" || type == "edit-clear") {
        event.type = SDL_EVENT_TEXT_EDITING;
        event.edit.windowID = window_id;
        // Static strings stay valid until the queued event is consumed.
        event.edit.text = type == "edit" ? "pre" : "";
        event.edit.start = type == "edit" ? 3 : 0;
        event.edit.length = 0;
    } else if (type == "text") {
        event.type = SDL_EVENT_TEXT_INPUT;
        event.text.windowID = window_id;
        event.text.text = "done";
    } else if (type == "close") {
        event.type = SDL_EVENT_WINDOW_CLOSE_REQUESTED;
        event.window.windowID = window_id;
    } else if (type == "quit") {
        event.type = SDL_EVENT_QUIT;
    } else {
        return false;
    }
    return SDL_PushEvent(&event);
}

bool Render(Rml::Context* context, int sample_x, int sample_y, unsigned char* sample) {
    if (!SelectContext(context)) return false;
    const auto size = Dimensions();
    if (size.x <= 0 || size.y <= 0) return !sample;
    if (sample && (sample_x < 0 || sample_y < 0 || sample_x >= size.x || sample_y >= size.y)) return false;
    selected->renderer->SetViewport(size.x, size.y);
    selected->renderer->Clear();
    selected->renderer->BeginFrame();
    const bool ok = context->Render();
    selected->renderer->EndFrame();
    // Read the backbuffer before swapping, not the compositor's front buffer.
    const bool sampled = !sample || selected->renderer->ReadPixel(sample_x, size.y - 1 - sample_y, sample);
    return SDL_GL_SwapWindow(selected->window) && ok && sampled;
}
}
