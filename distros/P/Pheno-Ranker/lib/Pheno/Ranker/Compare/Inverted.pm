package Pheno::Ranker::Compare::Inverted;

use strict;
use warnings;

sub row_scorer {
    my ( $packed, $metric, $automatic ) = @_;
    my ( @columns, @active, @counts );
    my $shared = 0;
    my $limit = 3 * @$packed * $#$packed / 2;

    # We tested building the lists directly from record hashes without binary
    # vectors. End-to-end times were similar: fresh PXF, Hamming, no --export,
    # median of 3 runs (vectors vs direct): OMIM 10.93 vs 11.58 s, ORPHA
    # 2.35 vs 2.33 s. Direct saved memory (OMIM peak 245 vs 189 MiB).
    # With identical lists in one process, the scoring gap varied with build
    # order, consistent with runtime/allocation effects, not a proven speed
    # advantage for either representation. Keep one encoding for scoring,
    # --prp and exports.
    #
    # Transpose only the set bits of the final vectors. This respects sampling
    # and counts a weight of three as three columns, exactly as packed scoring
    # does. Zero padding at the end of a packed byte never enters the index.
    for my $i ( 0 .. $#$packed ) {
        my $bits = unpack 'B*', $packed->[$i];
        my @lists;
        my $pos = -1;
        while ( ( $pos = index( $bits, '1', $pos + 1 ) ) >= 0 ) {
            my $column = $columns[$pos] //= [];
            # Low density can hide ubiquitous features. Each existing member
            # forms a pair with this record. If the mean exceeds three shared
            # positions per pair, auto falls back to packed before scoring.
            return undef if $automatic && ( $shared += @$column ) > $limit;
            push @$column, $i;
            push @lists, $column;
        }
        $active[$i] = \@lists;
        $counts[$i] = scalar @lists;
    }

    # If A and B occur together in two column lists, their intersection is
    # two. Count all intersections with A in one pass over its lists, then
    # turn those counts into scores in place. Only one row is kept at a time.
    my $hamming = $metric eq 'hamming';
    return sub {
        my ( $i, $first ) = @_;
        my @row = (0) x @counts;
        for my $column ( @{ $active[$i] } ) {
            ++$row[$_] for @$column;
        }
        my $count = $counts[$i];
        if ($hamming) {
            for my $j ( $first .. $#counts ) {
                $row[$j] = $count + $counts[$j] - 2 * $row[$j];
            }
        }
        else {
            for my $j ( $first .. $#counts ) {
                my $shared = $row[$j];
                $row[$j] = $shared
                  ? sprintf( '%.6f', $shared / ( $count + $counts[$j] - $shared ) )
                  : '0.000000';
            }
            # The diagonal is 1 even for an empty record; two distinct empty
            # records have zero similarity, as in the packed engine.
            $row[$i] = 1;
        }
        return \@row;
    };
}

1;
