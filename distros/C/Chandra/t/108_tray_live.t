#!/usr/bin/env perl
# Chandra::Tray on a live window (0.32): the native menu has what the items
# say - separators, disabled items, checkboxes, radio items and real submenus,
# none of which reached it in 0.31 - and a click reaches the item's handler.
#
#     CHANDRA_LIVE_TESTS=1 prove -b t/108_tray_live.t
#
# On GTK the menu is read back from the widgets (_xs_test_tray_native). The
# clicks go through the window's native tray callback (_xs_test_tray_menu), as
# a real click does, so a change a handler makes waits for the event loop's
# next turn, and the test watches it arrive.
use strict;
use warnings;
use Test::More;
use Scalar::Util qw(weaken);
use feature 'current_sub';

plan skip_all => 'set CHANDRA_LIVE_TESTS=1 to run the tests that open windows' unless $ENV{CHANDRA_LIVE_TESTS};
plan skip_all => 'the live tests need a display' if $^O ne 'darwin' && $^O ne 'MSWin32' && !$ENV{DISPLAY} && !$ENV{WAYLAND_DISPLAY};

use Chandra;
use Chandra::App;
use Chandra::Tray;

my $native = Chandra->can('_xs_test_tray_native');   # GTK only, for now

my @warned;
local $SIG{__WARN__} = sub { push @warned, $_[0] };

my $app = Chandra::App->new(title => 'Tray live', width => 240, height => 120);
my $wv  = $app->webview;
my @got;
my $tray = $app->tray(icon => '', tooltip => 'Tray live');
$tray->add_item('Open', sub { push @got, 'open' })
     ->add_separator
     ->add_item({ label => 'Wrap', type => 'checkbox', checked => 1, handler => sub { push @got, "wrap $_[0]{checked}" } })
     ->add_item({ label => 'Off', disabled => 1, handler => sub { push @got, 'off' } })
     ->add_submenu('Theme', [
         { label => 'Light', type => 'radio', group => 'theme', checked => 1, handler => sub { push @got, 'light' } },
         { label => 'Dark',  type => 'radio', group => 'theme', handler => sub { push @got, 'dark' } },
       ])
     ->add_item('Rename me', sub { $_[1]->update_item('Rename me', label => 'Renamed'); push @got, 'rename' })
     ->add_item('Boom', sub { die "tray handler died\n" })
     ->on_click(sub { push @got, 'icon' });
$tray->show;
ok($tray->{_pending}, 'shown before the app runs, the tray waits for run');

