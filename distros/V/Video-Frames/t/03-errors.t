#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Errno ();
use Video::Frames qw(writer reader player planes rgba coded);

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, 'frames.pl'));

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }

# Every mistake is answered in words that say what was expected. Each is
# raised here, and the words raised are held to the words the sources have:
# every croak of a function a person calls is raised by something below,
# and nothing below raises words the sources do not have.

my $frame = TestFrames::frame('discs', 16, 16);
my %size = (width => 16, height => 16);
my @raised;

sub said {
    my ($what, $code, $want) = @_;
    my $lived = eval { $code->(); 1 };
    my $words = $lived ? '' : $@;
    $words =~ s/ at \S+ line \d+\.\n\z//;
    push @raised, $words unless $lived;
    like($words, $want, $what);
}

# A video to read back.
{
    my $video = writer(path('whole.mp4'), %size, frames => 2);
    $video->frame($frame) for 1, 2;
    $video->end;
}

# A path that is a number is a path.
{
    my $number = 20261205;
    my $cwd = do { require Cwd; Cwd::getcwd() };
    chdir $dir or die "cannot go to $dir: $!";
    my $video = eval { writer($number, %size, frames => 1) };
    ok($video, 'a path that is a number and nothing else is taken') or diag $@;
    $video->frame($frame) if $video;
    is(eval { $video->end->{frames} }, 1, 'and the video is written to it');
    ok(-s "$number", 'under the name the number has as text');
    is(eval { reader($number)->info->{frames} }, 1, 'and is read back by the number');
    chdir $cwd or die "cannot go back to $cwd: $!";
}

# writer.
said('a width that is odd', sub { writer(path('x.mp4'), width => 17, height => 16, frames => 1) }, qr/\Awriter: width is an even whole number from 16 to 4096\z/);
said('a height that is too large', sub { writer(path('x.mp4'), width => 16, height => 4098, frames => 1) }, qr/\Awriter: height is an even whole number from 16 to 4096\z/);
said('a width that is a word', sub { writer(path('x.mp4'), width => 'wide', height => 16, frames => 1) }, qr/\Awriter: width is an even whole number/);
said('no width', sub { writer(path('x.mp4'), height => 16, frames => 1) }, qr/\Awriter needs width\z/);
said('no height', sub { writer(path('x.mp4'), width => 16, frames => 1) }, qr/\Awriter needs height\z/);
said('no frames', sub { writer(path('x.mp4'), %size) }, qr/\Awriter needs frames\z/);
said('no frames at all', sub { writer(path('x.mp4'), %size, frames => 0) }, qr/\Awriter: frames is a whole number from 1 to 4294967295\z/);
said('frames that are a fraction', sub { writer(path('x.mp4'), %size, frames => 2.5) }, qr/\Awriter: frames is a whole number from 1 to 4294967295\z/);
said('a quality of 101', sub { writer(path('x.mp4'), %size, frames => 1, quality => 101) }, qr/\Awriter: quality is a whole number from 1 to 100\z/);
said('a quality of 0', sub { writer(path('x.mp4'), %size, frames => 1, quality => 0) }, qr/\Awriter: quality is a whole number from 1 to 100\z/);
said('a coding that is not 1', sub { writer(path('x.mp4'), %size, frames => 1, coding => 2) }, qr/\Awriter: coding is 1\z/);
said('a rate of 0', sub { writer(path('x.mp4'), %size, frames => 1, rate => 0) }, qr/\Awriter: rate is a whole number from 1 to 2147483647, or a list of two of them\z/);
said('a rate of three numbers', sub { writer(path('x.mp4'), %size, frames => 1, rate => [ 30, 1, 1 ]) }, qr/\Awriter: rate is a whole number/);
said('a rate with a word in it', sub { writer(path('x.mp4'), %size, frames => 1, rate => [ 30, 'one' ]) }, qr/\Awriter: rate is a whole number/);
said('a name that is not known', sub { writer(path('x.mp4'), %size, frames => 1, colour => 'full') }, qr/\Awriter: no argument is called colour\z/);
said('a name of the tests\' doors', sub { writer(path('x.mp4'), %size, frames => 1, plain => 1) }, qr/\Awriter: no argument is called plain\z/);
said('a name with no value', sub { writer(path('x.mp4'), %size, 'frames') }, qr/\Awriter takes name and value pairs\z/);
said('a video longer than a file can say', sub { writer(path('x.mp4'), %size, frames => 4294967295, rate => [ 1, 2 ]) }, qr/\Awriter: a video of 4294967295 frames at that rate is longer than a file can say\z/);
said('more frames than a file can hold', sub { writer(path('x.mp4'), %size, frames => 2000000000) }, qr/\Awriter: a video of 2000000000 frames is longer than a file can hold\z/);
said('a path in no directory', sub { writer(path('no', 'such', 'x.mp4'), %size, frames => 1) }, qr/\Awriter: .*x\.mp4 could not be written: \S/);
said('a path with a zero byte in it', sub { writer(path("x\0y.mp4"), %size, frames => 1) }, qr/\Awriter: a path is at least one byte, and none of them a zero byte\z/);
said('no path', sub { writer('', %size, frames => 1) }, qr/\Awriter: a path is at least one byte/);
said('a path that is undef', sub { no warnings; writer(undef, %size, frames => 1) }, qr/\Awriter: a path is bytes, and undef was given\z/);
said('a path that is a reference', sub { writer([], %size, frames => 1) }, qr/\Awriter: a path is bytes, and a reference was given\z/);
said('a path with a character above 255', sub { writer(path("x\x{263A}.mp4"), %size, frames => 1) }, qr/\Awriter: a path is bytes, and this has a character above 255 in it\z/);
{
    Video::Frames::_allocator_hook(0);
    said('no memory for a writer', sub { writer(path('x.mp4'), %size, frames => 1) }, qr/\Awriter: no memory, or no room left\z/);
    Video::Frames::_allocator_restore();
}

