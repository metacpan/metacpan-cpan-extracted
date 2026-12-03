use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Test::More;

use Vips::Image;
use VipsTest;
use Vips::Const qw(:all);

my $xyz = Vips::Image->xyz(8, 4);
my $x   = $xyz->extract_band(0);
my $y   = $xyz->extract_band(1);

*near = \&VipsTest::near;

# Every one-operation shortcut must call its operation with its constant:
# compare with the operation called directly. The table is written out
# here on purpose (a typo in the table of Image.pm, e.g. ASIN for ACOS,
# gives a valid but wrong image).
subtest 'shortcuts give the same image as their operation' => sub {
    my $frac    = $x / 10 + 0.1;                 # 0.1 .. 0.8: inside every domain
    my $complex = $x->complexform($y + 1);
    my $int2    = $x->bandjoin($y);
    my %SHORTCUT = (
        floor   => [round      => VIPS_OPERATION_ROUND_FLOOR,  $frac * 5],
        ceil    => [round      => VIPS_OPERATION_ROUND_CEIL,   $frac * 5],
        rint    => [round      => VIPS_OPERATION_ROUND_RINT,   $frac * 5],
        sin     => [math       => VIPS_OPERATION_MATH_SIN,     $frac],
        cos     => [math       => VIPS_OPERATION_MATH_COS,     $frac],
        tan     => [math       => VIPS_OPERATION_MATH_TAN,     $frac],
        asin    => [math       => VIPS_OPERATION_MATH_ASIN,    $frac],
        acos    => [math       => VIPS_OPERATION_MATH_ACOS,    $frac],
        atan    => [math       => VIPS_OPERATION_MATH_ATAN,    $frac],
        sinh    => [math       => VIPS_OPERATION_MATH_SINH,    $frac],
        cosh    => [math       => VIPS_OPERATION_MATH_COSH,    $frac],
        tanh    => [math       => VIPS_OPERATION_MATH_TANH,    $frac],
        asinh   => [math       => VIPS_OPERATION_MATH_ASINH,   $frac],
        acosh   => [math       => VIPS_OPERATION_MATH_ACOSH,   $frac + 1],
        atanh   => [math       => VIPS_OPERATION_MATH_ATANH,   $frac],
        log     => [math       => VIPS_OPERATION_MATH_LOG,     $frac],
        log10   => [math       => VIPS_OPERATION_MATH_LOG10,   $frac],
        exp     => [math       => VIPS_OPERATION_MATH_EXP,     $frac],
        exp10   => [math       => VIPS_OPERATION_MATH_EXP10,   $frac],
        real    => [complexget => VIPS_OPERATION_COMPLEXGET_REAL, $complex],
        imag    => [complexget => VIPS_OPERATION_COMPLEXGET_IMAG, $complex],
        polar   => [complex    => VIPS_OPERATION_COMPLEX_POLAR,   $complex],
        rect    => [complex    => VIPS_OPERATION_COMPLEX_RECT,    $complex],
        conj    => [complex    => VIPS_OPERATION_COMPLEX_CONJ,    $complex],
        fliphor => [flip       => VIPS_DIRECTION_HORIZONTAL,   $xyz],
        flipver => [flip       => VIPS_DIRECTION_VERTICAL,     $xyz],
        rot90   => [rot        => VIPS_ANGLE_D90,              $xyz],
        rot180  => [rot        => VIPS_ANGLE_D180,             $xyz],
        rot270  => [rot        => VIPS_ANGLE_D270,             $xyz],
        bandand => [bandbool   => VIPS_OPERATION_BOOLEAN_AND,  $int2],
        bandor  => [bandbool   => VIPS_OPERATION_BOOLEAN_OR,   $int2],
        bandeor => [bandbool   => VIPS_OPERATION_BOOLEAN_EOR,  $int2],
    );
    plan tests => scalar keys %SHORTCUT;

    for my $name (sort keys %SHORTCUT) {
        my ($op, $arg, $in) = @{ $SHORTCUT{$name} };
        my ($got, $want) = ($in->$name, $in->$op($arg));
        # one pixel array per image; complex pixels are [re, im] pairs
        is_deeply($got->to_array, $want->to_array, "$name = $op($arg)");
    }
};

subtest 'rounding' => sub {
    plan tests => 3;
    my $half = $x / 2;    # 1.5 at x = 3
    is_deeply($half->floor->getpoint(3, 0), [1], 'floor');
    is_deeply($half->ceil->getpoint(3, 0),  [2], 'ceil');
    is_deeply(($x / 4)->rint->getpoint(3, 0), [1], 'rint');
};

subtest 'math (degrees)' => sub {
    plan tests => 7;
    my $c = Vips::Image->black(2, 2);
    near(($c + 90)->sin->getpoint(0, 0)->[0], 1, 'sin 90');
    near($c->cos->getpoint(0, 0)->[0], 1, 'cos 0');
    near(($c + 45)->tan->getpoint(0, 0)->[0], 1, 'tan 45');
    near(($c + 1)->log->getpoint(0, 0)->[0], 0, 'log 1');
    near(($c + 100)->log10->getpoint(0, 0)->[0], 2, 'log10 100');
    near($c->exp->getpoint(0, 0)->[0], 1, 'exp 0');
    near(($c + 2)->exp10->getpoint(0, 0)->[0], 100, 'exp10 2');
};