my $id = sub { my ($path) = @_; my $it = Chandra::_xs_test_menu_find($tray->{_items}, $path); $it && $it->{id} };
my $shape = sub {
    my ($items) = @_;
    [ map { $_->{separator} ? '-' : join('', $_->{label},
            ($_->{check} ? ($_->{radio} ? ' (' : ' [') . ($_->{active} ? 'x' : ' ') . ($_->{radio} ? ')' : ']') : ''),
            ($_->{sensitive} ? '' : ' off'),
            ($_->{submenu} ? ' > ' . join(', ', @{ __SUB__->($_->{submenu}) }) : '')) } @$items ];
};
my $n = 0;
my $stage = 'start';
my $since = 0;
# a deferred sync is an idle source: it runs once GTK has nothing more urgent,
# so the test waits for it rather than counting turns
my $waited = sub { return 1 if !$wv->_xs_test_tray_sync_pending || $n - $since > 300; return 0 };
$app->on_tick(sub { eval { tick(); 1 } or do { fail("tick $n died: $@"); done_testing; $app->terminate } });
sub tick {
    $n++;
    if ($stage eq 'start' && $n >= 2) {
        $stage = 'wait1';
        $since = $n;
        ok($tray->is_active, 'run shows the tray');
        SKIP: {
            skip 'the native menu is read back on GTK', 1 unless $native;
            is_deeply($shape->($wv->_xs_test_tray_native), [
                'Open', '-', 'Wrap [x]', 'Off off', 'Theme > Light (x), Dark ( )', 'Rename me', 'Boom',
            ], 'the native menu: a separator, a checkbox, a disabled item, a submenu of radio items');
        }
        # clicks, as the native side makes them
        $wv->_xs_test_tray_menu($id->('Theme/Dark'));
        $wv->_xs_test_tray_menu($id->('Wrap'));
        $wv->_xs_test_tray_menu($id->('Rename me'));
        $wv->_xs_test_tray_menu($id->('Off'));
        $wv->_xs_test_tray_menu(-1);
        is_deeply(\@got, [ 'dark', 'wrap 0', 'rename', 'icon' ], 'a click reaches the handler, in a submenu too; a disabled item does nothing');
        is($wv->_xs_test_tray_sync_pending, 1, 'changes made during clicks wait for the next turn of the loop, once');
        SKIP: {
            skip 'the native menu is read back on GTK', 1 unless $native;
            is($shape->($wv->_xs_test_tray_native)->[5], 'Rename me', 'so the native menu is as it was');
        }
        @warned = ();
        $wv->_xs_test_tray_menu($id->('Boom'));
        like($warned[0], qr/^Chandra::Tray: the handler of item \d+ died: tray handler died/, 'a handler that dies is reported');
    }
    elsif ($stage eq 'wait1' && $waited->()) {
        $stage = 'wait2';
        is($wv->_xs_test_tray_sync_pending, 0, 'the waiting sync has run');
        SKIP: {
            skip 'the native menu is read back on GTK', 2 unless $native;
            my $now = $shape->($wv->_xs_test_tray_native);
            is_deeply($now, [
                'Open', '-', 'Wrap [ ]', 'Off off', 'Theme > Light ( ), Dark (x)', 'Renamed', 'Boom',
            ], 'and the native menu shows what the clicks changed');
            $tray->update_item('Open', label => 'Open now');
            is($shape->($wv->_xs_test_tray_native)->[0], 'Open now', 'a change outside a click shows at once');
        }
        # what a window without an icon path or tooltip gives
        $tray->{icon} = undef;
        $tray->{tooltip} = undef;
        $tray->_sync;
        pass('a tray whose icon and tooltip were taken away syncs');

        # a tray that goes away before its waiting sync runs
        my $other = Chandra::Tray->new(app => $app);
        $other->add_item('Drop', sub { $_[1]->update_item('Drop', label => 'Dropped') });
        $other->show;
        ok($other->is_active, 'a second tray takes the window\'s place');
        my $gone = $other;
        weaken($gone);
        $wv->_xs_test_tray_menu(1);
        is($wv->_xs_test_tray_sync_pending, 1, 'its change waits');
        undef $other;
        ok(!defined $gone, 'and it is gone before the wait is over');
        $since = $n;
    }
    elsif ($stage eq 'wait2' && $waited->()) {
        $stage = 'done';
        is($wv->_xs_test_tray_sync_pending, 0, 'the wait for a tray that has gone ends quietly');
        ok(!$wv->_tray_active, 'and the tray that went away took its icon with it');

        # a low-level callback that dies
        @warned = ();
        is($wv->_tray_create('', 'low', '[{"id":1,"label":"Low"}]', sub { die "low died\n" }), 0, 'a low-level tray');
        $wv->_xs_test_tray_menu(1);
        like($warned[0], qr/^Chandra: the tray menu callback died: low died/, 'whose callback dies is reported, not unwound through GTK');

        # a tray on a window that was never initialised: a click's change shows at once
        my $spare = Chandra::App->new(title => 'spare');
        $spare->{_started} = 1;
        my $t3 = Chandra::Tray->new(app => $spare);
        $t3->add_item('Spare', sub { $_[1]->update_item('Spare', label => 'Spared') });
        $t3->show;
        ok($t3->is_active, 'a tray on a window never initialised');
        $spare->webview->_xs_test_tray_menu(1);
        is($spare->webview->_xs_test_tray_sync_pending, 0, 'a click there syncs at once: no event loop to wait for');
        SKIP: {
            skip 'the native menu is read back on GTK', 1 unless $native;
            is($spare->webview->_xs_test_tray_native->[0]{label}, 'Spared', 'and the native menu shows it');
        }
        $spare->webview->_tray_destroy;
        $t3->_sync;
        pass('a tray whose native side was taken down by hand syncs nothing');
        $t3->{_active} = 0;
        undef $t3;
        undef $spare;

        # a low-level tray, then a Chandra::Tray in its place
        is($wv->_tray_create('', 'low', '[{"id":1,"label":"Low"}]', sub { }), 0, 'a low-level tray');
        $tray->{_active} = 0;
        $tray->show;
        ok($tray->is_active && $wv->_tray_active, 'a Chandra::Tray shown over it takes its place');
        $tray->remove;
        ok(!$tray->is_active && !$wv->_tray_active, 'remove takes the icon down');
        SKIP: {
            skip 'the native menu is read back on GTK', 1 unless $native;
            is_deeply($wv->_xs_test_tray_native, [], 'and its menu');
        }
        done_testing;
        $app->terminate;
    }
}
$app->run;
