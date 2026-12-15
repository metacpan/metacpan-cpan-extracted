package main;
use strict;
use warnings;
use Test2::V0;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Fixture qw(read_fixture parse_list within_o);
use Math::RiceMath::FiniteMath
    qw(value annuity_pv annuity_fv growing_annuity_pv perpetuity growing_perpetuity sinking_fund_payment npv irr mirr);
my %call = (
    annuity_pv           => \&annuity_pv,
    annuity_fv           => \&annuity_fv,
    growing_annuity_pv   => \&growing_annuity_pv,
    perpetuity           => \&perpetuity,
    growing_perpetuity   => \&growing_perpetuity,
    sinking_fund_payment => \&sinking_fund_payment,
    npv                  => sub { my ( $r, @v ) = @_; return npv( $r, \@v ) },
    irr                  => sub { return irr( [@_] ) },
    mirr                 => sub { my ( $f, $r, @v ) = @_; return mirr( \@v, $f, $r ) },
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
    is( [ sort keys %counts ], [ sort keys %call ], "$file replays every annuity function" );
    is( [ grep { $counts{$_} < 20 } sort keys %counts ],
        [], "$file has at least 20 rows per function" );
}

# Given boundary inputs, when evaluated, then special cases and failures match Rust.
my $end = Math::RiceMath::FiniteMath::When->end;
is( annuity_pv( 0, 0, 10, $end ),      0,  "PV zero term" );
is( annuity_fv( 0, 0, 10, $end ),      0,  "FV zero term" );
is( growing_annuity_pv( 0, 0, 10, 5 ), 50, "equal rates" );
isa_ok(
    dies { perpetuity( 0, 0, $end ) },
    ["Math::RiceMath::FiniteMath::Error::NoValue"],
    "zero-rate perpetuity"
);
isa_ok(
    dies { growing_perpetuity( 0.05, 0.05, 10 ) },
    ["Math::RiceMath::FiniteMath::Error::NoValue"],
    "nonconvergent growth"
);
isa_ok(
    dies { sinking_fund_payment( 0, 0, 10, $end ) },
    ["Math::RiceMath::FiniteMath::Error::InvalidInput"],
    "zero sinking term"
);
is( npv( -0.5, [ 1e308, 0 ] ), 1e308, "zero cash flow skipped" );
isa_ok(
    dies { npv( -0.5, [ 0, 1e308 ] ) },
    ["Math::RiceMath::FiniteMath::Error::NoValue"],
    "NPV overflow"
);
isa_ok(
    dies { mirr( [ 0, 0, -1, 1 ], 1e308, 1e308 ) },
    ["Math::RiceMath::FiniteMath::Error::NoValue"],
    "MIRR underflow totals"
);
isa_ok(
    dies { irr( [ 0, 0 ] ) },
    ["Math::RiceMath::FiniteMath::Error::NoSolution"],
    "IRR requires signs"
);
isa_ok(
    dies { mirr( [ 0, 0 ], 0, 0 ) },
    ["Math::RiceMath::FiniteMath::Error::NoSolution"],
    "MIRR requires signs"
);
done_testing;
1;
