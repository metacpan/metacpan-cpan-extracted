use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use Math::Geometry::HexGrid qw(:all);

subtest 'hex_collinear_ray edge cases' => sub {
    # Non-positive max_length
    is_deeply([hex_collinear_ray(0, 0, 5, 0, 0)],   [], 'max_length=0 returns empty');
    is_deeply([hex_collinear_ray(0, 0, 5, 0, -5)],  [], 'max_length=-5 returns empty');

    # Truncated ray (max_length < dist)
    is_deeply(
        [hex_collinear_ray(0, 0, 5, 0, 2)],
        [[1, 0], [2, 0]],
        'max_length=2 truncates ray'
    );

    # Identical points
    ok(!hex_is_collinear(3, 4, 3, 4), 'identical points are not collinear');
    is_deeply([hex_collinear_ray(3, 4, 3, 4)], [], 'ray between identical points is empty');

    # Huge max_length on short ray and non-collinear pair (must not OOM/over-allocate)
    is_deeply(
        [hex_collinear_ray(0, 0, 3, 0, 1_000_000)],
        [[1, 0], [2, 0], [3, 0]],
        'huge max_length on short ray'
    );
    is_deeply(
        [hex_collinear_ray(0, 0, 2, 1, 1_000_000)],
        [],
        'huge max_length on non-collinear pair'
    );

    # Long ray > 128 elements (exercises Newx/Safefree heap allocation path)
    my @long_ray = hex_collinear_ray(0, 0, 200, 0, 200);
    is(scalar(@long_ray), 200, 'long ray length 200');
    is_deeply($long_ray[0],   [1, 0],   'long ray first step');
    is_deeply($long_ray[199], [200, 0], 'long ray last step');

    # All 6 cardinal axes from (-2, -3)
    my $origin = [-2, -3];
    for my $dir (0 .. 5) {
        my ($c, $r) = @$origin;
        for (1 .. 4) {
            ($c, $r) = hex_neighbor($c, $r, $dir);
        }
        ok(hex_is_collinear($origin->[0], $origin->[1], $c, $r),
            "4 steps along dir $dir is collinear");
        my @ray = hex_collinear_ray($origin->[0], $origin->[1], $c, $r);
        is(scalar(@ray), 4, "ray length 4 along dir $dir");
        is_deeply($ray[-1], [$c, $r], "ray endpoint matches along dir $dir");
    }
};

subtest 'Hex object validation and overload safety' => sub {
    my $h = Math::Geometry::HexGrid->hex(2, 3);
    my $bad_hash = bless { col => 2, row => 3 }, 'Other::Class';
    my $bad_blessed_empty = bless [], 'Math::Geometry::HexGrid::Hex';
    my $bad_blessed_short = bless [1], 'Math::Geometry::HexGrid::Hex';
    my $s = 'not_an_object';
    my $bad_scalar = bless \$s, 'Math::Geometry::HexGrid::Hex';

    for my $bad (undef, 'str', 42, [2, 3], $bad_hash, $bad_blessed_empty, $bad_blessed_short, $bad_scalar) {
        for my $method (qw(col row to_cube to_string)) {
            ok(!eval { $h->can($method)->($bad); 1 }, "$method croaks on invalid self");
        }
        ok(!eval { $h->distance_to($bad); 1 }, 'distance_to croaks on invalid other');
        ok(!eval { $h->is_collinear_with($bad); 1 }, 'is_collinear_with croaks on invalid other');
        ok(!eval { $h->ray_to($bad); 1 }, 'ray_to croaks on invalid other');

        ok(!($h == $bad), '== returns false for invalid other');
        ok($h != $bad,    '!= returns true for invalid other');
    }

    ok(!eval { $h->neighbor(undef); 1 }, 'neighbor(undef) croaks');
};

subtest 'Warning-free module loading' => sub {
    my $lib_dir  = File::Spec->catdir(File::Basename::dirname(__FILE__), '..', 'blib', 'lib');
    my $arch_dir = File::Spec->catdir(File::Basename::dirname(__FILE__), '..', 'blib', 'arch');
    my @inc_args = (-d $lib_dir && -d $arch_dir) ? ("-I$lib_dir", "-I$arch_dir") : ('-Ilib');

    for my $mod (qw(Math::Geometry::HexGrid Math::Geometry::HexGrid::Hex)) {
        open my $fh, '-|', $^X, '-w', @inc_args, '-e', "require $mod; print qq{OK\\n}"
            or die "Failed to spawn $^X: $!";
        my $out = do { local $/; <$fh> };
        close $fh;
        is($?, 0, "$mod loads with exit 0 under perl -w");
        is($out, "OK\n", "$mod loads with zero warnings under perl -w");
    }
};

done_testing();
