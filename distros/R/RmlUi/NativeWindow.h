#pragma once
#include <RmlUi/Core/Types.h>
#include <cstddef>

namespace Rml { class Context; }

namespace NativeWindow {
using WindowId = unsigned long long;
bool Open(const char* title, int width, int height, bool resizable, bool borderless, bool hidden,
    bool positioned, int x, int y, Rml::String& error);
// Add another window to an initialized native runtime.
WindowId Add(const char* title, int width, int height, bool resizable, bool borderless, bool hidden,
    bool positioned, int x, int y, Rml::String& error);
void Close();
bool Active();
bool Exists(WindowId id);
size_t Count();
bool Select(WindowId id);
bool SelectPrimary();
bool SelectContext(Rml::Context* context, bool allow_switch = true);
WindowId IdForContext(Rml::Context* context);
Rml::Context* SelectedContext();
Rml::Context* CreateContext(const Rml::String& name, Rml::Vector2i fallback);
void DetachContext(Rml::Context* context);
void RemoveAllContexts();
void DestroySelected();
bool Running();
double NextUpdateDelay();
int EventFd(); // Borrowed X11 connection fd, or -1.
bool PumpOne(); // Nonblocking; independent of any one context.
bool SetImage(const Rml::String& name, int width, int height, const unsigned char* data, size_t length);
bool RemoveImage(const Rml::String& name);
Rml::Vector2i Dimensions();
float DisplayScale();
bool Show();
bool Hide();
bool Visible();
bool Borderless();
bool Position(int& x, int& y);
bool Size(int& width, int& height);
bool SetPosition(int x, int y);
bool SetSize(int width, int height);
const char* Platform();
unsigned long long X11Window();
int X11Screen();
const char* Error();
void InstallInterfaces();
// Returns -1 on quit, 0 when queue empty or timeout elapsed, 1 after consuming an event.
int Poll(Rml::Context* context, int wait_ms = 0);
bool Render(Rml::Context* context, int sample_x = 0, int sample_y = 0, unsigned char* sample = nullptr);
// Private regression hooks; not part of the public window API.
bool PushTestEvent(Rml::Context* context, const Rml::String& type);
}
