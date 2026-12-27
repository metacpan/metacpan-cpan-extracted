use v5.40;
use Test2::V0;
use blib;
use Raylib qw[:all];
#
ok $Raylib::VERSION, 'Raylib::VERSION: ' . $Raylib::VERSION;
#
imported_ok qw[
    Vector2 Vector3 Vector4 Quaternion Matrix Color Rectangle
    Ray RayCollision Image Texture Texture2D AudioStream Sound Music
    ConfigFlags TraceLogLevel KeyboardKey MouseButton MouseCursor
    GamepadButton GamepadAxis
    KEY_A KEY_ESCAPE KEY_F1 FLAG_WINDOW_RESIZABLE LOG_NONE
    MOUSE_BUTTON_LEFT GAMEPAD_BUTTON_UNKNOWN GAMEPAD_AXIS_LEFT_X
    RED RAYWHITE BLANK
    InitWindow CloseWindow WindowShouldClose BeginDrawing EndDrawing
    ClearBackground SetTargetFPS GetScreenWidth SetConfigFlags
    SetRandomSeed GetRandomValue
    DrawText DrawRectangle MeasureText Fade ColorFromHSV GetColor
    Vector2Add Vector2Length Vector3Add Vector3CrossProduct Lerp Clamp
    LoadImage LoadTexture DrawTexture InitAudioDevice LoadSound
    PlayMusicStream
];
#
done_testing;
