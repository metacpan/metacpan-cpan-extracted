#!/usr/bin/env perl
# Chandra::Menu on a live window (0.32): $app->menu goes native when the app
# starts (init or run), its handlers run with ($item, $menu), a change shows,
# and menus take the bar over from one another.
#
#     CHANDRA_LIVE_TESTS=1 prove -b t/115_menu_live.t
#
# On GTK the bar is read back from the widgets; on macOS from NSApp's main menu.
use strict;
use warnings;
use Test::More;
use Time::HiRes qw(sleep time);

plan skip_all => 'set CHANDRA_LIVE_TESTS=1 to run the tests that open windows' unless $ENV{CHANDRA_LIVE_TESTS};
plan skip_all => 'the live tests need a display' if $^O ne 'darwin' && $^O ne 'MSWin32' && !$ENV{DISPLAY} && !$ENV{WAYLAND_DISPLAY};

use Chandra::App;
use Chandra::Menu;

my $mac = $^O eq 'darwin';
my $gtk = Chandra->can('_xs_test_menubar_native') ? 1 : 0;
my $mod = $mac ? 'meta' : 'ctrl';

my @warned;
local $SIG{__WARN__} = sub { push @warned, $_[0] };

my $app = Chandra::App->new(title => "Menu live $$", width => 420, height => 260,
                            url => 'data:text/html,<textarea id="t">hello</textarea>');
my $wv = $app->webview;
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
    return undef unless $gtk;
    my $n = $wv->_xs_test_menubar_native or return undef;
    return [ map { $_->{separator} ? '-' : "$_->{label}: " . join(', ', map {
        $_->{separator} ? '-' : $_->{label} . ($_->{check} ? ($_->{active} ? ' [x]' : ' [ ]') : '')
    } @{ $_->{submenu} || [] }) } @$n ];
}

# ---- built before the app starts ------------------------------------------------
my @ran;
$app->shortcut('mod+s', sub { push @ran, 'shortcut' });
my $menu = $app->menu;
$menu->add_standard('app')
     ->add_menu(File => [
         { label => 'Save', accel => 'mod+s', handler => sub { push @ran, [ 'save', @_ ] } },
         { label => 'Wrap', type => 'checkbox', handler => sub {
               my ($item, $m) = @_;
               push @ran, "wrap $item->{checked}";
               $m->update_item('Save', label => 'Saved');
           } },
         { label => 'Copy link', accel => 'mod+c', handler => sub { push @ran, 'copy link' } },
     ], name => 'file')
     ->add_standard('edit')
     ->add_standard('view', toggledevtools => 1)
     ->add_standard('window');
is($menu->is_installed, 0, 'before the app starts the menu waits');
is_deeply(\@warned, [], 'and is not checked yet');

$app->init;
is($menu->is_installed, 1, 'init installs it');
is(scalar @warned, 2, 'installing checks the accelerators: two warnings') or diag(join '', @warned);
like($warned[0] // '', qr/^Chandra::Menu: the accelerator $mod\+c takes the key from the page, where it edits text \(item "Copy link"\)/,
     'an item that takes a text-editing key from the page');
like($warned[1] // '', qr/^Chandra::Menu: the accelerator $mod\+s is a Chandra::Shortcut too: the menu takes the key first, so the shortcut does not run \(item "Save"\)/,
     'and an accelerator Chandra::Shortcut binds too');
@warned = ();
spin(1);

