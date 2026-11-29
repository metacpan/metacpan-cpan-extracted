#!/usr/bin/env perl
# Calls waiting for the event loop (webview_dispatch) and the window they are
# for (0.32).
#
# A deferred tray sync, a menu bar change made inside its callback, or
# dispatch_eval_js is queued with a pointer to the window's struct webview. In
# 0.31 a window destroyed before the loop turned left that call queued, and
# the next turn of any event loop ran it on freed memory; and on GTK a call
# made before init went to a queue that did not exist yet
# (GLib-CRITICAL "assertion 'queue' failed"), so it was lost.
#
# Now the loop is given an id, looked up when it comes back; DESTROY drops the
# window's waiting calls (freeing what they carry), and a call made before init
# waits for the loop's first turn.
#
#     prove -b t/113_dispatch_lifetime.t                       # no window
#     CHANDRA_LIVE_TESTS=1 prove -b t/113_dispatch_lifetime.t  # and live ones
use strict;
use warnings;
use Test::More;
use Time::HiRes qw(sleep time);
use Chandra;

sub counts { Chandra::_xs_test_dispatch_counts(@_) }
counts(1);

# ============================================================ no window
{
    my $wv = Chandra->new(title => 'Not initialised');
    $wv->_xs_test_dispatch_probe;
    $wv->_xs_test_dispatch_probe;
    $wv->dispatch_eval_js('1 + 1');
    is(Chandra::_xs_test_dispatch_pending($wv), 3, 'calls made before init wait');
    is_deeply(counts(), [0, 0], 'and none has run');

    my $other = Chandra->new(title => 'Another');
    $other->_xs_test_dispatch_probe;
    is(Chandra::_xs_test_dispatch_pending($other), 1, 'each window has its own');
    is(Chandra::_xs_test_dispatch_pending(undef), 4, 'four wait in all');

    undef $wv;
    is(Chandra::_xs_test_dispatch_pending(undef), 1, 'a window that goes drops its calls');
    is_deeply(counts(), [0, 2], 'freeing what they carry, without running them');
    is(Chandra::_xs_test_dispatch_pending($other), 1, 'the other window keeps its call');
    undef $other;
    is(Chandra::_xs_test_dispatch_pending(undef), 0, 'and drops it when it goes');
    is_deeply(counts(1), [0, 3], 'so nothing is left behind');
}

SKIP: {
    skip 'set CHANDRA_LIVE_TESTS=1 to run the tests that open windows', 1 unless $ENV{CHANDRA_LIVE_TESTS};
    skip 'the live tests need a display', 1 if $^O ne 'darwin' && $^O ne 'MSWin32' && !$ENV{DISPLAY} && !$ENV{WAYLAND_DISPLAY};
    live();
}

done_testing;

sub spin {
    my ($wv, $seconds, $until) = @_;
    my $end = time + $seconds;
    while (time < $end) {
        $wv->loop(0);
        return 1 if $until && $until->();
        sleep 0.005;
    }
    return $until ? 0 : 1;
}

sub live {
    # ---- a call made before init runs at the loop's first turn ----
    my @page;
    my $a = Chandra->new(title => "Dispatch A $$", width => 240, height => 120,
                         url => 'data:text/html,<p>a</p>');
    $a->bind('report', sub { push @page, $_[0]; return 1 });
    $a->_xs_test_dispatch_probe;
    $a->dispatch_eval_js("window.chandra.invoke('report', ['early'])");
    $a->init;
    is(Chandra::_xs_test_dispatch_pending($a), 2, 'init does not run the calls made before it');
    is_deeply(counts(), [0, 0], 'the probe has not run');
    spin($a, 5, sub { @page && counts()->[0] });
    is_deeply(counts(), [1, 0], 'the loop\'s first turn runs it');
    is_deeply(\@page, ['early'], 'and dispatch_eval_js made before init reaches the page (on GTK it was lost)');
    # (the reply to the page's call is a dispatched call of its own)
    ok(spin($a, 3, sub { !Chandra::_xs_test_dispatch_pending($a) }), 'then nothing waits');

    $a->_xs_test_dispatch_probe;
    is(Chandra::_xs_test_dispatch_pending($a), 1, 'a call made while the loop runs waits for its next turn');
    spin($a, 3, sub { counts()->[0] == 2 });
    is_deeply(counts(1), [2, 0], 'and runs there');

    SKIP: {
        skip 'a process has one webview on macOS', 9 if $^O eq 'darwin';

        # ---- a window destroyed with calls waiting ----
        # a menu bar change from inside its callback, a tray sync after a click
        # and the probe all wait for the loop, then the window goes
        require Chandra::App;
        require Chandra::Tray;
        require Scalar::Util;
        my $app = Chandra::App->new(title => "Dispatch app $$", width => 240, height => 120);
        my $wv = $app->webview;
        $wv->init;
        $app->{_started} = 1;
        my $tray = Chandra::Tray->new(app => $app, tooltip => 'Dispatch');
        $tray->add_item('Rename', sub { $_[1]->update_item('Rename', label => 'Renamed') });
        $tray->show;
        spin($wv, 0.5);
        my $weak = $wv;
        Scalar::Util::weaken($weak);
        my $menu = $wv->_menubar_set([ { label => 'Change' } ], sub { $weak->_menubar_set([ { label => 'Changed' } ]) });
        $wv->_xs_test_menubar_activate($menu->[0]{id});
        $wv->_xs_test_tray_menu($tray->{_items}[0]{id});
        $wv->_xs_test_dispatch_probe;
        is(Chandra::_xs_test_dispatch_pending($wv), 3, 'a menu bar change, a tray sync and the probe wait');
        is($wv->_xs_test_menubar_pending, 1, 'the menu bar change is one of them');
        is($wv->_xs_test_tray_sync_pending, 1, 'and the tray sync');

        # the bind registry holds the window initialised last; initialising
        # another would turn the main loop, and run the calls
        undef $Chandra::_xs_bind;
        undef $tray;     # it holds the app
        undef $wv;
        undef $app;
        is(Chandra::_xs_test_dispatch_pending(undef), 0, 'the window goes: its calls are dropped');
        is_deeply(counts(), [0, 1], 'the probe was freed, not run');

        # the next loop to turn is another window's: in 0.31 it ran the calls
        # of the window that was gone, on its freed memory
        my $b = Chandra->new(title => "Dispatch B $$", width => 240, height => 120,
                             url => 'data:text/html,<p>b</p>');
        $b->init;
        spin($b, 1);
        is_deeply(counts(), [0, 1], 'another window\'s loop runs none of them');
        $b->_xs_test_dispatch_probe;
        spin($b, 3, sub { counts()->[0] == 1 });
        is_deeply(counts(1), [1, 1], 'while its own calls run');

        # ---- a window that goes before its loop ever turned ----
        my $c = Chandra->new(title => "Dispatch C $$", width => 240, height => 120);
        $c->init;
        $c->_xs_test_dispatch_probe;
        my $d = Chandra->new(title => "Dispatch D $$", width => 240, height => 120);
        $d->init;
        undef $c;
        spin($d, 1);
        is_deeply(counts(1), [0, 1], 'a call made after init, before the loop turned, is dropped too');
        ok(spin($d, 3, sub { !Chandra::_xs_test_dispatch_pending(undef) }), 'nothing is left waiting');
    }
}
