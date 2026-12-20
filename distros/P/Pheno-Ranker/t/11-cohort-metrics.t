use strict;
use warnings;
use lib qw(lib);
use File::Temp qw(tempdir);
use Path::Tiny qw(path);
use Test::More;
use Test::Exception;
use Pheno::Ranker::Compare::Matrix qw(cohort_comparison);
use Pheno::Ranker::Graph qw(binary_hash2graph);
use Pheno::Ranker::Metrics qw(hd_fast jaccard_similarity_formatted);

my $dir = path( tempdir( CLEANUP => 1 ) );
my @ids = qw(R1 R2 R3 R10 R11);

sub records {
    my %rows;
    for my $i ( 0 .. $#_ ) {
        $rows{ $ids[$i] } = {
            binary_digit_string          => '0',
            binary_digit_string_weighted => $_[$i],
        };
    }
    return \%rows;
}

for my $metric (qw(hamming jaccard)) {
    subtest $metric => sub {
        my $jaccard = $metric eq 'jaccard';
        my $score = $jaccard ? \&jaccard_similarity_formatted : \&hd_fast;
        my $diagonal = $jaccard ? 1 : 0;
        my $matrix = $dir->child('matrix.txt');
        my %options = (
            out_file                  => "$matrix",
            similarity_metric_cohort  => $metric,
            max_matrix_records_in_ram => 100,
        );

        for my $width ( 0, 1, 7, 8, 9, 17, 513 ) {
            my @bits = (
                '0' x $width, '0' x $width, '1' x $width,
                substr( '01' x $width, 0, $width ),
                $width ? ( '0' x ($width - 1) ) . '1' : '',
            );
            my $rows = records(@bits);
            my @expected = join "\t", '', @ids;
            for my $i ( 0 .. $#ids ) {
                push @expected, join "\t", $ids[$i], map {
                    $i == $_ ? $diagonal : $score->( $bits[$i], $bits[$_] )
                } 0 .. $#ids;
            }
            for my $engine (qw(auto packed inverted)) {
                for my $limit ( 0, 100 ) {
                    cohort_comparison( $rows, { %options, cohort_engine => $engine,
                        max_matrix_records_in_ram => $limit } );
                    is_deeply [ $matrix->lines( { chomp => 1 } ) ], \@expected,
                      "$engine: $width bits, RAM limit $limit matches original string metrics";
                }
            }
        }

        # R1 and R2 differ in two positions, sharing one of three set bits.
        my $rows = records(qw(100000001 100000010 000000000));
        cohort_comparison( $rows, { %options, matrix_format => 'mtx' } );
        my @entries = grep { !/^%/ } $matrix->lines( { chomp => 1 } );
        my $size = shift @entries;
        my @expected = $jaccard
          ? ( '1 1 1', '1 2 0.333333', '2 2 1', '3 3 1' )
          : ( '1 2 2', '1 3 2', '2 3 2' );
        is_deeply [ split ' ', $size ], [ 3, 3, scalar @expected ], 'Matrix Market dimensions';
        is_deeply \@entries, \@expected, 'symmetric Matrix Market stores only nonzero entries';

        my $graph = binary_hash2graph({
            ref_binary_hash  => $rows,
            metric           => $metric,
            json             => "$dir/graph.json",
            graph_stats      => 1,
            graph_min_weight => $jaccard ? 0.333333 : 2,
            graph_max_weight => $jaccard ? 0.333333 : 2,
        });
        my @edges = map { $_->{data} } @{ $graph->{elements}{edges} };
        my @pairs = $jaccard ? ( [1,2] ) : ( [1,2], [1,3], [2,3] );
        is_deeply \@edges, [ map {
            +{ source => 'R'.$_->[0], target => 'R'.$_->[1], weight => $jaccard ? '0.333333' : 2 }
        } @pairs ], 'graph applies inclusive thresholds to the reported scores';

        throws_ok { cohort_comparison( records('1', '10'), \%options ) }
          qr/(?:same|equal) length/, 'unequal lengths cannot be hidden by byte padding';
    };
}

done_testing;
