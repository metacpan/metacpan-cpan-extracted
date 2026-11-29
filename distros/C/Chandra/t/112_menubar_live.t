#!/usr/bin/env perl
# The native menu bar on a live window (0.32): the low-level
# Chandra->_menubar_set installs it, a chosen item reaches the callback with
# its id, a standard item (a role) is done by the platform, and a change made
# from inside the callback waits for the event loop's next turn.
#
#     CHANDRA_LIVE_TESTS=1 prove -b t/112_menubar_live.t
#
# On GTK the bar is read back from the widgets (_xs_test_menubar_native), the
# page keeps its size while the window makes room for the bar, and with
# xdotool the accelerators are pressed for real: a custom one reaches the
# callback, and the page's own Ctrl+A/Ctrl+C still work in a text field.
use strict;
use warnings;
use Test::More;
use Time::HiRes qw(sleep time);
use feature 'current_sub';

plan skip_all => 'set CHANDRA_LIVE_TESTS=1 to run the tests that open windows' unless $ENV{CHANDRA_LIVE_TESTS};
plan skip_all => 'the live tests need a display' if $^O ne 'darwin' && $^O ne 'MSWin32' && !$ENV{DISPLAY} && !$ENV{WAYLAND_DISPLAY};

use Chandra;
use Chandra::Clipboard;

my $gtk = Chandra->can('_xs_test_menubar_native') ? 1 : 0;
my $mac = $^O eq 'darwin';
my $title = "Menu bar live $$";

my @warned;
local $SIG{__WARN__} = sub { push @warned, $_[0] };

my @page;   # what the page reports
my $wv = Chandra->new(
    title => $title, width => 420, height => 260,
    url => 'data:text/html,<textarea id="t" autofocus>hello menu</textarea>',
);
$wv->bind('report', sub { push @page, $_[0]; return 1 });
$wv->init;

sub spin {
    my ($seconds, $until) = @_;
    my $end = time + $seconds;
    while (time < $end) {
        $wv->loop(0);
        return 1 if $until && $until->();
        sleep 0.005;
    }
    return $until ? 0 : 1;
}
sub page_says {
    my ($js) = @_;
    @page = ();
    $wv->eval_js("window.chandra.invoke('report', [String($js)])");
    spin(5, sub { @page });
    return $page[0];
}
spin(1);

my $before = $gtk ? $wv->_xs_test_menubar_geometry : undef;

# ---- installing ------------------------------------------------------------------
my @got;
my $callback = sub { push @got, $_[0] };
my $spec = [
    { label => 'File', submenu => [
        { label => 'Open', accel => 'mod+o' },
        { separator => 1 },
        { label => 'Wrap', type => 'checkbox', checked => 1 },
        { label => 'Off', accel => 'mod+k', disabled => 1 },
        { label => 'Theme', submenu => [
            { label => 'Light', type => 'radio', checked => 1 },
            { label => 'Dark', type => 'radio' },
        ] },
        { role => 'quit' },
    ] },
    { label => 'Edit', submenu => [
        { role => 'undo' }, { separator => 1 },
        { role => 'cut' }, { role => 'copy' }, { role => 'paste' }, { role => 'selectall' },
    ] },
    { label => 'View', submenu => [
        { role => 'zoomin' }, { role => 'resetzoom' },
        { role => 'toggledevtools' },
        { label => 'Rename', handler => sub {} },
        { label => 'Drop' },
        { label => 'Boom' },
    ] },
];
my $items = $wv->_menubar_set($spec, $callback);
ok($items && ref $items eq 'ARRAY', '_menubar_set gives the items back, with their ids');
is($wv->_menubar_active, 1, 'the bar is active');
my %id;
my $walk = sub { for (@{ $_[0] }) { next if $_->{separator}; $id{ $_->{label} } = $_->{id}; __SUB__->($_->{submenu}) if $_->{submenu} } };
$walk->($items);
is_deeply($wv->_xs_test_menubar_tree, Chandra::_xs_test_menu_build($items), 'the native bar is built from those items');

