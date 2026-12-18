package main;
use strict;
use warnings;
use FindBin qw($Bin);
use Test2::V0;
use lib "$Bin/../lib", "$Bin/lib";

BEGIN {
    my $native = eval {
        require Math::RiceMath::Unitary::FFI;
        Math::RiceMath::Unitary::FFI::find_library();
        1;
    };
    if ( !$native ) {
        my ($why) = split /\n/x, "$@";
        plan( skip_all => "needs FFI::Platypus and the native library: $why" );
    }
}
use Replay qw(read_rows replay_row function_names);

my $path = $ENV{RICEMATH_UNITARY_RESULTS};
plan( skip_all => 'RICEMATH_UNITARY_RESULTS does not name a file' )
    if !defined $path || $path eq q{} || !-f $path;

# Given the native result stream, every R line must replay with equal status, bits and field.
my ( $end, @rows ) = read_rows($path);
my @differences = grep { $_ ne q{} } map { replay_row($_) } @rows;
my @first       = @differences > 10 ? @differences[ 0 .. 9 ] : @differences;

is( scalar @differences, 0, 'every R line has the same status, bits and detail field' )
    or diag( join "\n", @first );
note(
    'replayed ' . scalar(@rows) . ' R lines, END ' . $end . ', ' . @differences . ' differences' );
note($_) for @first;

# Given the file, when counted, then the R count equals END and every function has a line.
is( scalar @rows, $end, 'the R count equals END' );
my %count;
$count{ $_->[1] }++ for @rows;
note( join q{ }, map {"$_=$count{$_}"} sort keys %count );
my %seen = map { $_->[2] => 1 } @rows;
is( [ grep { !$seen{$_} } function_names() ], [], 'every function has a line' );
is( [ sort keys %seen ], [ function_names() ],    'no line names an unknown function' );

done_testing;

1;
