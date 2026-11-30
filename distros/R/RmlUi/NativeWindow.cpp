#include "NativeWindow.h"
#include "RmlUi_Platform_SDL.h"
#include "RmlUi_Renderer_GL3.h"
#include <RmlUi/Core/Core.h>
#include <RmlUi/Core/Context.h>
#include <RmlUi/Core/FileInterface.h>
#include <memory>
#include <vector>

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

class WindowRenderer final : public RenderInterface_GL3 {
public:
    Rml::TextureHandle LoadTexture(Rml::Vector2i& size, const Rml::String& source) override {
        size = {0, 0};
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

bool Open(const char* title, int width, int height, bool resizable, Rml::String& error) {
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
    window = SDL_CreateWindow(title, width, height, SDL_WINDOW_OPENGL |
        SDL_WINDOW_HIGH_PIXEL_DENSITY | (resizable ? SDL_WINDOW_RESIZABLE : 0));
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
