#!/usr/bin/env perl
# Chandra::App->on_close: the handler runs once when the app closes. run() calls
# it when its event loop ends (t/103_app_on_close_live.t); here the app is driven
# by hand, where exit() calls it.
use strict;
use warnings;
use Test::More;

use Chandra::App;

# an app that was started by hand; no window is opened
sub started_app {
    my $app = Chandra::App->new(title => 'on_close');
    $app->{_started} = 1;
    return $app;
}

{
    my $app = started_app();
    my @calls;
    is($app->on_close(sub { push @calls, [@_] }), $app, 'on_close returns the app');
    $app->exit;
    is(scalar @calls, 1, 'exit runs the handler');
    is($calls[0][0], $app, 'with the app as its argument');
    is($app->{_started}, 0, 'and the app is no longer started');
    $app->exit;
    is(scalar @calls, 1, 'a second exit does not run it again');
}

{
    my $app = Chandra::App->new(title => 'never started');
    my $called = 0;
    $app->on_close(sub { $called++ });
    $app->exit;
    is($called, 0, 'an app that never started does not close');
}

{
    my $app = started_app();
    $app->exit;
    is($app->{_started}, 0, 'without a handler exit goes on as before');
}

for my $not_code ('a string', [ 'an', 'array' ], undef) {
    my $app = started_app();
    $app->on_close($not_code);
    my @warned;
    local $SIG{__WARN__} = sub { push @warned, @_ };
    $app->exit;
    is_deeply(\@warned, [], 'a handler that is not code is ignored: ' . (defined $not_code ? ref($not_code) || 'string' : 'undef'));
}

{
    my $app = started_app();
    $app->on_close(sub { die "save failed\n" });
    my @warned;
    local $SIG{__WARN__} = sub { push @warned, @_ };
    $app->exit;
    is(scalar @warned, 1, 'a handler that dies is reported');
    like($warned[0], qr/on_close handler died: save failed/, 'with its error');
    is($app->{_started}, 0, 'and the exit goes on');
}

{
    my $app = started_app();
    my $ran = 0;
    $app->on_close(sub { $ran++; $app->on_close(undef); 1 });
    $app->exit;
    is($ran, 1, 'a handler that replaces itself while it runs finishes safely');
    ok(!defined $app->{_on_close}, 'and its replacement is kept');
}

done_testing;
