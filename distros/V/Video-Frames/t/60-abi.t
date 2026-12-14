#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Config;
use Cwd ();
use Errno ();
use File::Copy ();
use File::Spec;
use File::Temp ();
use FindBin ();
use Video::Frames qw(coded planes rgba reader);

# Video::Frames from another extension's C. A second extension, written as a
# stranger would write one, is built here against the header that
# ExtUtils::Configure points it at and against nothing else, loaded beside
# Video::Frames, and made to call every member of the table.
#
# It is a separate compilation, so it is also what proves that the header
# and the table agree about where every member is.

eval { alarm 900 };

require(File::Spec->catfile($FindBin::Bin, 'frames.pl'));

sub said { my ($code) = @_; return eval { $code->(); 1 } ? 'no croak' : $@ }

my @members = qw(error_message planes_from_rgba rgba_from_planes free_planes coded
                 writer_begin writer_frame writer_end writer_abandon
                 reader_open reader_frame reader_close
                 player_begin player_size player_frame player_end player_next
                 writer_begin_with writer_frame_with meta_open meta_item meta_close
                 reader_meta reader_frame_data amend);

# ---- asking for the table ----------------------------------------------------

my $version = Video::Frames::_abi_version();
is($version, 1, 'the table is at version 1');
my ($size) = said(sub { Video::Frames::_abi_ptr($version, 4294967295) }) =~ /and this one is (\d+) at /;
ok($size, 'asked for a table longer than any, it says how long it is') or BAIL_OUT('the table gives no size');
is(($size - 8) / @members, $Config{ptrsize}, "which is its two numbers and twenty-five pointers ($size bytes)");
diag("the table is $size bytes where a pointer is $Config{ptrsize}");

my $at = Video::Frames::_abi_ptr($version, $size);
ok($at != 0, 'asked for at its own version and size, it is given');
is(Video::Frames::_abi_ptr($version, $size), $at, 'at the same address every time');
is(Video::Frames::_abi_ptr(1, 8), $at, 'and at that address to one who asks for less of it');
my ($above, $longer) = ($version + 1, $size + 1);
like(said(sub { Video::Frames::_abi_ptr($above, $size) }),
    qr/\AVideo::Frames: version $above of the C interface was asked for and this is version $version at /,
    'a version one above its own is refused, and both numbers are named');
like(said(sub { Video::Frames::_abi_ptr($version, $longer) }),
    qr/\AVideo::Frames: a C interface table of $longer bytes was asked for and this one is $size at /,
    'a table one byte longer than its own is refused, and both numbers are named');
like(said(sub { Video::Frames::_abi_ptr($_, 8) }), qr/\A_abi_ptr: the version is a whole number from 1 to 4294967295 at /, 'not a version to ask for') for 0, -1, 1.5, 'one';
like(said(sub { Video::Frames::_abi_ptr(1, $_) }), qr/\A_abi_ptr: the size is a whole number from 8 to 4294967295 at /, 'not a size to ask for') for 0, 7, 'eight';

# ---- the header a consumer is given ------------------------------------------

my $given = eval { require ExtUtils::Configure; ExtUtils::Configure->provider('Video::Frames', no_sibling => 1) };
ok($given && $given->{from} eq 'record', 'Video::Frames says where its header is, in the record ExtUtils::Configure reads')
    or BAIL_OUT('no record of Video::Frames: ' . ($@ || 'none was found'));
