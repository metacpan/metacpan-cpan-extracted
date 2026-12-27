# NAME

Raylib - Perl wrapper for raylib, the simple and easy-to-use game library

# SYNOPSIS

```perl
use v5.40;
use Raylib qw[:all];
use constant {
    WIDTH  => 800,
    HEIGHT => 450,
    RADIUS => 28,
    BG     => { r => 24,  g => 24,  b => 36,  a => 255 },
    BALL   => { r => 230, g => 80,  b => 120, a => 255 },
    TEXT   => { r => 230, g => 230, b => 240, a => 255 }
};
InitWindow( WIDTH, HEIGHT, 'Xeno + Affix + raylib' );
SetTargetFPS(60);
my ( $x, $y ) = ( WIDTH / 2, HEIGHT / 2 );
my ( $vx, $vy ) = ( 260, 190 );

while ( !WindowShouldClose() ) {
    my $dt = GetFrameTime();
    $x += $vx * $dt;
    $y += $vy * $dt;
    $vx = -$vx if $x - RADIUS <= 0 || $x + RADIUS >= WIDTH;
    $vy = -$vy if $y - RADIUS <= 0 || $y + RADIUS >= HEIGHT;
    BeginDrawing();
    ClearBackground(BG);
    DrawCircle( int($x), int($y), RADIUS, BALL );
    DrawText( 'Press ESC or close window to quit', 20, HEIGHT - 36, 20, TEXT );
    DrawFPS( 20, 20 );
    EndDrawing();
}
CloseWindow();
```

# DESCRIPTION