subtest 'complex' => sub {
    plan tests => 4;
    my $c = $x->complexform($x * 0 + 2);    # 3 + 2i at x = 3
    is_deeply($c->real->getpoint(3, 0), [3], 'real');
    is_deeply($c->imag->getpoint(3, 0), [2], 'imag');
    is_deeply($c->conj->imag->getpoint(3, 0), [-2], 'conj');
    near($c->polar->rect->real->getpoint(3, 0)->[0], 3, 'polar -> rect');
};

subtest 'flip and rotate' => sub {
    plan tests => 6;
    is_deeply($x->fliphor->getpoint(0, 0), [7], 'fliphor');
    is_deeply($y->flipver->getpoint(0, 0), [3], 'flipver');
    my $r90 = $x->rot90;
    is($r90->width,  4, 'rot90 width');
    is($r90->height, 8, 'rot90 height');
    is_deeply($x->rot180->getpoint(0, 0), [7], 'rot180');
    is($x->rot270->width, 4, 'rot270');
};

subtest 'band boolean' => sub {
    plan tests => 3;
    my $two = $x->bandjoin(1);    # [3, 1] at x = 3
    is_deeply($two->bandand->getpoint(3, 0), [1], 'bandand');
    is_deeply($two->bandor->getpoint(3, 0),  [3], 'bandor');
    is_deeply($two->bandeor->getpoint(3, 0), [2], 'bandeor');
};

subtest 'bandsplit' => sub {
    plan tests => 5;
    my $parts = $xyz->bandsplit;
    is(ref $parts, 'ARRAY', 'arrayref');
    is(scalar @$parts, 2, 'one image per band');
    is_deeply([ map { $_->bands } @$parts ], [1, 1], 'one band each');
    is_deeply([ map { @{ $_->getpoint(5, 2) } } @$parts ], [5, 2], 'band values');
    is_deeply(Vips::Image->bandjoin($parts)->getpoint(5, 2), [5, 2], 'bandjoin of the parts gives the image back');
};

subtest 'bandjoin' => sub {
    plan tests => 5;
    is_deeply($x->bandjoin($y)->getpoint(3, 2), [3, 2], 'object: one image');
    is_deeply($x->bandjoin($y, $x)->getpoint(3, 2), [3, 2, 3], 'object: list of images');
    is_deeply($x->bandjoin($y, 255)->getpoint(3, 2), [3, 2, 255], 'object: images and numbers');
    is_deeply($x->bandjoin(255, 128)->getpoint(3, 2), [3, 255, 128], 'object: numbers only');
    is_deeply(Vips::Image->bandjoin([$x, $y])->getpoint(3, 2), [3, 2], 'class call unchanged');
};

subtest 'ifthenelse' => sub {
    plan tests => 5;
    my $cond = $x > 3;
    is_deeply($cond->ifthenelse(255, 0)->getpoint(5, 0), [255], 'constants: true');
    is_deeply($cond->ifthenelse(255, 0)->getpoint(3, 0), [0],   'constants: false');
    my $r = $cond->ifthenelse($x * 10, 0);
    is_deeply($r->getpoint(5, 0), [50], 'image and constant');
    is($r->format, ($x * 10)->format, 'constant matches the other branch');
    is_deeply($cond->ifthenelse($x, $y)->getpoint(1, 2), [2], 'two images');
};

subtest 'composite' => sub {
    plan tests => 3;
    my $srgb = [interpretation => VIPS_INTERPRETATION_SRGB];
    my $base = (Vips::Image->black(4, 4, bands => 3) + [0, 0, 255])
        ->bandjoin(255)->cast(VIPS_FORMAT_UCHAR)->copy(@$srgb);
    my $red = (Vips::Image->black(2, 2, bands => 3) + [255, 0, 0])
        ->bandjoin(255)->cast(VIPS_FORMAT_UCHAR)->copy(@$srgb);

    my $out = $base->composite($red, VIPS_BLEND_MODE_OVER, x => 1, y => 1);
    is($out->bands, 4, 'bands');
    is_deeply($out->getpoint(1, 1), [255, 0, 0, 255], 'overlay pixel');
    is_deeply($out->getpoint(0, 0), [0, 0, 255, 255], 'base pixel');
};

subtest 'median, erode, dilate' => sub {
    plan tests => 4;
    my $line = $x == 3;    # one-pixel wide vertical line at x = 3
    is_deeply($line->median(3)->getpoint(3, 1), [0], 'median removes a thin line');

    my $mask = [[255, 255, 255], [255, 255, 255], [255, 255, 255]];
    is_deeply($line->dilate($mask)->getpoint(2, 1), [255], 'dilate widens');
    is_deeply($line->erode($mask)->getpoint(3, 1),  [0],   'erode removes');
    is_deeply($line->dilate(Vips::Image->new_from_array($mask))->getpoint(4, 1), [255],
        'mask as image');
};

done_testing();
