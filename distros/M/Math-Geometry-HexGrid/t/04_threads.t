use strict;
use warnings;
use Config;
use Test::More;

BEGIN {
    plan skip_all => 'Perl not built with ithreads'
        unless $Config{useithreads};
}

use threads;
use Math::Geometry::HexGrid qw(:all);

my @workers;
for my $tid (1 .. 4) {
    push @workers, threads->create(sub {
        my $base_c = $tid * 10;
        my $base_r = $tid * 5;

        my ($q, $r, $s) = oddr_to_cube($base_c, $base_r);
        my ($c2, $r2)   = cube_to_oddr($q, $r, $s);
        return 0 unless $c2 == $base_c && $r2 == $base_r;

        my $h1 = Math::Geometry::HexGrid->hex($base_c, $base_r);
        my $h2 = Math::Geometry::HexGrid->hex($base_c + 5, $base_r);
        return 0 unless "$h1" eq "$base_c,$base_r";
        return 0 unless "$h2" eq ($base_c + 5) . ",$base_r";
        return 0 unless $h1->distance_to($h2) == 5;
        return 0 unless $h1->is_collinear_with($h2);

        my @ray = $h1->ray_to($h2);
        return 0 unless scalar(@ray) == 5 && $ray[-1] == $h2;

        my @nbs = $h1->neighbors;
        return 0 unless scalar(@nbs) == 6;
        for my $dir (0 .. 5) {
            return 0 unless $h1->neighbor($dir) == $nbs[$dir];
        }

        return 1;
    });
}

for my $i (0 .. $#workers) {
    my $ok = $workers[$i]->join();
    ok($ok, "thread " . ($i + 1) . " completed without race or corruption");
}

done_testing();