my $shape = sub {
    my ($list) = @_;
    [ map { $_->{separator} ? '-' : join('', $_->{label},
            ($_->{check} ? ($_->{radio} ? ' (' : ' [') . ($_->{active} ? 'x' : ' ') . ($_->{radio} ? ')' : ']') : ''),
            ($_->{sensitive} ? '' : ' off'),
            (defined $_->{accel} ? ($_->{accel_live} ? " <$_->{accel}>" : " ($_->{accel})") : ''),
            ($_->{submenu} ? ' > ' . join(', ', @{ __SUB__->($_->{submenu}) }) : '')) } @$list ];
};

SKIP: {
    skip 'the bar is read back from GTK', 4 unless $gtk;
    spin(1);
    is_deeply($shape->($wv->_xs_test_menubar_native), [
        'File > Open <Ctrl+O>, -, Wrap [x], Off off <Ctrl+K>, Theme > Light (x), Dark ( ), Quit <Ctrl+Q>',
        'Edit > Undo (Ctrl+Z), -, Cut (Ctrl+X), Copy (Ctrl+C), Paste (Ctrl+V), Select All (Ctrl+A)',
        'View > Zoom In <Ctrl++>, Actual Size <Ctrl+0>, Toggle Developer Tools <Shift+Ctrl+I>, Rename, Drop, Boom',
    ], 'the GTK menu bar: accelerators live (<>), the editing roles\' only shown (())');
    my $after = $wv->_xs_test_menubar_geometry;
    cmp_ok($after->{menubar}, '>', 0, 'the bar has a height');
    is($after->{page}, $before->{page}, 'the page keeps its height');
    is($after->{window}, $before->{window} + $after->{menubar}, 'the window grows by the bar');
}

SKIP: {
    skip 'the main menu is read back on macOS', 6 unless $mac;
    my $CMD = 1 << 20;
    my $main = Chandra::_xs_test_cocoa_main_menu();
    is($main->{state}, 0, 'the bar is the main menu, not the default one');
    my @titles = map { $_->{title} } @{ $main->{menus} };
    is_deeply([ @titles[1 .. 3] ], [ 'File', 'Edit', 'View' ], 'after the default application menu, the bar\'s menus');
    ok(Chandra::_xs_test_cocoa_key('o', $CMD), 'Cmd+O is a key equivalent');
    is_deeply(\@got, [ $id{Open} ], 'and reaches the callback as Open');
    @got = ();
    ok(!Chandra::_xs_test_cocoa_key('k', $CMD), 'the key of a disabled item is not taken');
    is_deeply(\@got, [], 'and reaches nothing');
}

# ---- choosing ------------------------------------------------------------------------
is($wv->_xs_test_menubar_activate($id{Open}), 1, 'a custom item goes to the callback');
is_deeply(\@got, [ $id{Open} ], 'with its id');
@got = ();
is($wv->_xs_test_menubar_activate($id{Off}), 0, 'a disabled item does nothing');
is($wv->_xs_test_menubar_activate($id{File}), 0, 'nor does a submenu');
is($wv->_xs_test_menubar_activate($id{'Toggle Developer Tools'}), 1, 'the developer tools are left to Perl');
is_deeply(\@got, [ $id{'Toggle Developer Tools'} ], 'so the callback gets them');
@got = ();

