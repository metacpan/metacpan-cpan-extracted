use strict;
use warnings;
use Test::More;

use Vips::Image;

# one band, pixel value = x coordinate: (3, 0) == 3, (5, 1) == 5
my $x = Vips::Image->xyz(8, 4)->extract_band(0);

sub at3 { $_[0]->getpoint(3, 0) }
sub at5 { $_[0]->getpoint(5, 1) }

subtest '+' => sub {
    plan tests => 5;
    is_deeply(at3($x + $x), [6], 'image + image');
    is_deeply(at3($x + 2),  [5], 'image + number');
    is_deeply(at3(2 + $x),  [5], 'number + image');
    is_deeply(at3($x + [1, 2]), [4, 5], 'image + arrayref gives bands');
    my $y = $x;
    $y += 1;
    is_deeply([ @{ at3($y) }, @{ at3($x) } ], [4, 3], '+= makes a new image');
};

subtest '-' => sub {
    plan tests => 4;
    is_deeply(at3($x - $x), [0], 'image - image');
    is_deeply(at3($x - 1),  [2], 'image - number');
    is_deeply(at3(10 - $x), [7], 'number - image');
    is_deeply(at3($x - [1, 2]), [2, 1], 'image - arrayref');
};

subtest '*' => sub {
    plan tests => 3;
    is_deeply(at3($x * $x), [9], 'image * image');
    is_deeply(at3($x * 3),  [9], 'image * number');
    is_deeply(at3(3 * $x),  [9], 'number * image');
};

subtest '/' => sub {
    plan tests => 4;
    is_deeply(at3($x / ($x + 1)), [0.75], 'image / image');
    is_deeply(at3($x / 2),        [1.5],  'image / number');
    is_deeply(at3(12 / ($x + 1)), [3],    'number / image');
    is_deeply(at3($x / [2, 4]),   [1.5, 0.75], 'image / arrayref');
};

subtest '%' => sub {
    plan tests => 3;
    is_deeply(at3(($x + 5) % ($x + 1)), [0], 'image % image');
    is_deeply(at3($x % 2),              [1], 'image % number');
    is_deeply(at3(7 % ($x + 1)),        [3], 'number % image');
};

subtest '**' => sub {
    plan tests => 3;
    is_deeply(at3($x ** $x), [27], 'image ** image');
    is_deeply(at3($x ** 2),  [9],  'image ** number');
    is_deeply(at3(2 ** $x),  [8],  'number ** image');
};

subtest 'bitwise' => sub {
    plan tests => 9;
    is_deeply(at3($x & $x), [3], 'image & image');
    is_deeply(at3($x & 1),  [1], 'image & number');
    is_deeply(at3(1 & $x),  [1], 'number & image');
    is_deeply(at3($x | 4),  [7], 'image | number');
    is_deeply(at3($x ^ 1),  [2], 'image ^ number');
    is_deeply(at3($x << 1), [6], 'image << number');
    is_deeply(at3(1 << $x), [8], 'number << image');
    is_deeply(at3($x >> 1), [1], 'image >> number');
    is_deeply(at3(16 >> $x), [2], 'number >> image');
};

subtest 'relational' => sub {
    plan tests => 14;
    is_deeply(at3($x < 4),  [255], '3 < 4');
    is_deeply(at5($x < 4),  [0],   '5 < 4');
    is_deeply(at5(4 < $x),  [255], 'number < image');
    is_deeply(at3(4 < $x),  [0],   'number < image false');
    is_deeply(at3($x <= 3), [255], '<=');
    is_deeply(at3(3 >= $x), [255], 'number >= image');
    is_deeply(at5($x > 4),  [255], '>');
    is_deeply(at3(4 > $x),  [255], 'number > image');
    is_deeply(at3($x >= 4), [0],   '>=');
    is_deeply(at3($x == 3), [255], '==');
    is_deeply(at5($x == 3), [0],   '== false');
    is_deeply(at3(3 == $x), [255], 'number == image');
    is_deeply(at3($x != 3), [0],   '!=');
    is_deeply(at3($x == $x), [255], 'image == image');
};

subtest 'unary' => sub {
    plan tests => 2;
    is_deeply(at3(-$x), [-3], 'neg');
    is_deeply(at3(abs(-$x)), [3], 'abs');
};

subtest 'perl-level behaviour is unchanged' => sub {
    plan tests => 5;
    my $y = Vips::Image->black(1, 1);
    ok($x ? 1 : 0, 'image is true');
    like("$x", qr/^Vips::Image=SCALAR\(0x[0-9a-f]+\)$/, 'stringification');
    ok($x eq $x, 'eq compares identity');
    ok($x ne $y, 'ne compares identity');
    my %h = ($x => 1);
    ok(exists $h{$x}, 'image as hash key');
};

done_testing();