# A writer's methods.
{
    my $video = writer(path('y.mp4'), %size, frames => 2);
    said('a frame of the wrong length', sub { $video->frame('twelve bytes') }, qr/\Aframe: a frame of 16 by 16 is 1024 bytes and 12 were given\z/);
    said('a frame that is a reference', sub { $video->frame(\$frame) }, qr/\Aframe: a frame is bytes, and a reference was given\z/);
    said('a frame that is undef', sub { $video->frame(undef) }, qr/\Aframe: a frame is bytes, and undef was given\z/);
    said('a frame with a character above 255', sub { $video->frame(("\x{100}") x 1 . substr $frame, 1) }, qr/\Aframe: a frame is bytes, and this has a character above 255 in it\z/);
    $video->frame($frame);
    said('an end before the count', sub { $video->end }, qr/\Aend: 1 of 2 frames were written\z/);
    said('a frame after that', sub { $video->frame($frame) }, qr/\Aframe: the video has been ended\z/);
    said('an end after that', sub { $video->end }, qr/\Aend: the video has been ended\z/);
    $video = writer(path('y.mp4'), %size, frames => 1);
    $video->frame($frame);
    said('a frame past the count', sub { $video->frame($frame) }, qr/\Aframe: all 1 frames have been written\z/);
    $video->end;
    said('a method on what is no writer', sub { Video::Frames::Writer::frame('a word', $frame) }, qr/\Aframe is called on what writer gives\z/);
    said('a writer\'s method on a reader', sub { Video::Frames::Writer::end(reader(path('whole.mp4'))) }, qr/\Aend is called on what writer gives\z/);
    said('abandon on a hash blessed by hand', sub { Video::Frames::Writer::abandon(bless {}, 'Video::Frames::Writer') }, qr/\Aabandon is called on what writer gives\z/);
    # A disk that fails under a frame, and under the end.
    $video = writer(path('z.mp4'), %size, frames => 2);
    Video::Frames::_filing_hook(0, Errno::ENOSPC);
    said('a disk that fills under a frame', sub { $video->frame($frame) }, qr/\Aframe: .*z\.mp4 could not be written: \S/);
    Video::Frames::_filing_restore();
    $video = writer(path('z.mp4'), %size, frames => 1);
    $video->frame($frame);
    Video::Frames::_filing_hook(0, Errno::ENOSPC);
    said('and under the end', sub { $video->end }, qr/\Aend: .*z\.mp4 could not be written: \S/);
    Video::Frames::_filing_restore();
    $video = writer(path('z.mp4'), %size, frames => 2);
    Video::Frames::_allocator_hook(0);
    Video::Frames::_allocator_restore();
}