SKIP: {
    skip 'the bar is read back from GTK', 1 unless $gtk;
    is_deeply(bar(), [
        'File: Save, Wrap [ ], Copy link',
        'Edit: Undo, Redo, -, Cut, Copy, Paste, Delete, -, Select All',
        'View: Reload, Force Reload, Toggle Developer Tools, -, Actual Size, Zoom In, Zoom Out, -, Toggle Full Screen',
        'Window: Minimize, Zoom, Close Window',
    ], 'the native bar: the menus as built (no application menu outside macOS)');
}
SKIP: {
    skip 'the main menu is read back on macOS', 1 unless $mac;
    my @titles = map { $_->{title} } @{ Chandra::_xs_test_cocoa_main_menu()->{menus} };
    is_deeply([ @titles[1 .. $#titles] ], [qw(File Edit View Window)], 'the main menu: the application menu, then the menus');
}

# ---- choosing ---------------------------------------------------------------------
my $id = sub { my $it = $menu->find($_[0]); $it && $it->{id} };
is($wv->_xs_test_menubar_activate($id->('Save')), 1, 'a custom item goes to the menu');
is($ran[0][0], 'save', 'and runs its handler');
is($ran[0][1]{label}, 'Save', 'with the item');
is($ran[0][2], $menu, 'and the menu');
@ran = ();
$wv->_xs_test_menubar_activate($id->('Wrap'));
is_deeply(\@ran, [ 'wrap 1' ], 'a checkbox runs its handler with its new state');
is($wv->_xs_test_menubar_pending, 1, 'the change made there waits for the next turn of the loop');
is($menu->is_installed, 1, 'the menu is still the bar\'s');
spin(3, sub { !$wv->_xs_test_menubar_pending });
SKIP: {
    skip 'the bar is read back from GTK', 1 unless $gtk;
    is(bar()->[0], 'File: Saved, Wrap [x], Copy link', 'then the bar shows the new state and label');
}
$menu->update_item('Saved', label => 'Save');
SKIP: {
    skip 'the bar is read back from GTK', 1 unless $gtk;
    is(bar()->[0], 'File: Save, Wrap [x], Copy link', 'a change made outside a choice shows at once');
}
is($wv->_xs_test_menubar_activate($id->('copy')), 2, 'Copy is the platform\'s');
is($wv->_xs_test_menubar_activate($id->('toggledevtools')), 1, 'Toggle Developer Tools is the menu\'s');
isa_ok($app->{_devtools}, 'Chandra::DevTools', 'which opens the app\'s developer tools');
spin(0.5);
is_deeply(\@warned, [], 'changes do not check the accelerators again');

# ---- the bar comes and goes with the menus --------------------------------------------
$menu->remove_menu($_) for qw(file edit view window);
$menu->remove_menu('app') if $mac;
is_deeply($menu->items, [], 'every menu removed');
is($menu->is_installed, 0, 'a menu without items shows no bar');
SKIP: {
    skip 'the bar is read back from GTK', 1 unless $gtk;
    is(bar(), undef, 'natively');
}
$menu->add_menu(Back => [ { label => 'Again', handler => sub { push @ran, 'again' } } ]);
is($menu->is_installed, 1, 'a menu added brings it back');
SKIP: {
    skip 'the bar is read back from GTK', 1 unless $gtk;
    is_deeply(bar(), [ 'Back: Again' ], 'natively');
}
is_deeply(\@warned, [], 'without checking again');

# another menu takes the bar over, and gives it back
my $other = Chandra::Menu->new(app => $app, items => [ { label => 'Other', submenu => [ { label => 'Thing' } ] } ]);
is($other->is_installed, 0, 'a new menu is not installed');
$other->install;
is($other->is_installed, 1, 'install shows it');
is($menu->is_installed, 0, 'in place of the one before');
is($app->menu, $other, 'it is the app\'s menu now');
SKIP: {
    skip 'the bar is read back from GTK', 1 unless $gtk;
    is_deeply(bar(), [ 'Other: Thing' ], 'natively');
}
$menu->add_item('Back', 'Not shown');
is($other->is_installed, 1, 'a change to the menu before does not take the bar back');
$menu->install;
is($menu->is_installed, 1, 'installing it again does');
is($other->is_installed, 0, 'from the other');
undef $other;
is($menu->is_installed, 1, 'the other menu going changes nothing');

$menu->remove;
is($menu->is_installed, 0, 'remove takes the bar away');
SKIP: {
    skip 'the bar is read back from GTK', 1 unless $gtk;
    is(bar(), undef, 'natively');
}
$menu->add_item('Back', 'While removed');
is($menu->is_installed, 0, 'a removed menu stays away when it changes');
$menu->install;
is($menu->is_installed, 1, 'install brings it back');

# the low-level bar takes over
@ran = ();
my $raw = $wv->_menubar_set([ { label => 'Raw' } ]);
is($menu->is_installed, 0, 'the low-level _menubar_set takes the bar from the menu');
$wv->_xs_test_menubar_activate($raw->[0]{id});
is_deeply(\@ran, [], 'and its choices: they do not reach the menu\'s handlers');
$menu->update_item('Again', label => 'Once more');
is($menu->is_installed, 1, 'and the app\'s menu takes it back when it changes');

is($app->menu(undef), undef, '$app->menu(undef)');
is($menu->is_installed, 0, 'takes the bar away');
SKIP: {
    skip 'the bar is read back from GTK', 1 unless $gtk;
    is(bar(), undef, 'natively');
}

# a window that Close took away has no bar to show
SKIP: {
    skip 'on macOS the bar is the application\'s, not the window\'s', 2 if $mac;
    my $last = $app->menu([ { label => 'Window', submenu => [ { role => 'close', name => 'close' } ] } ]);
    is($last->is_installed, 1, 'a last menu with Close');
    $wv->_xs_test_menubar_activate($last->find('close')->{id});
    spin(1);
    $last->update_item('close', label => 'Closed');
    is($last->is_installed, 0, 'once Close has taken the window the menu is not installed');
}

is_deeply(\@warned, [], 'no other warnings');

# ---- run() installs the menu, and Quit ends it ------------------------------------
SKIP: {
    skip 'a process has one webview on macOS', 4 if $mac;
    my $app2 = Chandra::App->new(title => "Menu run $$", width => 300, height => 200);
    my $closed = 0;
    $app2->on_close(sub { $closed++ });
    my $m2 = $app2->menu([ { role => 'fileMenu' }, { role => 'editMenu' } ]);
    my ($ticks, $installed) = (0, 0);
    $app2->on_tick(sub {
        $ticks++;
        if ($ticks == 2) {
            $installed = $m2->is_installed;
            $app2->webview->_xs_test_menubar_activate($m2->find('quit')->{id});
        }
        $app2->terminate if $ticks > 500;
    });
    $app2->run;
    is($installed, 1, 'run installs the app\'s menu');
    cmp_ok($ticks, '<', 500, 'Quit ends run');
    is($closed, 1, 'and on_close runs');
    is_deeply(\@warned, [], 'quietly');
}

undef $menu;
undef $wv;
undef $app;
pass('the app goes with its menu');

done_testing;
