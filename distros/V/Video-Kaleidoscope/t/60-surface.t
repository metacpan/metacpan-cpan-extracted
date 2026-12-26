#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Config;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Video::Kaleidoscope qw(kaleidoscope);

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, $_)) for qw(kaleidoscopes.pl scene-text.pl);

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }

my @colours = ('#ff0044', '#ffd400', '#0b3d91');
my %small = (colours => \@colours, seed => 'tulip', size => 64, seconds => 1);

# What a kaleidoscope is.
{
    my $k = kaleidoscope(%small);
    isa_ok($k, 'Video::Kaleidoscope', 'what kaleidoscope gives');
    require Scalar::Util;
    is(Scalar::Util::reftype($k), 'SCALAR', 'which is a scalar and holds nothing a caller can change');
    is(${$k}, undef, 'the scalar itself is undef');
}

# about is what the seed chose.
for my $seed (SceneText::seeds()) {
    my ($text, $count) = @$seed;
    my @given = map { sprintf '#%02x%02x%02x', 40 * $_ % 256, 255 - 15 * $_, 97 * $_ % 256 } 1 .. $count;
    my $k = kaleidoscope(colours => \@given, seed => $text, size => 120, seconds => 2);
    my $about = $k->about;
    my $scene = Video::Kaleidoscope::_scene($text, $count);
    my $m = $scene->{mirrors};
    my $name = 'a seed of ' . length($text) . " bytes with $count colours";
    is($about->{look}, 1, "$name: the look is 1");
    is($about->{mirrors}, $m->{kind}, "its mirrors are the kind the seed chose ($m->{kind})");
    is($about->{shapes}, scalar @{ $scene->{shapes} }, 'with the shapes it chose');
    is($about->{colours}, $count, 'and the colours given');
    is_deeply([ @$about{qw(size seconds quality frames)} ], [ 120, 2, 70, 60 ], 'the settings are those given, with 60 frames');
    is_deeply($about->{rate}, [ 30, 1 ], 'at 30 frames a second');
    if ($m->{kind} eq 'rosette') {
        is_deeply($about->{angle}, [ 180, $m->{copies} ], "a rosette's mirrors are at 180 / $m->{copies} degrees");
        is($about->{copies}, 2 * $m->{copies}, 'which makes twice as many copies');
        is($about->{turn}, $m->{turn}, 'turned as the seed chose');
        is_deeply([ sort keys %$about ], [ qw(angle colours copies frames height look mirrors motion quality rate seconds shapes size threads turn width) ], 'and that is all it says');
    } else {
        my $long = 120 * $m->{part_upper} / $m->{part_lower};
        cmp_ok(abs($about->{cell}[0] - $long), '<=', 2, "a chamber's cell is $about->{cell}[0] pixels long, which is $m->{part_upper}/$m->{part_lower} of the side to the step");
        cmp_ok($about->{cell}[1], '<=', $about->{cell}[0], 'and no higher than it is long');
        is($about->{corner}, $m->{corner}, 'placed by the corner the seed chose');
        is($about->{turn}, ($m->{turn} + ($m->{tall} ? 2 : 0)) % 8, 'and turned as it chose') if $m->{kind} eq 'rectangle';
        is($about->{turn}, $m->{turn}, 'and turned as it chose') if $m->{kind} ne 'rectangle';
        is_deeply([ sort keys %$about ], [ qw(cell colours corner frames height look mirrors motion quality rate seconds shapes size threads turn width) ], 'and that is all it says');
    }
    is_deeply($k->_seen, $scene, 'and the whole scene is the one the seed gives');
}

# The settings a caller does not give.
{
    my $k = kaleidoscope(colours => \@colours, seed => 'tulip');
    my $about = $k->about;
    is_deeply([ @$about{qw(size seconds quality frames)} ], [ 1080, 10, 70, 300 ], 'with no settings a video is 1080 a side, 10 seconds and quality 70');
    is_deeply($about->{rate}, [ 30, 1 ], 'at 30 frames a second, which is 300 frames');
    is_deeply(kaleidoscope(%small, rate => [ 30000, 1001 ])->about->{rate}, [ 30000, 1001 ], 'a rate of two numbers is kept as given');
    is(kaleidoscope(%small, rate => [ 30000, 1001 ], seconds => 10)->about->{frames}, 299, 'and ten seconds of it are 299 frames');
    is(kaleidoscope(%small, size => 16)->about->{size}, 16, 'the least size is 16');
    is(kaleidoscope(%small, size => '64')->about->{size}, 64, 'a size may be the digits in a string');
    is(kaleidoscope(%small, seconds => 3600, rate => 1, size => 16)->about->{frames}, 3600, 'and an hour at a frame a second is 3600 frames');
}

