#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Cwd ();
use File::Spec;
use File::Temp ();
use FindBin ();
use Picture::Lock;

# calibrate tries the machine it runs on: it finds the memory at which one
# derivation takes about a time asked for. What it finds here is nobody's to
# say, on a smoker that is doing six other things or under an emulator, so
# nothing below holds one timing to another. It holds the answer to the
# limits, to a whole number of MiB, to the most it was allowed, and to its
# own account of why it stopped. The search itself is held to the
# millisecond by the C harness, with a clock that is scripted.
#
# Every asking here is kept small by most: without it calibrate would go to
# a GiB and more, which is what it is for and not what a test may do.

$Picture::Lock::MEMORY          = 8192;
$Picture::Lock::PASSES          = 1;
$Picture::Lock::PASSWORD_MEMORY = 1024;
$Picture::Lock::PASSWORD_PASSES = 1;

sub ended {
    my ($code) = @_;
    return 'done' if eval { $code->(); 1 };
    (my $said = $@) =~ s/ at \S+ line \d+\.\n\z//;
    return $said;
}

my $first = eval { Picture::Lock->calibrate(seconds => 60, most => 8192) };
plan skip_all => 'there is no clock here that is fine enough to time a derivation'
    if !$first && $@ =~ /there is no clock here/;
is(ref $first, 'HASH', 'calibrate answers with a hash') or BAIL_OUT("calibrate said: $@");

my $png  = "\x89PNG\r\n\x1a\n" . pack('N a4 N N', 13, 'IHDR', 1920, 1080) . 'a picture for calibrate';
my $five = [ [ 412, 96 ], [ 1310, 540 ], [ 88, 901 ], [ 960, 333 ], [ 1702, 77 ] ];

# ---- what it answers -------------------------------------------------------------- #

is(join(' ', sort keys %$first), 'free lanes memory most passes seconds stopped tries usual_seconds', 'and these are its keys');
is(join(' ', @$first{qw(memory passes lanes most stopped tries)}), '8192 1 1 8192 most 1',
    'allowed no more than the least a file may ask, it tries that once and says the most was reached');
ok($first->{seconds} > 0 && $first->{seconds} < 60, 'what that one try took is more than nothing and less than the minute asked');
ok(defined $first->{usual_seconds} && $first->{usual_seconds} > 0, 'and it says what the cost in the package variables takes here, which was tried too');
ok(!defined $first->{free} || $first->{free} >= 1024, 'how much the system says is free is a number of KiB, or is not known');

{
    my $got = Picture::Lock->calibrate(milliseconds => 20, most => 32768);
    ok($got->{memory} >= 8192 && $got->{memory} <= 32768 && $got->{memory} % 1024 == 0,
        "20 ms asked with at most 32 MiB: a whole number of MiB from 8 to 32 ($got->{memory} KiB, $got->{stopped})");
    ok($got->{tries} >= 1 && $got->{tries} <= 7, "in the tries a search of that width has ($got->{tries})");
    my %holds = (
        most    => $got->{memory} == 32768,
        least   => $got->{memory} == 8192 && $got->{tries} == 1,
        reached => 1,
        memory  => $got->{memory} < 32768,
    );
    ok($holds{ $got->{stopped} }, 'and why it stopped is one of four words, and fits what it answered');
    ok($got->{most} <= 32768, 'the most it allowed itself is no more than it was allowed');

    my $locked = Picture::Lock->lock(data => 'held', image_bytes => $png, clicks => $five, memory => $got->{memory}, passes => $got->{passes});
    is(Picture::Lock->info(locked => $locked)->{memory}, $got->{memory}, 'the cost it suggests is one a lock takes');
    is(Picture::Lock->unlock(locked => $locked, image_bytes => $png, clicks => $five), 'held', 'and a file locked at it opens');
}

is(Picture::Lock->calibrate(seconds => 60, most => 8192, passes => 2)->{passes}, 2, 'passes are as they are given');
{
    local $Picture::Lock::MEMORY = 262144;
    ok(!defined Picture::Lock->calibrate(seconds => 60, most => 8192)->{usual_seconds},
        'a usual cost above the most it may ask is not tried, and what it takes is not said');
}

