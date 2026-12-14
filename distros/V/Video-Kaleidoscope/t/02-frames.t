#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Config;
use File::Spec ();
use ExtUtils::Configure ();

# Video::Kaleidoscope reaches Video::Frames through one header that
# Video::Frames installs, and through the table that header describes.

my $found = eval { ExtUtils::Configure->provider('Video::Frames') } || {};
ok(length($found->{dir} // ''), 'Video::Frames says where it keeps what it gives') or diag $@;
my $header = File::Spec->catfile($found->{dir} // '', 'vidfrm_abi.h');
ok(-f $header, 'and its header is there');

require Video::Frames;
require Video::Kaleidoscope;

# The seven answers this dist was built with are the seven of the header
# that is installed now.
{
    my $text = '';
    if (open my $in, '<', $header) {
        local $/;
        $text = <$in>;
        close $in;
    }
    my %answer = $text =~ /^#define (VIDFRM_ABI_(?:OK|E_[A-Z]+))\s+(\d+)\b/mg;
    is_deeply([ Video::Kaleidoscope::_answers() ],
        [ @answer{qw(VIDFRM_ABI_OK VIDFRM_ABI_E_ARGUMENT VIDFRM_ABI_E_MEMORY VIDFRM_ABI_E_VIDEO VIDFRM_ABI_E_FILE VIDFRM_ABI_E_WRITE VIDFRM_ABI_E_TERMINAL)} ],
        'the seven answers this dist was built with are the numbers the header has');
    is_deeply([ Video::Kaleidoscope::_answers() ], [ 0 .. 6 ], 'which are 0 to 6');
    my ($version) = $text =~ /^#define VIDFRM_ABI_VERSION\s+(\d+)/m;
    is((Video::Kaleidoscope::_frames())[3], $version, 'and the version of the table it was built with is the header\'s');
}

# The table was had when the module loaded.
{
    my ($had, $version, $size, $asked_version, $asked_size) = Video::Kaleidoscope::_frames();
    ok($had, 'the table of Video::Frames was had');
    is($version, $asked_version, "its version is the one asked for ($asked_version)");
    cmp_ok($size, '>=', $asked_size, "and its size ($size) is at least the size asked for ($asked_size)");
    is($asked_size % $Config{ptrsize}, 0, 'which is a whole number of pointers');
}

# The engine has words for each of its answers.
{
    my %said = Video::Kaleidoscope::_errors();
    is_deeply([ sort keys %said ], [ qw(KALEID_E_ARGUMENT KALEID_E_FOLD KALEID_E_FRAMES KALEID_E_MEMORY KALEID_OK) ], 'the engine has five answers');
    is(scalar(grep { !length } values %said), 0, 'and words for each');
    my %words = reverse %said;
    is(scalar keys %words, 5, 'which are five different sayings');
    like($said{KALEID_E_FOLD}, qr/mirrors/, 'the fold\'s is about the mirrors');
    like($said{KALEID_E_FRAMES}, qr/Video::Frames/, 'and one names Video::Frames');
}

# Where Video::Frames cannot be had, loading croaks in words that name it.
# Each case is a program of its own, so that this one keeps the module it
# has. The program is begun with a list and no fork: this test's own
# standard output and standard error are pointed at one file while it runs,
# and put back. The file is read as text, so a line ends "\n" on every
# system.
sub loaded_with {
    my ($before) = @_;
    require File::Temp;
    my ($fh, $program) = File::Temp::tempfile(SUFFIX => '.pl', UNLINK => 1);
    print {$fh} $before, "\nuse Video::Kaleidoscope;\nprint \"loaded\\n\";\n";
    close $fh or die "cannot write $program: $!";
    my ($held, $said) = File::Temp::tempfile(SUFFIX => '.txt', UNLINK => 1);
    close $held or die "cannot make $said: $!";
    my @inc = map { "-I$_" } grep { !ref } @INC;
    open my $keep_out, '>&', \*STDOUT or die "cannot keep standard output: $!";
    open my $keep_err, '>&', \*STDERR or die "cannot keep standard error: $!";
    open STDOUT, '>', $said or die "cannot write $said: $!";
    open STDERR, '>&', \*STDOUT or die "cannot join the two: $!";
    my $ran = system { $^X } $^X, @inc, $program;
    my $why = $!;
    open STDOUT, '>&', $keep_out or die "cannot put standard output back: $!";
    open STDERR, '>&', $keep_err or die "cannot put standard error back: $!";
    close $keep_out;
    close $keep_err;
    die "cannot run $^X: $why" if $ran == -1;
    open my $in, '<', $said or die "cannot read $said: $!";
    my $out = do { local $/; <$in> };
    close $in;
    return $out // '';
}

{
    like(loaded_with(''), qr/\Aloaded\n\z/, 'a program of its own loads the module');

    my $out = loaded_with(q{BEGIN { unshift @INC, sub { die "Can't locate Video/Frames.pm: hidden for a test\n" if $_[1] eq 'Video/Frames.pm'; return } }});
    unlike($out, qr/^loaded$/m, 'with Video::Frames hidden from perl the module does not load');
    like($out, qr{Video/Frames\.pm}, 'and what is said names it');

    $out = loaded_with(q{BEGIN { $INC{'Video/Frames.pm'} = __FILE__ }});
    unlike($out, qr/^loaded$/m, 'with a Video::Frames that has no table to give it does not load');
    like($out, qr/^Video::Kaleidoscope needs Video::Frames, and could not have it: \S/m, 'and says that it needs Video::Frames and could not have it');

    $out = loaded_with(q{BEGIN { $INC{'Video/Frames.pm'} = __FILE__; *Video::Frames::_abi_ptr = sub { die "this table is of version 1, and version $_[0] was asked for\n" } }});
    unlike($out, qr/^loaded$/m, 'nor with one whose table is of another version');
    like($out, qr/^Video::Kaleidoscope needs Video::Frames, and could not have it: this table is of version 1, and version 1 was asked for$/m, 'and the reason Video::Frames gave is said');

    # A program that catches the croak and goes on has every function
    # still, and each that needs Video::Frames says that it is refused.
    $out = loaded_with(<<'PROGRAM');
BEGIN { $INC{'Video/Frames.pm'} = __FILE__ }
BEGIN {
    my $lived = eval { require Video::Kaleidoscope; 1 };
    print $lived ? "it loaded\n" : "caught: $@";
    my $k = Video::Kaleidoscope::kaleidoscope(colours => [ '#fff', '#000' ], seed => 'tulip', size => 16, seconds => 1);
    print 'a frame of ', length($k->frame(0)), " bytes\n";
    print 'the mirrors ', ($k->mirrors_hold(0)->{ok} ? 'hold' : 'do not hold'), "\n";
    for my $asked ([ write => 'never.mp4' ], [ decodes => 'never.mp4' ], [ 'play' ]) {
        my ($method, @with) = @$asked;
        print eval { $k->$method(@with); 1 } ? "$method went on\n" : "refused: $@";
    }
    # With a list of items to write, from a Video::Frames that is not one.
    *Video::Frames::_abi_items = sub { [ "\0" x 1024 ] };
    print eval { $k->write('never.mp4', meta => { title => 'Tulip' }); 1 } ? "write went on\n" : "with a title, refused: $@";
    print -e 'never.mp4' ? "a file was made\n" : "no file was made\n";
    exit 0;
}
PROGRAM
    like($out, qr/^caught: Video::Kaleidoscope needs Video::Frames, and could not have it: /m, 'a program that catches the croak goes on');
    like($out, qr/^a frame of 1024 bytes$/m, 'a kaleidoscope is still made and still draws');
    like($out, qr/^the mirrors hold$/m, 'and its mirrors still hold');
    like($out, qr/^refused: write: Video::Frames refused: Video::Frames is not here at /m, 'writing says that Video::Frames refused');
    like($out, qr/^refused: decodes: Video::Frames refused: Video::Frames is not here at /m, 'and so does reading back');
    like($out, qr/^with a title, refused: write: Video::Frames refused: Video::Frames is not here at /m, 'and writing with something for the video to say');
    like($out, qr/^refused: play: the frames could not be shown at /m, 'and playing says the frames could not be shown');
    like($out, qr/^no file was made$/m, 'and no file is made');

    $out = loaded_with(q{BEGIN { $INC{'Video/Frames.pm'} = __FILE__; *Video::Frames::_abi_ptr = sub { 0 } }});
    unlike($out, qr/^loaded$/m, 'nor with one that gives no table and no reason');
    like($out, qr/^Video::Kaleidoscope needs Video::Frames, and could not have it: it gave no table/m, 'which is said as well');
}

done_testing;