# reader.
said('a file that is no video', sub { reader(__FILE__) }, qr/\Areader: .*03-errors\.t is not a video of a kind read here\z/);
said('a file that is not there', sub { reader(path('nothing.mp4')) }, qr/\Areader: .*nothing\.mp4 could not be read: \S/);
said('a most that is under nought', sub { reader(path('whole.mp4'), most => -1) }, qr/\Areader: most is a whole number from 0 to 9007199254740992\z/);
said('a most that is a word', sub { reader(path('whole.mp4'), most => 'plenty') }, qr/\Areader: most is a whole number/);
said('a most of fewer pixels than the video has', sub { reader(path('whole.mp4'), most => 255) }, qr/\Areader: .*whole\.mp4 is not a video of a kind read here\z/);
said('a name a reader does not know', sub { reader(path('whole.mp4'), least => 1) }, qr/\Areader: no argument is called least\z/);
said('a path of a reader with a zero byte', sub { reader("a\0b") }, qr/\Areader: a path is at least one byte, and none of them a zero byte\z/);
{
    Video::Frames::_allocator_hook(0);
    said('no memory for a reader', sub { reader(path('whole.mp4')) }, qr/\Areader: no memory, or no room left\z/);
    Video::Frames::_allocator_restore();
    my $back = reader(path('whole.mp4'));
    said('a frame past the last', sub { $back->frame(2) }, qr/\Aframe: there are 2 frames, numbered from 0\z/);
    said('a frame under the first', sub { $back->frame(-1) }, qr/\Aframe: there are 2 frames, numbered from 0\z/);
    said('planes past the last', sub { $back->planes(7) }, qr/\Aplanes: there are 2 frames, numbered from 0\z/);
    said('a frame that is a word', sub { $back->planes('first') }, qr/\Aplanes: there are 2 frames, numbered from 0\z/);
    said('a reader\'s method on a word', sub { Video::Frames::Reader::info('a word') }, qr/\Ainfo is called on what reader gives\z/);
    Video::Frames::_allocator_hook(0);
    said('no memory for a frame', sub { $back->frame(0) }, qr/\Aframe: no memory, or no room left\z/);
    Video::Frames::_allocator_restore();
    Video::Frames::_filing_hook(0, Errno::EIO);
    said('a file that fails under a frame', sub { $back->planes(1) }, qr/\Aplanes: .*whole\.mp4 could not be read: \S/);
    Video::Frames::_filing_restore();
    # A frame damaged in the file.
    open my $in, '<:raw', path('whole.mp4') or die;
    my $bytes = do { local $/; <$in> };
    close $in;
    substr($bytes, -40, 30) = "\xFF" x 30;
    open my $out, '>:raw', path('damaged.mp4') or die;
    print {$out} $bytes;
    close $out;
    my $damaged = reader(path('damaged.mp4'));
    said('a frame that is damaged', sub { $damaged->frame(1) }, qr/\Aframe: frame 1 of .*damaged\.mp4 is not a frame of a kind read here\z/);
}

# planes, rgba and coded.
said('planes of a frame of the wrong length', sub { planes('short', %size) }, qr/\Aplanes: a frame of 16 by 16 is 1024 bytes and 5 were given\z/);
said('planes with no height', sub { planes($frame, width => 16) }, qr/\Aplanes needs height\z/);
said('planes with a quality', sub { planes($frame, %size, quality => 70) }, qr/\Aplanes: no argument is called quality\z/);
said('planes of an odd width', sub { planes($frame, width => 15, height => 16) }, qr/\Aplanes: width is an even whole number from 16 to 4096\z/);
said('rgba of what is no hash', sub { rgba($frame) }, qr/\Argba: planes are a hash of width, height, y, cb and cr\z/);
said('rgba of a hash with no cr', sub { rgba({ width => 16, height => 16, y => 'y', cb => 'b' }) }, qr/\Argba: planes are a hash of width, height, y, cb and cr\z/);
said('rgba of planes of an odd width', sub { rgba({ width => 15, height => 16, y => 'y', cb => 'b', cr => 'r' }) }, qr/\Argba: the width and the height of planes are even\z/);
said('rgba of planes of no width', sub { rgba({ width => 0, height => 16, y => 'y', cb => 'b', cr => 'r' }) }, qr/\Argba: width is a whole number from 2 to 65535\z/);
said('rgba of planes of the wrong length', sub { rgba({ width => 16, height => 16, y => 'y' x 256, cb => 'b' x 64, cr => 'r' x 63 }) },
     qr/\Argba: planes of 16 by 16 are 256 bytes of y and 64 each of cb and cr\z/);
