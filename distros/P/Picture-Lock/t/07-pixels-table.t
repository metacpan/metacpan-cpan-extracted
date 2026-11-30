#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Spec;
use File::Temp ();
use Picture::Lock;
use Picture::Lock::Picker ();

# The decoders that draw a picture are Image::Pixels'. Picture::Lock asks
# that module for its table of them as it loads, and asks softly: nothing
# that locks or unlocks draws a picture, so where the table cannot be had
# this loads all the same, locks and unlocks as it did, and what would show
# a picture says in words that it cannot. A decoder is never between a
# person and a file they locked.
#
# A module loads once, so each load here is in a perl of its own, which says
# what happened and is read. Each leaves the terminal behind before it does
# anything else: one of the things it tries is the picker, which would
# otherwise draw on the terminal the tests were started from and wait.

my @perl    = ($^X, map { '-I' . File::Spec->rel2abs($_) } grep { !ref && -d } @INC);
my $dir     = File::Temp::tempdir(CLEANUP => 1);
my $null    = File::Spec->devnull;
my $picture = File::Spec->rel2abs('t/data/pixels/jpeg-444.jpg');
my %message = Picture::Lock::_errors();
my $missing = 'no picture can be shown: Image::Pixels is not installed, or is older than this was built for';
my $without = 'Clicks can be given without one, as --clicks X,Y:X,Y:... or one X,Y a line on standard input';

plan skip_all => 'a perl of its own cannot be given no terminal here' if $^O eq 'MSWin32';

# What every one of them does after its own beginning.
my $rest = <<'REST';
use POSIX ();
my ($dir, $picture) = @ARGV;
my $apart = defined POSIX::setsid() && !open(my $terminal, '+<', '/dev/tty');
require Picture::Lock;
require Picture::Lock::Picker;
print "loaded\n";
print 'decoders: ', (Picture::Lock::_pixels_here() ? 'here' : 'none'), "\n";
print 'Image::Pixels: ', ($INC{'Image/Pixels.pm'} ? 'loaded' : 'not loaded'), "\n";

# What reads a picture as a key, locks and unlocks asks no decoder.
my %read = Picture::Lock::picture(image => $picture);
print "the picture: $read{format}, $read{width} by $read{height}\n";
{
    no warnings 'once';
    $Picture::Lock::MEMORY = 8192;
    $Picture::Lock::PASSES = 1;
}
my @secret = (image => $picture, clicks => [ [ 10, 8 ], [ 48, 6 ], [ 14, 34 ], [ 50, 30 ] ]);
mkdir "$dir/in" or die "cannot make $dir/in: $!";
open my $note, '>', "$dir/in/note" or die "cannot write $dir/in/note: $!";
print {$note} "kept\n";
close $note or die "cannot write $dir/in/note: $!";
my $locked = eval {
    Picture::Lock->lock(directory => "$dir/in", to => "$dir/in.plock", @secret, radius => 1);
    Picture::Lock->unlock(from => "$dir/in.plock", to => "$dir/out", @secret);
    1;
};
print 'a lock and an unlock: ', ($locked && -f "$dir/out/note" ? 'done' : "failed: $@"), "\n";
my $stored = eval { Picture::Lock::generate_password(@secret) };
print 'a password: ', ($stored && Picture::Lock::validate_password($stored, @secret) ? 'made and held' : "failed: $@"), "\n";

# What draws one does.
open my $in, '<:raw', $picture or die "cannot read $picture: $!";
my $bytes = do { local $/; <$in> };
close $in;
for my $door (
    [ _pixels  => sub { (Picture::Lock::_pixels($bytes))[0] } ],
    [ _image   => sub { (Picture::Lock::Picker::_image($bytes, 1, 1, 61, 43, 1, 80, 23))[0] } ],
    [ _session => sub { (Picture::Lock::Picker::_session(image_bytes => $bytes, script => ['q'], cols => 80, rows => 24, count => 4, radius => 1))[0] } ],
    [ pick     => sub { $apart ? Picture::Lock::Picker::pick(image => $picture, count => 4) : 'not tried, for the terminal is still there' } ],
) {
    my ($name, $call) = @$door;
    my $got = eval { $call->() };
    (my $said = $@) =~ s/ at \S+ line \d+\.\n\z//;
    print "$name: ", (defined $got ? "answered $got" : $said), "\n";
}
print "still running\n";
REST

# The command itself, as a call: its status is how this perl ends.
my $command = <<'COMMAND';
use POSIX ();
defined POSIX::setsid() && !open(my $terminal, '+<', '/dev/tty') or die "the terminal is still there\n";
require Picture::Lock::CLI;
exit Picture::Lock::CLI->run(@ARGV);
COMMAND

