package main;
use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Replay;
require Test2::V0;    # runtime load: perl -c works without it
Test2::V0->import;

# Outside a clone, the results file is not available.
if ( !-e "$Bin/../../.git" && !defined $ENV{RICEMATH_ODE_RESULTS} ) {
    plan( skip_all => 'RICEMATH_ODE_RESULTS is not set outside a repository checkout' );
}

# Given RICEMATH_ODE_RESULTS unset, when the path is read, then it dies with a message naming it.
like( dies( sub { Replay::results_path( {} ) } ),
    qr/RICEMATH_ODE_RESULTS/msx, 'unset variable named' );

# Given the fixture results file, when counted, then the R count equals END and every function has a line.
my $file = Replay::read_results( Replay::results_path( \%ENV ) );
my @rows = @{ $file->{rows} };
is( scalar @rows, $file->{end}, 'R count equals END' );
my %seen  = map { $_->[2] => 1 } @rows;
my %open  = map { $_      => 1 } @{ $file->{open} };
my @names = Replay::names();
is( [ grep { !$seen{$_} && !$open{$_} } 0 .. $#names ], [], 'every function has a line' );
is( [ grep { !$seen{$_} } Replay::covered() ], [],
    'every function of the replay table has a line' );

# Given each R line, when replayed through the public subs, then status, bits and detail field are equal.
my @differences;
for my $row (@rows) {
    my ( undef, $type, $number, $label, undef, $want, $status, $field ) = @{$row};
    my ( $got_status, $got_field, $got ) = Replay::replay($row);
    next if $got_status == $status && $got_field eq $field && $got eq $want;
    push @differences,
        "$label $type $names[$number]: perl $got_status/$got_field/$got rust $status/$field/$want";
}
note( scalar(@rows) . ' lines replayed, ' . scalar(@differences) . ' differences' );
note($_) for @differences[ 0 .. ( @differences > 9 ? 9 : $#differences ) ];
is( \@differences, [], 'every R line has equal status, bits and detail field' );
done_testing();
1;