`Raylib` brings window management, input handling, 2D shapes, textures, text rendering, 3D models, audio,
vector/matrix math, camera helpers, and low-level `rlgl` to Perl. I've been porting examples which you may find in the
[project's repo](https://github.com/FakeGamerPerl/Raylib.pm/tree/main/eg). There are too many to include with the dist.

Anyway...

Write games!

## Export Tags

- `:all`

    Imports everything.

- `:types`

    Struct typedefs, aliases, enums, and callback typedefs.

- `:colors`

    Named color constants.

- `:core`, `:shapes`, `:textures`, `:text`, `:models`, `:audio`, `:math`, `:rlgl`, `:rcamera`

    raylib module groups.

# TYPES AND CONSTANTS

## `:types`

### Structs and Aliases

- `Vector2`

    Fields: x, y.

- `Vector3`

    Fields: x, y, z.

- `Vector4`

    Fields: x, y, z, w.

- `Matrix`

    Fields: m12, m13, m14, m15.

- `Color`

    Fields: r, g, b, a.

- `Rectangle`

    Fields: x, y, width, height.

- `Image`

    Fields: data, width, height, mipmaps, format.

- `Texture`

    Fields: id, width, height, mipmaps, format.

- `RenderTexture`

    Fields: id, texture, depth.

- `NPatchInfo`

    Fields: source, left, top, right, bottom, layout.

- `GlyphInfo`

    Fields: value, offsetX, offsetY, advanceX, image.

- `Font`

    Fields: baseSize, glyphCount, glyphPadding, texture, recs, glyphs.

- `Camera3D`

    Fields: position, target, up, fovy, projection.

- `Camera2D`

    Fields: offset, target, rotation, zoom.

- `Mesh`

    Fields: vertexCount, triangleCount, vertices, texcoords, texcoords2, normals, tangents, colors, indices, boneCount,
    boneIndices, boneWeights, animVertices, animNormals, vaoId, vboId.

- `Shader`

    Fields: id, locs.

- `MaterialMap`

    Fields: texture, color, value.

- `Material`

    Fields: shader, maps, params.

- `Transform`

    Fields: translation, rotation, scale.

- `BoneInfo`

    Fields: name, parent.

- `ModelSkeleton`

    Fields: boneCount, bones, bindPose.

- `Model`

    Fields: transform, meshCount, materialCount, meshes, materials, meshMaterial, skeleton, currentPose, boneMatrices.

- `ModelAnimation`

    Fields: name, boneCount, keyframeCount, keyframePoses.

- `Ray`

    Fields: position, direction.

- `RayCollision`

    Fields: hit, distance, point, normal.

- `BoundingBox`

    Fields: min, max.

- `Wave`

    Fields: frameCount, sampleRate, sampleSize, channels, data.

- `AudioStream`

    Fields: buffer, processor, sampleRate, sampleSize, channels.

- `Sound`

    Fields: stream, frameCount.

- `Music`

    Fields: stream, frameCount, looping, ctxType, ctxData.

- `VrDeviceInfo`

    Fields: hResolution, vResolution, hScreenSize, vScreenSize, eyeToScreenDistance, lensSeparationDistance,
    interpupillaryDistance, lensDistortionValues, chromaAbCorrection.

- `VrStereoConfig`

    Fields: projection, viewOffset, leftLensCenter, rightLensCenter, leftScreenCenter, rightScreenCenter, scale, scaleIn.

- `FilePathList`

    Fields: count.

- `AutomationEvent`

    Fields: frame, type, params.

- `AutomationEventList`

    Fields: capacity, count, events.

- `Quaternion`

    Alias for `Vector4`.

- `Texture2D`

    Alias for `Texture`.

- `TextureCubemap`

    Alias for `Texture`.

- `RenderTexture2D`

    Alias for `RenderTexture`.

- `Camera`

    Alias for `Camera3D`.

### Callbacks

- `TraceLogCallback`

    Logging: Redirect trace log messages

- `LoadFileDataCallback`

    FileIO: Load binary data

- `SaveFileDataCallback`

    FileIO: Save binary data

- `LoadFileTextCallback`

    FileIO: Load text data

- `SaveFileTextCallback`

    FileIO: Save text data

- `AudioCallback`

    Audio device management functions

### Enums

- `ConfigFlags`

    Values: FLAG\_VSYNC\_HINT, FLAG\_FULLSCREEN\_MODE, FLAG\_WINDOW\_RESIZABLE, FLAG\_WINDOW\_UNDECORATED, FLAG\_WINDOW\_HIDDEN,
    FLAG\_WINDOW\_MINIMIZED, FLAG\_WINDOW\_MAXIMIZED, FLAG\_WINDOW\_UNFOCUSED, FLAG\_WINDOW\_TOPMOST, FLAG\_WINDOW\_ALWAYS\_RUN,
    FLAG\_WINDOW\_TRANSPARENT, FLAG\_WINDOW\_HIGHDPI, FLAG\_WINDOW\_MOUSE\_PASSTHROUGH, FLAG\_BORDERLESS\_WINDOWED\_MODE,
    FLAG\_MSAA\_4X\_HINT, FLAG\_INTERLACED\_HINT.

- `TraceLogLevel`

    Values: LOG\_ALL, LOG\_TRACE, LOG\_DEBUG, LOG\_INFO, LOG\_WARNING, LOG\_ERROR, LOG\_FATAL, LOG\_NONE.

- `KeyboardKey`

    Values: KEY\_NULL, KEY\_APOSTROPHE, KEY\_COMMA, KEY\_MINUS, KEY\_PERIOD, KEY\_SLASH, KEY\_ZERO, KEY\_ONE, KEY\_TWO, KEY\_THREE,
    KEY\_FOUR, KEY\_FIVE, KEY\_SIX, KEY\_SEVEN, KEY\_EIGHT, KEY\_NINE, KEY\_SEMICOLON, KEY\_EQUAL, KEY\_A, KEY\_B, KEY\_C, KEY\_D,
    KEY\_E, KEY\_F, KEY\_G, KEY\_H, KEY\_I, KEY\_J, KEY\_K, KEY\_L, KEY\_M, KEY\_N, KEY\_O, KEY\_P, KEY\_Q, KEY\_R, KEY\_S, KEY\_T, KEY\_U,
    KEY\_V, KEY\_W, KEY\_X, KEY\_Y, KEY\_Z, KEY\_LEFT\_BRACKET, KEY\_BACKSLASH, KEY\_RIGHT\_BRACKET, KEY\_GRAVE, KEY\_SPACE,
    KEY\_ESCAPE, KEY\_ENTER, KEY\_TAB, KEY\_BACKSPACE, KEY\_INSERT, KEY\_DELETE, KEY\_RIGHT, KEY\_LEFT, KEY\_DOWN, KEY\_UP,
    KEY\_PAGE\_UP, KEY\_PAGE\_DOWN, KEY\_HOME, KEY\_END, KEY\_CAPS\_LOCK, KEY\_SCROLL\_LOCK, KEY\_NUM\_LOCK, KEY\_PRINT\_SCREEN,
    KEY\_PAUSE, KEY\_F1, KEY\_F2, KEY\_F3, KEY\_F4, KEY\_F5, KEY\_F6, KEY\_F7, KEY\_F8, KEY\_F9, KEY\_F10, KEY\_F11, KEY\_F12,
    KEY\_LEFT\_SHIFT, KEY\_LEFT\_CONTROL, KEY\_LEFT\_ALT, KEY\_LEFT\_SUPER, KEY\_RIGHT\_SHIFT, KEY\_RIGHT\_CONTROL, KEY\_RIGHT\_ALT,
    KEY\_RIGHT\_SUPER, KEY\_KB\_MENU, KEY\_KP\_0, KEY\_KP\_1, KEY\_KP\_2, KEY\_KP\_3, KEY\_KP\_4, KEY\_KP\_5, KEY\_KP\_6, KEY\_KP\_7, KEY\_KP\_8,
    KEY\_KP\_9, KEY\_KP\_DECIMAL, KEY\_KP\_DIVIDE, KEY\_KP\_MULTIPLY, KEY\_KP\_SUBTRACT, KEY\_KP\_ADD, KEY\_KP\_ENTER, KEY\_KP\_EQUAL,
    KEY\_BACK, KEY\_MENU, KEY\_VOLUME\_UP, KEY\_VOLUME\_DOWN.

- `MouseButton`

    Values: MOUSE\_BUTTON\_LEFT, MOUSE\_BUTTON\_RIGHT, MOUSE\_BUTTON\_MIDDLE, MOUSE\_BUTTON\_SIDE, MOUSE\_BUTTON\_EXTRA,
    MOUSE\_BUTTON\_FORWARD, MOUSE\_BUTTON\_BACK.

- `MouseCursor`

    Values: MOUSE\_CURSOR\_DEFAULT, MOUSE\_CURSOR\_ARROW, MOUSE\_CURSOR\_IBEAM, MOUSE\_CURSOR\_CROSSHAIR,
    MOUSE\_CURSOR\_POINTING\_HAND, MOUSE\_CURSOR\_RESIZE\_EW, MOUSE\_CURSOR\_RESIZE\_NS, MOUSE\_CURSOR\_RESIZE\_NWSE,
    MOUSE\_CURSOR\_RESIZE\_NESW, MOUSE\_CURSOR\_RESIZE\_ALL, MOUSE\_CURSOR\_NOT\_ALLOWED.

- `GamepadButton`

    Values: GAMEPAD\_BUTTON\_UNKNOWN, GAMEPAD\_BUTTON\_LEFT\_FACE\_UP, GAMEPAD\_BUTTON\_LEFT\_FACE\_RIGHT,
    GAMEPAD\_BUTTON\_LEFT\_FACE\_DOWN, GAMEPAD\_BUTTON\_LEFT\_FACE\_LEFT, GAMEPAD\_BUTTON\_RIGHT\_FACE\_UP,
    GAMEPAD\_BUTTON\_RIGHT\_FACE\_RIGHT, GAMEPAD\_BUTTON\_RIGHT\_FACE\_DOWN, GAMEPAD\_BUTTON\_RIGHT\_FACE\_LEFT,
    GAMEPAD\_BUTTON\_LEFT\_TRIGGER\_1, GAMEPAD\_BUTTON\_LEFT\_TRIGGER\_2, GAMEPAD\_BUTTON\_RIGHT\_TRIGGER\_1,
    GAMEPAD\_BUTTON\_RIGHT\_TRIGGER\_2, GAMEPAD\_BUTTON\_MIDDLE\_LEFT, GAMEPAD\_BUTTON\_MIDDLE, GAMEPAD\_BUTTON\_MIDDLE\_RIGHT,
    GAMEPAD\_BUTTON\_LEFT\_THUMB, GAMEPAD\_BUTTON\_RIGHT\_THUMB.

- `GamepadAxis`

    Values: GAMEPAD\_AXIS\_LEFT\_X, GAMEPAD\_AXIS\_LEFT\_Y, GAMEPAD\_AXIS\_RIGHT\_X, GAMEPAD\_AXIS\_RIGHT\_Y,
    GAMEPAD\_AXIS\_LEFT\_TRIGGER, GAMEPAD\_AXIS\_RIGHT\_TRIGGER.

- `MaterialMapIndex`

    Values: MATERIAL\_MAP\_ALBEDO, MATERIAL\_MAP\_METALNESS, MATERIAL\_MAP\_NORMAL, MATERIAL\_MAP\_ROUGHNESS,
    MATERIAL\_MAP\_OCCLUSION, MATERIAL\_MAP\_EMISSION, MATERIAL\_MAP\_HEIGHT, MATERIAL\_MAP\_CUBEMAP, MATERIAL\_MAP\_IRRADIANCE,
    MATERIAL\_MAP\_PREFILTER, MATERIAL\_MAP\_BRDF.

- `ShaderLocationIndex`

    Values: SHADER\_LOC\_VERTEX\_POSITION, SHADER\_LOC\_VERTEX\_TEXCOORD01, SHADER\_LOC\_VERTEX\_TEXCOORD02,
    SHADER\_LOC\_VERTEX\_NORMAL, SHADER\_LOC\_VERTEX\_TANGENT, SHADER\_LOC\_VERTEX\_COLOR, SHADER\_LOC\_MATRIX\_MVP,
    SHADER\_LOC\_MATRIX\_VIEW, SHADER\_LOC\_MATRIX\_PROJECTION, SHADER\_LOC\_MATRIX\_MODEL, SHADER\_LOC\_MATRIX\_NORMAL,
    SHADER\_LOC\_VECTOR\_VIEW, SHADER\_LOC\_COLOR\_DIFFUSE, SHADER\_LOC\_COLOR\_SPECULAR, SHADER\_LOC\_COLOR\_AMBIENT,
    SHADER\_LOC\_MAP\_ALBEDO, SHADER\_LOC\_MAP\_METALNESS, SHADER\_LOC\_MAP\_NORMAL, SHADER\_LOC\_MAP\_ROUGHNESS,
    SHADER\_LOC\_MAP\_OCCLUSION, SHADER\_LOC\_MAP\_EMISSION, SHADER\_LOC\_MAP\_HEIGHT, SHADER\_LOC\_MAP\_CUBEMAP,
    SHADER\_LOC\_MAP\_IRRADIANCE, SHADER\_LOC\_MAP\_PREFILTER, SHADER\_LOC\_MAP\_BRDF, SHADER\_LOC\_VERTEX\_BONEIDS,
    SHADER\_LOC\_VERTEX\_BONEWEIGHTS, SHADER\_LOC\_MATRIX\_BONETRANSFORMS, SHADER\_LOC\_VERTEX\_INSTANCETRANSFORM.

- `ShaderUniformDataType`

    Values: SHADER\_UNIFORM\_FLOAT, SHADER\_UNIFORM\_VEC2, SHADER\_UNIFORM\_VEC3, SHADER\_UNIFORM\_VEC4, SHADER\_UNIFORM\_INT,
    SHADER\_UNIFORM\_IVEC2, SHADER\_UNIFORM\_IVEC3, SHADER\_UNIFORM\_IVEC4, SHADER\_UNIFORM\_UINT, SHADER\_UNIFORM\_UIVEC2,
    SHADER\_UNIFORM\_UIVEC3, SHADER\_UNIFORM\_UIVEC4, SHADER\_UNIFORM\_SAMPLER2D.

- `ShaderAttributeDataType`

    Values: SHADER\_ATTRIB\_FLOAT, SHADER\_ATTRIB\_VEC2, SHADER\_ATTRIB\_VEC3, SHADER\_ATTRIB\_VEC4.

- `PixelFormat`

    Values: PIXELFORMAT\_UNCOMPRESSED\_GRAYSCALE, PIXELFORMAT\_UNCOMPRESSED\_GRAY\_ALPHA, PIXELFORMAT\_UNCOMPRESSED\_R5G6B5,
    PIXELFORMAT\_UNCOMPRESSED\_R8G8B8, PIXELFORMAT\_UNCOMPRESSED\_R5G5B5A1, PIXELFORMAT\_UNCOMPRESSED\_R4G4B4A4,
    PIXELFORMAT\_UNCOMPRESSED\_R8G8B8A8, PIXELFORMAT\_UNCOMPRESSED\_R32, PIXELFORMAT\_UNCOMPRESSED\_R32G32B32,
    PIXELFORMAT\_UNCOMPRESSED\_R32G32B32A32, PIXELFORMAT\_UNCOMPRESSED\_R16, PIXELFORMAT\_UNCOMPRESSED\_R16G16B16,
    PIXELFORMAT\_UNCOMPRESSED\_R16G16B16A16, PIXELFORMAT\_COMPRESSED\_DXT1\_RGB, PIXELFORMAT\_COMPRESSED\_DXT1\_RGBA,
    PIXELFORMAT\_COMPRESSED\_DXT3\_RGBA, PIXELFORMAT\_COMPRESSED\_DXT5\_RGBA, PIXELFORMAT\_COMPRESSED\_ETC1\_RGB,
    PIXELFORMAT\_COMPRESSED\_ETC2\_RGB, PIXELFORMAT\_COMPRESSED\_ETC2\_EAC\_RGBA, PIXELFORMAT\_COMPRESSED\_PVRT\_RGB,
    PIXELFORMAT\_COMPRESSED\_PVRT\_RGBA, PIXELFORMAT\_COMPRESSED\_ASTC\_4x4\_RGBA, PIXELFORMAT\_COMPRESSED\_ASTC\_8x8\_RGBA.

- `TextureFilter`

    Values: TEXTURE\_FILTER\_POINT, TEXTURE\_FILTER\_BILINEAR, TEXTURE\_FILTER\_TRILINEAR, TEXTURE\_FILTER\_ANISOTROPIC\_4X,
    TEXTURE\_FILTER\_ANISOTROPIC\_8X, TEXTURE\_FILTER\_ANISOTROPIC\_16X.

- `TextureWrap`

    Values: TEXTURE\_WRAP\_REPEAT, TEXTURE\_WRAP\_CLAMP, TEXTURE\_WRAP\_MIRROR\_REPEAT, TEXTURE\_WRAP\_MIRROR\_CLAMP.

- `CubemapLayout`

    Values: CUBEMAP\_LAYOUT\_AUTO\_DETECT, CUBEMAP\_LAYOUT\_LINE\_VERTICAL, CUBEMAP\_LAYOUT\_LINE\_HORIZONTAL,
    CUBEMAP\_LAYOUT\_CROSS\_THREE\_BY\_FOUR, CUBEMAP\_LAYOUT\_CROSS\_FOUR\_BY\_THREE.

- `FontType`

    Values: FONT\_DEFAULT, FONT\_BITMAP, FONT\_SDF.

- `BlendMode`

    Values: BLEND\_ALPHA, BLEND\_ADDITIVE, BLEND\_MULTIPLIED, BLEND\_ADD\_COLORS, BLEND\_SUBTRACT\_COLORS,
    BLEND\_ALPHA\_PREMULTIPLY, BLEND\_CUSTOM, BLEND\_CUSTOM\_SEPARATE.

- `Gesture`

    Values: GESTURE\_NONE, GESTURE\_TAP, GESTURE\_DOUBLETAP, GESTURE\_HOLD, GESTURE\_DRAG, GESTURE\_SWIPE\_RIGHT,
    GESTURE\_SWIPE\_LEFT, GESTURE\_SWIPE\_UP, GESTURE\_SWIPE\_DOWN, GESTURE\_PINCH\_IN, GESTURE\_PINCH\_OUT.

- `CameraMode`

    Values: CAMERA\_CUSTOM, CAMERA\_FREE, CAMERA\_ORBITAL, CAMERA\_FIRST\_PERSON, CAMERA\_THIRD\_PERSON.

- `CameraProjection`

    Values: CAMERA\_PERSPECTIVE, CAMERA\_ORTHOGRAPHIC.

- `NPatchLayout`

    Values: NPATCH\_NINE\_PATCH, NPATCH\_THREE\_PATCH\_VERTICAL, NPATCH\_THREE\_PATCH\_HORIZONTAL.

## `:colors`

Named raylib colors as `Color` hash references.

- `LIGHTGRAY`, `GRAY`, `DARKGRAY`, `YELLOW`, `GOLD`, `ORANGE`, `PINK`, `RED`, `MAROON`, `GREEN`, `LIME`, `DARKGREEN`, `SKYBLUE`, `BLUE`, `DARKBLUE`, `PURPLE`, `VIOLET`, `DARKPURPLE`, `BEIGE`, `BROWN`, `DARKBROWN`, `WHITE`, `BLACK`, `BLANK`, `MAGENTA`, `RAYWHITE`

    Each returns a fresh `{ r, g, b, a }` hash reference.

## `:core`

Module: rcore - Window/graphics device, input handling, gestures, and camera system functions.

- `InitWindow($width, $height, $title)`

    Initialize window and OpenGL context

- `CloseWindow()`

    Close window and unload OpenGL context

- `WindowShouldClose()`

    Check if application should close (KEY\_ESCAPE pressed or windows close icon clicked)

- `IsWindowReady()`

    Check if window has been initialized successfully

- `IsWindowFullscreen()`

    Check if window is currently fullscreen

- `IsWindowHidden()`

    Check if window is currently hidden

- `IsWindowMinimized()`

    Check if window is currently minimized

- `IsWindowMaximized()`

    Check if window is currently maximized

- `IsWindowFocused()`

    Check if window is currently focused

- `IsWindowResized()`

    Check if window has been resized last frame

- `IsWindowState($flag)`

    Check if one specific window flag is enabled

- `SetWindowState($flags)`

    Set window configuration state using flags

- `ClearWindowState($flags)`

    Clear window configuration state flags

- `ToggleFullscreen()`

    Toggle window state: fullscreen/windowed, resizes monitor to match window resolution

- `ToggleBorderlessWindowed()`

    Toggle window state: borderless windowed, resizes window to match monitor resolution

- `MaximizeWindow()`

    Set window state: maximized, if resizable

- `MinimizeWindow()`

    Set window state: minimized, if resizable

- `RestoreWindow()`

    Restore window from being minimized/maximized

- `SetWindowIcon($image)`

    Set icon for window (single image, RGBA 32bit)

- `SetWindowIcons($images, $count)`

    Set icon for window (multiple images, RGBA 32bit)

- `SetWindowTitle($title)`

    Set title for window

- `SetWindowPosition($x, $y)`

    Set window position on screen

- `SetWindowMonitor($monitor)`

    Set monitor for the current window

- `SetWindowMinSize($width, $height)`

    Set window minimum dimensions (for FLAG\_WINDOW\_RESIZABLE)

- `SetWindowMaxSize($width, $height)`

    Set window maximum dimensions (for FLAG\_WINDOW\_RESIZABLE)

- `SetWindowSize($width, $height)`

    Set window dimensions

- `SetWindowOpacity($opacity)`

    Set window opacity \[0.0f..1.0f\]

- `SetWindowFocused()`

    Set window focused

- `GetWindowHandle()`

    Get native window handle

- `GetScreenWidth()`

    Get current screen width

- `GetScreenHeight()`

    Get current screen height

- `GetRenderWidth()`

    Get current render width (it considers HiDPI)

- `GetRenderHeight()`

    Get current render height (it considers HiDPI)

- `GetMonitorCount()`

    Get number of connected monitors

- `GetCurrentMonitor()`

    Get current monitor where window is placed

- `GetMonitorPosition($monitor)`

    Get specified monitor position

- `GetMonitorWidth($monitor)`

    Get specified monitor width (current video mode used by monitor)

- `GetMonitorHeight($monitor)`

    Get specified monitor height (current video mode used by monitor)

- `GetMonitorPhysicalWidth($monitor)`

    Get specified monitor physical width in millimetres

- `GetMonitorPhysicalHeight($monitor)`

    Get specified monitor physical height in millimetres

- `GetMonitorRefreshRate($monitor)`

    Get specified monitor refresh rate

- `GetWindowPosition()`

    Get window position XY on monitor

- `GetWindowScaleDPI()`

    Get window scale DPI factor

- `GetMonitorName($monitor)`

    Get the human-readable, UTF-8 encoded name of the specified monitor

- `SetClipboardText($text)`

    Set clipboard text content

- `GetClipboardText()`

    Get clipboard text content

- `GetClipboardImage()`

    Get clipboard image content

- `EnableEventWaiting()`

    Enable waiting for events on EndDrawing(), no automatic event polling

- `DisableEventWaiting()`

    Disable waiting for events on EndDrawing(), automatic events polling

- `ShowCursor()`

    Shows cursor

- `HideCursor()`

    Hides cursor

- `IsCursorHidden()`

    Check if cursor is not visible

- `EnableCursor()`

    Enables cursor (unlock cursor)

- `DisableCursor()`

    Disables cursor (lock cursor)

- `IsCursorOnScreen()`

    Check if cursor is on the screen

- `ClearBackground($color)`

    Set background color (framebuffer clear color)

- `BeginDrawing()`

    Setup canvas (framebuffer) to start drawing

- `EndDrawing()`

    End canvas drawing and swap buffers (double buffering)

- `BeginMode2D($camera)`

    Begin 2D mode with custom camera (2D)

- `EndMode2D()`

    Ends 2D mode with custom camera

- `BeginMode3D($camera)`

    Begin 3D mode with custom camera (3D)

- `EndMode3D()`

    Ends 3D mode and returns to default 2D orthographic mode

- `BeginTextureMode($target)`

    Begin drawing to render texture

- `EndTextureMode()`

    Ends drawing to render texture

- `BeginShaderMode($shader)`

    Begin custom shader drawing

- `EndShaderMode()`

    End custom shader drawing (use default shader)

- `BeginBlendMode($mode)`

    Begin blending mode (alpha, additive, multiplied, subtract, custom)

- `EndBlendMode()`

    End blending mode (reset to default: alpha blending)

- `BeginScissorMode($x, $y, $width, $height)`

    Begin scissor mode (define screen area for following drawing)

- `EndScissorMode()`

    End scissor mode

- `BeginVrStereoMode($config)`

    Begin stereo rendering (requires VR simulator)

- `EndVrStereoMode()`

    End stereo rendering (requires VR simulator)

- `LoadVrStereoConfig($device)`

    Load VR stereo config for VR simulator device parameters

- `UnloadVrStereoConfig($config)`

    Unload VR stereo config

- `LoadShader($vsFileName, $fsFileName)`

    Load shader from files and bind default locations

- `LoadShaderFromMemory($vsCode, $fsCode)`

    Load shader from code strings and bind default locations

- `IsShaderValid($shader)`

    Check if a shader is valid (loaded on GPU)

- `GetShaderLocation($shader, $uniformName)`

    Get shader uniform location

- `GetShaderLocationAttrib($shader, $attribName)`

    Get shader attribute location

- `SetShaderValue($shader, $locIndex, $value, $uniformType)`

    Set shader uniform value

- `SetShaderValueV($shader, $locIndex, $value, $uniformType, $count)`

    Set shader uniform value vector

- `SetShaderValueMatrix($shader, $locIndex, $mat)`

    Set shader uniform value (matrix 4x4)

- `SetShaderValueTexture($shader, $locIndex, $texture)`

    Set shader uniform value and bind the texture (sampler2d)

- `UnloadShader($shader)`

    Unload shader from GPU memory (VRAM)

- `GetScreenToWorldRay($position, $camera)`

    Get a ray trace from screen position (i.e mouse)

- `GetScreenToWorldRayEx($position, $camera, $width, $height)`

    Get a ray trace from screen position (i.e mouse) in a viewport

- `GetWorldToScreen($position, $camera)`

    Get the screen space position for a 3d world space position

- `GetWorldToScreenEx($position, $camera, $width, $height)`

    Get size position for a 3d world space position

- `GetWorldToScreen2D($position, $camera)`

    Get the screen space position for a 2d camera world space position

- `GetScreenToWorld2D($position, $camera)`

    Get the world space position for a 2d camera screen space position

- `GetCameraMatrix($camera)`

    Get camera transform matrix (view matrix)

- `GetCameraMatrix2D($camera)`

    Get camera 2d transform matrix

- `SetTargetFPS($fps)`

    Set target FPS (maximum)

- `GetFrameTime()`

    Get time in seconds for last frame drawn (delta time)

- `GetTime()`

    Get elapsed time in seconds since InitWindow()

- `GetFPS()`

    Get current FPS

- `SwapScreenBuffer()`

    Swap back buffer with front buffer (screen drawing)

- `PollInputEvents()`

    Register all input events

- `WaitTime($seconds)`

    Wait for some time (halt program execution)

- `SetRandomSeed($seed)`

    Set the seed for the random number generator

- `GetRandomValue($min, $max)`

    Get a random value between min and max (both included)

- `LoadRandomSequence($count, $min, $max)`

    Load random values sequence, no values repeated

- `UnloadRandomSequence($sequence)`

    Unload random values sequence

- `TakeScreenshot($fileName)`

    Takes a screenshot of current screen (filename extension defines format)

- `SetConfigFlags($flags)`

    Setup init configuration flags (view FLAGS)

- `OpenURL($url)`

    Open URL with default system browser (if available)

- `SetTraceLogLevel($logLevel)`

    Set the current threshold (minimum) log level

- `TraceLog($logLevel, $text, $arg2)`

    Show trace log messages (LOG\_DEBUG, LOG\_INFO, LOG\_WARNING, LOG\_ERROR...)

- `SetTraceLogCallback($callback)`

    Set custom trace log

- `MemAlloc($size)`

    Internal memory allocator

- `MemRealloc($ptr, $size)`

    Internal memory reallocator

- `MemFree($ptr)`

    Internal memory free

- `LoadFileData($fileName, $dataSize)`

    Load file data as byte array (read)

- `UnloadFileData($data)`

    Unload file data allocated by LoadFileData()

- `SaveFileData($fileName, $data, $dataSize)`

    Save data to file from byte array (write), returns true on success

- `ExportDataAsCode($data, $dataSize, $fileName)`

    Export data to code (.h), returns true on success

- `LoadFileText($fileName)`

    Load text data from file (read), returns a '\\0' terminated string

- `UnloadFileText($text)`

    Unload file text data allocated by LoadFileText()

- `SaveFileText($fileName, $text)`

    Save text data to file (write), string must be '\\0' terminated, returns true on success

- `SetLoadFileDataCallback($callback)`

    Set custom file binary data loader

- `SetSaveFileDataCallback($callback)`

    Set custom file binary data saver

- `SetLoadFileTextCallback($callback)`

    Set custom file text data loader

- `SetSaveFileTextCallback($callback)`

    Set custom file text data saver

- `FileRename($fileName, $fileRename)`

    Rename file (if exists)

- `FileRemove($fileName)`

    Remove file (if exists)

- `FileCopy($srcPath, $dstPath)`

    Copy file from one path to another, dstPath created if it doesn't exist

- `FileMove($srcPath, $dstPath)`

    Move file from one directory to another, dstPath created if it doesn't exist

- `FileTextReplace($fileName, $search, $replacement)`

    Replace text in an existing file

- `FileTextFindIndex($fileName, $search)`

    Find text in existing file

- `FileExists($fileName)`

    Check if file exists

- `DirectoryExists($dirPath)`

    Check if a directory path exists

- `IsFileExtension($fileName, $ext)`

    Check file extension (recommended include point: .png, .wav)

- `GetFileLength($fileName)`

    Get file length in bytes (NOTE: GetFileSize() conflicts with windows.h)

- `GetFileModTime($fileName)`

    Get file modification time (last write time)

- `GetFileExtension($fileName)`

    Get pointer to extension for a filename string (includes dot: '.png')

- `GetFileName($filePath)`

    Get pointer to filename for a path string

- `GetFileNameWithoutExt($filePath)`

    Get filename string without extension (uses static string)

- `GetDirectoryPath($filePath)`

    Get full path for a given fileName with path (uses static string)

- `GetPrevDirectoryPath($dirPath)`

    Get previous directory path for a given path (uses static string)

- `GetWorkingDirectory()`

    Get current working directory (uses static string)

- `GetApplicationDirectory()`

    Get the directory of the running application (uses static string)

- `MakeDirectory($dirPath)`

    Create directories (including full path requested), returns 0 on success

- `ChangeDirectory($dirPath)`

    Change working directory, return true on success

- `IsPathFile($path)`

    Check if a given path is a file or a directory

- `IsFileNameValid($fileName)`

    Check if fileName is valid for the platform/OS

- `LoadDirectoryFiles($dirPath)`

    Load directory filepaths, files and directories, no subdirs scan

- `LoadDirectoryFilesEx($basePath, $filter, $scanSubdirs)`

    Load directory filepaths with extension filtering and subdir scan; some filters available: "\*.\*", "FILES\*", "DIRS\*"

- `UnloadDirectoryFiles($files)`

    Unload filepaths

- `IsFileDropped()`

    Check if a file has been dropped into window

- `LoadDroppedFiles()`

    Load dropped filepaths

- `UnloadDroppedFiles($files)`

    Unload dropped filepaths

- `GetDirectoryFileCount($dirPath)`

    Get the file count in a directory

- `GetDirectoryFileCountEx($basePath, $filter, $scanSubdirs)`

    Get the file count in a directory with extension filtering and recursive directory scan. Use 'DIR' in the filter string
    to include directories in the result

- `CompressData($data, $dataSize, $compDataSize)`

    Compress data (DEFLATE algorithm), memory must be MemFree()

- `DecompressData($compData, $compDataSize, $dataSize)`

    Decompress data (DEFLATE algorithm), memory must be MemFree()

- `EncodeDataBase64($data, $dataSize, $outputSize)`

    Encode data to Base64 string (includes NULL terminator), memory must be MemFree()

- `DecodeDataBase64($text, $outputSize)`

    Decode Base64 string (expected NULL terminated), memory must be MemFree()

- `ComputeCRC32($data, $dataSize)`

    Compute CRC32 hash code

- `ComputeMD5($data, $dataSize)`

    Compute MD5 hash code, returns static int\[4\] (16 bytes)

- `ComputeSHA1($data, $dataSize)`

    Compute SHA1 hash code, returns static int\[5\] (20 bytes)

- `ComputeSHA256($data, $dataSize)`

    Compute SHA256 hash code, returns static int\[8\] (32 bytes)

- `LoadAutomationEventList($fileName)`

    Load automation events list from file, NULL for empty list, capacity = MAX\_AUTOMATION\_EVENTS

- `UnloadAutomationEventList($list)`

    Unload automation events list from file

- `ExportAutomationEventList($list, $fileName)`

    Export automation events list as text file

- `SetAutomationEventList($list)`

    Set automation event list to record to

- `SetAutomationEventBaseFrame($frame)`

    Set automation event internal base frame to start recording

- `StartAutomationEventRecording()`

    Start recording automation events (AutomationEventList must be set)

- `StopAutomationEventRecording()`

    Stop recording automation events

- `PlayAutomationEvent($event)`

    Play a recorded automation event

- `IsKeyPressed($key)`

    Check if a key has been pressed once

- `IsKeyPressedRepeat($key)`

    Check if a key has been pressed again

- `IsKeyDown($key)`

    Check if a key is being pressed

- `IsKeyReleased($key)`

    Check if a key has been released once

- `IsKeyUp($key)`

    Check if a key is NOT being pressed

- `GetKeyPressed()`

    Get key pressed (keycode), call it multiple times for keys queued, returns 0 when the queue is empty

- `GetCharPressed()`

    Get char pressed (unicode), call it multiple times for chars queued, returns 0 when the queue is empty

- `GetKeyName($key)`

    Get name of a QWERTY key on the current keyboard layout (eg returns string 'q' for KEY\_A on an AZERTY keyboard)

- `SetExitKey($key)`

    Set a custom key to exit program (default is ESC)

- `IsGamepadAvailable($gamepad)`

    Check if a gamepad is available

- `GetGamepadName($gamepad)`

    Get gamepad internal name id

- `IsGamepadButtonPressed($gamepad, $button)`

    Check if a gamepad button has been pressed once

- `IsGamepadButtonDown($gamepad, $button)`

    Check if a gamepad button is being pressed

- `IsGamepadButtonReleased($gamepad, $button)`

    Check if a gamepad button has been released once

- `IsGamepadButtonUp($gamepad, $button)`

    Check if a gamepad button is NOT being pressed

- `GetGamepadButtonPressed()`

    Get the last gamepad button pressed

- `GetGamepadAxisCount($gamepad)`

    Get axis count for a gamepad

- `GetGamepadAxisMovement($gamepad, $axis)`

    Get movement value for a gamepad axis

- `SetGamepadMappings($mappings)`

    Set internal gamepad mappings (SDL\_GameControllerDB)

- `SetGamepadVibration($gamepad, $leftMotor, $rightMotor, $duration)`

    Set gamepad vibration for both motors (duration in seconds)

- `IsMouseButtonPressed($button)`

    Check if a mouse button has been pressed once

- `IsMouseButtonDown($button)`

    Check if a mouse button is being pressed

- `IsMouseButtonReleased($button)`

    Check if a mouse button has been released once

- `IsMouseButtonUp($button)`

    Check if a mouse button is NOT being pressed

- `GetMouseX()`

    Get mouse position X

- `GetMouseY()`

    Get mouse position Y

- `GetMousePosition()`

    Get mouse position XY

- `GetMouseDelta()`

    Get mouse delta between frames

- `SetMousePosition($x, $y)`

    Set mouse position XY

- `SetMouseOffset($offsetX, $offsetY)`

    Set mouse offset

- `SetMouseScale($scaleX, $scaleY)`

    Set mouse scaling

- `GetMouseWheelMove()`

    Get mouse wheel movement for X or Y, whichever is larger

- `GetMouseWheelMoveV()`

    Get mouse wheel movement for both X and Y

- `SetMouseCursor($cursor)`

    Set mouse cursor

- `GetTouchX()`

    Get touch position X for touch point 0 (relative to screen size)

- `GetTouchY()`

    Get touch position Y for touch point 0 (relative to screen size)

- `GetTouchPosition($index)`

    Get touch position XY for a touch point index (relative to screen size)

- `GetTouchPointId($index)`

    Get touch point identifier for given index

- `GetTouchPointCount()`

    Get number of touch points

- `SetGesturesEnabled($flags)`

    Enable a set of gestures using flags

- `IsGestureDetected($gesture)`

    Check if a gesture have been detected

- `GetGestureDetected()`

    Get latest detected gesture

- `GetGestureHoldDuration()`

    Get gesture hold time in seconds

- `GetGestureDragVector()`

    Get gesture drag vector

- `GetGestureDragAngle()`

    Get gesture drag angle

- `GetGesturePinchVector()`

    Get gesture pinch delta

- `GetGesturePinchAngle()`

    Get gesture pinch angle

- `UpdateCamera($camera, $mode)`

    Update camera position for selected mode

- `UpdateCameraPro($camera, $movement, $rotation, $zoom)`

    Update camera movement/rotation

## `:shapes`

Module: rshapes - Basic shapes drawing functions.

- `SetShapesTexture($texture, $source)`

    Set texture and rectangle to be used on shapes drawing

- `GetShapesTexture()`

    Get texture that is used for shapes drawing

- `GetShapesTextureRectangle()`

    Get texture source rectangle that is used for shapes drawing

- `DrawPixel($posX, $posY, $color)`

    Draw a pixel using geometry \[Can be slow, use with care\]

- `DrawPixelV($position, $color)`

    Draw a pixel using geometry (Vector version) \[Can be slow, use with care\]

- `DrawLine($startPosX, $startPosY, $endPosX, $endPosY, $color)`

    Draw a line

- `DrawLineV($startPos, $endPos, $color)`

    Draw a line (using gl lines)

- `DrawLineEx($startPos, $endPos, $thick, $color)`

    Draw a line (using triangles/quads)

- `DrawLineStrip($points, $pointCount, $color)`

    Draw lines sequence (using gl lines)

- `DrawLineBezier($startPos, $endPos, $thick, $color)`

    Draw line segment cubic-bezier in-out interpolation

- `DrawLineDashed($startPos, $endPos, $dashSize, $spaceSize, $color)`

    Draw a dashed line

- `DrawCircle($centerX, $centerY, $radius, $color)`

    Draw a color-filled circle

- `DrawCircleV($center, $radius, $color)`

    Draw a color-filled circle (Vector version)

- `DrawCircleGradient($center, $radius, $inner, $outer)`

    Draw a gradient-filled circle

- `DrawCircleSector($center, $radius, $startAngle, $endAngle, $segments, $color)`

    Draw a piece of a circle

- `DrawCircleSectorLines($center, $radius, $startAngle, $endAngle, $segments, $color)`

    Draw circle sector outline

- `DrawCircleLines($centerX, $centerY, $radius, $color)`

    Draw circle outline

- `DrawCircleLinesV($center, $radius, $color)`

    Draw circle outline (Vector version)

- `DrawEllipse($centerX, $centerY, $radiusH, $radiusV, $color)`

    Draw ellipse

- `DrawEllipseV($center, $radiusH, $radiusV, $color)`

    Draw ellipse (Vector version)

- `DrawEllipseLines($centerX, $centerY, $radiusH, $radiusV, $color)`

    Draw ellipse outline

- `DrawEllipseLinesV($center, $radiusH, $radiusV, $color)`

    Draw ellipse outline (Vector version)

- `DrawRing($center, $innerRadius, $outerRadius, $startAngle, $endAngle, $segments, $color)`

    Draw ring

- `DrawRingLines($center, $innerRadius, $outerRadius, $startAngle, $endAngle, $segments, $color)`

    Draw ring outline

- `DrawRectangle($posX, $posY, $width, $height, $color)`

    Draw a color-filled rectangle

- `DrawRectangleV($position, $size, $color)`

    Draw a color-filled rectangle (Vector version)

- `DrawRectangleRec($rec, $color)`

    Draw a color-filled rectangle

- `DrawRectanglePro($rec, $origin, $rotation, $color)`

    Draw a color-filled rectangle with pro parameters

- `DrawRectangleGradientV($posX, $posY, $width, $height, $top, $bottom)`

    Draw a vertical-gradient-filled rectangle

- `DrawRectangleGradientH($posX, $posY, $width, $height, $left, $right)`

    Draw a horizontal-gradient-filled rectangle

- `DrawRectangleGradientEx($rec, $topLeft, $bottomLeft, $bottomRight, $topRight)`

    Draw a gradient-filled rectangle with custom vertex colors

- `DrawRectangleLines($posX, $posY, $width, $height, $color)`

    Draw rectangle outline

- `DrawRectangleLinesEx($rec, $lineThick, $color)`

    Draw rectangle outline with extended parameters

- `DrawRectangleRounded($rec, $roundness, $segments, $color)`

    Draw rectangle with rounded edges

- `DrawRectangleRoundedLines($rec, $roundness, $segments, $color)`

    Draw rectangle lines with rounded edges

- `DrawRectangleRoundedLinesEx($rec, $roundness, $segments, $lineThick, $color)`

    Draw rectangle with rounded edges outline

- `DrawTriangle($v1, $v2, $v3, $color)`

    Draw a color-filled triangle (vertex in counter-clockwise order!)

- `DrawTriangleLines($v1, $v2, $v3, $color)`

    Draw triangle outline (vertex in counter-clockwise order!)

- `DrawTriangleFan($points, $pointCount, $color)`

    Draw a triangle fan defined by points (first vertex is the center)

- `DrawTriangleStrip($points, $pointCount, $color)`

    Draw a triangle strip defined by points

- `DrawPoly($center, $sides, $radius, $rotation, $color)`

    Draw a regular polygon (Vector version)

- `DrawPolyLines($center, $sides, $radius, $rotation, $color)`

    Draw a polygon outline of n sides

- `DrawPolyLinesEx($center, $sides, $radius, $rotation, $lineThick, $color)`

    Draw a polygon outline of n sides with extended parameters

- `DrawSplineLinear($points, $pointCount, $thick, $color)`

    Draw spline: Linear, minimum 2 points

- `DrawSplineBasis($points, $pointCount, $thick, $color)`

    Draw spline: B-Spline, minimum 4 points

- `DrawSplineCatmullRom($points, $pointCount, $thick, $color)`

    Draw spline: Catmull-Rom, minimum 4 points

- `DrawSplineBezierQuadratic($points, $pointCount, $thick, $color)`

    Draw spline: Quadratic Bezier, minimum 3 points (1 control point): \[p1, c2, p3, c4...\]

- `DrawSplineBezierCubic($points, $pointCount, $thick, $color)`

    Draw spline: Cubic Bezier, minimum 4 points (2 control points): \[p1, c2, c3, p4, c5, c6...\]

- `DrawSplineSegmentLinear($p1, $p2, $thick, $color)`

    Draw spline segment: Linear, 2 points

- `DrawSplineSegmentBasis($p1, $p2, $p3, $p4, $thick, $color)`

    Draw spline segment: B-Spline, 4 points

- `DrawSplineSegmentCatmullRom($p1, $p2, $p3, $p4, $thick, $color)`

    Draw spline segment: Catmull-Rom, 4 points

- `DrawSplineSegmentBezierQuadratic($p1, $c2, $p3, $thick, $color)`

    Draw spline segment: Quadratic Bezier, 2 points, 1 control point

- `DrawSplineSegmentBezierCubic($p1, $c2, $c3, $p4, $thick, $color)`

    Draw spline segment: Cubic Bezier, 2 points, 2 control points

- `GetSplinePointLinear($startPos, $endPos, $t)`

    Get (evaluate) spline point: Linear

- `GetSplinePointBasis($p1, $p2, $p3, $p4, $t)`

    Get (evaluate) spline point: B-Spline

- `GetSplinePointCatmullRom($p1, $p2, $p3, $p4, $t)`

    Get (evaluate) spline point: Catmull-Rom

- `GetSplinePointBezierQuadratic($p1, $c2, $p3, $t)`

    Get (evaluate) spline point: Quadratic Bezier

- `GetSplinePointBezierCubic($p1, $c2, $c3, $p4, $t)`

    Get (evaluate) spline point: Cubic Bezier

- `CheckCollisionRecs($rec1, $rec2)`

    Check collision between two rectangles

- `CheckCollisionCircles($center1, $radius1, $center2, $radius2)`

    Check collision between two circles

- `CheckCollisionCircleRec($center, $radius, $rec)`

    Check collision between circle and rectangle

- `CheckCollisionCircleLine($center, $radius, $p1, $p2)`

    Check if circle collides with a line created betweeen two points \[p1\] and \[p2\]

- `CheckCollisionPointRec($point, $rec)`

    Check if point is inside rectangle

- `CheckCollisionPointCircle($point, $center, $radius)`

    Check if point is inside circle

- `CheckCollisionPointTriangle($point, $p1, $p2, $p3)`

    Check if point is inside a triangle

- `CheckCollisionPointLine($point, $p1, $p2, $threshold)`

    Check if point belongs to line created between two points \[p1\] and \[p2\] with defined margin in pixels \[threshold\]

- `CheckCollisionPointPoly($point, $points, $pointCount)`

    Check if point is within a polygon described by array of vertices

- `CheckCollisionLines($startPos1, $endPos1, $startPos2, $endPos2, $collisionPoint)`

    Check the collision between two lines defined by two points each, returns collision point by reference

- `GetCollisionRec($rec1, $rec2)`

    Get collision rectangle for two rectangles collision

## `:textures`

Module: rtextures - Texture loading and drawing functions.

- `LoadImage($fileName)`

    Load image from file into CPU memory (RAM)

- `LoadImageRaw($fileName, $width, $height, $format, $headerSize)`

    Load image from RAW file data

- `LoadImageAnim($fileName, $frames)`

    Load image sequence from file (frames appended to image.data)

- `LoadImageAnimFromMemory($fileType, $fileData, $dataSize, $frames)`

    Load image sequence from memory buffer

- `LoadImageFromMemory($fileType, $fileData, $dataSize)`

    Load image from memory buffer, fileType refers to extension: i.e. '.png'

- `LoadImageFromTexture($texture)`

    Load image from GPU texture data

- `LoadImageFromScreen()`

    Load image from screen buffer and (screenshot)

- `IsImageValid($image)`

    Check if an image is valid (data and parameters)

- `UnloadImage($image)`

    Unload image from CPU memory (RAM)

- `ExportImage($image, $fileName)`

    Export image data to file, returns true on success

- `ExportImageToMemory($image, $fileType, $fileSize)`

    Export image to memory buffer, memory must be MemFree()

- `ExportImageAsCode($image, $fileName)`

    Export image as code file defining an array of bytes, returns true on success

- `GenImageColor($width, $height, $color)`

    Generate image: plain color

- `GenImageGradientLinear($width, $height, $direction, $start, $end)`

    Generate image: linear gradient, direction in degrees \[0..360\], 0=Vertical gradient

- `GenImageGradientRadial($width, $height, $density, $inner, $outer)`

    Generate image: radial gradient

- `GenImageGradientSquare($width, $height, $density, $inner, $outer)`

    Generate image: square gradient

- `GenImageChecked($width, $height, $checksX, $checksY, $col1, $col2)`

    Generate image: checked

- `GenImageWhiteNoise($width, $height, $factor)`

    Generate image: white noise

- `GenImagePerlinNoise($width, $height, $offsetX, $offsetY, $scale)`

    Generate image: perlin noise

- `GenImageCellular($width, $height, $tileSize)`

    Generate image: cellular algorithm, bigger tileSize means bigger cells

- `GenImageText($width, $height, $text)`

    Generate image: grayscale image from text data

- `ImageCopy($image)`

    Create an image duplicate (useful for transformations)

- `ImageFromImage($image, $rec)`

    Create an image from another image piece

- `ImageFromChannel($image, $selectedChannel)`

    Create an image from a selected channel of another image (GRAYSCALE)

- `ImageText($text, $fontSize, $color)`

    Create an image from text (default font)

- `ImageTextEx($font, $text, $fontSize, $spacing, $tint)`

    Create an image from text (custom sprite font)

- `ImageFormat($image, $newFormat)`

    Convert image data to desired format

- `ImageToPOT($image, $fill)`

    Convert image to POT (power-of-two)

- `ImageCrop($image, $crop)`

    Crop an image to a defined rectangle

- `ImageAlphaCrop($image, $threshold)`

    Crop image depending on alpha value

- `ImageAlphaClear($image, $color, $threshold)`

    Clear alpha channel to desired color

- `ImageAlphaMask($image, $alphaMask)`

    Apply alpha mask to image

- `ImageAlphaPremultiply($image)`

    Premultiply alpha channel

- `ImageBlurGaussian($image, $blurSize)`

    Apply Gaussian blur using a box blur approximation

- `ImageKernelConvolution($image, $kernel, $kernelSize)`

    Apply custom square convolution kernel to image

- `ImageResize($image, $newWidth, $newHeight)`

    Resize image (Bicubic scaling algorithm)

- `ImageResizeNN($image, $newWidth, $newHeight)`

    Resize image (Nearest-Neighbor scaling algorithm)

- `ImageResizeCanvas($image, $newWidth, $newHeight, $offsetX, $offsetY, $fill)`

    Resize canvas and fill with color

- `ImageMipmaps($image)`

    Compute all mipmap levels for a provided image

- `ImageDither($image, $rBpp, $gBpp, $bBpp, $aBpp)`

    Dither image data to 16bpp or lower (Floyd-Steinberg dithering)

- `ImageFlipVertical($image)`

    Flip image vertically

- `ImageFlipHorizontal($image)`

    Flip image horizontally

- `ImageRotate($image, $degrees)`

    Rotate image by input angle in degrees (-359 to 359)

- `ImageRotateCW($image)`

    Rotate image clockwise 90deg

- `ImageRotateCCW($image)`

    Rotate image counter-clockwise 90deg

- `ImageColorTint($image, $color)`

    Modify image color: tint

- `ImageColorInvert($image)`

    Modify image color: invert

- `ImageColorGrayscale($image)`

    Modify image color: grayscale

- `ImageColorContrast($image, $contrast)`

    Modify image color: contrast (-100 to 100)

- `ImageColorBrightness($image, $brightness)`

    Modify image color: brightness (-255 to 255)

- `ImageColorReplace($image, $color, $replace)`

    Modify image color: replace color

- `LoadImageColors($image)`

    Load color data from image as a Color array (RGBA - 32bit)

- `LoadImagePalette($image, $maxPaletteSize, $colorCount)`

    Load colors palette from image as a Color array (RGBA - 32bit)

- `UnloadImageColors($colors)`

    Unload color data loaded with LoadImageColors()

- `UnloadImagePalette($colors)`

    Unload colors palette loaded with LoadImagePalette()

- `GetImageAlphaBorder($image, $threshold)`

    Get image alpha border rectangle

- `GetImageColor($image, $x, $y)`

    Get image pixel color at (x, y) position

- `ImageClearBackground($dst, $color)`

    Clear image background with given color

- `ImageDrawPixel($dst, $posX, $posY, $color)`

    Draw pixel within an image

- `ImageDrawPixelV($dst, $position, $color)`

    Draw pixel within an image (Vector version)

- `ImageDrawLine($dst, $startPosX, $startPosY, $endPosX, $endPosY, $color)`

    Draw line within an image

- `ImageDrawLineV($dst, $start, $end, $color)`

    Draw line within an image (Vector version)

- `ImageDrawLineEx($dst, $start, $end, $thick, $color)`

    Draw a line defining thickness within an image

- `ImageDrawCircle($dst, $centerX, $centerY, $radius, $color)`

    Draw a filled circle within an image

- `ImageDrawCircleV($dst, $center, $radius, $color)`

    Draw a filled circle within an image (Vector version)

- `ImageDrawCircleLines($dst, $centerX, $centerY, $radius, $color)`

    Draw circle outline within an image

- `ImageDrawCircleLinesV($dst, $center, $radius, $color)`

    Draw circle outline within an image (Vector version)

- `ImageDrawRectangle($dst, $posX, $posY, $width, $height, $color)`

    Draw rectangle within an image

- `ImageDrawRectangleV($dst, $position, $size, $color)`

    Draw rectangle within an image (Vector version)

- `ImageDrawRectangleRec($dst, $rec, $color)`

    Draw rectangle within an image

- `ImageDrawRectangleLines($dst, $rec, $thick, $color)`

    Draw rectangle lines within an image

- `ImageDrawTriangle($dst, $v1, $v2, $v3, $color)`

    Draw triangle within an image

- `ImageDrawTriangleGradient($dst, $v1, $v2, $v3, $c1, $c2, $c3)`

    Draw triangle with interpolated colors within an image

- `ImageDrawTriangleLines($dst, $v1, $v2, $v3, $color)`

    Draw triangle outline within an image

- `ImageDrawTriangleFan($dst, $points, $pointCount, $color)`

    Draw a triangle fan defined by points within an image (first vertex is the center)

- `ImageDrawTriangleStrip($dst, $points, $pointCount, $color)`

    Draw a triangle strip defined by points within an image

- `ImageDrawText($dst, $text, $posX, $posY, $fontSize, $color)`

    Draw text (using default font) within an image (destination)

- `ImageDrawTextEx($dst, $font, $text, $position, $fontSize, $spacing, $tint)`

    Draw text (custom sprite font) within an image (destination)

- `LoadTexture($fileName)`

    Load texture from file into GPU memory (VRAM)

- `LoadTextureFromImage($image)`

    Load texture from image data

- `LoadTextureCubemap($image, $layout)`

    Load cubemap from image, multiple image cubemap layouts supported

- `LoadRenderTexture($width, $height)`

    Load texture for rendering (framebuffer)

- `IsTextureValid($texture)`

    Check if a texture is valid (loaded in GPU)

- `UnloadTexture($texture)`

    Unload texture from GPU memory (VRAM)

- `IsRenderTextureValid($target)`

    Check if a render texture is valid (loaded in GPU)

- `UnloadRenderTexture($target)`

    Unload render texture from GPU memory (VRAM)

- `UpdateTexture($texture, $pixels)`

    Update GPU texture with new data (pixels should be able to fill texture)

- `UpdateTextureRec($texture, $rec, $pixels)`

    Update GPU texture rectangle with new data (pixels and rec should fit in texture)

- `GenTextureMipmaps($texture)`

    Generate GPU mipmaps for a texture

- `SetTextureFilter($texture, $filter)`

    Set texture scaling filter mode

- `SetTextureWrap($texture, $wrap)`

    Set texture wrapping mode

- `DrawTexture($texture, $posX, $posY, $tint)`

    Draw a Texture2D

- `DrawTextureV($texture, $position, $tint)`

    Draw a Texture2D with position defined as Vector2

- `DrawTextureEx($texture, $position, $rotation, $scale, $tint)`

    Draw a Texture2D with extended parameters

- `DrawTextureRec($texture, $source, $position, $tint)`

    Draw a part of a texture defined by a rectangle

- `DrawTexturePro($texture, $source, $dest, $origin, $rotation, $tint)`

    Draw a part of a texture defined by a rectangle with 'pro' parameters

- `DrawTextureNPatch($texture, $nPatchInfo, $dest, $origin, $rotation, $tint)`

    Draws a texture (or part of it) that stretches or shrinks nicely

- `ColorIsEqual($col1, $col2)`

    Check if two colors are equal

- `Fade($color, $alpha)`

    Get color with alpha applied, alpha goes from 0.0f to 1.0f

- `ColorToInt($color)`

    Get hexadecimal value for a Color (0xRRGGBBAA)

- `ColorNormalize($color)`

    Get Color normalized as float \[0..1\]

- `ColorFromNormalized($normalized)`

    Get Color from normalized values \[0..1\]

- `ColorToHSV($color)`

    Get HSV values for a Color, hue \[0..360\], saturation/value \[0..1\]

- `ColorFromHSV($hue, $saturation, $value)`

    Get a Color from HSV values, hue \[0..360\], saturation/value \[0..1\]

- `ColorTint($color, $tint)`

    Get color multiplied with another color

- `ColorBrightness($color, $factor)`

    Get color with brightness correction, brightness factor goes from -1.0f to 1.0f

- `ColorContrast($color, $contrast)`

    Get color with contrast correction, contrast values between -1.0f and 1.0f

- `ColorAlpha($color, $alpha)`

    Get color with alpha applied, alpha goes from 0.0f to 1.0f

- `ColorAlphaBlend($dst, $src, $tint)`

    Get src alpha-blended into dst color with tint

- `ColorLerp($color1, $color2, $factor)`

    Get color lerp interpolation between two colors, factor \[0.0f..1.0f\]

- `GetColor($hexValue)`

    Get Color structure from hexadecimal value

- `GetPixelColor($srcPtr, $format)`

    Get Color from a source pixel pointer of certain format

- `SetPixelColor($dstPtr, $color, $format)`

    Set color formatted into destination pixel pointer

- `GetPixelDataSize($width, $height, $format)`

    Get pixel data size in bytes for certain format

## `:text`

Module: rtext - Font loading and text drawing functions.

- `GetFontDefault()`

    Get the default Font

- `LoadFont($fileName)`

    Load font from file into GPU memory (VRAM)

- `LoadFontEx($fileName, $fontSize, $codepoints, $codepointCount)`

    Load font from file with extended parameters, use NULL for codepoints and 0 for codepointCount to load the default
    character set, font size is provided in pixels height

- `LoadFontFromImage($image, $key, $firstChar)`

    Load font from Image (XNA style)

- `LoadFontFromMemory($fileType, $fileData, $dataSize, $fontSize, $codepoints, $codepointCount)`

    Load font from memory buffer, fileType refers to extension: i.e. '.ttf'

- `IsFontValid($font)`

    Check if a font is valid (font data loaded, WARNING: GPU texture not checked)

- `LoadFontData($fileData, $dataSize, $fontSize, $codepoints, $codepointCount, $type, $glyphCount)`

    Load font data for further use

- `GenImageFontAtlas($glyphs, $glyphRecs, $glyphCount, $fontSize, $padding, $packMethod)`

    Generate image font atlas using chars info

- `UnloadFontData($glyphs, $glyphCount)`

    Unload font chars info data (RAM)

- `UnloadFont($font)`

    Unload font from GPU memory (VRAM)

- `ExportFontAsCode($font, $fileName)`

    Export font as code file, returns true on success

- `DrawFPS($posX, $posY)`

    Draw current FPS

- `DrawText($text, $posX, $posY, $fontSize, $color)`

    Draw text (using default font)

- `DrawTextEx($font, $text, $position, $fontSize, $spacing, $tint)`

    Draw text using font and additional parameters

- `DrawTextPro($font, $text, $position, $origin, $rotation, $fontSize, $spacing, $tint)`

    Draw text using Font and pro parameters (rotation)

- `DrawTextCodepoint($font, $codepoint, $position, $fontSize, $tint)`

    Draw one character (codepoint)

- `DrawTextCodepoints($font, $codepoints, $codepointCount, $position, $fontSize, $spacing, $tint)`

    Draw multiple character (codepoint)

- `SetTextLineSpacing($spacing)`

    Set vertical line spacing when drawing with line-breaks

- `MeasureText($text, $fontSize)`

    Measure string width for default font

- `MeasureTextEx($font, $text, $fontSize, $spacing)`

    Measure string size for Font

- `MeasureTextCodepoints($font, $codepoints, $length, $fontSize, $spacing)`

    Measure string size for an existing array of codepoints for Font

- `GetGlyphIndex($font, $codepoint)`

    Get glyph index position in font for a codepoint (unicode character), fallback to '?' if not found

- `GetGlyphInfo($font, $codepoint)`

    Get glyph font info data for a codepoint (unicode character), fallback to '?' if not found

- `GetGlyphAtlasRec($font, $codepoint)`

    Get glyph rectangle in font atlas for a codepoint (unicode character), fallback to '?' if not found

- `LoadUTF8($codepoints, $length)`

    Load UTF-8 text encoded from codepoints array

- `UnloadUTF8($text)`

    Unload UTF-8 text encoded from codepoints array

- `LoadCodepoints($text, $count)`

    Load all codepoints from a UTF-8 text string, codepoints count returned by parameter

- `UnloadCodepoints($codepoints)`

    Unload codepoints data from memory

- `GetCodepointCount($text)`

    Get total number of codepoints in a UTF-8 encoded string

- `GetCodepoint($text, $codepointSize)`

    Get next codepoint in a UTF-8 encoded string, 0x3f('?') is returned on failure

- `GetCodepointNext($text, $codepointSize)`

    Get next codepoint in a UTF-8 encoded string, 0x3f('?') is returned on failure

- `GetCodepointPrevious($text, $codepointSize)`

    Get previous codepoint in a UTF-8 encoded string, 0x3f('?') is returned on failure

- `CodepointToUTF8($codepoint, $utf8Size)`

    Encode one codepoint into UTF-8 byte array (array length returned as parameter)

- `LoadTextLines($text, $count)`

    Load text as separate lines ('\\n')

- `UnloadTextLines($text, $lineCount)`

    Unload text lines

- `TextCopy($dst, $src)`

    Copy one string to another, returns bytes copied

- `TextIsEqual($text1, $text2)`

    Check if two text string are equal

- `TextLength($text)`

    Get text length, checks for '\\0' ending

- `TextFormat($text, $arg1)`

    Text formatting with variables (sprintf() style)

- `TextSubtext($text, $position, $length)`

    Get a piece of a text string

- `TextRemoveSpaces($text)`

    Remove text spaces, concat words

- `GetTextBetween($text, $begin, $end)`

    Get text between two strings

- `TextReplace($text, $search, $replacement)`

    Replace text string with new string

- `TextReplaceAlloc($text, $search, $replacement)`

    Replace text string with new string, memory must be MemFree()

- `TextReplaceBetween($text, $begin, $end, $replacement)`

    Replace text between two specific strings

- `TextReplaceBetweenAlloc($text, $begin, $end, $replacement)`

    Replace text between two specific strings, memory must be MemFree()

- `TextInsert($text, $insert, $position)`

    Insert text in a defined byte position

- `TextInsertAlloc($text, $insert, $position)`

    Insert text in a defined byte position, memory must be MemFree()

- `TextJoin($textList, $count, $delimiter)`

    Join text strings with delimiter

- `TextSplit($text, $delimiter, $count)`

    Split text into multiple strings, using MAX\_TEXTSPLIT\_COUNT static strings

- `TextAppend($text, $append, $position)`

    Append text at specific position and move cursor

- `TextFindIndex($text, $search)`

    Find first text occurrence within a string, -1 if not found

- `TextToUpper($text)`

    Get upper case version of provided string

- `TextToLower($text)`

    Get lower case version of provided string

- `TextToPascal($text)`

    Get Pascal case notation version of provided string

- `TextToSnake($text)`

    Get Snake case notation version of provided string

- `TextToCamel($text)`

    Get Camel case notation version of provided string

- `TextToInteger($text)`

    Get integer value from text

- `TextToFloat($text)`

    Get float value from text

## `:models`

Module: rmodels - Basic 3d shapes/models loading and drawing functions.

- `DrawLine3D($startPos, $endPos, $color)`

    Draw a line in 3D world space

- `DrawPoint3D($position, $color)`

    Draw a point in 3D space, actually a small line

- `DrawCircle3D($center, $radius, $rotationAxis, $rotationAngle, $color)`

    Draw a circle in 3D world space

- `DrawTriangle3D($v1, $v2, $v3, $color)`

    Draw a color-filled triangle (vertex in counter-clockwise order!)

- `DrawTriangleStrip3D($points, $pointCount, $color)`

    Draw a triangle strip defined by points

- `DrawCube($position, $width, $height, $length, $color)`

    Draw cube

- `DrawCubeV($position, $size, $color)`

    Draw cube (Vector version)

- `DrawCubeWires($position, $width, $height, $length, $color)`

    Draw cube wires

- `DrawCubeWiresV($position, $size, $color)`

    Draw cube wires (Vector version)

- `DrawSphere($centerPos, $radius, $color)`

    Draw sphere

- `DrawSphereEx($centerPos, $radius, $rings, $slices, $color)`

    Draw sphere with extended parameters

- `DrawSphereWires($centerPos, $radius, $rings, $slices, $color)`

    Draw sphere wires

- `DrawCylinder($position, $radiusTop, $radiusBottom, $height, $slices, $color)`

    Draw a cylinder/cone

- `DrawCylinderEx($startPos, $endPos, $startRadius, $endRadius, $sides, $color)`

    Draw a cylinder with base at startPos and top at endPos

- `DrawCylinderWires($position, $radiusTop, $radiusBottom, $height, $slices, $color)`

    Draw a cylinder/cone wires

- `DrawCylinderWiresEx($startPos, $endPos, $startRadius, $endRadius, $sides, $color)`

    Draw a cylinder wires with base at startPos and top at endPos

- `DrawCapsule($startPos, $endPos, $radius, $slices, $rings, $color)`

    Draw a capsule with the center of its sphere caps at startPos and endPos

- `DrawCapsuleWires($startPos, $endPos, $radius, $slices, $rings, $color)`

    Draw capsule wireframe with the center of its sphere caps at startPos and endPos

- `DrawPlane($centerPos, $size, $color)`

    Draw a plane XZ

- `DrawRay($ray, $color)`

    Draw a ray line

- `DrawGrid($slices, $spacing)`

    Draw a grid (centered at (0, 0, 0))

- `LoadModel($fileName)`

    Load model from files (meshes and materials)

- `LoadModelFromMesh($mesh)`

    Load model from generated mesh (default material)

- `IsModelValid($model)`

    Check if a model is valid (loaded in GPU, VAO/VBOs)

- `UnloadModel($model)`

    Unload model (including meshes) from memory (RAM and/or VRAM)

- `GetModelBoundingBox($model)`

    Compute model bounding box limits (considers all meshes)

- `DrawModel($model, $position, $scale, $tint)`

    Draw a model (with texture if set)

- `DrawModelEx($model, $position, $rotationAxis, $rotationAngle, $scale, $tint)`

    Draw a model with extended parameters

- `DrawModelWires($model, $position, $scale, $tint)`

    Draw a model wires (with texture if set)

- `DrawModelWiresEx($model, $position, $rotationAxis, $rotationAngle, $scale, $tint)`

    Draw a model wires (with texture if set) with extended parameters

- `DrawBoundingBox($box, $color)`

    Draw bounding box (wires)

- `DrawBillboard($camera, $texture, $position, $scale, $tint)`

    Draw a billboard texture

- `DrawBillboardRec($camera, $texture, $source, $position, $size, $tint)`

    Draw a billboard texture defined by source

- `DrawBillboardPro($camera, $texture, $source, $position, $up, $size, $origin, $rotation, $tint)`

    Draw a billboard texture defined by source and rotation

- `UploadMesh($mesh, $dynamic)`

    Upload mesh vertex data in GPU and provide VAO/VBO ids

- `UpdateMeshBuffer($mesh, $index, $data, $dataSize, $offset)`

    Update mesh vertex data in GPU for a specific buffer index

- `UnloadMesh($mesh)`

    Unload mesh data from CPU and GPU

- `DrawMesh($mesh, $material, $transform)`

    Draw a 3d mesh with material and transform

- `DrawMeshInstanced($mesh, $material, $transforms, $instances)`

    Draw multiple mesh instances with material and different transforms

- `GetMeshBoundingBox($mesh)`

    Compute mesh bounding box limits

- `GenMeshTangents($mesh)`

    Compute mesh tangents

- `ExportMesh($mesh, $fileName)`

    Export mesh data to file, returns true on success

- `ExportMeshAsCode($mesh, $fileName)`

    Export mesh as code file (.h) defining multiple arrays of vertex attributes

- `GenMeshPoly($sides, $radius)`

    Generate polygonal mesh

- `GenMeshPlane($width, $length, $resX, $resZ)`

    Generate plane mesh (with subdivisions)

- `GenMeshCube($width, $height, $length)`

    Generate cuboid mesh

- `GenMeshSphere($radius, $rings, $slices)`

    Generate sphere mesh (standard sphere)

- `GenMeshHemiSphere($radius, $rings, $slices)`

    Generate half-sphere mesh (no bottom cap)

- `GenMeshCylinder($radius, $height, $slices)`

    Generate cylinder mesh

- `GenMeshCone($radius, $height, $slices)`

    Generate cone/pyramid mesh

- `GenMeshTorus($radius, $size, $radSeg, $sides)`

    Generate torus mesh

- `GenMeshKnot($radius, $size, $radSeg, $sides)`

    Generate trefoil knot mesh

- `GenMeshHeightmap($heightmap, $size)`

    Generate heightmap mesh from image data

- `GenMeshCubicmap($cubicmap, $cubeSize)`

    Generate cubes-based map mesh from image data

- `LoadMaterials($fileName, $materialCount)`

    Load materials from model file

- `LoadMaterialDefault()`

    Load default material (Supports: DIFFUSE, SPECULAR, NORMAL maps)

- `IsMaterialValid($material)`

    Check if a material is valid (shader assigned, map textures loaded in GPU)

- `UnloadMaterial($material)`

    Unload material from GPU memory (VRAM)

- `SetMaterialTexture($material, $mapType, $texture)`

    Set texture for a material map type (MATERIAL\_MAP\_DIFFUSE, MATERIAL\_MAP\_SPECULAR...)

- `SetModelMeshMaterial($model, $meshId, $materialId)`

    Set material for a mesh

- `LoadModelAnimations($fileName, $animCount)`

    Load model animations from file

- `UpdateModelAnimation($model, $anim, $frame)`

    Update model animation pose (vertex buffers and bone matrices)

- `UpdateModelAnimationEx($model, $animA, $frameA, $animB, $frameB, $blend)`

    Update model animation pose, blending two animations

- `UnloadModelAnimations($animations, $animCount)`

    Unload animation array data

- `IsModelAnimationValid($model, $anim)`

    Check model animation skeleton match

- `CheckCollisionSpheres($center1, $radius1, $center2, $radius2)`

    Check collision between two spheres

- `CheckCollisionBoxes($box1, $box2)`

    Check collision between two bounding boxes

- `CheckCollisionBoxSphere($box, $center, $radius)`

    Check collision between box and sphere

- `GetRayCollisionSphere($ray, $center, $radius)`

    Get collision info between ray and sphere

- `GetRayCollisionBox($ray, $box)`

    Get collision info between ray and box

- `GetRayCollisionMesh($ray, $mesh, $transform)`

    Get collision info between ray and mesh

- `GetRayCollisionTriangle($ray, $p1, $p2, $p3)`

    Get collision info between ray and triangle

- `GetRayCollisionQuad($ray, $p1, $p2, $p3, $p4)`

    Get collision info between ray and quad

## `:audio`

Module: raudio - Audio loading and playing functions.

- `InitAudioDevice()`

    Initialize audio device and context

- `CloseAudioDevice()`

    Close the audio device and context

- `IsAudioDeviceReady()`

    Check if audio device has been initialized successfully

- `SetMasterVolume($volume)`

    Set master volume (listener)

- `GetMasterVolume()`

    Get master volume (listener)

- `LoadWave($fileName)`

    Load wave data from file

- `LoadWaveFromMemory($fileType, $fileData, $dataSize)`

    Load wave from memory buffer, fileType refers to extension: i.e. '.wav'

- `IsWaveValid($wave)`

    Checks if wave data is valid (data loaded and parameters)

- `LoadSound($fileName)`

    Load sound from file

- `LoadSoundFromWave($wave)`

    Load sound from wave data

- `LoadSoundAlias($source)`

    Create a new sound that shares the same sample data as the source sound, does not own the sound data

- `IsSoundValid($sound)`

    Checks if a sound is valid (data loaded and buffers initialized)

- `UpdateSound($sound, $data, $sampleCount)`

    Update sound buffer with new data (default data format: 32 bit float, stereo)

- `UnloadWave($wave)`

    Unload wave data

- `UnloadSound($sound)`

    Unload sound

- `UnloadSoundAlias($alias)`

    Unload a sound alias (does not deallocate sample data)

- `ExportWave($wave, $fileName)`

    Export wave data to file, returns true on success

- `ExportWaveAsCode($wave, $fileName)`

    Export wave sample data to code (.h), returns true on success

- `PlaySound($sound)`

    Play a sound

- `StopSound($sound)`

    Stop playing a sound

- `PauseSound($sound)`

    Pause a sound

- `ResumeSound($sound)`

    Resume a paused sound

- `IsSoundPlaying($sound)`

    Check if a sound is currently playing

- `SetSoundVolume($sound, $volume)`

    Set volume for a sound (1.0 is max level)

- `SetSoundPitch($sound, $pitch)`

    Set pitch for a sound (1.0 is base level)

- `SetSoundPan($sound, $pan)`

    Set pan for a sound (-1.0 left, 0.0 center, 1.0 right)

- `WaveCopy($wave)`

    Copy a wave to a new wave

- `WaveCrop($wave, $initFrame, $finalFrame)`

    Crop a wave to defined frames range

- `WaveFormat($wave, $sampleRate, $sampleSize, $channels)`

    Convert wave data to desired format

- `LoadWaveSamples($wave)`

    Load samples data from wave as a 32bit float data array

- `UnloadWaveSamples($samples)`

    Unload samples data loaded with LoadWaveSamples()

- `LoadMusicStream($fileName)`

    Load music stream from file

- `LoadMusicStreamFromMemory($fileType, $data, $dataSize)`

    Load music stream from data

- `IsMusicValid($music)`

    Checks if a music stream is valid (context and buffers initialized)

- `UnloadMusicStream($music)`

    Unload music stream

- `PlayMusicStream($music)`

    Start music playing

- `IsMusicStreamPlaying($music)`

    Check if music is playing

- `UpdateMusicStream($music)`

    Updates buffers for music streaming

- `StopMusicStream($music)`

    Stop music playing

- `PauseMusicStream($music)`

    Pause music playing

- `ResumeMusicStream($music)`

    Resume playing paused music

- `SeekMusicStream($music, $position)`

    Seek music to a position (in seconds)

- `SetMusicVolume($music, $volume)`

    Set volume for music (1.0 is max level)

- `SetMusicPitch($music, $pitch)`

    Set pitch for a music (1.0 is base level)

- `SetMusicPan($music, $pan)`

    Set pan for a music (-1.0 left, 0.0 center, 1.0 right)

- `GetMusicTimeLength($music)`

    Get music time length (in seconds)

- `GetMusicTimePlayed($music)`

    Get current music time played (in seconds)

- `LoadAudioStream($sampleRate, $sampleSize, $channels)`

    Load audio stream (to stream raw audio pcm data)

- `IsAudioStreamValid($stream)`

    Checks if an audio stream is valid (buffers initialized)

- `UnloadAudioStream($stream)`

    Unload audio stream and free memory

- `UpdateAudioStream($stream, $data, $frameCount)`

    Update audio stream buffers with data

- `IsAudioStreamProcessed($stream)`

    Check if any audio stream buffers requires refill

- `PlayAudioStream($stream)`

    Play audio stream

- `PauseAudioStream($stream)`

    Pause audio stream

- `ResumeAudioStream($stream)`

    Resume audio stream

- `IsAudioStreamPlaying($stream)`

    Check if audio stream is playing

- `StopAudioStream($stream)`

    Stop audio stream

- `SetAudioStreamVolume($stream, $volume)`

    Set volume for audio stream (1.0 is max level)

- `SetAudioStreamPitch($stream, $pitch)`

    Set pitch for audio stream (1.0 is base level)

- `SetAudioStreamPan($stream, $pan)`

    Set pan for audio stream (-1.0 to 1.0 range, 0.0 is centered)

- `SetAudioStreamBufferSizeDefault($size)`

    Default size for new audio streams

- `SetAudioStreamCallback($stream, $callback)`

    Audio thread callback to request new data

- `AttachAudioStreamProcessor($stream, $processor)`

    Attach audio stream processor to stream, receives frames x 2 samples as 'float' (stereo)

- `DetachAudioStreamProcessor($stream, $processor)`

    Detach audio stream processor from stream

- `AttachAudioMixedProcessor($processor)`

    Attach audio stream processor to the entire audio pipeline, receives frames x 2 samples as 'float' (stereo)

- `DetachAudioMixedProcessor($processor)`

    Detach audio stream processor from the entire audio pipeline

## `:math`

Complete raymath 6.0 bindings. Vectors, matrices and quaternions are Perl hash references; constants `PI`, `EPSILON`,
`DEG2RAD` and `RAD2DEG` are exported. Functions with pointer outputs (`Vector3OrthoNormalize`,
`QuaternionToAxisAngle`, `MatrixDecompose`) use ergonomic Perl wrappers.

- `PI`, `EPSILON`, `DEG2RAD`, `RAD2DEG`

    Common raymath constants.

- `Vector3ToFloat($v)`, `MatrixToFloat($m)`

    Perl equivalents of the C macros, returning plain array references.

- `Clamp($value, $min, $max)`

    Clamp float value

- `Lerp($start, $end, $amount)`

    Calculate linear interpolation between two floats

- `Normalize($value, $start, $end)`

    Normalize input value within input range

- `Remap($value, $inputStart, $inputEnd, $outputStart, $outputEnd)`

    Remap input value within input range to output range

- `Wrap($value, $min, $max)`

    Wrap input value from min to max

- `FloatEquals($x, $y)`

    Check whether two given floats are almost equal

- `Vector2Zero()`

    Vector with components value 0.0f

- `Vector2One()`

    Vector with components value 1.0f

- `Vector2Add($v1, $v2)`

    Add two vectors (v1 + v2)

- `Vector2AddValue($v, $add)`

    Add vector and float value

- `Vector2Subtract($v1, $v2)`

    Subtract two vectors (v1 - v2)

- `Vector2SubtractValue($v, $sub)`

    Subtract vector by float value

- `Vector2Length($v)`

    Calculate vector length

- `Vector2LengthSqr($v)`

    Calculate vector square length

- `Vector2DotProduct($v1, $v2)`

    Calculate two vectors dot product

- `Vector2CrossProduct($v1, $v2)`

    Calculate two vectors cross product

- `Vector2Distance($v1, $v2)`

    Calculate distance between two vectors

- `Vector2DistanceSqr($v1, $v2)`

    Calculate square distance between two vectors

- `Vector2Angle($v1, $v2)`

    Calculate the signed angle from v1 to v2, relative to the origin (0, 0) NOTE: Coordinate system convention: positive X
    right, positive Y down positive angles appear clockwise, and negative angles appear counterclockwise

- `Vector2LineAngle($start, $end)`

    Calculate angle defined by a two vectors line NOTE: Parameters need to be normalized Current implementation should be
    aligned with glm::angle

- `Vector2Scale($v, $scale)`

    Scale vector (multiply by value)

- `Vector2Multiply($v1, $v2)`

    Multiply vector by vector

- `Vector2Negate($v)`

    Negate vector

- `Vector2Divide($v1, $v2)`

    Divide vector by vector

- `Vector2Normalize($v)`

    Normalize provided vector

- `Vector2Transform($v, $mat)`

    Transforms a Vector2 by a given Matrix

- `Vector2Lerp($v1, $v2, $amount)`

    Calculate linear interpolation between two vectors

- `Vector2Reflect($v, $normal)`

    Calculate reflected vector to normal

- `Vector2Min($v1, $v2)`

    Get min value for each pair of components

- `Vector2Max($v1, $v2)`

    Get max value for each pair of components

- `Vector2Rotate($v, $angle)`

    Rotate vector by angle

- `Vector2MoveTowards($v, $target, $maxDistance)`

    Move Vector towards target

- `Vector2Invert($v)`

    Invert the given vector

- `Vector2Clamp($v, $min, $max)`

    Clamp the components of the vector between min and max values specified by the given vectors

- `Vector2ClampValue($v, $min, $max)`

    Clamp the magnitude of the vector between two min and max values

- `Vector2Equals($p, $q)`

    Check whether two given vectors are almost equal

- `Vector2Refract($v, $n, $r)`

    Compute the direction of a refracted ray v: normalized direction of the incoming ray n: normalized normal vector of the
    interface of two optical media r: ratio of the refractive index of the medium from where the ray comes to the
    refractive index of the medium on the other side of the surface

- `Vector3Zero()`

    Vector with components value 0.0f

- `Vector3One()`

    Vector with components value 1.0f

- `Vector3Add($v1, $v2)`

    Add two vectors

- `Vector3AddValue($v, $add)`

    Add vector and float value

- `Vector3Subtract($v1, $v2)`

    Subtract two vectors

- `Vector3SubtractValue($v, $sub)`

    Subtract vector by float value

- `Vector3Scale($v, $scalar)`

    Multiply vector by scalar

- `Vector3Multiply($v1, $v2)`

    Multiply vector by vector

- `Vector3CrossProduct($v1, $v2)`

    Calculate two vectors cross product

- `Vector3Perpendicular($v)`

    Calculate one vector perpendicular vector

- `Vector3Length($v)`

    Calculate vector length

- `Vector3LengthSqr($v)`

    Calculate vector square length

- `Vector3DotProduct($v1, $v2)`

    Calculate two vectors dot product

- `Vector3Distance($v1, $v2)`

    Calculate distance between two vectors

- `Vector3DistanceSqr($v1, $v2)`

    Calculate square distance between two vectors

- `Vector3Angle($v1, $v2)`

    Calculate angle between two vectors

- `Vector3Negate($v)`

    Negate provided vector (invert direction)

- `Vector3Divide($v1, $v2)`

    Divide vector by vector

- `Vector3Normalize($v)`

    Normalize provided vector

- `Vector3Project($v1, $v2)`

    Calculate the projection of the vector v1 on to v2

- `Vector3Reject($v1, $v2)`

    Calculate the rejection of the vector v1 on to v2

- `Vector3OrthoNormalize($v1, $v2)`

    Orthonormalize provided vectors Makes vectors normalized and orthogonal to each other Gram-Schmidt function
    implementation

- `Vector3Transform($v, $mat)`

    Transforms a Vector3 by a given Matrix

- `Vector3RotateByQuaternion($v, $q)`

    Transform a vector by quaternion rotation

- `Vector3RotateByAxisAngle($v, $axis, $angle)`

    Rotates a vector around an axis

- `Vector3MoveTowards($v, $target, $maxDistance)`

    Move Vector towards target

- `Vector3Lerp($v1, $v2, $amount)`

    Calculate linear interpolation between two vectors

- `Vector3CubicHermite($v1, $tangent1, $v2, $tangent2, $amount)`

    Calculate cubic hermite interpolation between two vectors and their tangents as described in the GLTF 2.0
    specification: https://registry.khronos.org/glTF/specs/2.0/glTF-2.0.html#interpolation-cubic

- `Vector3Reflect($v, $normal)`

    Calculate reflected vector to normal

- `Vector3Min($v1, $v2)`

    Get min value for each pair of components

- `Vector3Max($v1, $v2)`

    Get max value for each pair of components

- `Vector3Barycenter($p, $a, $b, $c)`

    Compute barycenter coordinates (u, v, w) for point p with respect to triangle (a, b, c) NOTE: Assumes P is on the plane
    of the triangle

- `Vector3Unproject($source, $projection, $view)`

    Projects a Vector3 from screen space into object space NOTE: Self-contained function, no other raymath functions are
    called

- `Vector3ToFloatV($v)`

    Get Vector3 as float array

- `Vector3Invert($v)`

    Invert the given vector

- `Vector3Clamp($v, $min, $max)`

    Clamp the components of the vector between min and max values specified by the given vectors

- `Vector3ClampValue($v, $min, $max)`

    Clamp the magnitude of the vector between two values

- `Vector3Equals($p, $q)`

    Check whether two given vectors are almost equal

- `Vector3Refract($v, $n, $r)`

    Compute the direction of a refracted ray v: normalized direction of the incoming ray n: normalized normal vector of the
    interface of two optical media r: ratio of the refractive index of the medium from where the ray comes to the
    refractive index of the medium on the other side of the surface

- `Vector4Zero()`

    \---------------------------------------------------------------------------------- Module Functions Definition -
    Vector4 math ---------------------------------------------------------------------------------- Get vector zero

- `Vector4One()`

    Get vector one

- `Vector4Add($v1, $v2)`

    Add two vectors

- `Vector4AddValue($v, $add)`

    Add value to vector components

- `Vector4Subtract($v1, $v2)`

    Substract vectors

- `Vector4SubtractValue($v, $add)`

    Substract value from vector components

- `Vector4Length($v)`

    Vector length

- `Vector4LengthSqr($v)`

    Vector square length

- `Vector4DotProduct($v1, $v2)`

    Vectors dot product

- `Vector4Distance($v1, $v2)`

    Calculate distance between two vectors

- `Vector4DistanceSqr($v1, $v2)`

    Calculate square distance between two vectors

- `Vector4Scale($v, $scale)`

    Scale vector components by value (multiply)

- `Vector4Multiply($v1, $v2)`

    Multiply vector by vector

- `Vector4Negate($v)`

    Negate vector

- `Vector4Divide($v1, $v2)`

    Divide vector by vector

- `Vector4Normalize($v)`

    Normalize provided vector

- `Vector4Min($v1, $v2)`

    Get min value for each pair of components

- `Vector4Max($v1, $v2)`

    Get max value for each pair of components

- `Vector4Lerp($v1, $v2, $amount)`

    Calculate linear interpolation between two vectors

- `Vector4MoveTowards($v, $target, $maxDistance)`

    Move Vector towards target

- `Vector4Invert($v)`

    Invert the given vector

- `Vector4Equals($p, $q)`

    Check whether two given vectors are almost equal

- `MatrixDeterminant($mat)`

    Compute matrix determinant

- `MatrixTrace($mat)`

    Get the trace of the matrix (sum of the values along the diagonal)

- `MatrixTranspose($mat)`

    Transposes provided matrix

- `MatrixInvert($mat)`

    Invert provided matrix

- `MatrixIdentity()`

    Get identity matrix

- `MatrixAdd($left, $right)`

    Add two matrices

- `MatrixSubtract($left, $right)`

    Subtract two matrices (left - right)

- `MatrixMultiply($left, $right)`

    Get two matrix multiplication NOTE: When multiplying matrices... the order matters!

- `MatrixMultiplyValue($left, $value)`

    Multiply matrix components by value

- `MatrixTranslate($x, $y, $z)`

    Get translation matrix

- `MatrixRotate($axis, $angle)`

    Create rotation matrix from axis and angle NOTE: Angle should be provided in radians

- `MatrixRotateX($angle)`

    Get x-rotation matrix NOTE: Angle must be provided in radians

- `MatrixRotateY($angle)`

    Get y-rotation matrix NOTE: Angle must be provided in radians

- `MatrixRotateZ($angle)`

    Get z-rotation matrix NOTE: Angle must be provided in radians

- `MatrixRotateXYZ($angle)`

    Get xyz-rotation matrix NOTE: Angle must be provided in radians

- `MatrixRotateZYX($angle)`

    Get zyx-rotation matrix NOTE: Angle must be provided in radians

- `MatrixScale($x, $y, $z)`

    Get scaling matrix

- `MatrixFrustum($left, $right, $bottom, $top, $nearPlane, $farPlane)`

    Get perspective projection matrix

- `MatrixPerspective($fovY, $aspect, $nearPlane, $farPlane)`

    Get perspective projection matrix NOTE: Fovy angle must be provided in radians

- `MatrixOrtho($left, $right, $bottom, $top, $nearPlane, $farPlane)`

    Get orthographic projection matrix

- `MatrixLookAt($eye, $target, $up)`

    Get camera look-at matrix (view matrix)

- `MatrixToFloatV($mat)`

    Get float array of matrix data

- `QuaternionAdd($q1, $q2)`

    Add two quaternions

- `QuaternionAddValue($q, $add)`

    Add quaternion and float value

- `QuaternionSubtract($q1, $q2)`

    Subtract two quaternions

- `QuaternionSubtractValue($q, $sub)`

    Subtract quaternion and float value

- `QuaternionIdentity()`

    Get identity quaternion

- `QuaternionLength($q)`

    Computes the length of a quaternion

- `QuaternionNormalize($q)`

    Normalize provided quaternion

- `QuaternionInvert($q)`

    Invert provided quaternion

- `QuaternionMultiply($q1, $q2)`

    Calculate two quaternion multiplication

- `QuaternionScale($q, $mul)`

    Scale quaternion by float value

- `QuaternionDivide($q1, $q2)`

    Divide two quaternions

- `QuaternionLerp($q1, $q2, $amount)`

    Calculate linear interpolation between two quaternions

- `QuaternionNlerp($q1, $q2, $amount)`

    Calculate slerp-optimized interpolation between two quaternions

- `QuaternionSlerp($q1, $q2, $amount)`

    Calculates spherical linear interpolation between two quaternions

- `QuaternionCubicHermiteSpline($q1, $outTangent1, $q2, $inTangent2, $t)`

    Calculate quaternion cubic spline interpolation using Cubic Hermite Spline algorithm as described in the GLTF 2.0
    specification: https://registry.khronos.org/glTF/specs/2.0/glTF-2.0.html#interpolation-cubic

- `QuaternionFromVector3ToVector3($from, $to)`

    Calculate quaternion based on the rotation from one vector to another

- `QuaternionFromMatrix($mat)`

    Get a quaternion for a given rotation matrix

- `QuaternionToMatrix($q)`

    Get a matrix for a given quaternion

- `QuaternionFromAxisAngle($axis, $angle)`

    Get rotation quaternion for an angle and axis NOTE: Angle must be provided in radians

- `QuaternionToAxisAngle($q, $outAxis, $outAngle)`

    Get the rotation angle and axis for a given quaternion

- `QuaternionFromEuler($pitch, $yaw, $roll)`

    Get the quaternion equivalent to Euler angles NOTE: Rotation order is ZYX

- `QuaternionToEuler($q)`

    Get the Euler angles equivalent to quaternion (roll, pitch, yaw) NOTE: Angles are returned in a Vector3 struct in
    radians

- `QuaternionTransform($q, $mat)`

    Transform a quaternion given a transformation matrix

- `QuaternionEquals($p, $q)`

    Check whether two given quaternions are almost equal

- `MatrixCompose($translation, $rotation, $scale)`

    Compose a transformation matrix from rotational, translational and scaling components TODO: This function is not
    following raymath conventions defined in header: NOT self-contained

- `MatrixDecompose($mat, $translation, $rotation, $scale)`

    Decompose a transformation matrix into its rotational, translational and scaling components and remove shear TODO: This
    function is not following raymath conventions defined in header: NOT self-contained

## `:rcamera`

rcamera 6.0 helpers from `rcamera.h`. Functions taking a `Camera *` accept a Perl `Camera3D` hash reference and copy
changes back into it.

- `GetCameraForward($camera)`, `GetCameraUp($camera)`, `GetCameraRight($camera)`

    Return the camera basis vectors.

- `CameraMoveForward($camera, $distance, $moveInWorldPlane)`

    Move the camera forward or backward.

- `CameraMoveUp($camera, $distance)`

    Move the camera up or down.

- `CameraMoveRight($camera, $distance, $moveInWorldPlane)`

    Move the camera left or right.

- `CameraMoveToTarget($camera, $delta)`

    Move the camera towards its target.

- `CameraYaw($camera, $angle, $rotateAroundTarget)`

    Rotate the camera around its up vector.

- `CameraPitch($camera, $angle, $lockView, $rotateAroundTarget, $rotateUp)`

    Rotate the camera around its right vector.

- `CameraRoll($camera, $angle)`

    Rotate the camera around its forward vector.

- `GetCameraViewMatrix($camera)`, `GetCameraProjectionMatrix($camera, $aspect)`

    Return the camera view or projection matrix.

## `:rlgl`

Low-level rlgl bindings and constants from raylib 6.0 `rlgl.h`.

# SEE ALSO

[Affix](https://metacpan.org/pod/Affix), [SDL3](https://metacpan.org/pod/SDL3), [https://www.raylib.com/](https://www.raylib.com/)