# frame.
{
    my $k = kaleidoscope(%small);
    my $frame = $k->frame(0);
    is(length $frame, 64 * 64 * 4, 'a frame is 4 bytes a pixel at the kaleidoscope\'s size');
    is(length $k->frame(0, size => 200), 200 * 200 * 4, 'and at the size asked for');
    ok(!utf8::is_utf8($frame), 'it is bytes');
    is(scalar(grep { $_ ne "\xff" } map { substr $frame, 4 * $_ + 3, 1 } 0 .. 64 * 64 - 1), 0, 'and every fourth byte is 255');
    is($frame, TestKaleidoscopes::made(colours => \@colours, seed => 'tulip')->frame(0), 'it is the frame the tests of a frame draw');
    is($k->frame('3'), $k->frame(3), 'a frame\'s number may be the digits in a string');
    is($k->frame(29), kaleidoscope(%small)->frame(29), 'the same colours and seed in two handles give the same frame');
    my $changed = $frame;
    substr($changed, 0, 4) = "\0\0\0\0";
    is($k->frame(0), $frame, 'and a frame a caller changed is not the kaleidoscope\'s own');
}

# Colours and seeds, however they are written.
{
    my $frame = kaleidoscope(%small)->frame(4);
    is(kaleidoscope(%small, colours => [ 'ff0044', 'FFD400', '#0B3D91' ])->frame(4), $frame, 'a colour with or without its # and in letters of either size is one colour');
    is(kaleidoscope(%small, colours => [ '#F04', 'ffd400', '0b3d91' ])->frame(4), $frame, '#F04 and ff0044 are one colour');
    isnt(kaleidoscope(%small, colours => [ '#ffd400', '#ff0044', '#0b3d91' ])->frame(4), $frame, 'the order colours are given in is part of the picture');
    is(kaleidoscope(%small, seed => 7)->frame(4), kaleidoscope(%small, seed => '7')->frame(4), 'a seed given as a number and as the same digits in a string are one seed');
    is(kaleidoscope(%small, seed => 1.5)->frame(4), kaleidoscope(%small, seed => '1.5')->frame(4), 'and so are a fraction and its digits');
    isnt(kaleidoscope(%small, seed => 7)->frame(4), kaleidoscope(%small, seed => '07')->frame(4), 'but 7 and 07 are two');
    ok(kaleidoscope(%small, seed => '')->frame(0), 'a seed of no bytes is a seed');
    isnt(kaleidoscope(%small, seed => "a\0b")->frame(4), kaleidoscope(%small, seed => "a\0c")->frame(4), 'and one with a zero byte in it is read to its end');
    my $latin = "caf\xe9";
    my $upgraded = $latin;
    utf8::upgrade($upgraded);
    is(kaleidoscope(%small, seed => $upgraded)->frame(4), kaleidoscope(%small, seed => $latin)->frame(4), 'a seed is its bytes, however perl holds them');
    my $encoded = "tulip \x{263A}";
    utf8::encode($encoded);
    ok(kaleidoscope(%small, seed => $encoded)->frame(0), 'and a seed with a character above 255 is taken once it is encoded');
}

