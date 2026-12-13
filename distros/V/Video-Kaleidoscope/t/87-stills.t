#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Config;
use File::Spec ();
use File::Temp ();
use Image::Pixels ();
use Video::Kaleidoscope qw(kaleidoscope);

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }

my @colours = ('#ff0044', '#ffd400', '#0b3d91');
my %how = (colours => \@colours, seed => 'tulip', seconds => 1, size => 48);

sub pixels { Image::Pixels::decode_file($_[0]) }

# One frame as a picture. A PNG and a BMP keep every pixel as it is.
{
    my $k = kaleidoscope(%how);
    for my $ending (qw(png bmp PNG)) {
        my $made = $k->still(path("still.$ending"), frame => 7);
        is_deeply($made, { path => path("still.$ending"), width => 48, height => 48, frame => 7 }, "a still written as a .$ending says its path, its size and its frame");
        my $read = pixels(path("still.$ending"));
        is_deeply([ @$read{qw(format width height)} ], [ lc $ending, 48, 48 ], 'the file is a picture of that kind and that size');
        is($read->{rgba}, $k->frame(7), 'and its pixels are the frame\'s, to the byte');
    }
    is(pixels($k->still(path('first.png'))->{path})->{rgba}, $k->frame(0), 'with no frame said it is the first');
    is(pixels($k->still(path('last.png'), frame => 29)->{path})->{rgba}, $k->frame(29), 'and the last is the last');
    my $small = $k->still(path('small.png'), frame => 3, size => 32);
    is_deeply([ @$small{qw(width height)} ], [ 32, 32 ], 'at another size it is that size');
    is(pixels(path('small.png'))->{rgba}, $k->frame(3, size => 32), 'and the frame at that size');
    for my $ending (qw(jpg jpeg gif webp)) {
        $k->still(path("kind.$ending"), frame => 7);
        my $read = pixels(path("kind.$ending"));
        is_deeply([ $read->{width}, $read->{height} ], [ 48, 48 ], "a still is written as a .$ending too, which reads back as a picture of that size");
    }
    is(pixels(path('kind.webp'))->{rgba}, $k->frame(7), 'and a WebP keeps every pixel');
}

# Of any kaleidoscope: wide, solid, and a chain where two seeds blend.
{
    my $wide = kaleidoscope(%how, width => 64, height => 40);
    is_deeply([ @{ $wide->still(path('wide.png'), frame => 2) }{qw(width height)} ], [ 64, 40 ], 'a still of a wide kaleidoscope is as wide');
    is(pixels(path('wide.png'))->{rgba}, $wide->frame(2), 'and is its frame');
    my $solid = kaleidoscope(%how, solid => 1, mirrors => 'jewel icosahedron');
    $solid->still(path('solid.png'), frame => 11);
    is(pixels(path('solid.png'))->{rgba}, $solid->frame(11), 'a still of a solid kaleidoscope is its frame');
    my $chain = kaleidoscope(%how, seed => undef, seeds => [ 'tulip', { seed => 'amber', solid => 1 } ], rate => 10, seconds => 2);
    $chain->still(path('chain.png'), frame => 15);
    is(pixels(path('chain.png'))->{rgba}, $chain->frame(15), 'and one of a chain where two seeds blend is that frame');
}

