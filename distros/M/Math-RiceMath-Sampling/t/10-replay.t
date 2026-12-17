package main;

use 5.020;
use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";

BEGIN {
    for my $module (qw(Test2::V0 FFI::Platypus)) {
        ( my $file = "$module.pm" ) =~ s{::}{/}gmsx;
        next if eval { require $file; 1 };    ## no critic (Modules::RequireBarewordIncludes) -- loads test dependencies by name
        print "1..0 # SKIP $module is not installed\n";
        exit 0;
    }
    Test2::V0->import;
}

plan( skip_all => 'repository checkout required and RICEMATH_SAMPLING_RESULTS unset' )
    if !-e "$Bin/../../.git" && !defined $ENV{RICEMATH_SAMPLING_RESULTS};

require Replay;    ## no critic (Modules::RequireBarewordIncludes) -- loaded at run time: a syntax check needs no FFI::Platypus

# Given RICEMATH_SAMPLING_RESULTS unset, when the rows load, then it fails and names the variable.
my $unset = dies { local $ENV{RICEMATH_SAMPLING_RESULTS} = undef; Replay::load_rows() };
like( $unset, qr/RICEMATH_SAMPLING_RESULTS/msx, 'an unset results variable is named' );

# The stream comes from one run of the Rust core; no expected value is typed here.
my ( $rows, $count ) = Replay::load_rows();

# Given the stream, when counted, then the R count equals END and every function has a line.
is( scalar @{$rows}, $count, 'R lines equal the END count' );
my %seen = map { $_->{name} => 1 } @{$rows};
is( [ sort keys %seen ], [ Replay::function_names() ], 'every function has a line' );

# Given every R line, when replayed, then status, result bits and detail field agree.
my @differences = grep {defined} map { Replay::compare($_) } @{$rows};
note( 'replayed R lines: ' . scalar @{$rows} . ', END: ' . $count );
note( 'differences: ' . scalar @differences );
note($_) for @differences[ 0 .. ( @differences > 10 ? 9 : $#differences ) ];
is( scalar @differences, 0, 'every R line replays with equal status, bits and field' );

# Given altered expectations, when replayed, then the changed bits and field are found.
my ($success) = grep { !$_->{status} && @{ $_->{results} } } @{$rows};
my ($error)   = grep { $_->{status}  && length $_->{field} } @{$rows};
is( Replay::compare($success), undef, 'a success row replays' );
is( Replay::compare($error),   undef, 'an error row replays' );
my %bits = (
    %{$success},
    results =>
        [ $success->{results}[0] ^ 1, @{ $success->{results} }[ 1 .. $#{ $success->{results} } ] ]
);
my %field = ( %{$error}, field => $error->{field} . '_changed' );
ok( defined Replay::compare( \%bits ),  'changed result bits are found' );
ok( defined Replay::compare( \%field ), 'a changed detail field is found' );

done_testing;

1;