# the editing roles, done by the platform on the focused text field
SKIP: {
    skip 'the editing roles go to the first responder, which a test cannot give focus on macOS here', 5 if $mac;
    $wv->eval_js("var t = document.getElementById('t'); t.value = 'from the menu'; t.focus();");
    spin(0.3);
    Chandra::Clipboard->set_text('before');
    is($wv->_xs_test_menubar_activate($id{'Select All'}), 2, 'Select All is done natively');
    is($wv->_xs_test_menubar_activate($id{Copy}), 2, 'so is Copy');
    my $copied;
    spin(3, sub { ($copied = Chandra::Clipboard->get_text // '') eq 'from the menu' });
    is($copied, 'from the menu', 'which copies the selection');
    Chandra::Clipboard->set_text('pasted in');
    spin(0.2);
    is($wv->_xs_test_menubar_activate($id{Paste}), 2, 'Paste is done natively');
    spin(0.3);
    is(page_says("document.getElementById('t').value"), 'pasted in', 'and pastes over the selection');
}
is_deeply(\@got, [], 'none of them reached the callback');

# zoom, done by the platform on the page
{
    my $width = page_says('window.innerWidth');
    is($wv->_xs_test_menubar_activate($id{'Zoom In'}), 2, 'Zoom In is done natively');
    spin(0.5);
    my $zoomed = page_says('window.innerWidth');
    cmp_ok($zoomed, '<', $width, 'the page is bigger: fewer CSS pixels fit');
    $wv->_xs_test_menubar_activate($id{'Actual Size'});
    spin(0.5);
    is(page_says('window.innerWidth'), $width, 'Actual Size brings it back');
}

# ---- the real keys ----------------------------------------------------------------------
my $xdotool = !$mac && $^O ne 'MSWin32' && !system('xdotool version >/dev/null 2>&1');
SKIP: {
    skip 'pressing keys needs xdotool and X11', 4 unless $xdotool && $ENV{DISPLAY};
    my $run = sub {
        my $pid = fork // die "fork: $!";
        if (!$pid) { open STDERR, '>', '/dev/null'; exec @_; exit 127 }
        spin(10, sub { waitpid($pid, 1) > 0 });
        spin(0.4);
    };
    my ($win) = split /\n/, `xdotool search --name '^\Q$title\E\$' 2>/dev/null`;
    skip 'the window was not found by its title', 4 unless $win;
    $run->('xdotool', 'windowactivate', '--sync', $win);
    $wv->eval_js("var t = document.getElementById('t'); t.value = 'typed keys'; t.focus();");
    spin(0.3);
    $run->('xdotool', 'key', '--clearmodifiers', 'ctrl+o');
    is_deeply(\@got, [ $id{Open} ], 'Ctrl+O reaches the callback as Open');
    @got = ();
    $run->('xdotool', 'key', '--clearmodifiers', 'ctrl+k');
    is_deeply(\@got, [], 'the accelerator of a disabled item does nothing');
    Chandra::Clipboard->set_text('before');
    $run->('xdotool', 'key', '--clearmodifiers', 'ctrl+a');
    $run->('xdotool', 'key', '--clearmodifiers', 'ctrl+c');
    my $copied;
    spin(3, sub { ($copied = Chandra::Clipboard->get_text // '') eq 'typed keys' });
    is($copied, 'typed keys', 'Ctrl+A and Ctrl+C still work in the page\'s text field');
    is_deeply(\@got, [], 'without reaching the callback');
}

# ---- a change from inside the callback waits for the next turn --------------------------
{
    my $new_spec = [ { label => 'File', submenu => [ { label => 'Renamed' }, { label => 'Remove' } ] } ];
    my $next;
    $wv->_menubar_set($spec, sub {
        my ($id) = @_;
        push @got, $id;
        if ($id == $id{Rename}) {
            $next = $wv->_menubar_set($new_spec);
        } elsif ($id == $id{Drop}) {
            $wv->_menubar_set($new_spec);
            $wv->_menubar_remove;
        } elsif ($id == $id{Boom}) {
            die "menu bar callback died\n";
        }
    });
    $wv->_xs_test_menubar_activate($id{Rename});
    ok($next && $next->[0]{submenu}[0]{label} eq 'Renamed', 'from inside the callback _menubar_set still gives the items');
    is($wv->_xs_test_menubar_pending, 1, 'but the change waits');
    is($wv->_xs_test_menubar_tree->[0]{submenu}[0]{label}, 'Open', 'the bar shows what it had');
    is($wv->_xs_test_menubar_tree(1)->[0]{submenu}[0]{label}, 'Renamed', 'the waiting tree has the change');
    spin(3, sub { !$wv->_xs_test_menubar_pending });
    is($wv->_xs_test_menubar_pending, 0, 'the next turn of the loop makes it');
    is($wv->_xs_test_menubar_tree->[0]{submenu}[0]{label}, 'Renamed', 'the bar shows the change');
    is($wv->_xs_test_menubar_tree(1), undef, 'and nothing waits');
    SKIP: {
        skip 'the bar is read back from GTK', 1 unless $gtk;
        is_deeply($shape->($wv->_xs_test_menubar_native), [ 'File > Renamed, Remove' ], 'natively too');
    }

    # a change made outside the callback replaces one that waits
    $wv->_menubar_set($spec);
    $wv->_xs_test_menubar_activate($id{Rename});
    is($wv->_xs_test_menubar_pending, 1, 'a change waits');
    $wv->_menubar_set([ { label => 'Now' } ]);
    is($wv->_xs_test_menubar_pending, 0, 'a change made now takes its place');
    spin(1);
    is($wv->_xs_test_menubar_tree->[0]{label}, 'Now', 'and stays when the loop turns');

    # the last change made inside the callback wins
    $wv->_menubar_set($spec);
    $wv->_xs_test_menubar_activate($id{Drop});
    is($wv->_xs_test_menubar_pending, 2, 'a set then a remove inside the callback: the remove waits');
    spin(3, sub { !$wv->_xs_test_menubar_pending });
    is($wv->_menubar_active, 0, 'and then takes the bar off');
    is($wv->_xs_test_menubar_tree, undef, 'with its tree');
    SKIP: {
        skip 'the main menu is read back on macOS', 1 unless $mac;
        is(Chandra::_xs_test_cocoa_main_menu()->{state}, 1, 'the default menu is back');
    }
    SKIP: {
        skip 'the bar is read back from GTK', 2 unless $gtk;
        is($wv->_xs_test_menubar_native, undef, 'natively too');
        spin(1);
        my $now = $wv->_xs_test_menubar_geometry;
        is($now->{window}, $before->{window}, 'and the window is its old size again');
    }

    $wv->_menubar_set($spec);
    @warned = ();
    $wv->_xs_test_menubar_activate($id{Boom});
    like($warned[0], qr/^Chandra: the menu bar callback died: menu bar callback died/, 'a callback that dies is reported');
    is($wv->_menubar_active, 1, 'and the bar stays');
}

# ---- roles that end the window --------------------------------------------------------
SKIP: {
    skip 'Quit and Close end the window; on macOS the process, or the menu stays app-wide', 6 if $mac;
    is($wv->_xs_test_menubar_activate($id{Quit}), 2, 'Quit is done natively');
    ok(spin(3, sub { $wv->loop(0) }), 'and ends the event loop');
    $wv->_menubar_set([ { label => 'Window', submenu => [ { role => 'close' } ] } ]);
    $wv->_xs_test_menubar_activate(2);
    spin(1);
    my $after = $wv->_menubar_set($spec);
    is($after, undef, 'once Close has taken the window, there is no bar to set');
    is($wv->_menubar_active, 0, 'it is not active');
    is($wv->_xs_test_menubar_tree, undef, 'and keeps no tree');
    SKIP: {
        skip 'the window is measured on GTK', 1 unless $gtk;
        ok(!exists $wv->_xs_test_menubar_geometry->{page}, 'the window is gone: no page to measure');
    }
}

is_deeply([ grep { !/menu bar callback died|DRI3|accelerated rendering/ } @warned ], [], 'no other warnings');
undef $wv;
pass('the window goes with its bar');

done_testing;
