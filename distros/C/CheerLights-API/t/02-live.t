use strict;
use warnings;
use Test::More;

# Reads the live CheerLights feed, so it runs only when asked: CHEERLIGHTS_LIVE=1 make test
plan skip_all => 'set CHEERLIGHTS_LIVE=1 to read the live feed' unless $ENV{CHEERLIGHTS_LIVE};

use CheerLights::API qw(get_current_color get_current_color_name get_current_hex get_color_history is_valid_color);

my $now = get_current_color();
ok($now, 'the feed answered');
ok(is_valid_color($now->{color}), "the current color, $now->{color}, is a CheerLights color");
like($now->{hex}, qr/^#[0-9A-Fa-f]{6}$/, "its hex code, $now->{hex}, is six hex digits");
ok(is_valid_color(get_current_color_name()), 'the current color name on its own');
like(get_current_hex(), qr/^#[0-9A-Fa-f]{6}$/, 'the current hex code on its own');

my $history = get_color_history(5);
is(scalar @$history, 5, 'five changes of history');
ok(is_valid_color($_->{color}), "history holds $_->{color}") for @$history;
cmp_ok($history->[0]{timestamp}, 'lt', $history->[-1]{timestamp}, 'oldest first');

done_testing;
