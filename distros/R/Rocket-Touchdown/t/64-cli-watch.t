#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Cwd ();
use File::Temp ();
use Game::Terminal::Kit::Test::Screen qw/kit within/;
use Game::Terminal::Kit::Ticker;
use Rocket::Touchdown::CLI;

# Watching, with a keyboard that types at given frames and a clock that is in
# no hurry.

my $home = Cwd::getcwd();
my $dir = File::Temp::tempdir(CLEANUP => 1);
chdir $dir or die $!;
END { chdir $home if $home }

# Keys to press, by frame: [ 20, 'x' ]. After the last comes q. Returns what there
# was to watch it, and all that it said.
sub watch {
    my (%arg) = @_;
    my @press = @{ $arg{press} || [] };
    my $cli;
    my ($keys, $screen, $text) = kit(
        keys => '', interactive => 1, columns => 100, rows => 34, ascii => 0, colour => 1, depth => 24, %{ $arg{screen} || {} });
    my ($idle, $said, $last) = (0, '', -1);
    $keys->keysource(sub {
        my $frame = $cli->{session}->flight->frame;
        if ($cli->{raster} && $frame != $last) { $said .= $cli->{raster}->lines; $last = $frame }
        while (@press && !length $press[0][1]) { shift @press }
        if (@press) {
            if ($frame < $press[0][0]) { die "stuck at $frame\n" if ++$idle > 400_000; return }
            $idle = 0;
            if ($press[0][1] eq "\0hang") { shift @press; kill HUP => $$; return }
            return substr $press[0][1], 0, 1, '';
        }
        return if $arg{to_the_end} && !$cli->{session}->finished;
        return 'q';
    });
    my $now = 0;
    $cli = Rocket::Touchdown::CLI->new(
        option => { seed => 3, %{ $arg{option} || {} } }, keys => $keys, screen => $screen,
        ticker => Game::Terminal::Kit::Ticker->new(clock => sub { $now += 0.011 }),
    );
    my $status = within(120, sub { $cli->_go });
    $screen->out->flush;
    $cli->{text} = $text;
    $said .= $cli->{raster}->lines if $cli->{raster};
    return ($cli, $said, $status);
}

