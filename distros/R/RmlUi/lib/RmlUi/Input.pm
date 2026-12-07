package RmlUi::Input;

use strict;
use warnings;

our $VERSION = '0.06';
use Exporter 'import';

# Values from the RmlUi 6.3 Core/Input.h public enum definitions.
use constant {
    KI_UNKNOWN => 0,
    KI_SPACE => 1,
    KI_0 => 2,
    KI_1 => 3,
    KI_2 => 4,
    KI_3 => 5,
    KI_4 => 6,
    KI_5 => 7,
    KI_6 => 8,
    KI_7 => 9,
    KI_8 => 10,
    KI_9 => 11,
    KI_A => 12,
    KI_B => 13,
    KI_C => 14,
    KI_D => 15,
    KI_E => 16,
    KI_F => 17,
    KI_G => 18,
    KI_H => 19,
    KI_I => 20,
    KI_J => 21,
    KI_K => 22,
    KI_L => 23,
    KI_M => 24,
    KI_N => 25,
    KI_O => 26,
    KI_P => 27,
    KI_Q => 28,
    KI_R => 29,
    KI_S => 30,
    KI_T => 31,
    KI_U => 32,
    KI_V => 33,
    KI_W => 34,
    KI_X => 35,
    KI_Y => 36,
    KI_Z => 37,
    KI_OEM_1 => 38,
    KI_OEM_PLUS => 39,
    KI_OEM_COMMA => 40,
    KI_OEM_MINUS => 41,
    KI_OEM_PERIOD => 42,
    KI_OEM_2 => 43,
    KI_OEM_3 => 44,
    KI_OEM_4 => 45,
    KI_OEM_5 => 46,
    KI_OEM_6 => 47,
    KI_OEM_7 => 48,
    KI_OEM_8 => 49,
    KI_OEM_102 => 50,
    KI_NUMPAD0 => 51,
    KI_NUMPAD1 => 52,
    KI_NUMPAD2 => 53,
    KI_NUMPAD3 => 54,
    KI_NUMPAD4 => 55,
    KI_NUMPAD5 => 56,
    KI_NUMPAD6 => 57,
    KI_NUMPAD7 => 58,
    KI_NUMPAD8 => 59,
    KI_NUMPAD9 => 60,
    KI_NUMPADENTER => 61,
    KI_MULTIPLY => 62,
    KI_ADD => 63,
    KI_SEPARATOR => 64,
    KI_SUBTRACT => 65,
    KI_DECIMAL => 66,
    KI_DIVIDE => 67,
    KI_OEM_NEC_EQUAL => 68,
    KI_BACK => 69,
    KI_TAB => 70,
    KI_CLEAR => 71,
    KI_RETURN => 72,
    KI_PAUSE => 73,
    KI_CAPITAL => 74,
    KI_KANA => 75,
    KI_HANGUL => 76,
    KI_JUNJA => 77,
    KI_FINAL => 78,
    KI_HANJA => 79,
    KI_KANJI => 80,
    KI_ESCAPE => 81,
    KI_CONVERT => 82,
    KI_NONCONVERT => 83,
    KI_ACCEPT => 84,
    KI_MODECHANGE => 85,
    KI_PRIOR => 86,
    KI_NEXT => 87,
    KI_END => 88,
    KI_HOME => 89,
    KI_LEFT => 90,
    KI_UP => 91,
    KI_RIGHT => 92,
    KI_DOWN => 93,
    KI_SELECT => 94,
    KI_PRINT => 95,
    KI_EXECUTE => 96,
    KI_SNAPSHOT => 97,
    KI_INSERT => 98,
    KI_DELETE => 99,
    KI_HELP => 100,
    KI_LWIN => 101,
    KI_RWIN => 102,
    KI_APPS => 103,
    KI_POWER => 104,
    KI_SLEEP => 105,
    KI_WAKE => 106,
    KI_F1 => 107,
    KI_F2 => 108,
    KI_F3 => 109,
    KI_F4 => 110,
    KI_F5 => 111,
    KI_F6 => 112,
    KI_F7 => 113,
    KI_F8 => 114,
    KI_F9 => 115,
    KI_F10 => 116,
    KI_F11 => 117,
    KI_F12 => 118,
    KI_F13 => 119,
    KI_F14 => 120,
    KI_F15 => 121,
    KI_F16 => 122,
    KI_F17 => 123,
    KI_F18 => 124,
    KI_F19 => 125,
    KI_F20 => 126,
    KI_F21 => 127,
    KI_F22 => 128,
    KI_F23 => 129,
    KI_F24 => 130,
    KI_NUMLOCK => 131,
    KI_SCROLL => 132,
    KI_OEM_FJ_JISHO => 133,
    KI_OEM_FJ_MASSHOU => 134,
    KI_OEM_FJ_TOUROKU => 135,
    KI_OEM_FJ_LOYA => 136,
    KI_OEM_FJ_ROYA => 137,
    KI_LSHIFT => 138,
    KI_RSHIFT => 139,
    KI_LCONTROL => 140,
    KI_RCONTROL => 141,
    KI_LMENU => 142,
    KI_RMENU => 143,
    KI_BROWSER_BACK => 144,
    KI_BROWSER_FORWARD => 145,
    KI_BROWSER_REFRESH => 146,
    KI_BROWSER_STOP => 147,
    KI_BROWSER_SEARCH => 148,
    KI_BROWSER_FAVORITES => 149,
    KI_BROWSER_HOME => 150,
    KI_VOLUME_MUTE => 151,
    KI_VOLUME_DOWN => 152,
    KI_VOLUME_UP => 153,
    KI_MEDIA_NEXT_TRACK => 154,
    KI_MEDIA_PREV_TRACK => 155,
    KI_MEDIA_STOP => 156,
    KI_MEDIA_PLAY_PAUSE => 157,
    KI_LAUNCH_MAIL => 158,
    KI_LAUNCH_MEDIA_SELECT => 159,
    KI_LAUNCH_APP1 => 160,
    KI_LAUNCH_APP2 => 161,
    KI_OEM_AX => 162,
    KI_ICO_HELP => 163,
    KI_ICO_00 => 164,
    KI_PROCESSKEY => 165,
    KI_ICO_CLEAR => 166,
    KI_ATTN => 167,
    KI_CRSEL => 168,
    KI_EXSEL => 169,
    KI_EREOF => 170,
    KI_PLAY => 171,
    KI_ZOOM => 172,
    KI_PA1 => 173,
    KI_OEM_CLEAR => 174,
    KI_LMETA => 175,
    KI_RMETA => 176,
    KI_FIRST_CUSTOM_KEY => 177,
    KI_LAST_CUSTOM_KEY => 250,
    KM_CTRL => 1,
    KM_SHIFT => 2,
    KM_ALT => 4,
    KM_META => 8,
    KM_CAPSLOCK => 16,
    KM_NUMLOCK => 32,
    KM_SCROLLLOCK => 64,
};
our @EXPORT_OK = qw(
    KI_UNKNOWN
    KI_SPACE
    KI_0
    KI_1
    KI_2
    KI_3
    KI_4
    KI_5
    KI_6
    KI_7
    KI_8
    KI_9
    KI_A
    KI_B
    KI_C
    KI_D
    KI_E
    KI_F
    KI_G
    KI_H
    KI_I
    KI_J
    KI_K
    KI_L
    KI_M
    KI_N
    KI_O
    KI_P
    KI_Q
    KI_R
    KI_S
    KI_T
    KI_U
    KI_V
    KI_W
    KI_X
    KI_Y
    KI_Z
    KI_OEM_1
    KI_OEM_PLUS
    KI_OEM_COMMA
    KI_OEM_MINUS
    KI_OEM_PERIOD
    KI_OEM_2
    KI_OEM_3
    KI_OEM_4
    KI_OEM_5
    KI_OEM_6
    KI_OEM_7
    KI_OEM_8
    KI_OEM_102
    KI_NUMPAD0
    KI_NUMPAD1
    KI_NUMPAD2
    KI_NUMPAD3
    KI_NUMPAD4
    KI_NUMPAD5
    KI_NUMPAD6
    KI_NUMPAD7
    KI_NUMPAD8
    KI_NUMPAD9
    KI_NUMPADENTER
    KI_MULTIPLY
    KI_ADD
    KI_SEPARATOR
    KI_SUBTRACT
    KI_DECIMAL
    KI_DIVIDE
    KI_OEM_NEC_EQUAL
    KI_BACK
    KI_TAB
    KI_CLEAR
    KI_RETURN
    KI_PAUSE
    KI_CAPITAL
    KI_KANA
    KI_HANGUL
    KI_JUNJA
    KI_FINAL
    KI_HANJA
    KI_KANJI
    KI_ESCAPE
    KI_CONVERT
    KI_NONCONVERT
    KI_ACCEPT
    KI_MODECHANGE
    KI_PRIOR
    KI_NEXT
    KI_END
    KI_HOME
    KI_LEFT
    KI_UP
    KI_RIGHT
    KI_DOWN
    KI_SELECT
    KI_PRINT
    KI_EXECUTE
    KI_SNAPSHOT
    KI_INSERT
    KI_DELETE
    KI_HELP
    KI_LWIN
    KI_RWIN
    KI_APPS
    KI_POWER
    KI_SLEEP
    KI_WAKE
    KI_F1
    KI_F2
    KI_F3
    KI_F4
    KI_F5
    KI_F6
    KI_F7
    KI_F8
    KI_F9
    KI_F10
    KI_F11
    KI_F12
    KI_F13
    KI_F14
    KI_F15
    KI_F16
    KI_F17
    KI_F18
    KI_F19
    KI_F20
    KI_F21
    KI_F22
    KI_F23
    KI_F24
    KI_NUMLOCK
    KI_SCROLL
    KI_OEM_FJ_JISHO
    KI_OEM_FJ_MASSHOU
    KI_OEM_FJ_TOUROKU
    KI_OEM_FJ_LOYA
    KI_OEM_FJ_ROYA
    KI_LSHIFT
    KI_RSHIFT
    KI_LCONTROL
    KI_RCONTROL
    KI_LMENU
    KI_RMENU
    KI_BROWSER_BACK
    KI_BROWSER_FORWARD
    KI_BROWSER_REFRESH
    KI_BROWSER_STOP
    KI_BROWSER_SEARCH
    KI_BROWSER_FAVORITES
    KI_BROWSER_HOME
    KI_VOLUME_MUTE
    KI_VOLUME_DOWN
    KI_VOLUME_UP
    KI_MEDIA_NEXT_TRACK
    KI_MEDIA_PREV_TRACK
    KI_MEDIA_STOP
    KI_MEDIA_PLAY_PAUSE
    KI_LAUNCH_MAIL
    KI_LAUNCH_MEDIA_SELECT
    KI_LAUNCH_APP1
    KI_LAUNCH_APP2
    KI_OEM_AX
    KI_ICO_HELP
    KI_ICO_00
    KI_PROCESSKEY
    KI_ICO_CLEAR
    KI_ATTN
    KI_CRSEL
    KI_EXSEL
    KI_EREOF
    KI_PLAY
    KI_ZOOM
    KI_PA1
    KI_OEM_CLEAR
    KI_LMETA
    KI_RMETA
    KI_FIRST_CUSTOM_KEY
    KI_LAST_CUSTOM_KEY
    KM_CTRL
    KM_SHIFT
    KM_ALT
    KM_META
    KM_CAPSLOCK
    KM_NUMLOCK
    KM_SCROLLLOCK
);
our %EXPORT_TAGS = (
    keys => [grep { /^KI_/ } @EXPORT_OK],
    modifiers => [grep { /^KM_/ } @EXPORT_OK],
    all => \@EXPORT_OK,
);

1;

__END__

=head1 NAME

RmlUi::Input - RmlUi keyboard identifiers and modifier masks

=head1 SYNOPSIS

    use RmlUi::Input qw(KI_A KM_SHIFT);
    $context->process_key_down(KI_A, KM_SHIFT);
    $context->process_text_input('A');
    $context->process_key_up(KI_A, KM_SHIFT);

=head1 DESCRIPTION

This module provides RmlUi 6.3 keyboard codes. Key codes identify keys,
such as A or Enter. Modifier codes identify keys held down, such as
Shift or Ctrl.

Import individual constants or use C<:keys>, C<:modifiers> or C<:all>
to import groups. Combine modifiers using Perl's bitwise OR operator.
For example, C<KM_SHIFT | KM_CTRL> means both Shift and Ctrl are held.
These are RmlUi codes, not operating system scan codes.

=cut