my $header = File::Spec->catfile($given->{dir}, 'vidfrm_abi.h');
ok(-f $header, 'and vidfrm_abi.h is beside it') or BAIL_OUT("no $header");
my $text = do { open my $in, '<', $header or die; local $/; <$in> };
is_deeply([ $text =~ /^#\s*include\s+(\S+)/mg ], [ '<stddef.h>', '<stdint.h>' ], 'the header stands alone');
my ($table) = $text =~ /typedef struct \{\n(\s*\/\* The version of this table.*?)\} vidfrm_abi;/s;
is_deeply([ ($table // '') =~ /\(\*(\w+)\)\(/g ], \@members, 'its table has twenty-five members, in the order they were added');
my %number = $text =~ /^#define\s+(VIDFRM_ABI_\w+)\s+(\d+)\b/mg;
my %engine = Video::Frames::_errors();
my @names = sort grep { /\AVIDFRM_ABI_(?:OK\z|E_)/ } keys %number;
is(scalar @names, 7, 'it numbers seven answers');

# ---- a consumer, built as one would be built ---------------------------------

my $source = File::Spec->catdir(Cwd::abs_path($FindBin::Bin), 'abi-consumer');
ok(-f File::Spec->catfile($source, 'VidfrmConsumer.xs') && -f File::Spec->catfile($source, 'Makefile.PL'),
    'the consumer\'s two files are here') or BAIL_OUT("no consumer in $source");

sub in_path {
    my ($program) = @_;
    return 1 if File::Spec->file_name_is_absolute($program) && -e $program;
    my @suffix = ('', $^O eq 'MSWin32' ? split /;/, ($ENV{PATHEXT} || '.COM;.EXE;.BAT;.CMD') : ());
    for my $dir (File::Spec->path) {
        return 1 if grep { -f File::Spec->catfile($dir, "$program$_") } @suffix;
    }
    return 0;
}

my $why_not = !$Config{usedl}                             ? 'this perl loads no extension at run time'
            : !$Config{make} || !in_path($Config{make})   ? 'there is no ' . ($Config{make} || 'make') . ' to build one with'
            : !eval { require ExtUtils::Configure; 1 }    ? 'ExtUtils::Configure is not here'
            :                                               '';
if ($why_not) {
    diag("no consumer was built: $why_not");
    done_testing;
    exit;
}

# Built beside this file where that can be written to: what is built is
# loaded, and a temporary directory may be one that nothing can be loaded
# from. On Windows a loaded file cannot be removed, so there it is built
# where it does no harm to leave it.
my $build = $^O ne 'MSWin32' && $^O ne 'cygwin'
    && eval { File::Temp::tempdir('abi-build-XXXXXX', DIR => Cwd::abs_path($FindBin::Bin), CLEANUP => 1) }
    || File::Temp::tempdir(CLEANUP => 1);
for my $file ('Makefile.PL', 'VidfrmConsumer.xs') {
    File::Copy::copy(File::Spec->catfile($source, $file), File::Spec->catfile($build, $file)) or die "cannot copy $file: $!";
}

my $log = '';
{
    # The consumer finds Video::Frames as ExtUtils::Configure finds any
    # provider: a checkout beside it where there is one, and otherwise
    # through the directories perl looks in. A make that is
    # running this test must not hand its own flags to the one run here.
    local %ENV = %ENV;
    delete @ENV{qw(MAKEFLAGS MFLAGS MAKELEVEL MAKEOVERRIDES)};
    $ENV{PERL5LIB} = join $Config{path_sep}, map { File::Spec->rel2abs($_) } grep { !ref && -d } @INC;
    $ENV{PERL_MM_USE_DEFAULT} = 1;
    my $back = Cwd::getcwd();
    chdir $build or die "cannot enter $build: $!";
    $log = `"$^X" Makefile.PL 2>&1`;
    $log .= `"$Config{make}" 2>&1` if $? == 0;
    my $status = $?;
    chdir $back or die "cannot return to $back: $!";
    is($status, 0, 'a consumer that is given only what ExtUtils::Configure gives it configures and builds') or do {
        diag($log);
        done_testing;
        exit;
    };
}
if ($ENV{RELEASE_TESTING}) {
    unlike($log, qr/warning:/i, 'without a warning from the compiler') or diag($log);
}

unshift @INC, File::Spec->catdir($build, 'blib', 'arch');
require DynaLoader;
ok(eval { DynaLoader::bootstrap_inherit('VidfrmConsumer', '0.01'); 1 }, 'and loads beside Video::Frames, asking for the table as the header says to')
    or do { diag($@); done_testing; exit };

my @sizes = VidfrmConsumer::table();
is_deeply([ @sizes[ 0 .. 2 ] ], [ $version, $size, $size ], 'the table it was given is the one Video::Frames has, and its header declares one of that size');
diag("the sizes of the structures here: planes $sizes[3], how $sizes[4], info $sizes[5], written $sizes[6], show $sizes[7]");
is_deeply([ @sizes[ 4 .. 7 ] ], [ 52, 20, 16, 20 ], 'the four structures with no pointer in them are the same size on every machine');
ok(VidfrmConsumer::has_last(), 'and it has its first member and its last');

# Words for every answer, as the engine has them.
is_deeply([ map { VidfrmConsumer::words($number{$_}) } @names ],
          [ map { (my $theirs = $_) =~ s/_ABI//; $engine{$theirs} } @names ], 'the words of every answer are the engine\'s, by the header\'s numbers');
is(VidfrmConsumer::words(99), 'unknown error', 'and a number that is no answer has words too');

# ---- a video written, read back, and every frame exact -----------------------

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub held { opendir my $d, $dir or die; return [ sort grep { !/^\.\.?$/ } readdir $d ] }

my @frames = map { TestFrames::frame($_, 64, 48) } TestFrames::names();
{
    my @wrote = VidfrmConsumer::write_video(path('c.mp4'), \@frames, 64, 48, 60);
    is_deeply([ @wrote[ 0, 1, 3 ] ], [ 0, 0, scalar @frames ], 'from the consumer\'s C a video of the test frames is written');
    is($wrote[2], -s path('c.mp4'), 'as long as it says');
    like($wrote[4], qr/\A\d\d\z/, 'at a level');
    my ($code, $why, $width, $height, $upper, $lower, $count, @read) = VidfrmConsumer::read_video(path('c.mp4'));
    my $last = pop @read;
    is_deeply([ $code, $why, $width, $height, $upper, $lower, $count, $last ], [ 0, 0, 64, 48, 30, 1, scalar(@frames), 0 ], 'and read back: its size, a rate of 30 to 1 that was not given, its count');
    my $wrong = 0;
    for my $n (0 .. $#frames) {
        my $want = coded($frames[$n], width => 64, height => 48, quality => 60);
        $wrong++ if ($read[$n] // '') ne $want->{y} . $want->{cb} . $want->{cr};
    }
    is($wrong, 0, 'each frame is exactly coded() of what went in');
    # The same file, read from Perl.
    my $back = reader(path('c.mp4'));
    is($back->frame(3), rgba(coded($frames[3], width => 64, height => 48, quality => 60)), 'and Perl reads the file the consumer wrote');
}

# coded, and colour, through the table.
{
    my ($code, $got) = VidfrmConsumer::coded($frames[5], 64, 48, 60);
    my $want = coded($frames[5], width => 64, height => 48, quality => 60);
    is_deeply([ $code, $got ], [ 0, $want->{y} . $want->{cb} . $want->{cr} ], 'coded through the table is coded from Perl');
    ($code, $got) = VidfrmConsumer::coded($frames[5], 64, 48, 0);
    $want = coded($frames[5], width => 64, height => 48);
    is($got, $want->{y} . $want->{cb} . $want->{cr}, 'a quality of 0 asks for this module\'s own choice, which is 70');
    is_deeply([ VidfrmConsumer::coded($frames[5], 63, 48, 60) ], [ 1, 1 ], 'an odd width is refused, and the planes hold noughts');
    my ($made, $planes, $back_code, $back, $freed) = VidfrmConsumer::colour($frames[5], 64, 48);
    my $p = planes($frames[5], width => 64, height => 48);
    is_deeply([ $made, $planes, $back_code, $freed ], [ 0, $p->{y} . $p->{cb} . $p->{cr}, 0, 1 ], 'planes_from_rgba gives what planes gives, and free_planes leaves noughts');
    is($back, rgba($p), 'and rgba_from_planes gives what rgba gives');
    is_deeply([ VidfrmConsumer::colour($frames[5], 64, 14) ], [ 1, 1 ], 'a height of 14 is refused');
}

# A how of each size: under 12 is refused, and from there each member is
# read exactly when its last byte is inside the size.
{
    my $frame = TestFrames::frame('discs', 16, 16);
    my $at_70 = do { my $c = coded($frame, width => 16, height => 16); $c->{y} . $c->{cb} . $c->{cr} };
    my $at_1  = do { my $c = coded($frame, width => 16, height => 16, quality => 1); $c->{y} . $c->{cb} . $c->{cr} };
    isnt($at_1, $at_70, 'a frame coded at quality 1 is not the frame coded at 70');
    my %got;
    for my $size (0 .. 40) {
        my ($code, $y) = VidfrmConsumer::how_of_size($frame, $size);
        $got{$size} = $code ? "refused $code" : $y eq $at_70 ? 'quality not read' : $y eq $at_1 ? 'quality read' : 'something else';
    }
    is_deeply([ map { $got{$_} } 0 .. 11 ], [ ('refused 1') x 12 ], 'a how of under 12 bytes is refused');
    is_deeply([ map { $got{$_} } 12 .. 27 ], [ ('quality not read') x 16 ], 'from 12 to 27 bytes the quality, which ends at byte 28, is not read');
    is_deeply([ map { $got{$_} } 28 .. 31 ], [ ('quality read') x 4 ], 'from 28 it is, and the coding, which ends at byte 32, is not');
    is_deeply([ map { $got{$_} } 32 .. 40 ], [ ('refused 1') x 9 ], 'and from 32 the coding is read, and one that is not 1 is refused, however much longer the how says it is');
}

# Every member with a NULL in each place a pointer goes.
{
    my ($tried, $refused, $filled) = VidfrmConsumer::nulls(path('null.mp4'), TestFrames::frame('discs', 16, 16));
    is($refused, $tried, "a NULL in each of $tried places a pointer goes is refused");
    is($tried, 28, 'which is every place there is: twenty-eight');
    ok($filled, 'and what a member was to fill holds noughts and a NULL, and why holds 0');
    is_deeply(held(), ['c.mp4'], 'with no file left behind');
}

# What the system will not have written or read.
{
    my @wrote = VidfrmConsumer::write_video(path('no', 'such', 'x.mp4'), [ $frames[0] ], 64, 48, 60);
    is_deeply([ @wrote[ 0, 1 ] ], [ 5, Errno::ENOENT ], 'a video in no directory could not be written, and why is the system\'s number');
    is_deeply([ @wrote[ 2 .. 4 ] ], [ 0, 0, 0 ], 'with nothing said of a file that was not made');
    my @read = VidfrmConsumer::read_video(path('nothing.mp4'));
    is_deeply([ @read[ 0, 1 ] ], [ 4, Errno::ENOENT ], 'a video that is not there could not be read, and why is the system\'s number');
    is_deeply([ @read[ 2 .. 6 ] ], [ 0, 0, 0, 0, 0 ], 'and its info holds noughts');
    @read = VidfrmConsumer::read_video(__FILE__);
    is_deeply([ @read[ 0, 1 ] ], [ 3, 0 ], 'a file of words is no video, which is no reason of the system\'s');
    @read = VidfrmConsumer::read_video(path('c.mp4'), 64 * 48 - 1);
    is($read[0], 3, 'a reader that will hold fewer pixels than a frame has is refused');
    @wrote = VidfrmConsumer::write_video(path('short.mp4'), [ @frames[ 0, 1 ] ], 64, 48, 60, 3);
    is_deeply([ @wrote[ 0, 1 ] ], [ 1, 0 ], 'a video ended before its count is refused, for no reason of the system\'s');
    @wrote = VidfrmConsumer::write_video(path('over.mp4'), [ @frames[ 0 .. 2 ] ], 64, 48, 60, 2);
    is($wrote[0], 1, 'and so is a frame past it');
    is_deeply(held(), ['c.mp4'], 'and neither leaves a file');
}

# Memory that runs out at each asking, through the table.
{
    Video::Frames::_allocator_hook(-1);
    VidfrmConsumer::write_video(path('m.mp4'), [ @frames[ 0, 1 ] ], 64, 48, 60);
    VidfrmConsumer::read_video(path('m.mp4'));
    my $askings = Video::Frames::_allocator_calls();
    my ($wrong, $held) = (0, 0);
    for my $n (0 .. $askings - 1) {
        Video::Frames::_allocator_hook($n);
        my @wrote = VidfrmConsumer::write_video(path('m2.mp4'), [ @frames[ 0, 1 ] ], 64, 48, 60);
        my @read = $wrote[0] ? (2) : VidfrmConsumer::read_video(path('m2.mp4'));
        $wrong++ unless $wrote[0] == 2 || $read[0] == 2 || $read[-1] == 2;
        $held++ if Video::Frames::_allocator_live();
        unlink path('m2.mp4');
    }
    Video::Frames::_allocator_restore();
    is($wrong, 0, "a video written and read through the table, with memory that runs out at each of $askings askings: no memory is the answer each time");
    is($held, 0, 'and nothing is left held');
}

# With no terminal a player answers that there is none.
SKIP: {
    skip 'this test is run at a terminal', 1 if -t STDOUT;
    is_deeply([ VidfrmConsumer::player() ], [ 6, 1, 0 ], 'player_begin with no terminal answers that there is nothing to show a frame on, and player_next of no player is 0');
}

done_testing;
