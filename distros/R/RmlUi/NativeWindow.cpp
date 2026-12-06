#include "NativeWindow.h"
#include "RmlUi_Platform_SDL.h"
#include "RmlUi_Renderer_GL3.h"
#include <RmlUi/Core/Core.h>
#include <RmlUi/Core/Context.h>
#include <RmlUi/Core/FileInterface.h>
#include <memory>
#include <vector>
#include <unordered_map>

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

class WindowRenderer final : public RenderInterface_GL3 {
    struct Image {
        Rml::Vector2i size;
        std::vector<stbi_uc> pixels;
    };
    std::unordered_map<Rml::String, Image> images;
public:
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
        Rml::ReleaseTexture(source);
        return true;
    }

    bool RemoveImage(const Rml::String& name) {
        if (!ValidImageName(name)) return false;
        Rml::String source = Rml::String(image_prefix) + name;
        auto it = images.find(source);
        if (it == images.end()) return false;
        Rml::ReleaseTexture(source);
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

SDL_Window* window = nullptr;
SDL_GLContext gl = nullptr;
bool sdl_started = false;
bool gl_loaded = false;
bool running = false;
std::unique_ptr<SystemInterface_SDL> system_interface;
std::unique_ptr<WindowRenderer> renderer;
std::unique_ptr<TextInputMethodEditor_SDL> ime;
}

namespace NativeWindow {
bool Active() { return window && renderer; }

bool SetImage(const Rml::String& name, int width, int height,
    const unsigned char* data, size_t length) {
    return Active() && renderer->SetImage(name, width, height, data, length);
}

bool RemoveImage(const Rml::String& name) {
    return Active() && renderer->RemoveImage(name);
}

void Close() {
    // RmlUi must have released all geometry and textures first.
    renderer.reset();
    ime.reset();
    system_interface.reset();
    if (gl_loaded) RmlGL3::Shutdown();
    gl_loaded = false;
    if (gl) SDL_GL_DestroyContext(gl);
    gl = nullptr;
    if (window) SDL_DestroyWindow(window);
    window = nullptr;
    if (sdl_started) SDL_QuitSubSystem(SDL_INIT_VIDEO);
    sdl_started = false;
    running = false;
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
    sdl_started = true;
    SDL_GL_ResetAttributes();
    if (!SDL_GL_SetAttribute(SDL_GL_CONTEXT_PROFILE_MASK, SDL_GL_CONTEXT_PROFILE_CORE) ||
        !SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, 3) ||
        !SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, 3) ||
        !SDL_GL_SetAttribute(SDL_GL_DOUBLEBUFFER, 1))
        return fail("OpenGL attribute setup failed");
#ifdef __APPLE__
    if (!SDL_GL_SetAttribute(SDL_GL_CONTEXT_FLAGS, SDL_GL_CONTEXT_FORWARD_COMPATIBLE_FLAG))
        return fail("OpenGL context flag setup failed");
#endif
    SDL_SetHint(SDL_HINT_IME_IMPLEMENTED_UI, "composition");
    SDL_SetHint(SDL_HINT_TOUCH_MOUSE_EVENTS, "0");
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
    if (configured) window = SDL_CreateWindowWithProperties(props);
    SDL_DestroyProperties(props);
    if (!window) return fail("SDL window creation failed");
    gl = SDL_GL_CreateContext(window);
    if (!gl || !SDL_GL_MakeCurrent(window, gl))
        return fail("OpenGL context creation failed");
    SDL_GL_SetSwapInterval(1);
    if (!RmlGL3::Initialize(&error)) {
        Close();
        return false;
    }
    gl_loaded = true;
    renderer.reset(new WindowRenderer);
    if (!*renderer) {
        error = "OpenGL renderer initialization failed";
        Close();
        return false;
    }
    system_interface.reset(new SystemInterface_SDL(window));
    ime.reset(new TextInputMethodEditor_SDL);
    running = true;
    return true;
}

void InstallInterfaces() {
    Rml::SetRenderInterface(renderer.get());
    Rml::SetSystemInterface(system_interface.get());
    Rml::SetTextInputHandler(ime.get());
}
Rml::Vector2i Dimensions() {
    int w = 0, h = 0;
    SDL_GetWindowSizeInPixels(window, &w, &h);
    return {w, h};
}
float DisplayScale() {
    const float scale = SDL_GetWindowDisplayScale(window);
    return scale > 0 ? scale : 1.f;
}

bool Show() { return SDL_ShowWindow(window); }
bool Hide() { return SDL_HideWindow(window); }
bool Visible() { return !(SDL_GetWindowFlags(window) & SDL_WINDOW_HIDDEN); }
bool Borderless() { return (SDL_GetWindowFlags(window) & SDL_WINDOW_BORDERLESS) != 0; }
bool Position(int& x, int& y) { return SDL_GetWindowPosition(window, &x, &y); }
bool Size(int& width, int& height) { return SDL_GetWindowSize(window, &width, &height); }
bool SetPosition(int x, int y) { return SDL_SetWindowPosition(window, x, y); }
bool SetSize(int width, int height) { return SDL_SetWindowSize(window, width, height); }
const char* Platform() { return SDL_GetCurrentVideoDriver(); }
unsigned long long X11Window() {
    return static_cast<unsigned long long>(SDL_GetNumberProperty(
        SDL_GetWindowProperties(window), SDL_PROP_WINDOW_X11_WINDOW_NUMBER, 0));
}
int X11Screen() {
    return static_cast<int>(SDL_GetNumberProperty(
        SDL_GetWindowProperties(window), SDL_PROP_WINDOW_X11_SCREEN_NUMBER, -1));
}
const char* Error() { return SDL_GetError(); }

int Poll(Rml::Context* context, int wait_ms) {
    if (!running) return -1;
    SDL_Event event;
    const bool received = wait_ms > 0 ? SDL_WaitEventTimeout(&event, wait_ms) : SDL_PollEvent(&event);
    if (!received) return 0;
    if (event.type == SDL_EVENT_QUIT ||
        (event.type == SDL_EVENT_WINDOW_CLOSE_REQUESTED &&
         event.window.windowID == SDL_GetWindowID(window))) {
        running = false;
        return -1;
    }
    if (event.type == SDL_EVENT_TEXT_EDITING)
        ime->HandleEdit(event.edit);
    else
        RmlSDL::InputEventHandler(context, window, event);
    return 1;
}

bool Render(Rml::Context* context) {
    if (!SDL_GL_MakeCurrent(window, gl)) return false;
    const auto size = Dimensions();
    if (size.x <= 0 || size.y <= 0) return true;
    renderer->SetViewport(size.x, size.y);
    renderer->Clear();
    renderer->BeginFrame();
    const bool ok = context->Render();
    renderer->EndFrame();
    return SDL_GL_SwapWindow(window) && ok;
}
}
