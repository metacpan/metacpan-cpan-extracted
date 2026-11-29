#!/usr/bin/env perl
# A window and the Chandra object it belongs to (0.32).
#
# eval before the window exists: webview_eval on GTK waited for a page to
# finish loading, and there was no page, so $app->eval, eval_js and anything
# built on them ($app->devtools->toggle) hung for ever before run(). Now they
# give -1 at once, and so does an eval once the window is closed.
#
# A Chandra object destroyed while its native window was still open left the
# window's own callbacks (GTK signal handlers, the Win32 window procedure's
# window data, Cocoa's delegates) pointing at the freed object. A message from
# the page, or the window being closed, then ran on freed memory. Now
# DESTROY lets the window go (webview_forget): the callbacks are disconnected
# and the window is destroyed with its object.
#
#     prove -b t/116_window_lifetime.t
#     CHANDRA_LIVE_TESTS=1 prove -b t/116_window_lifetime.t
use strict;
use warnings;
use Test::More;
use Time::HiRes qw(sleep time);
use Chandra;
use Chandra::App;

# a regression would hang: end the test rather than wait for ever
$SIG{ALRM} = sub { fail('it hung'); done_testing; exit 1 };
alarm 120;

# ============================================================ eval without a window
{
    my $wv = Chandra->new(title => 'Not initialised');
    my $t = time;
    is($wv->eval_js('1 + 1'), -1, 'eval_js before init gives -1');
    my $app = Chandra::App->new(title => 'Not running');
    is($app->eval('1 + 1'), -1, '$app->eval before run gives -1');
    $app->devtools->toggle;
    pass('$app->devtools->toggle before run returns');
    cmp_ok(time - $t, '<', 5, 'at once');
    undef $wv;
    pass('a Chandra that never had a window goes quietly');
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
    my $toplevels = Chandra->can('_xs_test_toplevels');   # GTK

    # ---- eval once the window is closed ----
    SKIP: {
        skip 'Close ends the process on macOS', 2 if $^O eq 'darwin';
        my $wv = Chandra->new(title => "Closed $$", width => 200, height => 120);
        $wv->init;
        spin($wv, 0.5);
        my $items = $wv->_menubar_set([ { label => 'Window', submenu => [ { role => 'close' } ] } ]);
        $wv->_xs_test_menubar_activate($items->[0]{submenu}[0]{id});
        spin($wv, 1);
        my $t = time;
        is($wv->eval_js('1 + 1'), -1, 'eval_js once the window is closed gives -1');
        cmp_ok(time - $t, '<', 5, 'at once');
        undef $Chandra::_xs_bind;   # the bind registry holds the window initialised last
    }

    # ---- a Chandra destroyed while its window is open ----
    SKIP: {
        skip 'a process has one webview on macOS', 4 if $^O eq 'darwin';
        my $title = "Forgotten $$";
        my $wv = Chandra->new(title => $title, width => 200, height => 120,
                              url => 'data:text/html,<p>later</p>');
        $wv->init;
        spin($wv, 0.5);
        SKIP: {
            skip 'the windows are listed on GTK', 1 unless $toplevels;
            ok((grep { $_ eq $title } @{ $toplevels->() }), 'the window is open');
        }
        undef $Chandra::_xs_bind;
        undef $wv;
        SKIP: {
            skip 'the windows are listed on GTK', 1 unless $toplevels;
            ok(!(grep { $_ eq $title } @{ $toplevels->() }), 'it goes with its Chandra');
        }

        # a message from the page after the window was let go: in 0.31 it
        # went through the signal handler to the object, freed by then
        # (_xs_test_forget lets go without freeing, so the test can watch)
        my @warned;
        local $SIG{__WARN__} = sub { push @warned, $_[0] };
        my $late = Chandra->new(title => "Late $$", width => 200, height => 120,
            url => q{data:text/html,<script>setTimeout(function(){ window.external.invoke('not json: late') }, 400)</script>});
        $late->init;
        spin($late, 0.2);
        $late->_xs_test_forget;
        my $next = Chandra->new(title => "Next $$", width => 200, height => 120);
        $next->init;
        spin($next, 1.5);
        is_deeply([ grep { /late/ } @warned ], [], 'a message the page sends after the window was let go reaches nothing');
        $late->_xs_test_forget;
        undef $Chandra::_xs_bind;
        undef $late;
        pass('letting go twice, then freeing, is harmless');
    }
}
