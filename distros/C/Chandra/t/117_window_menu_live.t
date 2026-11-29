#!/usr/bin/env perl
# Menu bars on child windows (0.32): $window->menu is a Chandra::Menu of the
# window's own, shown in that window on GTK and Windows (and, on macOS, as
# NSApp's main menu while the window is key), independent of the app's menu.
#
#     CHANDRA_LIVE_TESTS=1 prove -b t/117_window_menu_live.t
use strict;
use warnings;
use Test::More;
use Time::HiRes qw(sleep time);

plan skip_all => 'set CHANDRA_LIVE_TESTS=1 to run the tests that open windows' unless $ENV{CHANDRA_LIVE_TESTS};
plan skip_all => 'the live tests need a display' if $^O ne 'darwin' && $^O ne 'MSWin32' && !$ENV{DISPLAY} && !$ENV{WAYLAND_DISPLAY};

use Chandra::App;
use Chandra::Window;
use Chandra::Menu;

my $mac = $^O eq 'darwin';
my $gtk = Chandra::Window->can('_xs_test_menubar_native') ? 1 : 0;

my @warned;
local $SIG{__WARN__} = sub { push @warned, $_[0] };

my $app = Chandra::App->new(title => "Main $$", width => 320, height => 200);
my @ran;
my $report;
$app->bind('report', sub { $report = $_[0]; return 1 });
$app->menu([ { label => 'Main', submenu => [ { label => 'Main item', handler => sub { push @ran, 'main' } } ] } ]);
$app->init;
sub spin {
    my ($seconds, $until) = @_;
    my $end = time + $seconds;
    while (time < $end) {
        $app->loop(0);
        return 1 if $until && $until->();
        sleep 0.005;
    }
    return $until ? 0 : 1;
}
sub bar {
    my ($win) = @_;
    return undef unless $gtk;
    my $n = $win->_xs_test_menubar_native or return undef;
    return [ map { "$_->{label}: " . join(', ', map { $_->{separator} ? '-' : $_->{label} . (defined $_->{accel} ? " <$_->{accel}>" : '') } @{ $_->{submenu} || [] }) } @$n ];
}
spin(0.5);

my $title = "Child $$";
my $win = Chandra::Window->new(title => $title, width => 360, height => 220,
    content => '<textarea id="t">child page</textarea>');
spin(0.5);
my $before = $gtk ? $win->_xs_test_menubar_geometry : undef;