# The piece that repeats with no seam: twice the cell each way, whichever
# way the cell lies, for rectangles and for 45-45-90 triangles.
{
    my @tried;
    for my $mirrors ([ 1, 0, 0, 1, 4, 1, 1, 0, 1 ], [ 1, 0, 0, 1, 4, 2, 3, 0, 1 ], [ 1, 0, 0, 1, 4, 2, 3, 1, 2 ], [ 1, 0, 2, 1, 3, 1, 2, 0, 0 ],
        [ 1, 0, 2, 1, 6, 1, 2, 1, 3 ], [ 2, 0, 0, 1, 4, 1, 1, 0, 1 ], [ 2, 0, 2, 1, 3, 1, 1, 0, 2 ], [ 2, 0, 6, 1, 5, 1, 1, 0, 0 ]) {
        for my $shape ([ size => 96 ], [ width => 128, height => 72 ], [ width => 72, height => 128 ]) {
            my $k = Video::Kaleidoscope::_kaleidoscope(%how, @$shape, mirrors => $mirrors);
            my $about = $k->about;
            my $made = $k->tile(path('tile.png'), frame => 5);
            my ($wide, $high) = @$made{qw(width height)};
            my ($across, $down) = @$about{qw(width height)};
            my $frame = $k->frame(5);
            my %said = (ok => 1);
            # Twice the cell, one way round or the other.
            $said{ok} = 0 unless "$wide $high" eq join(' ', map { 2 * $_ } @{ $about->{cell} }) || "$high $wide" eq join(' ', map { 2 * $_ } @{ $about->{cell} });
            # The file is the top left of the frame.
            my $read = pixels(path('tile.png'));
            $said{ok} = 0 unless $read->{width} == $wide && $read->{height} == $high
                && $read->{rgba} eq join '', map { substr $frame, $_ * $across * 4, $wide * 4 } 0 .. $high - 1;
            # Laid beside itself and under itself it is the frame: every
            # pixel of the frame is the pixel of the tile it falls on.
            my @rows = map { substr $read->{rgba}, $_ * $wide * 4, $wide * 4 } 0 .. $high - 1;
            for my $j (0 .. $down - 1) {
                my $row = $rows[ $j % $high ] x (1 + int($across / $wide));
                $said{ok} = 0 unless substr($frame, $j * $across * 4, $across * 4) eq substr $row, 0, $across * 4;
            }
            push @tried, "$about->{mirrors} @$mirrors[ 2 .. 8 ] in @$shape[ 1 .. $#$shape ]: $wide by $high" unless $said{ok};
            $said{ok} or diag $tried[-1];
        }
    }
    is(scalar @tried, 0, 'for 24 kaleidoscopes of rectangles and of 45-45-90 triangles, square, wide and tall, the tile is twice the cell each way, the top left of the frame, and laid beside and under itself is the frame');
    my $k = kaleidoscope(%how, mirrors => 'rectangle', size => 96);
    my $own = $k->tile(path('own.png'));
    my $other = $k->tile(path('other.png'), size => 48, frame => 4);
    is_deeply([ $other->{width}, $other->{height} ], [ $own->{width} / 2, $own->{height} / 2 ], 'a tile at half the size is half as large');
    is($other->{frame}, 4, 'of the frame asked for');
    is(pixels(path('other.png'))->{rgba}, join('', map { substr $k->frame(4, size => 48), $_ * 48 * 4, $other->{width} * 4 } 0 .. $other->{height} - 1), 'and is the top left of the frame at that size');
}

# What has no tile.
for my $none ([ 'a rosette' => mirrors => 'rosette 6' ], [ 'triangles of 60 degrees' => mirrors => '60-60-60' ], [ 'triangles of 30 and 60' => mirrors => '30-60-90' ],
    [ 'a solid kaleidoscope' => solid => 1 ], [ 'a chain' => seed => undef, seeds => [ 'tulip', 'amber' ], mirrors => 'rectangle' ]) {
    my ($what, @with) = @$none;
    ok(!eval { kaleidoscope(%how, @with)->tile(path('none.png')); 1 }
        && $@ =~ /\Atile: only a kaleidoscope of one flat seed, whose mirrors are a rectangle or a 45-45-90 triangle, has a tile at /, "$what has no tile");
    ok(!-e path('none.png'), 'and no file is written');
}

