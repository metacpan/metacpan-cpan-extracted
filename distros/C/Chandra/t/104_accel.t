#!/usr/bin/env perl
# Key combinations (include/chandra/chandra_accel.h): the grammar
# Chandra::Shortcut and menu accelerators share, the stricter check a menu
# accelerator gets, and what each key is on macOS, GTK and Windows.
use strict;
use warnings;
use utf8;
use Test::More;

use Chandra;
use Chandra::Shortcut;

binmode Test::More->builder->$_, ':encoding(UTF-8)' for qw(output failure_output todo_output);

use constant { CTRL => 1, SHIFT => 2, ALT => 4, META => 8 };

sub norm     { Chandra::_xs_test_combo_normalize(@_) }
sub accel    { Chandra::_xs_test_accel(@_) }

# --- the lenient form Chandra::Shortcut uses ---
is(norm('Ctrl+Shift+S'), 'ctrl+shift+s', 'lower case, modifiers in order');
is(norm('s+alt+meta+shift+ctrl'), 'ctrl+shift+alt+meta+s', 'modifiers in canonical order wherever they were');
is(norm('mod+s'), 'ctrl+s', 'mod is Ctrl off macOS');
is(norm('mod+s', 1), 'meta+s', 'and Cmd on macOS');
is(norm('CmdOrCtrl+s'), 'ctrl+s', 'cmdorctrl is mod');
is(norm('CommandOrControl+s', 1), 'meta+s', 'commandorcontrol is mod');
is(norm('control+option+command+super+x'), 'ctrl+alt+meta+x', 'control, option, command and super');
is(norm('ctrl+k ctrl+c'), 'ctrl+k ctrl+c', 'a chord keeps its parts');
is(norm('a  b'), 'a  b', 'an empty part of a chord stays empty');
is(norm('a '), 'a ', 'and so does a trailing one');
is(norm(''), '', 'nothing stays nothing');
is(norm('ctrl+a+b'), 'ctrl+b', 'the last key wins');
is(norm('ctrl++'), 'ctrl+', 'an empty token empties the key');
is(norm('ctrl+'), 'ctrl+', 'a trailing + adds no token');
is(norm('+a'), 'a', 'a leading + does not either');
is(norm('ctrl+' . ('x' x 128)), 'ctrl+', 'a key of 128 bytes or more is ignored');
is(norm('ctrl+a+' . ('x' x 200)), 'ctrl+a', 'leaving the key before it');
is(norm('ctrl+' . ('y' x 127)), 'ctrl+' . ('y' x 127), 'one of 127 is kept');
is(norm('ctrl+foo'), 'ctrl+foo', 'an unknown key passes through');
my %alias = (space => ' ', return => 'enter', esc => 'escape', del => 'delete', up => 'arrowup',
    down => 'arrowdown', left => 'arrowleft', right => 'arrowright', plus => '+', minus => '-', equal => '=');
is(norm("ctrl+$_"), "ctrl+$alias{$_}", "$_ is $alias{$_}") for sort keys %alias;
is(norm('a ' x 300), join(' ', ('a') x 256), 'input past 511 bytes is cut');

# the stack overflow of 0.31: a long chord of aliases outgrew the 1024-byte result
{
    my $in = join ' ', ('up') x 170;
    my $out = Chandra::Shortcut->_normalize_combo($in);
    cmp_ok(length $out, '<', 1024, 'a chord that expands past 1024 bytes is cut, not written past the end');
    like($out, qr/\A(?:arrowup )+arrowup ?\z/, 'at a whole token');
    is(Chandra::Shortcut->_normalize_combo('Up'), 'arrowup', 'Chandra::Shortcut uses the same grammar');
    is(Chandra::Shortcut->_normalize_combo('CmdOrCtrl+Z'), ($^O eq 'darwin' ? 'meta+z' : 'ctrl+z'), 'including cmdorctrl');
}