subtest 'a flight to its end' => sub {
    my ($cli, $text, $status) = watch(to_the_end => 1, option => { save => 'end.flight', rate => 8 });
    is($status, 0, 'landed');
    is($cli->{session}->flight->outcome, 'landed', 'it was flown');
    ok(${ $cli->{text} } =~ m/\e\[\?25l/, 'the cursor was hidden');
    ok(${ $cli->{text} } =~ m/\e\[\?25h/, 'and given back');
    for my $word (qw/ALT VEL FUEL THR T-GO LEAN WIND/, 'seed 3', 'LANDED') {
        ok($text =~ m/\Q$word\E/, "it shows $word");
    }
    ok(-s 'end.flight', 'it is saved at the end');
    my $alone = Rocket::Touchdown::Flight->new(seed => 3)->fly;
    is($cli->{session}->flight->hash, $alone->hash, 'and being watched made no difference');
};

subtest 'the keys' => sub {
    my @says;
    my ($cli) = watch(press => [
        [ 5, "\e[C" ], [ 6, "\e[C" ], [ 7, "\e[D" ], [ 8, ']' ], [ 9, '[' ], [ 10, 'g' ], [ 11, 'h' ], [ 12, 'b' ], [ 13, 'b' ], [ 14, 'b' ],
        [ 15, '1' ], [ 16, '2' ], [ 17, '3' ], [ 18, '0' ], [ 19, 'j' ], [ 20, 'j' ], [ 21, 'v' ], [ 22, 'v' ], [ 23, 'z' ],
        [ 24, "\e[A" ], [ 25, "\e[B" ],
    ]);
    my @log = map { "$_->[1] $_->[2]" } $cli->{session}->flight->log;
    is_deeply([ @log[ 5 .. $#log ] ], [
        'kick -20', 'kick 20', 'gusts 0.5', 'gusts 1', 'gusts 0', 'engine 1', 'engine 2', 'engine 3', 'engine 0',
        'gimbal 1', 'gimbal 0', 'valve 1', 'valve 0',
    ], 'each does what it says and the rest do nothing') or diag join ', ', @log;
    is(scalar(grep { m/^wind/ } @log), 5, 'the arrows and the brackets turn the wind');
};

subtest 'the wind has an end' => sub {
    my ($up) = watch(option => { wind => 39 }, press => [ [ 3, ']' ], [ 4, ']' ] ]);
    is_deeply([ map { $_->[2] } $up->{session}->flight->log ], [ 40, 40 ], 'at forty');
    my ($down) = watch(option => { wind => -39 }, press => [ [ 3, '[' ], [ 4, '[' ] ]);
    is_deeply([ map { $_->[2] } $down->{session}->flight->log ], [ -40, -40 ], 'either way');
};

subtest 'by hand' => sub {
    my ($cli, $text) = watch(press => [
        [ 5, 'm' ], [ 6, "\e[C" x 12 ], [ 20, "\e[D" x 24 ], [ 50, "\e[A" x 24 ], [ 80, "\e[B" x 30 ], [ 110, 'm' ], [ 111, "\e[D" ],
    ]);
    my @log = $cli->{session}->flight->log;
    my @stick = map { $_->[2] } grep { $_->[1] eq 'stick' } @log;
    my @thrust = map { $_->[2] } grep { $_->[1] eq 'thrust' } @log;
    is($stick[0], 2, 'two degrees a press');
    is((sort { $b <=> $a } @stick)[0], 20, 'no further than twenty');
    is((sort { $a <=> $b } @stick)[0], -20, 'either way');
    is((sort { $b <=> $a } @thrust)[0], 1, 'no more throttle than there is');
    is((sort { $a <=> $b } @thrust)[0], 0.25, 'and no less');
    is($log[-1][1], 'wind', 'handed back, the arrows are the wind again');
    ok($text =~ m/by hand: lean/, 'and it says who flies');
};

subtest 'time' => sub {
    my ($cli) = watch(press => [ [ 5, ' ' ], [ 5, '.' ], [ 6, '.' ], [ 7, '.' ], [ 8, ' ' ], [ 9, '+' ], [ 11, '+++++' ], [ 30, '-------' ], [ 32, '=' ] ]);
    is($cli->{rate}, 0.5, 'from four times the speed to a quarter, and up again');
    ok(!$cli->{paused}, 'and not paused');
    my ($odd) = watch(option => { rate => 3 }, press => [ [ 9, '+' ] ]);
    is($odd->{rate}, 2, 'a speed of its own goes to one of the others');
    my ($slow, $text) = watch(option => { rate => 0.25 }, press => [ [ 6, ' ' ] ]);
    cmp_ok($slow->{session}->flight->frame, '<', 9, 'a pause is a pause');
    is($slow->{note}, 'paused', 'and says so');
    ok($slow->{paused}, 'and is still');
    $slow->draw;
    like(($slow->{raster}->lines =~ m/\A(.*)/)[0], qr/PAUSED/, 'and shows it');
};

subtest 'a pause' => sub {
    my ($cli) = watch(press => [ [ 6, ' ' ] ]);
    my $at = $cli->{session}->flight->frame;
    $cli->_tick for 1 .. 5;
    is($cli->{session}->flight->frame, $at, 'has no frames in it');
    $cli->press('.');
    $cli->_tick for 1 .. 5;
    is($cli->{session}->flight->frame, $at + 1, 'but for one asked for');
};

subtest 'again, and the next' => sub {
    my ($cli, $text) = watch(press => [ [ 20, 'r' ], [ 10, 'n' ], [ 12, 's' ], [ 13, 't' ] ]);
    is($cli->{session}->flight->seed, 4, 'the next seed');
    ok(-s 'touchdown-4.flight', 'saved under it');
    is($cli->{note}, 'it is yours already', 'a live flight is not taken over');
    $cli->press('s');
    is($cli->{note}, 'saved touchdown-4.flight', 'and it says where');
    my ($bad, $note) = watch(press => [ [ 3, '' ] ]);
    $bad->{option}{save} = 'no/where.flight';
    $bad->press('s');
    like($bad->{note}, qr/^cannot write no\/where\.flight: /, 'where it cannot be saved it says so and goes on');
};

subtest 'a replay' => sub {
    my $flight = Rocket::Touchdown::Flight->new(seed => 6);
    $flight->frames(30);
    $flight->input(wind => 20);
    $flight->fly;
    $flight->record->save('six.flight');
    my ($cli, $text) = watch(option => { replay => 'six.flight' }, press => [ [ 40, 'g' ], [ 45, 't' ], [ 46, 'g' ] ]);
    ok($text =~ m/replay/, 'says it is one');
    is_deeply([ map { $_->[1] } $cli->{session}->flight->log ], [ 'wind', 'kick' ], 'until it is taken over');
    my ($held) = watch(option => { replay => 'six.flight' }, press => [ [ 40, 'g' ] ]);
    is($held->{note}, 'a replay: t takes it over', 'nothing goes into it');
    my ($whole) = watch(option => { link => $flight->record->link, rate => 8 }, to_the_end => 1);
    is($whole->{session}->flight->hash, $flight->hash, 'left alone it is the same flight');
    $whole->press('g');
    is($whole->{note}, 'the flight is over', 'and at its end there is nothing to put anything into');
};

subtest 'the form' => sub {
    # down to the top, seed up one, and Fly
    my ($cli, $text) = watch(option => { start => 1 }, press => [ [ 0, "\e[C" ], [ 0, "\r" ] ]);
    ok($cli->{session}->flight->frame >= 0, 'it flies from the form');
    ok(${ $cli->{text} } =~ m/Where it starts/, 'which was shown');
    my ($left) = watch(option => { start => 1 }, press => [ [ 0, "\e" ] ]);
    is($left->{session}->flight->frame, 0, 'left, nothing is flown');
    my ($mid) = watch(option => { height => 2500 }, press => [ [ 20, 'f' ], [ 20, "\e" ], [ 24, 'f' ], [ 24, "\r" ], [ 1, '' ] ]);
    is_deeply($mid->{session}->flight->given, { height => '2500' }, 'from a flight, it keeps what was given');
    my ($without) = watch(option => { height => 2500 }, press => [ [ 20, 'f' ], [ 20, "\e[A" x 8 . "\x7f" . "\e[B" x 8 . "\r" ] ]);
    is_deeply($without->{session}->flight->given, {}, 'unless it is cleared');
    ok(${ $mid->{text} } =~ m/height.*?2500/s, 'and shows it');
};

subtest 'other terminals' => sub {
    my ($cli, $text) = watch(screen => { ascii => 1, colour => 0, depth => 0 }, press => [ [ 40, '' ], [ 40, 'g' ] ]);
    ok($text =~ m/=====/, 'bars without colour');
    ok(${ $cli->{text} } !~ m/[^\x00-\x7f]/, 'and nothing beyond ASCII');
    ok(${ $cli->{text} } !~ m/\e\[[0-9;]+m/, 'or about colour');
    my ($dim) = watch(screen => { colour => 0, depth => 0 }, press => [ [ 10, 'g' ] ]);
    ok(${ $dim->{text} } !~ m/\e\[[0-9;]+m/, 'nor when there is Unicode');
    my ($few) = watch(screen => { depth => 8 }, press => [ [ 10, 'g' ] ]);
    ok(${ $few->{text} } =~ m/;48;5;\d+m/ && ${ $few->{text} } !~ m/;48;2;/, 'or 256 colours and no others');
    my ($tiny) = watch(screen => { columns => 64, rows => 20 }, press => [ [ 4, 'g' ] ]);
    ok(!$tiny->{close}, 'a short window has no room for the close up');
    my ($wide, $long) = watch(screen => { columns => 200, rows => 50 }, press => [ [ 4, 'g' ] ]);
    ok($wide->{close}, 'a tall one has');
    ok($wide->{tall}, 'and gauges on two rows');
    ok($long =~ m/1-3 engine out .* s save  \. step/, 'and a wide one the whole of the keys');
};

subtest 'other vehicles' => sub {
    my ($cli, $text) = watch(press => [ [ 10, 'x' ], [ 5, 'x' ], [ 5, '1' ], [ 6, '5' ], [ 7, '9' ], [ 8, 'g' ] ]);
    my $flight = $cli->{session}->flight;
    is($flight->vehicle, 'heavy', 'one after another');
    is($flight->seed, 3, 'of the same seed');
    ok($text =~ m/ 1-3 engine out/ && $text =~ m/ 1 engine out/ && $text =~ m/ 1-5 engine out/, 'the keys are those of its engines');
    ok($text =~ m/hopper in the plane/ && $text =~ m/seed 3  heavy/, 'and it says which');
    is_deeply([ map { "$_->[1] $_->[2]" } $flight->log ], [ 'engine 1', 'engine 5', 'kick -20' ], 'with the engines it has');
    my ($given) = watch(option => { vehicle => 'lander', fuel => 3000, height => 900 }, press => [ [ 5, 'x' ], [ 6, 'g' ] ]);
    is($given->{session}->flight->vehicle, 'booster', 'the last is followed by the first');
    is_deeply($given->{session}->flight->given, { height => '900' }, 'which has not the fuel of the other');
    my ($next) = watch(option => { vehicle => 'lander', '3d' => 1 }, press => [ [ 5, 'n' ], [ 6, 'r' ], [ 7, 'g' ] ]);
    is_deeply([ map { $next->{session}->flight->$_ } qw/vehicle dimensions seed/ ], [ 'lander', 3, 4 ], 'and the next is of the same kind');
};

subtest 'in space' => sub {
    my ($cli, $text) = watch(press => [ [ 9, 'A' ], [ 10, 'y' ], [ 11, 'd' ], [ 5, "\e[A" ], [ 6, "\e[A\e[B" ], [ 7, 'y' ], [ 8, 'u' ], [ 9, '>' ], [ 10, '<<' ], [ 20, 'm' ],
        [ 21, "\e[A" x 12 ], [ 30, "\e[B" x 3 ], [ 31, 'a' ], [ 32, 'z' ], [ 33, "\e[C" ], [ 40, 'g' ] ], option => { crosswind => undef });
    my $flight = $cli->{session}->flight;
    is($flight->dimensions, 3, 'is a key away');
    my @log = map { "$_->[1] $_->[2]" } $flight->log;
    is(scalar(grep { m/^crosswind/ } @log), 3, 'up and down turn the wind that way');
    is_deeply([ grep { m/^crosskick/ } @log ], [ 'crosskick 20', 'crosskick -20' ], 'and there is a gust each way');
    my @stick = map { m/^crossstick (.*)/ ? $1 : () } @log;
    is((sort { $b <=> $a } @stick)[0], 20, 'by hand they lean it');
    is($stick[-1], 14, 'either way');
    is(scalar(grep { m/^thrust/ } @log), 2, 'and two more keys are the throttle');
    is(scalar(grep { m/^stick/ } @log), 1, 'as well as the way there was');
    cmp_ok(abs($cli->{scene}->turn - 0.35), '<', 1e-9, 'and it is looked at from further round');
    is($cli->{close}->turn, $cli->{scene}->turn, 'close up too');
    ok($text =~ m/top, \d+ m/, 'and from the top');
    ok($text =~ m/booster  3D/, 'and it says so');
    my ($back) = watch(option => { '3d' => 1, crosswind => 5, wind => 2 }, press => [ [ 5, '>' ], [ 6, 'd' ], [ 3, 'y' ], [ 4, "\e[A" ], [ 5, 'a' ], [ 6, 'g' ] ]);
    is($back->{session}->flight->dimensions, 2, 'and back');
    is_deeply($back->{session}->flight->given, { wind => '2' }, 'with what means something there');
    is_deeply([ map { $_->[1] } $back->{session}->flight->log ], [ 'kick' ], 'where those keys do nothing');
    my ($small) = watch(option => { '3d' => 1 }, screen => { columns => 64, rows => 20 }, press => [ [ 5, '>' ], [ 6, 'g' ] ]);
    ok(!$small->{close}, 'with no close up to turn');
};

subtest 'the form, of another kind' => sub {
    my ($cli) = watch(option => { start => 1 }, press => [ [ 0, "\e[B\e[B\e[C\e[B\e[C\e[A\e[A\e[A" ], [ 0, "\r" ], [ 3, 'g' ] ]);
    is_deeply([ map { $cli->{session}->flight->$_ } qw/vehicle dimensions/ ], [ 'hopper', 3 ], 'has what flies, and where');
    my ($less) = watch(option => { '3d' => 1, crosslean => 4, fuel => 6000 }, press => [ [ 5, 'f' ], [ 5, "\e[B\e[B\e[B\e[D\e[A\e[A\e[A" ], [ 5, "\r" ], [ 3, 'g' ] ]);
    is_deeply($less->{session}->flight->given, { fuel => '6000' }, 'and leaves out what there is none of');
    my ($wrong, $text) = watch(option => { fuel => 6000 }, press => [ [ 5, 'f' ], [ 5, "\e[B\e[B\e[C\e[A\e[A" ], [ 5, "\r" ], [ 8, 'q' ] ]);
    ok($text =~ m/fuel is not between/, 'and says what cannot be');
    is($wrong->{session}->flight->vehicle, 'booster', 'and goes on with what there was');
};

subtest 'a terminal that goes' => sub {
    plan skip_all => 'there is no hangup here: kill would end the test' if $^O eq 'MSWin32';
    my ($cli) = watch(option => { rate => 1 }, press => [ [ 12, "\0hang" ] ]);
    cmp_ok($cli->{session}->flight->frame, '<', 20, 'is the end of it');
};

subtest 'sixths of a character' => sub {
    my @known = qw/KITTY_WINDOW_ID WEZTERM_PANE ALACRITTY_WINDOW_ID WT_SESSION GHOSTTY_RESOURCES_DIR VTE_VERSION TERM/;
    my $fine = sub {
        my ($option, %env) = @_;
        local @ENV{@known};
        delete @ENV{@known};
        @ENV{ keys %env } = values %env;
        return Rocket::Touchdown::CLI->new(option => $option)->_fine;
    };
    is($fine->({}), 0, 'not unless the terminal is known to have them');
    is($fine->({}, $_ => '1'), 1, "$_ says it has") for @known[ 0 .. 4 ];
    is($fine->({}, VTE_VERSION => '7603'), 1, 'a new VTE has');
    is($fine->({}, VTE_VERSION => '5202'), 0, 'an old one has not');
    is($fine->({}, VTE_VERSION => 'new'), 0, 'nor one that does not say');
    is($fine->({}, TERM => 'foot-extra'), 1, 'foot has');
    is($fine->({}, TERM => 'xterm'), 0, 'xterm has what its font has');
    is($fine->({ fine => 1 }), 1, 'unless it is asked for');
    is($fine->({ fine => 0 }, VTE_VERSION => '7603'), 0, 'or asked not to be');
};

subtest 'a window that changes' => sub {
    my ($cli, $text) = watch(press => [ [ 40, 'g' ] ]);
    my $plans = @{ $cli->{view}->ghosts };
    $cli->{screen}->columns(90);
    $cli->draw;
    is($cli->{raster}->columns, 90, 'is drawn to its new size');
    is(scalar @{ $cli->{view}->ghosts }, $plans, 'and nothing is forgotten');
};

subtest 'keys that are not there' => sub {
    my ($keys, $screen) = kit(keys => 'q', interactive => 1, columns => 100, rows => 34);
    my $cli = Rocket::Touchdown::CLI->new(option => {}, keys => $keys, screen => $screen);
    $cli->{session} = Rocket::Touchdown::Session->new(seed => 3);
    $cli->{ticker} = Game::Terminal::Kit::Ticker->new;
    no warnings 'redefine';
    local *Game::Terminal::Kit::Keys::enter_raw = sub { return };
    ok(!eval { $cli->watch; 1 }, 'it cannot be watched');
    like($@, qr/no keys here/, 'and says so');
};

subtest 'broken, and how it says so' => sub {
    my ($cli, $text) = watch(press => [ [ 10, '1' ], [ 11, 'j' ], [ 30, 'g' ] ]);
    ok($text =~ m/engine 1 out, gimbal jammed/, 'in words');
    my ($crash, $seen) = watch(option => { height => 300, speed => 200, rate => 8 }, to_the_end => 1);
    ok($seen =~ m/CRASHED/, 'and at the end');
};

done_testing;
