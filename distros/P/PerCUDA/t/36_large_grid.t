use v5.40;
use Test2::V0;
use lib 't/lib';
use PerCUDATest;
use PerCUDA;

# CUDA limits gridDim.y and gridDim.z to 65535 blocks; the GPU engine launches
# larger grids in chunks. The perl engine has no such limit, so both must agree.
my $rows = 600_000;    # first Perl axis -> CUDA y: more than 8 * 65535 rows
my $plane = 140_000;    # first of three axes -> CUDA z: more than 2 * 65535

sub mismatches ($got, $want) {
    my $bad = 0;
    for my $i (0 .. $#$want) {
        $bad++ unless "@{ $got->[$i] }" eq "@{ $want->[$i] }";
    }
    return $bad + abs(@$got - @$want);
}

for my $engine (both_engines()) {
    subtest $engine => sub {
        my $two = PerCUDA->new(
            size     => 'out',
            engine   => $engine,
            argument => [ out => 'i' ],
            returns  => ['out'],
            source   => 'my ($x, $y) = thread_index(); $out->[$x][$y] = $x * 3 + $y;',
        );
        my $got = $two->run([ map { [ 0, 0 ] } 1 .. $rows ]);
        is mismatches($got, [ map { [ $_ * 3, $_ * 3 + 1 ] } 0 .. $rows - 1 ]), 0, "2-D grid of $rows x 2";

        my $three = PerCUDA->new(
            size     => 'out',
            engine   => $engine,
            argument => [ out => 'i' ],
            returns  => ['out'],
            source   => 'my ($x, $y, $z) = thread_index(); $out->[$x][$y][$z] = $x * 5 + $y * 7 + $z;',
        );
        my $out = $three->run([ map { [ [ 0, 0 ] ] } 1 .. $plane ]);
        is mismatches([ map { $_->[0] } @$out ], [ map { [ $_ * 5, $_ * 5 + 1 ] } 0 .. $plane - 1 ]), 0,
            "3-D grid of $plane x 1 x 2";
    };
}

done_testing;