said('rgba of a plane that is a reference', sub { rgba({ width => 16, height => 16, y => [], cb => 'b', cr => 'r' }) }, qr/\Argba: y is bytes, and a reference was given\z/);
said('coded of a frame of the wrong length', sub { coded($frame . 'x', %size) }, qr/\Acoded: a frame of 16 by 16 is 1024 bytes and 1025 were given\z/);
said('coded with a quality of 200', sub { coded($frame, %size, quality => 200) }, qr/\Acoded: quality is a whole number from 1 to 100\z/);
said('coded with a name it does not know', sub { coded($frame, %size, most => 1) }, qr/\Acoded: no argument is called most\z/);
{
    Video::Frames::_allocator_hook(0);
    said('no memory for planes', sub { planes($frame, %size) }, qr/\Aplanes: no memory, or no room left\z/);
    Video::Frames::_allocator_hook(0);
    said('no memory for coded', sub { coded($frame, %size) }, qr/\Acoded: no memory, or no room left\z/);
    Video::Frames::_allocator_restore();
}

# player. Where there is no terminal it gives undef, and a mistake is
# still said.
said('a player with a rate of nothing', sub { player(rate => 0) }, qr/\Aplayer: rate is a whole number from 1 to 2147483647, or a list of two of them\z/);
said('a player with a name it does not know', sub { player(speed => 2) }, qr/\Aplayer: no argument is called speed\z/);
said('a player with a descriptor that is a word', sub { player(out => 'screen') }, qr/\Aplayer: out is a whole number from 0 to 2147483647\z/);
said('a player\'s method on a word', sub { Video::Frames::Player::size('a word') }, qr/\Asize is called on what player gives\z/);

# An argument changed while the others are read: a tied value whose FETCH
# empties the frame it was given beside.
{
    package Video::Frames::Test::Spoil;
    sub TIESCALAR { my ($class, $target) = @_; return bless { target => $target }, $class }
    sub FETCH { my ($self) = @_; ${ $self->{target} } = []; return 16 }
}
{
    my $mine = $frame;
    tie my $width, 'Video::Frames::Test::Spoil', \$mine;
    said('an argument changed while the others are read', sub { coded($mine, width => $width, height => 16) },
         qr/\Aan argument was changed while the others were being read\z/);
}

# A name freed while its value is read: a tied value whose FETCH frees the
# scalar the name beside it is in.
{
    package Video::Frames::Freer;
    our $name;
    sub TIESCALAR { bless [], shift }
    sub FETCH { undef $name; 16 }
    package main;
    $Video::Frames::Freer::name = 'width';
    tie my $width, 'Video::Frames::Freer';
    said('a name freed while its value is read', sub { planes($frame, $Video::Frames::Freer::name => $width, height => 16) },
         qr/\Aan argument was changed while the others were being read\z/);
}

