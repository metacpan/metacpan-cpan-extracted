use strict;
use warnings;
use Test::More;
use JSON::PP;
use FindBin qw($Bin);
use File::Spec;
use Math::Geometry::HexGrid qw(:all);

my $fixture_file = File::Spec->catfile($Bin, 'hex_vectors.json');
open my $fh, '<', $fixture_file or die "Cannot open $fixture_file: $!";
my $json_text = do { local $/; <$fh> };
close $fh;

my $fixtures = decode_json($json_text);

subtest 'Coordinate Conversions' => sub {
    for my $v (@{$fixtures->{coordinate_conversions}}) {
        my ($q, $r, $s) = oddr_to_cube($v->{col}, $v->{row});
        is_deeply([$q, $r, $s], $v->{cube}, "oddr_to_cube($v->{col}, $v->{row})");

        my ($col, $row) = cube_to_oddr($q, $r, $s);
        is_deeply([$col, $row], [$v->{col}, $v->{row}], "cube_to_oddr roundtrip");
    }
};

subtest 'Distances' => sub {
    for my $v (@{$fixtures->{distances}}) {
        my $d = hex_distance($v->{from}[0], $v->{from}[1], $v->{to}[0], $v->{to}[1]);
        is($d, $v->{distance}, "hex_distance from [@{$v->{from}}] to [@{$v->{to}}]");
    }
};

subtest 'Neighbors' => sub {
    for my $v (@{$fixtures->{neighbors}}) {
        my @nbs = hex_neighbors($v->{coord}[0], $v->{coord}[1]);
        is_deeply(\@nbs, $v->{expected_neighbors}, "hex_neighbors for [@{$v->{coord}}]");

        for my $dir (0 .. 5) {
            my ($nc, $nr) = hex_neighbor($v->{coord}[0], $v->{coord}[1], $dir);
            is_deeply([$nc, $nr], $v->{expected_neighbors}[$dir],
                "hex_neighbor(@{$v->{coord}}, $dir)");
        }
    }

    # Direction wrapping (negative and >= 6)
    is_deeply([hex_neighbor(4, 4, -1)], [hex_neighbor(4, 4, 5)], 'dir -1 wraps to 5');
    is_deeply([hex_neighbor(4, 4, 6)],  [hex_neighbor(4, 4, 0)], 'dir 6 wraps to 0');
    is_deeply([hex_neighbor(4, 4, 7)],  [hex_neighbor(4, 4, 1)], 'dir 7 wraps to 1');
    is_deeply([hex_neighbor(4, 4, -7)], [hex_neighbor(4, 4, 5)], 'dir -7 wraps to 5');

    # Negative row parity (-1 is odd, -2 is even)
    is_deeply([hex_neighbor(0, -1, 1)], [1, -2], 'odd negative row NE');
    is_deeply([hex_neighbor(0, -1, 2)], [0, -2], 'odd negative row NW');
    is_deeply([hex_neighbor(0, -2, 1)], [0, -3], 'even negative row NE');
    is_deeply([hex_neighbor(0, -2, 2)], [-1, -3], 'even negative row NW');
};

subtest 'Collinear Rays' => sub {
    for my $v (@{$fixtures->{collinear_rays}}) {
        my $is_col = hex_is_collinear($v->{from}[0], $v->{from}[1], $v->{to}[0], $v->{to}[1]);
        ok(($is_col ? 1 : 0) == ($v->{is_collinear} ? 1 : 0), "is_collinear for [@{$v->{from}}] -> [@{$v->{to}}]");

        my @ray = hex_collinear_ray($v->{from}[0], $v->{from}[1], $v->{to}[0], $v->{to}[1]);
        is_deeply(\@ray, $v->{ray}, "hex_collinear_ray for [@{$v->{from}}] -> [@{$v->{to}}]");
    }
};

done_testing();
