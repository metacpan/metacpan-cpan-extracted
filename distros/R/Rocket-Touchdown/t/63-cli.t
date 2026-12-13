#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use File::Temp ();
use Game::Terminal::Kit::Test::Screen qw/kit capture/;
use Game::Terminal::Kit::Ticker;
use Rocket::Touchdown::CLI;

# The command line, with nobody watching.

my $C = 'Rocket::Touchdown::CLI';
my $dir = File::Temp::tempdir(CLEANUP => 1);

# What a command prints, what it complains of, and its status.
sub ran {
    my (@argv) = @_;
    my ($out, $text) = capture();
    my ($says, $status) = ('');
    {
        local *STDOUT = $out;
        local *STDERR;
        open STDERR, '>', \$says or die $!;
        $status = $C->run(@argv);
    }
    return ($status, ${$text}, $says);
}

subtest 'the command line' => sub {
    my ($status, $out, $err) = ran('--help');
    is($status, 0, 'help');
    like($out, qr/^usage: touchdown/, 'says how');
    like($out, qr/--height=N .*100 to 5000/, 'and what may be set');
    like($out, qr/--crosswind=N .*; in 3D/, 'and what only in space');
    like($out, qr/lander +squat/, 'and what flies');
    ($status, $out) = ran('--version');
    is($out, "touchdown $Rocket::Touchdown::CLI::VERSION\n", 'the version');
    for my $case ([ ['--bogus'], qr/^touchdown: unknown option: bogus$/ ], [ ['now'], qr/^touchdown: now is not an option$/ ],
                  [ ['--rate=x'], qr/^touchdown: the rate is not between 0.1 and 8$/ ], [ ['--rate=9'], qr/^touchdown: the rate/ ],
                  [ ['--rate=0.01'], qr/^touchdown: the rate/ ], [ [ '--headless', '--wind=99' ], qr/^touchdown: wind is not between -40 and 40$/ ],
                  [ [ '--headless', "--replay=$dir/none" ], qr/^touchdown: cannot read/ ],
                  [ [ '--headless', '--link=x' ], qr/^touchdown: this is not a link to a flight$/ ],
                  [ [ '--headless', '--seed=x' ], qr/^touchdown: the seed is not/ ]) {
        ($status, $out, $err) = ran(@{ $case->[0] });
        is($status, 2, "@{ $case->[0] }");
        like($err, $case->[1], 'and it says why');
        unlike($err, qr/ line \d/, 'without saying where in the code');
    }
};

subtest 'headless' => sub {
    my ($status, $out) = ran('--headless', '--seed=3', "--save=$dir/three");
    is($status, 0, 'a landing is a success');
    like($out, qr/^seed 3: LANDED, .*\n\d+ frames, [\d.]+ s, hash [0-9a-f]{16}\n1~1~3~~~/, 'and it says how it went');
    my ($link) = $out =~ m/^(1~\S+)$/m;
    my ($hash) = $out =~ m/hash (\w+)/;
    ok(-s "$dir/three", 'it is saved');
    for my $again ("--replay=$dir/three", "--link=$link") {
        my (undef, $text) = ran('--headless', $again);
        ok($text =~ m/hash $hash/, "$again is the same flight");
    }
    ($status, $out) = ran("--verify=$dir/three");
    is($status, 0, 'verified');
    is($out, "the same flight: landed\n", 'and says so');
    open my $fh, '<', "$dir/three" or die $!;
    my $text = do { local $/; <$fh> };
    open my $to, '>', "$dir/four" or die $!;
    print {$to} $text =~ s/seed 3/seed 4/r;
    close $to;
    ($status, $out) = ran("--verify=$dir/four");
    is($status, 1, 'another one is not');
    like($out, qr/^not the same flight: it is another flight by frame 320$/, 'and says from when');
    ($status) = ran('--headless', '--seed=3', '--height=200', '--speed=200');
    is($status, 1, 'a crash is not a success');
    my (undef, $space) = ran('--headless', '--seed=3', '--vehicle=hopper', '--3d', '--crosswind=4');
    like($space, qr/\n1~1~3_hopper_3d~crosswind4~/, 'anything, anywhere');
    ($status, undef, my $none) = ran('--headless', '--vehicle=glider');
    is($status, 2, 'that there is');
    like($none, qr/^touchdown: there is no glider to fly$/, 'and it says what there is not');
    my (undef, $trouble) = ran('--headless', '--seed=3', '--chaos');
    like($trouble, qr/~\d+engine[123]~/, 'chaos loses an engine');
};

subtest 'with no terminal' => sub {
    my ($out, $text) = capture();
    my ($keys, $screen) = kit();
    my $cli = $C->new(option => { seed => 3 }, out => $out, keys => $keys, screen => $screen);
    is($cli->_go, 0, 'it is flown all the same');
    like(${$text}, qr/^no terminal to watch it in.*\nseed 3: LANDED/, 'and it says so');
    my ($with, $not) = kit(keys => 'q');
    my ($o2, $t2) = capture();
    is($C->new(option => { seed => 3 }, out => $o2, keys => $with, screen => $not)->_go, 0, 'or keys and no screen');
    # its own, off a terminal
    open my $null, '<', File::Spec->devnull or die $!;
    local *STDIN = $null;
    my ($o3, $t3) = capture();
    is($C->new(option => { seed => 3, ascii => 0 }, out => $o3, screen => $screen)->_go, 0, 'with its own keys');
    like(${$t3}, qr/LANDED/, 'and it is flown');
    my ($o4, $t4) = capture();
    {
        local *STDOUT = $o4;
        is($C->new(option => { seed => 3 })->_go, 0, 'with its own everything');
    }
    like(${$t4}, qr/LANDED/, 'too');
};

subtest 'a window too small' => sub {
    my ($keys, $screen) = kit(keys => 'q', interactive => 1, columns => 40, rows => 10);
    ok(!eval { $C->new(option => {}, keys => $keys, screen => $screen)->_go; 1 }, 'is refused');
    like($@, qr/40 columns by 10 lines and 64 by 20 are needed/, 'with what is needed');
};

subtest 'how it is drawn' => sub {
    local @ENV{qw/LC_ALL LC_CTYPE LANG/} = (undef, '', 'en_GB.UTF-8');
    is($C->new->_ascii, 0, 'a locale that has them all');
    $ENV{LC_ALL} = 'C';
    is($C->new->_ascii, 1, 'and one that has not');
    is($C->new(option => { ascii => 0 })->_ascii, 0, 'whatever it says when told not');
    is($C->new(option => { ascii => 1 })->_ascii, 1, 'or told so');
    local @ENV{qw/LC_ALL LC_CTYPE LANG/};
    is($C->new->_ascii, 1, 'and none');
};

done_testing;
