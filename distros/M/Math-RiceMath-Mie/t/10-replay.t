package main;

use strict;
use warnings;
use Test2::V0;
use FindBin;
use lib "$FindBin::Bin/lib";
use Replay qw(read_results function_names call_row);
use File::Spec;

plan( skip_all => 'repository checkout required' )
    if !defined $ENV{RICEMATH_MIE_RESULTS}
    && !-e File::Spec->catfile( $FindBin::Bin, '..', '..', '.git' );

my ( $rows, $end ) = read_results();
my ( %seen, %count, @diff );
for my $row ( @{$rows} ) {
    $seen{ $row->{function} }++;
    $count{ $row->{precision} }++;
    my ( $code, $bits, $field ) = call_row($row);
    my @bad;
    push @bad, "code $code, expected $row->{code}" if $code != $row->{code};
    if ( $code == 0 && $row->{code} == 0 && $bits ne $row->{expected} ) {
        push @bad, "bits $bits, expected $row->{expected}";
    }
    push @bad, "field $field, expected $row->{field}"
        if $row->{code} != 0 && $field ne $row->{field};
    push @diff, "$row->{precision} $row->{function} $row->{location}: " . join( q{; }, @bad )
        if @bad;
}
note "replayed $_: $count{$_}" for sort keys %count;
note 'differences: ' . scalar @diff;
note $_ for @diff[ 0 .. ( @diff > 10 ? 9 : $#diff ) ];

is( \@diff,          [],   'Every R line has the same status, bits and detail field' );
is( scalar @{$rows}, $end, 'The R count equals END' );
my @missing = grep { !$seen{$_} } function_names();
is( \@missing, [], 'Every function has a line' );

done_testing;

1;
