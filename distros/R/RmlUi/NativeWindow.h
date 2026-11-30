#pragma once
#include <RmlUi/Core/Types.h>

namespace NativeWindow {
bool Open(const char* title, int width, int height, bool resizable, Rml::String& error);
void Close();
bool Active();
Rml::Vector2i Dimensions();
float DisplayScale();
void InstallInterfaces();
// Returns -1 on quit, 0 when queue empty or timeout elapsed, 1 after consuming an event.
int Poll(Rml::Context* context, int wait_ms = 0);
bool Render(Rml::Context* context);
}