# What is refused, by still and by tile alike.
{
    my $k = kaleidoscope(%how, mirrors => 'rectangle');
    for my $door (qw(still tile)) {
        my $refused = sub {
            my ($what, $want, @with) = @_;
            my $lived = eval { $k->$door(@with); 1 };
            like($@, $want, "$door: $what");
        };
        $refused->('a path that ends as no picture does', qr/\A$door: \Q$dir\E.x\.mp4 does not end as a picture's file does: \.png, \.jpg, \.jpeg, \.gif, \.bmp or \.webp at /, path('x.mp4'));
        $refused->('a path that is only an ending', qr/\A$door: \.png does not end as a picture's file does/, '.png');
        $refused->('a path with no ending', qr/\A$door: picture does not end as a picture's file does/, 'picture');
        $refused->('a path of nothing', qr/\A$door: a path is at least one byte, and none of them a zero byte at /, '');
        $refused->('a path that is undef', qr/\A$door: a path is bytes, and undef was given at /, undef);
        $refused->('a frame past the last', qr/\A$door: there are 30 frames, numbered from 0 at /, path('x.png'), frame => 30);
        $refused->('a frame under nought', qr/\A$door: there are 30 frames, numbered from 0 at /, path('x.png'), frame => -1);
        $refused->('a frame that is a word', qr/\A$door: there are 30 frames, numbered from 0 at /, path('x.png'), frame => 'first');
        $refused->('a size that is odd', qr/\A$door: size is an even whole number from 16 to 4096 at /, path('x.png'), size => 33);
        $refused->('a name it has not got', qr/\A$door: no argument is called quality at /, path('x.png'), quality => 50);
        $refused->('a directory that is not there', qr/\A$door: \Q$dir\E.no.x\.png could not be written: /, path('no', 'x.png'));
        # No memory for the fold at another size, and none for the packing.
        Video::Kaleidoscope::_allocator_hook(0);
        $refused->('no memory for the frame at another size', qr/\A$door: no memory at /, path('x.png'), size => 32);
        Video::Kaleidoscope::_allocator_restore();
        Image::Pixels::_allocator_hook(0);
        $refused->('no memory in Image::Pixels', qr/\A$door: Image::Pixels refused: more pixels than were allowed, or no memory for them at /, path('x.png'));
        Image::Pixels::_allocator_restore();
        ok(!-e path('x.png'), 'and nothing is left at the path');
        ok($k->$door(path('x.png')), "and $door writes again once there is memory");
        unlink path('x.png');
    }
    ok(!eval { Video::Kaleidoscope::still('kaleidoscope', path('x.png')); 1 } && $@ =~ /\Astill is called on what kaleidoscope gives at /, 'still is a method of a kaleidoscope');
    ok(!eval { Video::Kaleidoscope::tile({}, path('x.png')); 1 } && $@ =~ /\Atile is called on what kaleidoscope gives at /, 'and so is tile');
}

# Where Image::Pixels is not to be had, a still says so, and everything
# else goes on as it did. In a program of its own, since this one has it.
{
    my $fake = path('fake');
    mkdir $fake or die "cannot make $fake: $!";
    mkdir File::Spec->catdir($fake, 'Image') or die;
    open my $out, '>', File::Spec->catfile($fake, 'Image', 'Pixels.pm') or die;
    print {$out} "package Image::Pixels;\ndie \"it is not installed here\\n\" unless \$ENV{KALEID_PIXELS_BACK};\n1;\n";
    close $out or die;
    my $program = path('without.pl');
    open $out, '>', $program or die;
    print {$out} <<'PERL';
use strict;
use warnings;
use Video::Kaleidoscope qw(kaleidoscope);
my ($to) = @ARGV;
my $k = kaleidoscope(colours => [ '#ff0044', '#ffd400' ], seed => 'tulip', size => 32, seconds => 1);
print 'frame ', length $k->frame(0), "\n";
for my $door (qw(still tile still)) {
    print eval { $k->$door($to); 1 } ? "$door written\n" : "$door refused: $@";
}
PERL
    close $out or die;
    my @inc = map { "-I$_" } grep { !ref } map { File::Spec->rel2abs($_) } @INC;
    my $said = do {
        local $ENV{PERL5LIB};
        open my $from, '-|', $^X, "-I$fake", @inc, $program, path('without.png') or die "cannot run perl: $!";
        local $/;
        <$from>;
    };
    like($said, qr/\Aframe 4096\n/, 'with no Image::Pixels a kaleidoscope is made and drawn');
    like($said, qr/^still refused: still: a picture is written by Image::Pixels, which could not be had: it is not installed here\n/m, 'a still says that it could not be had, and why');
    like($said, qr/^tile refused: (?:tile: a picture is written by Image::Pixels, which could not be had: |tile: only a kaleidoscope)/m, 'and so does a tile');
    is(scalar(() = $said =~ /could not be had/g) >= 2 ? 1 : 0, 1, 'each time it is asked');
    ok(!-e path('without.png'), 'and nothing is written');
}

done_testing;