# An argument is fetched once.
{
    package Video::Kaleidoscope::Counted;
    sub TIESCALAR { my ($class, $value) = @_; bless { value => $value, fetched => 0 }, $class }
    sub FETCH { $_[0]{fetched}++; $_[0]{value} }
    sub STORE { }
    package Video::Kaleidoscope::Said;
    use overload '""' => sub { $_[0]{said}++; $_[0]{text} }, fallback => 1;
    package main;

    my $frame = kaleidoscope(%small)->frame(2);
    tie my $seed, 'Video::Kaleidoscope::Counted', 'tulip';
    is(kaleidoscope(%small, seed => $seed)->frame(2), $frame, 'a tied scalar as a seed gives the seed\'s picture');
    is(tied($seed)->{fetched}, 1, 'and is fetched once');
    tie my $colour, 'Video::Kaleidoscope::Counted', '#ffd400';
    is(kaleidoscope(%small, colours => [ '#ff0044', $colour, '#0b3d91' ])->frame(2), $frame, 'a tied scalar as a colour gives the colour\'s picture');
    is(tied($colour)->{fetched}, 1, 'and is fetched once');
    tie my $size, 'Video::Kaleidoscope::Counted', 64;
    is(kaleidoscope(%small, size => $size)->frame(2), $frame, 'a tied scalar as a size is that size');
    is(tied($size)->{fetched}, 1, 'fetched once');
    my $object = bless { text => 'tulip', said => 0 }, 'Video::Kaleidoscope::Said';
    is(kaleidoscope(%small, seed => $object)->frame(2), $frame, 'an object that turns itself into a string is a seed');
    is($object->{said}, 1, 'and is asked for its string once');
    my $path = bless { text => path('object.mp4'), said => 0 }, 'Video::Kaleidoscope::Said';
    my $made = kaleidoscope(%small)->write($path);
    is($path->{said}, 1, 'a path that is such an object is asked once');
    ok(-s path('object.mp4'), 'and the video is written where it says');
}

# Under -T a tainted seed, a tainted colour and a tainted path are read as
# any other. A perl built with no taint support refuses -T or marks nothing
# under it.
SKIP: {
    skip 'this perl was built with no taint support', 2
        if $Config{ccflags} =~ /NO_TAINT_SUPPORT/ || exists $Config{taint_support} && !$Config{taint_support};
    my $script = path('taint.pl');
    open my $out, '>', $script or die;
    print {$out} <<'PERL';
use strict;
use warnings;
use Video::Kaleidoscope qw(kaleidoscope);
require Scalar::Util;
my ($path, $seed, @colours) = @ARGV;
unless (${^TAINT}) { print "nothing is tainted\n"; exit }
die "the seed is not tainted\n" unless Scalar::Util::tainted($seed);
die "a colour is not tainted\n" unless Scalar::Util::tainted($colours[0]);
die "the path is not tainted\n" unless Scalar::Util::tainted($path);
my $k = kaleidoscope(colours => \@colours, seed => $seed, size => 64, seconds => 1);
my $made = $k->write($path);
open my $frame, '>:raw', "$1.rgba" or die "cannot write the frame: $!" if $path =~ /\A(.*)\z/s;
print {$frame} $k->frame(2);
close $frame;
# A tainted seed and a tainted colour that perl holds as characters, and a
# tainted size, are each read from a copy that the mark is taken off.
my ($wide, $colour, $size) = ($seed, $colours[1], substr($seed, 0, 0) . '64');
utf8::upgrade($wide);
utf8::upgrade($colour);
die "the size is not tainted\n" unless Scalar::Util::tainted($size);
my $same = kaleidoscope(colours => [ $colours[0], $colour, $colours[2] ], seed => $wide, size => $size, seconds => 1)->frame(2) eq $k->frame(2);
die "the seed was changed\n" unless Scalar::Util::tainted($wide) && utf8::is_utf8($wide);
print $made->{frames}, ' ', ($k->decodes($path)->{ok} ? 'read back' : 'not read back'), ' ', ($same ? 'the same' : 'another'), "\n";
PERL
    close $out;
    my @inc = map { "-I$_" } grep { !ref } @INC;
    my $said = do {
        local $ENV{PATH} = '';
        delete local @ENV{qw(IFS CDPATH ENV BASH_ENV)};
        my ($perl) = $^X =~ /\A(.*)\z/s;
        open my $from, '-|', $perl, '-T', @inc, $script, path('tainted.mp4'), 'tulip', @colours or die "cannot run perl: $!";
        local $/;
        <$from>;
    };
    if ($said eq "nothing is tainted\n") {
        unlink $script;
        skip 'this perl marks nothing as tainted under -T', 2;
    }
    is($said, "30 read back the same\n", 'under -T a tainted seed, tainted colours and a tainted path make a video that is read back, however perl holds them');
    open my $in, '<:raw', path('tainted.mp4.rgba') or die "the frame was not written: $!";
    my $frame = do { local $/; <$in> };
    close $in;
    is($frame, kaleidoscope(%small)->frame(2), 'and the frame is the one they make untainted');
    unlink path($_) for 'taint.pl', 'tainted.mp4', 'tainted.mp4.rgba';
}