# ---- for a stored password --------------------------------------------------------- #

{
    my $got = Picture::Lock->calibrate(password => 1, most => 1024);
    is(join(' ', @$got{qw(memory passes lanes tries)}), '1024 1 1 1', 'for a stored password the least is 1 MiB, and a tenth of a second is asked where no time is');
    like($got->{stopped}, qr/\A(?:most|least)\z/, 'which that one try was under, or on a slow machine over');
    $got = Picture::Lock->calibrate(password => 1, milliseconds => 10, most => 4096);
    ok($got->{memory} >= 1024 && $got->{memory} <= 4096 && $got->{memory} % 1024 == 0, "10 ms asked with at most 4 MiB: 1 to 4 ($got->{memory} KiB)");
    my $stored = Picture::Lock::generate_password(image_bytes => $png, clicks => $five, memory => $got->{memory}, passes => $got->{passes});
    ok(Picture::Lock::validate_password($stored, image_bytes => $png, clicks => $five), 'and a password stored at that cost validates');
}

# ---- what it will not take ---------------------------------------------------------- #

{
    my $seconds = 'calibrate: seconds is a whole number from 1 to 60';
    my $millis  = 'calibrate: milliseconds is a whole number from 10 to 60000';
    my $file    = 'calibrate: a locked file may ask for 1 to 64 passes and 1 to 16 lanes';
    my $login   = 'calibrate: a password may ask for 1 to 16 passes and 1 to 4 lanes';
    my @refused = (
        [ [ seconds => 0 ],                         $seconds ],
        [ [ seconds => 61 ],                        $seconds ],
        [ [ seconds => 1.5 ],                       $seconds ],
        [ [ seconds => 'soon' ],                    $seconds ],
        [ [ milliseconds => 9 ],                    $millis ],
        [ [ milliseconds => 60001 ],                $millis ],
        [ [ seconds => 1, milliseconds => 1000 ],   'calibrate: the time is given as seconds or as milliseconds, and not as both' ],
        [ [ seconds => 60, most => 8191 ],          'calibrate: most is a whole number from 8192 to 4194304' ],
        [ [ seconds => 60, most => 4194305 ],       'calibrate: most is a whole number from 8192 to 4194304' ],
        [ [ seconds => 60, most => 8192, passes => 0 ],  $file ],
        [ [ seconds => 60, most => 8192, passes => 65 ], $file ],
        [ [ seconds => 60, most => 8192, lanes => 17 ],  $file ],
        [ [ password => 1, most => 1023 ],          'calibrate: most is a whole number from 1024 to 1048576' ],
        [ [ password => 1, most => 1024, passes => 17 ], $login ],
        [ [ password => 1, most => 1024, lanes => 5 ],   $login ],
        [ [ seconds => 60, most => 8192, loud => 1 ],    "calibrate does not know 'loud'" ],
        [ [ 'seconds' ],                            'calibrate takes name and value pairs' ],
    );
    is_deeply([ map { ended(sub { Picture::Lock->calibrate(@{ $_->[0] }) }) } @refused ], [ map { $_->[1] } @refused ],
        'a time that is not a whole number in its range, both times at once, a most or passes or lanes outside the limits, a name it does not know and a value missing are each refused in words');
    is(ended(sub { Picture::Lock::calibrate(seconds => 60, most => 8192) }), 'calibrate takes name and value pairs',
        'it is called on the class, as the doors of a locked file are');
}

# ---- the command ---------------------------------------------------------------------- #

my $piclock = File::Spec->catfile(Cwd::abs_path($FindBin::Bin), File::Spec->updir, 'bin', 'piclock');
my @perl    = ($^X, map { '-I' . File::Spec->rel2abs($_) } grep { !ref && -d } @INC);
my $dir     = File::Temp::tempdir(CLEANUP => 1);
my $null    = File::Spec->devnull;
my $runs    = 0;

sub slurped {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $all = <$in>;
    return $all // '';
}