# --- menu accelerators: one combination, one key a menu can use ---
my @bad = (
    [ '',               'it is empty' ],
    [ 'ctrl+k ctrl+c',  'a menu takes one key combination, not a sequence' ],
    [ 'ctrl+shift',     'it has modifiers and no key' ],
    [ 'ctrl+a+b',       'it has more than one key' ],
    [ 'ctrl++',         'the \'+\' key is written "plus"' ],
    [ 'ctrl+',          'the \'+\' key is written "plus"' ],
    [ '++ctrl',         'the \'+\' key is written "plus"' ],
    [ 'ctrl+foo',       'the key is not one a menu can use' ],
    [ 'ctrl+' . ('x' x 600), 'the key is not one a menu can use' ],
    [ "ctrl+\x{e9}",    'the key is not one a menu can use' ],
    [ 'f0',             'the key is not one a menu can use' ],
    [ 'f25',            'the key is not one a menu can use' ],
    [ 'f100',           'the key is not one a menu can use' ],
    [ 'f1x',            'the key is not one a menu can use' ],
    [ 'f1-',            'the key is not one a menu can use' ],
    [ "ctrl+\t",        'the key is not one a menu can use' ],
    [ "ctrl+\x7f",      'the key is not one a menu can use' ],
    [ 'f:',             'the key is not one a menu can use' ],
    [ 'fx',             'the key is not one a menu can use' ],
    [ 'g1',             'the key is not one a menu can use' ],
);
for my $case (@bad) {
    my $got = accel(do { my $s = $case->[0]; utf8::encode($s); $s });
    ok(!$got->{ok}, "'" . substr($case->[0], 0, 20) . "' is refused");
    like($got->{error}, qr/\A\Q$case->[1]\E/, '... because ' . $case->[1]);
}

{
    my $a = accel('CmdOrCtrl+Shift+S');
    ok($a->{ok}, 'cmdorctrl+shift+s is an accelerator');
    is($a->{error}, '', 'without an error');
    is($a->{canonical}, 'ctrl+shift+s', 'its canonical form off macOS');
    is($a->{mods}, CTRL | SHIFT, 'its modifiers');
    is($a->{key}, 's', 'its key');
    is(accel('mod+s', 1)->{canonical}, 'meta+s', 'and on macOS mod is Cmd');
}

