#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Video::Kaleidoscope;

# The doors of the tests are functions like any other: each says in words
# what it will not take, and none goes on with what it was not given.

sub refused {
    my ($what, $code, $want) = @_;
    my $lived = eval { $code->(); 1 };
    my $words = $lived ? 'nothing was refused' : $@;
    $words =~ s/ at \S+ line \d+\.\n\z//;
    like($words, $want, $what);
}

my @rosette = (0, 5, 0, 3, 0, 64);
my @chamber = (2, 1200, 0, 0, 0, 64);

refused('a thing _fixed has not got', sub { Video::Kaleidoscope::_fixed('cube', 1) }, qr/\A_fixed: no such thing as cube\z/);
refused('a point of no arrangement', sub { Video::Kaleidoscope::_point('pixel', 0, 13, 0, 0, 0, 64, 1, 1) }, qr/\A_point: no such arrangement\z/);
refused('a pixel with one number', sub { Video::Kaleidoscope::_point('pixel', @rosette, 1) }, qr/\A_point: a pixel is two numbers\z/);
refused('a point with too few whole numbers', sub { Video::Kaleidoscope::_point('image', @rosette, 1, 2, 3) }, qr/\A_point: a point here is 8 whole numbers\z/);
refused('a thing _point has not got', sub { Video::Kaleidoscope::_point('shadow', @rosette, (0) x 8) }, qr/\A_point: no such thing as shadow\z/);
refused('folds of no arrangement', sub { Video::Kaleidoscope::_folds_agree(0, 13, 0, 0, 0, 64) }, qr/\A_folds_agree: no such arrangement\z/);
refused('folds of no chamber', sub { Video::Kaleidoscope::_folds(3, 700, 0, 0, 0, 64) }, qr/\A_folds: no such arrangement\z/);
refused('weights of no colours', sub { Video::Kaleidoscope::_weights('between', 0, 0, 0, 0) }, qr/\A_weights: from 1 to 16 colours\z/);
refused('weights of seventeen', sub { Video::Kaleidoscope::_weights('between', 17, 0, 0, 0) }, qr/\A_weights: from 1 to 16 colours\z/);
refused('a mix with a weight missing', sub { Video::Kaleidoscope::_weights('mix', 2, 1, 2, 3, 4) }, qr/\A_weights: mix takes the weights twice and a cover\z/);
refused('a pixel with a byte missing', sub { Video::Kaleidoscope::_weights('pixel', 2, 32768, 32768, 1, 2, 3, 4, 5) }, qr/\A_weights: pixel takes the weights and three bytes a colour\z/);
refused('a thing _weights has not got', sub { Video::Kaleidoscope::_weights('sum', 2, 1, 2) }, qr/\A_weights: no such thing as sum\z/);
refused('a thing _shape has not got', sub { Video::Kaleidoscope::_shape('area', 0, 100, 0, 0, 0, 0, 0, 0, 0, 0) }, qr/\A_shape: no such thing as area\z/);
refused('mirrors of two numbers', sub { Video::Kaleidoscope::_kaleidoscope(colours => [ '#fff', '#000' ], seed => 1, mirrors => [ 0, 5 ]) }, qr/\A_kaleidoscope: mirrors are nine numbers\z/);
refused('mirrors that are a hash', sub { Video::Kaleidoscope::_kaleidoscope(colours => [ '#fff', '#000' ], seed => 1, mirrors => {}) }, qr/\A_kaleidoscope: mirrors are nine numbers\z/);
refused('mirrors that are no list and no name', sub { Video::Kaleidoscope::_kaleidoscope(colours => [ '#fff', '#000' ], seed => 1, mirrors => 5) }, qr/\Akaleidoscope: mirrors is one of rosette, /);
refused('a name that is a reference', sub { Video::Kaleidoscope::_stream([], 'seed', 1) }, qr/\Aa reference is not bytes\z/);
refused('a colour that is a reference', sub { Video::Kaleidoscope::_colour({}) }, qr/\Aa reference is not bytes\z/);