# One run, with the three streams of this process turned to files for as long
# as the command runs, and put back. It is given nothing to read.
sub piclock {
    my (@args) = @_;
    my $stem = "$dir/run" . ++$runs;
    open my $in_was, '<&', \*STDIN or die "cannot keep standard input: $!";
    open my $out_was, '>&', \*STDOUT or die "cannot keep standard output: $!";
    open my $err_was, '>&', \*STDERR or die "cannot keep standard error: $!";
    open STDIN, '<', $null or die "cannot read $null: $!";
    open STDOUT, '>', "$stem.out" or die "cannot write $stem.out: $!";
    open STDERR, '>', "$stem.err" or die "cannot write $stem.err: $!";
    my $status = system { $perl[0] } @perl, $piclock, @args;
    open STDIN, '<&', $in_was or die "cannot put standard input back: $!";
    open STDOUT, '>&', $out_was or die "cannot put standard output back: $!";
    open STDERR, '>&', $err_was or die "cannot put standard error back: $!";
    return join '|', $status >> 8, slurped("$stem.out"), slurped("$stem.err");
}

like(piclock('calibrate', '--most', '8', '--passes', '1'),
    qr/\A0\|8 MiB and 1 pass: one try at opening a file takes \d+\.\d\d seconds here, which is less than was asked\. No more memory was tried: --most says so\.\n  --memory 8 --passes 1\nThe default is 256 MiB and 3 passes, which is more than was tried here\.\nA file locked at a cost asks it of every machine that opens it\. Choose for the slowest that will\.\n\|\z/,
    'piclock calibrate, allowed 8 MiB: what a try takes, the options that set it, the default it did not try, and whom a cost binds');
like(piclock('calibrate', '--most', '16'), qr/\A0\|(?:8|9|1[0-6]) MiB and 3 passes: one try at opening a file takes \d+\.\d\d seconds here[^\n]*\n  --memory (?:8|9|1[0-6]) --passes 3\nThe default is 256 MiB and 3 passes, which is more than was tried here\.\n/,
    'allowed 16, it answers a whole number of MiB from 8 to 16 with the passes a file gets');
{
    my $more = 'piclock --help says more';
    my @usage = (
        [ [ 'calibrate', 'here' ],            "piclock: calibrate takes no name. $more\n" ],
        [ [ 'calibrate', '--seconds', '0' ],  "piclock: --seconds is a whole number from 1 to 60\n" ],
        [ [ 'calibrate', '--seconds', '61' ], "piclock: --seconds is a whole number from 1 to 60\n" ],
        [ [ 'calibrate', '--seconds', '0.5' ], "piclock: --seconds is a whole number from 1 to 60\n" ],
        [ [ 'calibrate', '--seconds' ],       "piclock: --seconds needs something after it\n" ],
        [ [ 'calibrate', '--most', '7' ],     "piclock: --most is a whole number from 8 to 4096, in MiB\n" ],
        [ [ 'calibrate', '--most', '4097' ],  "piclock: --most is a whole number from 8 to 4096, in MiB\n" ],
        [ [ 'calibrate', '--passes', '0' ],   "piclock: --passes is a whole number from 1 to 64\n" ],
        [ [ 'calibrate', '--passes', '65' ],  "piclock: --passes is a whole number from 1 to 64\n" ],
        [ [ 'calibrate', '--image', 'x' ],    "piclock: unknown option: --image. $more\n" ],
        [ [ 'calibrate', '--memory', '64' ],  "piclock: unknown option: --memory. $more\n" ],
    );
    is_deeply([ map { piclock(@{ $_->[0] }) } @usage ], [ map { "4||$_->[1]" } @usage ],
        'status 4 for a name, a time or a most or passes out of range, and an option that is not calibrate\'s: nothing is tried');
}
like(piclock('--help'), qr/^       piclock calibrate \[--seconds N\] \[--passes N\] \[--most MIB\]$/m, 'the help has its line');
like(piclock('nothing'), qr/it is lock, unlock, verify, list, rekey, pictures, info or calibrate\./, 'and it is among the things the command says it can do');

done_testing;
