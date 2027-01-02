use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use PDL::LiteF;
use PDL::ML::Vision;
use PDL::ML::Vision::Transforms qw(resize normalize compose);

my $dir = tempdir(CLEANUP => 1);
my $ppm = "$dir/test.ppm";

my $img = sequence(byte, 3, 8, 6);
ok(PDL::ML::Vision->imwrite($ppm, $img), 'imwrite writes PPM file');
ok(-f $ppm, 'PPM file exists on disk');

my $loaded = PDL::ML::Vision->imread($ppm);
isa_ok($loaded, 'PDL', 'imread returns a PDL ndarray');
is_deeply([$loaded->dims], [3, 8, 6], 'imread preserves (3, W, H) dims');
ok(all($loaded == $img), 'imread round-trips exact pixel values');

my $pipe = compose(
    sub { resize($_[0], 4, 4) },
    sub { normalize($_[0], mean => [0.5, 0.5, 0.5], std => [0.5, 0.5, 0.5]) },
);
my $out = $pipe->($loaded);
is_deeply([$out->dims], [3, 4, 4], 'decoded image flows through Vision::Transforms pipeline');

done_testing;
