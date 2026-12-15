package main;
use strict;
use warnings;
use Test2::V0;
use List::Util qw(sum);
use FindBin    qw($Bin);
use lib "$Bin/lib";
use Fixture                    qw(read_fixture parse_list within_o);
use Math::RiceMath::FiniteMath qw(value fv pv pmt nper rate ipmt ppmt);
my %call = (
    fv   => \&fv,
    pv   => \&pv,
    pmt  => \&pmt,
    nper => \&nper,
    rate => \&rate,
    ipmt => \&ipmt,
    ppmt => \&ppmt
);

# Given all fixture rows, when replayed, then match the Rust tolerance or error class.
for my $file (qw(finite.tsv finite_f32.tsv)) {
    my $eps = $file eq "finite.tsv" ? 2**-52 : 2**-23;
    my %counts;
    for my $row ( @{ read_fixture( File::Spec->catfile( $Bin, q{fixtures}, $file ) ) } ) {
        my $fn = $call{ $row->{function} } or next;
        $counts{ $row->{function} }++;
        my $label = "$file $row->{function} $row->{case}";
        my @args  = @{ parse_list( $row->{args} ) };
        @args = map { unpack q{f}, pack q{f}, $_ } @args if $eps == 2**-23;
        push @args, Math::RiceMath::FiniteMath::When->new( ucfirst $row->{when} ) if $row->{when};

        # Perl computes doubles; the f32 replay also checks result representability.
        my $run = sub {
            my $y = $fn->(@args);
            return $eps == 2**-23 ? value( unpack q{f}, pack q{f}, $y ) : $y;
        };
        if ( $row->{o} =~ m{\Aerr:([^:]+)(?::(.+))?\z}msx ) {
            my ( $kind, $name ) = ( $1, $2 );
            my $error = dies { $run->() };
            isa_ok( $error, ["Math::RiceMath::FiniteMath::Error::$kind"], $label );
            is( $error->{name}, $name, "$label input" ) if defined $name;
            next;
        }
        my $y = $run->();
        ok( within_o( $y, $row->{o}, $row->{k}, $eps, $row->{scale} ), "$label O" );
    }
    is( [ sort keys %counts ], [ sort keys %call ], "$file replays every function" );
    diag( "$file replayed " . sum( values %counts ) . " rows" );
}

# Given boundary inputs, when evaluated, then special cases and failures match Rust.
my $end   = Math::RiceMath::FiniteMath::When->end;
my $begin = Math::RiceMath::FiniteMath::When->begin;
is( fv( 0, 10, -8, 100, $end ),     -20, "FV zero rate" );
is( pv( 0, 4, 1, 1, $end ),         -5,  "PV zero rate" );
is( pmt( 0, 10, 100, -20, $begin ), -8,  "payment zero rate" );

is( rate( 12, -100, 1200, 0, $end ), 0, "zero root" );
isa_ok(
    dies { nper( 0, 0, 0, 0, $end ) },
    ["Math::RiceMath::FiniteMath::Error::NoValue"],
    "undefined periods"
);
is( ipmt( 0.01, 1, 12, 1000, 0, $begin ), 0, "first due interest" );
my $tiny      = 2**-1022;
my $principal = ppmt( -2**-53, 1, 2, $tiny, 0, $end );
ok( $principal < 0 && abs( $principal + $tiny / 2 ) <= $tiny * 2**-52,
    "exact growth preserves small principal" );

# Given invalid inputs, when the beginning shortcut applies, then validation still wins.
for my $fn ( \&ipmt, \&ppmt ) {
    for my $case (
        [ 0.1, 0,          0,   100, 0, 'nper' ],
        [ 0.1, 3,          2.5, 100, 0, 'per' ],
        [ 0.1, 1.5,        2,   100, 0, 'per' ],
        [ 0.1, 4294967296, 5e9, 100, 0, 'per' ]
        )
    {
        my @args  = @{$case};
        my $name  = pop @args;
        my $error = dies { $fn->( @args, $begin ) };
        isa_ok( $error, ["Math::RiceMath::FiniteMath::Error::InvalidInput"] );
        is( $error->{name}, $name, "input name" );
    }
}
done_testing;
1;
