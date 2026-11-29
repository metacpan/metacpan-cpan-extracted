#!/usr/bin/env perl
# Chandra::App->on_close on a live window: run() calls the handler once its event
# loop ends, here by terminate(); closing the window and Quit on macOS end the
# loop the same way.
#
#     CHANDRA_LIVE_TESTS=1 prove -b t/103_app_on_close_live.t
#
# On macOS the app's exit at the end of run ends the process, so the results are
# given from inside the handler; on Linux and Windows run returns afterwards.
use strict;
use warnings;
use Test::More;

plan skip_all => 'set CHANDRA_LIVE_TESTS=1 to run the tests that open windows' unless $ENV{CHANDRA_LIVE_TESTS};
plan skip_all => 'the live tests need a display' if $^O ne 'darwin' && $^O ne 'MSWin32' && !$ENV{DISPLAY} && !$ENV{WAYLAND_DISPLAY};

use Chandra::App;

plan tests => 3;

my $app = Chandra::App->new(title => 'on_close live', width => 240, height => 120);
my $ticks = 0;
my $closed = 0;
$app->set_content('<p>closing soon</p>');
$app->on_tick(sub { $app->terminate if ++$ticks == 5 });
$app->on_close(sub {
    my ($got) = @_;
    $closed++;
    is($got, $app, 'run calls on_close with the app when its loop ends');
    ok($ticks >= 5, 'after the loop has run');
    ok($app->{_started}, 'before the app exits');
});
$app->run;
# Linux and Windows: run has returned, and the handler ran once
exit($closed == 1 ? 0 : 1);
