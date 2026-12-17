package main;
use strict;
use warnings;
use Test2::V0;
use FindBin ();
use lib "$FindBin::Bin/lib";
use Replay qw(ENV_NAME NAMES read_rows compare_row);

plan skip_all => 'repository checkout required'
    if !-e "$FindBin::Bin/../../.git" && !$ENV{RICEMATH_ASTRO_OBS_RESULTS};

# Given RICEMATH_ASTRO_OBS_RESULTS unset, when rows are read, then it fails naming the variable.
{
    local $ENV{ +ENV_NAME } = undef;
    delete $ENV{ +ENV_NAME };
    like( dies { read_rows() }, qr/\bRICEMATH_ASTRO_OBS_RESULTS\b/xms, 'unset variable is named' );
}
die ENV_NAME . " must name the Rust fixture_results.tsv file\n" if !$ENV{ +ENV_NAME };

my ( $rows, $count ) = read_rows();

# Given the results file, when counted, then the R count equals END and every function has a line.
is( scalar @{$rows}, $count, 'R count equals END' );
my %seen;
$seen{ $_->{lane} }{ $_->{name} } = 1 for @{$rows};
for my $lane (qw(f64 f32)) {
    my @missing = grep { !$seen{$lane}{$_} } NAMES();
    is( \@missing, [], "$lane: every function has a line" );
}

# Given each R line, when replayed through the public subs, then status, bits and field are equal.
my @differences = grep {defined} map { compare_row($_) } @{$rows};
note "replayed $count lines, ", scalar @differences, ' differences';
note $_ for @differences[ 0 .. ( $#differences < 9 ? $#differences : 9 ) ];
is( scalar @differences, 0, 'every row has equal status, bits and detail field' );

done_testing;
1;