# What a door is given is read as bytes, whatever perl holds it as.
{
    is_deeply([ Video::Kaleidoscope::_colour(123) ], [ 17, 34, 51 ], 'a colour given as the number 123 is the colour 123');
    my $upgraded = 'ffaa00';
    utf8::upgrade($upgraded);
    is_deeply([ Video::Kaleidoscope::_colour($upgraded) ], [ 255, 170, 0 ], 'and one that perl holds as characters is its bytes');
    is_deeply([ Video::Kaleidoscope::_stream('shapes', 7, 2) ], [ Video::Kaleidoscope::_stream('shapes', '7', 2) ], 'a seed that is a number is the digits it prints as');
    refused('a colour with a character above 255', sub { Video::Kaleidoscope::_colour("ff\x{263A}") }, qr/\AWide character/);
}

# A fold that is refused is said to be, and no cell point is made of it.
{
    my @far = Video::Kaleidoscope::_point('fold', @chamber, 2000000000, 0);
    is($far[0], 3, 'a point two thousand million units from a chamber is refused');
    is_deeply([ @far[ 1 .. 3 ] ], [ 0, 0, 0 ], 'with no images counted and no cell point');
    my @near = Video::Kaleidoscope::_point('fold', @chamber, 3000, 0);
    is_deeply([ @near[ 0, 2, 3 ] ], [ 0, 32768, 0 ], 'where one near it has a fold and a cell point, half way along');
}

# Where a shape that is not there would be.
is_deeply([ Video::Kaleidoscope::_path_at('tulip', 3, 99, 0, 30) ], [], 'a scene has no ninety-ninth shape');
is_deeply([ Video::Kaleidoscope::_path_at('tulip', 1, 0, 0, 30) ], [], 'and there is no scene of one colour');
is(scalar(() = Video::Kaleidoscope::_path_at('tulip', 3, 0, 0, 30)), 4, 'its first is somewhere');

# One pixel of a kaleidoscope.
{
    my $k = Video::Kaleidoscope::_kaleidoscope(colours => [ '#ff0044', '#ffd400', '#0b3d91' ], seed => 'tulip', size => 64, seconds => 1, mirrors => [ 2, 0, 0, 1, 4, 1, 1, 0, 0 ]);
    my @cell = $k->_pixel('fold', 0, 40, 23);
    my $about = $k->about;
    my @door = Video::Kaleidoscope::_point('fold_pixel', 2, 120 * $about->{cell}[0], 0, $about->{turn}, $about->{corner}, 64, 40, 23);
    is_deeply(\@cell, [ @door[ 2, 3 ] ], 'the cell point a kaleidoscope keeps for a pixel is the fold of that pixel');
    is(scalar(() = $k->_pixel('weights', 0, 1, 1, 17)), 0, 'at a size that is odd a pixel has no weights');
    is(scalar(() = $k->_pixel('fold', 0, 1, 1, 17)), 0, 'no cell point');
    is(scalar(() = $k->_pixel('at', 0, 1, 1, 17)), 0, 'and no colour');
    is(scalar(() = $k->_pixel('fold', 0, 64, 1)), 0, 'nor has a pixel off the frame a cell point');
    is(scalar(() = $k->_pixel('weights', 0, 1, 64)), 0, 'or weights');
    refused('a thing _pixel has not got', sub { $k->_pixel('depth', 0, 1, 1) }, qr/\A_pixel: no such thing as depth\z/);
    # The picture at a pixel is refused where its fold is.
    Video::Kaleidoscope::_sine_bits(8);
    my $five = Video::Kaleidoscope::_kaleidoscope(colours => [ '#ff0044', '#ffd400' ], seed => 'tulip', size => 16, seconds => 1, mirrors => [ 0, 4, 0, 0, 0, 0, 0, 0, 0 ]);
    Video::Kaleidoscope::_sine_bits(60);
    is(scalar(() = $five->_pixel('at', 0, 3, 5)), 4, 'a pixel of a rosette of 4 has a colour whatever the sines are held to');
}

done_testing;