# A number is a whole number and nothing else, however it is written.
{
    for my $width ('16', ' 16', '16 ', '+16', '16.0', '16.000', '16.', 16.0, do { my $s = '16'; my $n = $s + 0; $s }) {
        my $video = eval { writer(path('number.mp4'), width => $width, height => 16, frames => 1) };
        ok($video, "a width written \"$width\" is 16") or diag $@;
        $video->abandon if $video;
    }
    my $word = 'wide';
    { no warnings; my $used = $word + 0 }
    for my $case ([ '-16', 'under nought' ], [ '16.5', 'a fraction as text' ], [ '16x', 'digits and a letter' ], [ '1 6', 'two numbers' ], [ '', 'nothing' ], [ '+', 'a sign alone' ],
                  [ '99999999999999999999', 'too long for a number' ], [ [], 'a reference' ], [ $word, 'a word that was once used as a number' ],
                  [ 18446744073709551615, 'the largest whole number a perl may hold' ], [ 1e300, 'a number past every whole number' ], [ 9**9**9, 'infinity' ],
                  [ 9**9**9 - 9**9**9, 'what is no number' ], [ 16.5, 'a fraction' ], [ -16, 'a number under nought' ]) {
        my ($width, $what) = @$case;
        said("a width that is $what", sub { writer(path('number.mp4'), width => $width, height => 16, frames => 1) }, qr/\Awriter: width is an even whole number from 16 to 4096\z/);
    }
    said('a rate that is a word', sub { writer(path('number.mp4'), %size, frames => 1, rate => 'fast') }, qr/\Awriter: rate is a whole number/);
    said('a rate that is a hash', sub { writer(path('number.mp4'), %size, frames => 1, rate => {}) }, qr/\Awriter: rate is a whole number/);
}

# A handle with something of perl's own hung on it, and nothing of this
# module's.
{
    my $searched = 'a string that was searched';
    pos($searched) = 3;
    said('a method on a scalar with something else hung on it', sub { (bless \$searched, 'Video::Frames::Writer')->end }, qr/is called on what writer gives|is not a writer|writer/);
}

# The two lists. A croak of the sources is its words with a pattern where
# a number or a name is put in.
{
    my @sources = ('Frames.xs', map { "xs/$_.xs" } qw(surface writer reader player));
    my (%source, @unraised);
    for my $file (@sources) {
        open my $in, '<', $file or do { plan skip_all => "the sources are not here: $file" if 0; next };
        my $text = do { local $/; <$in> };
        close $in;
        # Only what a person can reach: the helpers and the functions of
        # the surface. The doors of the tests are in other files.
        while ($text =~ /\bcroak\(\s*((?:"(?:[^"\\]|\\.)*"\s*)+)/g) {
            my $words = join '', $1 =~ /"((?:[^"\\]|\\.)*)"/g;
            $source{$words} = 1;
        }
        while ($text =~ /static const char \*const words = "((?:[^"\\]|\\.)*)"/g) {
            $source{$1} = 1;
        }
    }
    SKIP: {
        skip 'the sources are not beside the tests', 2 unless keys %source;
        delete $source{'%s'};
        delete $source{$_} for grep { /^_/ } keys %source;
        my %pattern;
        for my $words (keys %source) {
            my $p = join '.*', map { quotemeta } split /%(?:s|lu|ld|d|u)/, $words, -1;
            $pattern{$words} = qr/\A$p\z/s;
        }
        # What can only be said with a terminal, or with a perl of another
        # kind, is named here and is not raised.
        my %not_raised = (
            'player: one player plays at a time' => 'a second player needs a first, which needs a terminal',
            '%s: the player has been ended' => 'a player needs a terminal',
            'a reference is not bytes' => 'said by the doors of the tests alone: a function of the surface says it in its own words first',
            '%s: frames are a list' => 'said by the doors of the tests alone',
            '%s: frame %ld is not there' => 'said by the doors of the tests alone',
            '%s: a frame of %lu by %lu is longer than a string can be here' => 'a perl that counts a string in 32 bits, and planes of a thousand million samples',
        );
        for my $words (sort keys %source) {
            next if $not_raised{$words} || $words =~ /^(?:kind|size|frame|key|next): the player has been ended$/;
            push @unraised, $words unless grep { $_ =~ $pattern{$words} } @raised;
        }
        is_deeply(\@unraised, [], 'every croak the sources have is raised by a test above') or diag(join "\n", @unraised);
        my @unknown = grep { my $r = $_; !grep { $r =~ $_ } values %pattern, qr/\A(?:writer|frame|end|reader|planes|coded): (?:no memory|invalid)/ } @raised;
        is_deeply(\@unknown, [], 'and every croak raised is one the sources have') or diag(join "\n", @unknown);
        cmp_ok(scalar keys %source, '>=', 30, scalar(keys %source) . ' croaks are in the sources');
    }
}

done_testing;