# every key, and what each platform calls it
my %keys = (
    # key       cocoa    gdk            vk     mac      other
    'a'      => [ 0x61,   'a',           0x41,  'A',     'A' ],
    'z'      => [ 0x7a,   'z',           0x5a,  'Z',     'Z' ],
    '0'      => [ 0x30,   '0',           0x30,  '0',     '0' ],
    '9'      => [ 0x39,   '9',           0x39,  '9',     '9' ],
    'f1'     => [ 0xf704, 'F1',          0x70,  'F1',    'F1' ],
    'f9'     => [ 0xf70c, 'F9',          0x78,  'F9',    'F9' ],
    'f10'    => [ 0xf70d, 'F10',         0x79,  'F10',   'F10' ],
    'f24'    => [ 0xf71b, 'F24',         0x87,  'F24',   'F24' ],
    'space'  => [ 0x20,   'space',       0x20,  'Space', 'Space' ],
    'enter'  => [ 0x0d,   'Return',      0x0d,  "\x{21a9}", 'Enter' ],
    'return' => [ 0x0d,   'Return',      0x0d,  "\x{21a9}", 'Enter' ],
    'escape' => [ 0x1b,   'Escape',      0x1b,  "\x{238b}", 'Esc' ],
    'tab'    => [ 0x09,   'Tab',         0x09,  "\x{21e5}", 'Tab' ],
    'backspace' => [ 0x08, 'BackSpace',  0x08,  "\x{232b}", 'Backspace' ],
    'delete' => [ 0xf728, 'Delete',      0x2e,  "\x{2326}", 'Delete' ],
    'insert' => [ 0xf727, 'Insert',      0x2d,  'Insert', 'Insert' ],
    'home'   => [ 0xf729, 'Home',        0x24,  "\x{2196}", 'Home' ],
    'end'    => [ 0xf72b, 'End',         0x23,  "\x{2198}", 'End' ],
    'pageup' => [ 0xf72c, 'Page_Up',     0x21,  "\x{21de}", 'PgUp' ],
    'pagedown' => [ 0xf72d, 'Page_Down', 0x22,  "\x{21df}", 'PgDn' ],
    'up'     => [ 0xf700, 'Up',          0x26,  "\x{2191}", 'Up' ],
    'down'   => [ 0xf701, 'Down',        0x28,  "\x{2193}", 'Down' ],
    'left'   => [ 0xf702, 'Left',        0x25,  "\x{2190}", 'Left' ],
    'right'  => [ 0xf703, 'Right',       0x27,  "\x{2192}", 'Right' ],
    'plus'   => [ ord('+'), 'plus',      0xbb,  '+',     'Plus' ],
    'minus'  => [ ord('-'), 'minus',     0xbd,  '-',     '-' ],
    'equal'  => [ ord('='), 'equal',     0xbb,  '=',     '=' ],
    ','      => [ ord(','), 'comma',     0xbc,  ',',     ',' ],
    '.'      => [ ord('.'), 'period',    0xbe,  '.',     '.' ],
    '/'      => [ ord('/'), 'slash',     0xbf,  '/',     '/' ],
    ';'      => [ ord(';'), 'semicolon', 0xba,  ';',     ';' ],
    "'"      => [ ord("'"), 'apostrophe', 0xde, "'",     "'" ],
    '['      => [ ord('['), 'bracketleft', 0xdb, '[',    '[' ],
    ']'      => [ ord(']'), 'bracketright', 0xdd, ']',   ']' ],
    '\\'     => [ ord('\\'), 'backslash', 0xdc, '\\',    '\\' ],
    '`'      => [ ord('`'), 'grave',     0xc0,  '`',     '`' ],
);
my %shifted = ('!' => 'exclam', '@' => 'at', '#' => 'numbersign', '$' => 'dollar', '%' => 'percent',
    '^' => 'asciicircum', '&' => 'ampersand', '*' => 'asterisk', '(' => 'parenleft', ')' => 'parenright',
    '_' => 'underscore', '{' => 'braceleft', '}' => 'braceright', '|' => 'bar', ':' => 'colon',
    '"' => 'quotedbl', '<' => 'less', '>' => 'greater', '?' => 'question', '~' => 'asciitilde');
$keys{$_} = [ ord($_), $shifted{$_}, 0, $_, $_ ] for keys %shifted;

for my $k (sort keys %keys) {
    my ($cocoa, $gdk, $vk, $mac, $other) = @{ $keys{$k} };
    my $a = accel("ctrl+$k");
    ok($a->{ok}, "'$k' is a key a menu can use") or next;
    is($a->{cocoa}, $cocoa, "'$k': the Cocoa key equivalent");
    is($a->{gdk}, $gdk, "'$k': the GDK keyval name");
    is($a->{vk}, $vk, "'$k': the Windows virtual key" . ($vk ? '' : ' (none: it takes Shift)'));
    is(accel($k, 1)->{display}, $mac, "'$k' as a macOS menu shows it");
    is(accel($k)->{display}, $other, "'$k' as GTK and Windows menus show it");
}

# a key no platform has is told as nothing
is_deeply(Chandra::_xs_test_accel_key('nope'), { cocoa => 0, gdk => '', vk => 0 }, 'an unknown key has no platform facts');

# the modifiers as menus show them
is(accel('ctrl+alt+shift+meta+k', 1)->{display}, "\x{2303}\x{2325}\x{21e7}\x{2318}K", 'Control, Option, Shift, Command on macOS');
is(accel('ctrl+alt+shift+meta+k')->{display}, 'Ctrl+Shift+Alt+Super+K', 'Ctrl, Shift, Alt, Super elsewhere');
is(accel('mod+o', 1)->{display}, "\x{2318}O", 'Cmd+O on macOS');
is(accel('mod+o')->{display}, 'Ctrl+O', 'Ctrl+O elsewhere');
is(accel('f5')->{display}, 'F5', 'a key alone');

done_testing;