# write, then decodes.
{
    my $k = kaleidoscope(%small);
    my $made = $k->write(path('tulip.mp4'));
    is_deeply([ sort keys %$made ], [ qw(bytes frames level path) ], 'write gives the path, the frames, the bytes and the level');
    is($made->{frames}, $k->about->{frames}, 'the frames are the kaleidoscope\'s');
    is($made->{bytes}, -s path('tulip.mp4'), 'and the bytes are the file\'s');
    my $read = $k->decodes(path('tulip.mp4'));
    ok($read->{ok}, 'decodes of the file gives ok');
    is($read->{frames}, $made->{frames}, 'for every frame written');
    is($read->{exact}, $read->{frames}, 'each of them exact');
    cmp_ok($read->{largest}, '<=', $read->{bound}, 'and near');
    is($k->write(path('stopped.mp4'), each => sub { 0 }), undef, 'write whose each answers false gives undef');
    ok(!-e path('stopped.mp4'), 'and leaves no file');
    is($k->write(path('twice.mp4'))->{bytes}, $made->{bytes}, 'a kaleidoscope writes its video as often as it is asked');
    my $number = 20261205;
    {
        require Cwd;
        my $cwd = Cwd::getcwd();
        chdir $dir or die "cannot go to $dir: $!";
        ok(eval { $k->write($number) }, 'a path that is a number is the path of its digits') or diag $@;
        ok($k->decodes($number)->{ok}, 'and is read back by the number');
        chdir $cwd or die "cannot go back to $cwd: $!";
    }
}

# mirrors_hold.
{
    my $k = kaleidoscope(%small);
    my $held = $k->mirrors_hold(0);
    is_deeply([ sort keys %$held ], [ qw(compared differ first ok walls) ], 'mirrors_hold gives five things');
    ok($held->{ok}, 'ok among them');
    is($held->{compared}, $held->{walls} * 64 * 64, 'and a count of pixels compared, which is the walls times the pixels');
    is($held->{differ}, 0, 'none of which differ');
    is($held->{first}, undef, 'so none is the first');
    is($k->mirrors_hold(29, size => 32)->{compared}, $held->{walls} * 32 * 32, 'at another size it compares that size\'s pixels');
}

# play, with no terminal: undef, and not a byte written.
{
    my $k = kaleidoscope(%small);
    open my $file, '+>', path('out.txt') or die $!;
    my $key = $k->play(out => fileno $file, in => fileno $file);
    is($key, undef, 'play where its output is a file gives undef');
    is(-s path('out.txt'), 0, 'and writes not one byte to it');
    close $file;
    pipe my $read, my $write or die $!;
    is($k->play(out => fileno $write, in => fileno $read, loops => 3), undef, 'and the same where it is a pipe');
    close $write;
    is(scalar(() = <$read>), 0, 'with not one byte in the pipe');
    if (!-t STDOUT) {
        is($k->play, undef, 'and with standard output not a terminal, plain play gives undef too');
    }
    is(length $k->frame(0), 64 * 64 * 4, 'after which the kaleidoscope draws as before');
}

# A kaleidoscope is freed with its handle, and one is nothing to another.
{
    Video::Kaleidoscope::_allocator_hook(-1);
    {
        my $one = kaleidoscope(%small);
        my $two = kaleidoscope(%small, seed => 'amber');
        my $first = $one->frame(0);
        $two->frame(5, size => 32);
        undef $two;
        is($one->frame(0), $first, 'one kaleidoscope draws the same after another is made and freed');
        my $copy = $one;
        undef $one;
        is($copy->frame(0), $first, 'and a second name for a kaleidoscope keeps it');
        cmp_ok(Video::Kaleidoscope::_allocator_live(), '>', 0, 'while it is held it holds memory');
    }
    is(Video::Kaleidoscope::_allocator_live(), 0, 'and once every name for it is gone, none');
    Video::Kaleidoscope::_allocator_restore();
}

done_testing;