my $runs = 0;
sub in_a_perl_of_its_own {
    my ($begins, $body, @args) = @_;
    my $stem = "$dir/run" . ++$runs;
    open my $script, '>', "$stem.pl" or die "cannot write $stem.pl: $!";
    print {$script} "use strict;\nuse warnings;\n\$| = 1;\n", $begins, $body;
    close $script or die "cannot write $stem.pl: $!";
    # Started with no shell, with this test's own three streams turned to
    # files for as long as it runs and then put back: every perl from 5.10
    # can do that.
    my @command = (@perl, "$stem.pl", @args);
    open my $in_was, '<&', \*STDIN or die "cannot keep standard input: $!";
    open my $out_was, '>&', \*STDOUT or die "cannot keep standard output: $!";
    open my $err_was, '>&', \*STDERR or die "cannot keep standard error: $!";
    open STDIN, '<', $null or die "cannot read $null: $!";
    open STDOUT, '>', "$stem.out" or die "cannot write $stem.out: $!";
    open STDERR, '>', "$stem.err" or die "cannot write $stem.err: $!";
    system { $command[0] } @command;
    my $wait = $?;
    open STDIN, '<&', $in_was or die "cannot give standard input back: $!";
    open STDOUT, '>&', $out_was or die "cannot give standard output back: $!";
    open STDERR, '>&', $err_was or die "cannot give standard error back: $!";
    close $_ for $in_was, $out_was, $err_was;
    my $status = $wait & 127 ? 'signal ' . ($wait & 127) : $wait >> 8;
    my @said = map { open my $read, '<', "$stem.$_" or die "cannot read $stem.$_: $!"; local $/; <$read> // '' } qw(out err);
    return ($status, @said);
}

sub room { my $made = "$dir/room" . ++$runs; mkdir $made or die "cannot make $made: $!"; return $made }

my $done = join '', map { "$_\n" } 'the picture: jpeg, 61 by 43', 'a lock and an unlock: done', 'a password: made and held';

# ---- a load that finds them ---------------------------------------------------

{
    my ($status, $said, $err) = in_a_perl_of_its_own('', $rest, room(), $picture);
    my $no_terminal = Picture::Lock::Picker::_here() ? 'pick: there is no terminal to show the picture at'
                                                     : 'pick: this system has no way here to show a picture in a terminal';
    is("$status|$said|$err",
        "0|loaded\ndecoders: here\nImage::Pixels: loaded\n${done}_pixels: answered $message{PICLOCK_OK}\n_image: answered 61\n"
        . "_session: answered 3\npick: $no_terminal\nstill running\n|",
        'it loads, loading it loads Image::Pixels, a picture is drawn, and the picker wants only a terminal');
    ok(Picture::Lock::_pixels_here() && $INC{'Image/Pixels.pm'}, 'and so it is in this perl');
}

# ---- a load that does not ------------------------------------------------------

my @without = (
    [ 'Image::Pixels is not to be found', 'not loaded', <<'BEGINS' ],
BEGIN { unshift @INC, sub { die "hidden from this perl\n" if $_[1] eq 'Image/Pixels.pm'; return } }
BEGINS
    [ 'its table is of an earlier version than the one this was built against', 'loaded', <<'BEGINS' ],
require Image::Pixels;
{
    no warnings qw(redefine once);
    *Image::Pixels::_abi_ptr = sub { die "Image::Pixels: version $_[0] of the C interface was asked for and this is version 0\n" };
}
BEGINS
    [ 'it hands over no table', 'loaded', <<'BEGINS' ],
require Image::Pixels;
{
    no warnings qw(redefine once);
    *Image::Pixels::_abi_ptr = sub { 0 };
}
BEGINS
);

for my $case (@without) {
    my ($where, $theirs, $begins) = @$case;
    my $made = room();
    my ($status, $said, $err) = in_a_perl_of_its_own($begins, $rest, $made, $picture);
    is("$status|$said|$err",
        "0|loaded\ndecoders: none\nImage::Pixels: $theirs\n${done}_pixels: answered $message{PICLOCK_E_IMAGE}\n"
        . "_image: _image: $missing\n_session: _session: $missing\npick: pick: $missing\nstill running\n|",
        "where $where it loads all the same, reads, locks and unlocks as it did, and says of each picture that it cannot be shown");

    # The command, in such a perl: the picker says why not and how to do without it, and without it the file opens.
    ($status, $said, $err) = in_a_perl_of_its_own($begins, $command, 'verify', "$made/in.plock", '--image', $picture, '--pick');
    is("$status|$said|$err", "4||piclock: $missing. $without\n", 'the command asked for the picker there says why there is none, and how clicks are given without one');
    ($status, $said, $err) = in_a_perl_of_its_own($begins, $command, 'verify', "$made/in.plock", '--image', $picture, '--clicks', '10,8:48,6:14,34:50,30');
    is("$status|$said", "0|$made/in.plock: sound. 2 entries, 5 bytes\n", 'and given the clicks as numbers it reads the file whole');
}

done_testing;
