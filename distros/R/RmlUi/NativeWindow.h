#pragma once
#include <RmlUi/Core/Types.h>
#include <cstddef>

namespace NativeWindow {
bool Open(const char* title, int width, int height, bool resizable, bool borderless, bool hidden,
    bool positioned, int x, int y, Rml::String& error);
void Close();
bool Active();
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
bool Render(Rml::Context* context);
}