# ---- the window's own menu ----------------------------------------------------------
my $menu = $win->menu;
isa_ok($menu, 'Chandra::Menu', '$window->menu');
is($win->menu, $menu, 'made once');
is($menu->is_installed, 0, 'an empty menu shows no bar');
$menu->add_menu(Tools => [
    { label => 'Tool', accel => 'mod+t', handler => sub {
          my ($item, $m) = @_;
          push @ran, [ 'tool', $item->{label}, ref $m ];
          $m->update_item($item->{id}, label => 'Tool used');
      } },
    { label => 'Copy it', accel => 'mod+c', handler => sub { push @ran, 'copy it' } },
    { role => 'toggledevtools', name => 'devtools' },
    { role => 'zoomin', name => 'zoomin' },
    { role => 'resetzoom', name => 'resetzoom' },
    { separator => 1 },
    { role => 'close', name => 'close' },
]);
is($menu->is_installed, 1, 'with a menu it shows at once: the window is there');
like($warned[0] // '', qr/^Chandra::Menu: the accelerator \w+\+c takes the key from the page/, 'its accelerators are checked at install');
is(scalar @warned, 1, 'once');
@warned = ();
is($app->menu->is_installed, 1, 'the app\'s menu is still installed');
spin(0.5);

SKIP: {
    skip 'the bars are read back from GTK', 4 unless $gtk;
    is_deeply(bar($win), [ 'Tools: Tool <Ctrl+T>, Copy it <Ctrl+C>, Toggle Developer Tools <Shift+Ctrl+I>, Zoom In <Ctrl++>, Actual Size <Ctrl+0>, -, Close Window <Ctrl+W>' ],
              'the window\'s bar');
    is_deeply([ map { $_->{label} } @{ $app->webview->_xs_test_menubar_native } ], [ 'Main' ], 'the main window keeps its own');
    my $after = $win->_xs_test_menubar_geometry;
    is($after->{page}, $before->{page}, 'the page keeps its height');
    is($after->{window}, $before->{window} + $after->{menubar}, 'the window grows by the bar');
}

# ---- choosing -----------------------------------------------------------------------
is($win->_xs_test_menubar_activate($menu->find('Tool')->{id}), 1, 'a custom item of the window\'s bar');
is_deeply($ran[0], [ 'tool', 'Tool', 'Chandra::Menu' ], 'runs its handler with ($item, $menu)');
is($win->_xs_test_menubar_pending, 1, 'a change made there waits for the next turn');
spin(3, sub { !$win->_xs_test_menubar_pending });
SKIP: {
    skip 'the bars are read back from GTK', 1 unless $gtk;
    like(bar($win)->[0], qr/^Tools: Tool used </, 'then shows');
}
@ran = ();
$app->webview->_xs_test_menubar_activate($app->menu->find('Main item')->{id});
is_deeply(\@ran, ['main'], 'the main window\'s bar is the app menu\'s');
@ran = ();
my @fallback;
$menu->on_activate(sub { push @fallback, $_[0]{label} });
$win->_xs_test_menubar_activate($menu->find('devtools')->{id});
is_deeply(\@fallback, [ 'Toggle Developer Tools' ], 'a window\'s Toggle Developer Tools without a handler runs on_activate');
ok(!$app->{_devtools}, 'not the app\'s developer tools');

# zoom acts on the window's page
{
    my $width = sub {
        $report = undef;
        $win->eval("window.chandra.invoke('report', [String(window.innerWidth)])");
        spin(5, sub { defined $report });
        return $report;
    };
    my $w0 = $width->();
    is($win->_xs_test_menubar_activate($menu->find('zoomin')->{id}), 2, 'Zoom In is done natively');
    spin(0.5);
    my $w1 = $width->();
    cmp_ok($w1, '<', $w0, 'on the window\'s page');
    $win->_xs_test_menubar_activate($menu->find('resetzoom')->{id});
    spin(0.5);
    is($width->(), $w0, 'and Actual Size brings it back');
}

# ---- the real keys ----------------------------------------------------------------------
my $xdotool = !$mac && $^O ne 'MSWin32' && !system('xdotool version >/dev/null 2>&1');
SKIP: {
    skip 'pressing keys needs xdotool and X11', 1 unless $xdotool && $ENV{DISPLAY};
    my ($xid) = split /\n/, `xdotool search --name '^\Q$title\E\$' 2>/dev/null`;
    skip 'the window was not found by its title', 1 unless $xid;
    my $run = sub {
        my $pid = fork // die "fork: $!";
        if (!$pid) { open STDERR, '>', '/dev/null'; exec @_; exit 127 }
        spin(10, sub { waitpid($pid, 1) > 0 });
        spin(0.4);
    };
    $run->('xdotool', 'windowactivate', '--sync', $xid);
    @ran = ();
    $run->('xdotool', 'key', '--clearmodifiers', 'ctrl+t');
    is_deeply([ map { ref $_ ? $_->[0] : $_ } @ran ], ['tool'], 'Ctrl+T in the window reaches its item');
}

# ---- menus for windows --------------------------------------------------------------------
{
    my $other = Chandra::Menu->new(window => $win, items => [ { label => 'Other', submenu => [ { label => 'O' } ] } ]);
    is($win->menu($other), $other, '$window->menu($menu)');
    is($menu->is_installed, 0, 'the menu before goes');
    is($other->is_installed, 1, 'the new one shows');
    my $fresh = $win->set_menu([ { label => 'Fresh', submenu => [] } ]);
    is($win->menu, $fresh, 'set_menu(\@items) makes and installs a new one');
    eval { $win->set_menu };
    like($@, qr/^Usage: \$window->set_menu/, 'set_menu wants an argument');
    eval { $win->menu($app->menu) };
    like($@, qr/belongs to another app or window/, 'the app\'s menu is not the window\'s');
    eval { $win->menu('junk') };
    like($@, qr/takes a list of items, a Chandra::Menu or undef/, 'nor is junk');
    my $loose = Chandra::Menu->new(items => [ { label => 'Loose', submenu => [ { label => 'L' } ] } ]);
    is($win->menu($loose), $loose, 'a menu made without a window');
    is($loose->{window}, $win, 'becomes the window\'s');
    is($loose->is_installed, 1, 'and shows');
    is($win->menu(undef), undef, '$window->menu(undef)');
    is($loose->is_installed, 0, 'takes the bar away');
    SKIP: {
        skip 'the bars are read back from GTK', 1 unless $gtk;
        is(bar($win), undef, 'natively');
    }
    @warned = ();
    $menu->install;
    is($menu->is_installed, 1, 'the first menu installed again');
    is(scalar(grep { /takes the key from the page/ } @warned), 1, 'checked again: once per install');
    @warned = ();
    is($win->menu, $menu, 'is the window\'s again');
}

# a second window with a menu, closed by its Close item
{
    my $second = Chandra::Window->new(title => "Second $$", width => 200, height => 120);
    my $m2 = $second->menu([ { role => 'windowMenu' } ]);
    is($m2->is_installed, 1, 'a second window\'s menu');
    $second->_xs_test_menubar_activate($m2->find('close')->{id});
    spin(1, sub { $second->is_closed });
    ok($second->is_closed, 'its Close closes that window');
    ok(!$win->is_closed, 'and not the others');
    is($m2->is_installed, 0, 'its menu is not installed any more');
    $m2->update_item('close', label => 'Gone');
    pass('and can still be changed');
    $second->close;
    pass('closing it again is harmless');
}

# a change that waits while the window goes
{
    my $fourth = Chandra::Window->new(title => "Fourth $$", width => 200, height => 120);
    my $m4;
    $m4 = $fourth->menu([ { label => 'F', submenu => [ { label => 'Go', handler => sub {
        $m4->update_item('Go', label => 'Gone');
        Chandra::Window::_window_destroy($fourth->wid);   # the native window only
    } } ] } ]);
    $fourth->_xs_test_menubar_activate($m4->find('Go')->{id});
    is($fourth->_xs_test_menubar_pending, 1, 'a change waits, and the window goes');
    spin(3, sub { !$fourth->_xs_test_menubar_pending });
    is($fourth->_xs_test_menubar_pending, 0, 'the change finds no window when the loop turns');
    is($m4->is_installed, 0, 'and the menu is not installed');
    $fourth->close;
}

# close() with a menu showing, then the window goes
{
    my $third = Chandra::Window->new(title => "Third $$", width => 200, height => 120);
    my $m3 = $third->menu([ { label => 'T', submenu => [ { label => 'U' } ] } ]);
    $third->close;
    is($m3->is_installed, 0, 'close takes the bar with the window');
    ok(!exists $third->{_menubar}, 'and frees its state');
}

is_deeply([ grep { !/DRI3|accelerated rendering/ } @warned ], [], 'no other warnings');

# ---- Quit in a child window ends the app's loop -------------------------------------------
SKIP: {
    skip 'Quit goes through AppKit on macOS', 2 if $mac;
    my $q = Chandra::Window->new(title => "Quitter $$", width => 200, height => 120);
    my $mq = $q->menu([ { role => 'fileMenu' } ]);
    is($q->_xs_test_menubar_activate($mq->find('quit')->{id}), 2, 'Quit in a child window is done natively');
    ok(spin(3, sub { $app->loop(0) }), 'and ends the app\'s event loop');
    $q->close;
}

$win->close;
undef $menu;
undef $win;
pass('the window goes with its menu');

done_testing;
