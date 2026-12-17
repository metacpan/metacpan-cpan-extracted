package main;
use 5.020;
use strict;
use warnings;
require Test2::V0;
Test2::V0->import;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Replay;

plan( skip_all => 'repository checkout required' )
    if !-e "$Bin/../../.git" && !$ENV{RICEMATH_PHYS_STATS_RESULTS};

# Given no stream variable, when loading, then fail and name the variable.
{
    local $ENV{RICEMATH_PHYS_STATS_RESULTS} = undef;
    delete $ENV{RICEMATH_PHYS_STATS_RESULTS};
    like(
        dies( sub { Replay::load_rows() } ),
        qr/RICEMATH_PHYS_STATS_RESULTS/xms,
        'missing stream variable is a failure'
    );
}

my ( $rows, $end ) = Replay::load_rows();
my ( %seen, %counts );
my $differences = 0;

# Given native rows, when publicly called, then status, bits and detail field agree.
for my $row ( @{$rows} ) {
    $seen{ $row->{precision} }{ $row->{name} } = 1;
    $counts{ $row->{precision} }++;
    my $difference = Replay::compare_call($row);
    next if !defined $difference;
    $differences++;
    note($difference) if $differences <= 10;
}
note("replayed $counts{f64} f64 and $counts{f32} f32 rows; $differences differences");
is( $differences, 0, 'every R line agrees with the native core' );

# Given the stream, when counted, then END agrees and each precision covers every function.
is( scalar @{$rows}, $end, 'R count equals END' );
my @names = Replay::function_names();
is( [ sort @Math::RiceMath::PhysStats::EXPORT_OK ],
    [ sort map { ( $_, "${_}_f32" ) } @names ],
    'table covers the entire public API'
);
for my $precision (qw(f64 f32)) {
    is( [ sort keys %{ $seen{$precision} } ], [ sort @names ], "$precision covers every function" );
}
done_testing();
1;
