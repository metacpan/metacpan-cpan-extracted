package main;

use strict;
use warnings;
use Test2::V0;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Fixture                    qw(read_fixture parse_list within_o within_x);
use Math::RiceMath::FiniteMath qw(schedule balance_after total_interest total_paid);

my %call = (
    schedule => sub {
        my ($a) = @_;
        my $s = schedule( @{$a}[ 0 .. 2 ] );
        my $p;
        for ( 1 .. $a->[3] ) { $p = $s->next }
        return [ @{$p}{qw(payment interest principal balance)} ];
    },
    balance_after  => sub { return [ balance_after( @{ $_[0] } ) ] },
    total_interest => sub { return [ total_interest( @{ $_[0] } ) ] },
    total_paid     => sub { return [ total_paid( @{ $_[0] } ) ] },
);

# Given each oracle row, when evaluated, then use the Rust route O/X bounds or error tag.
for my $file (qw(finite.tsv finite_f32.tsv)) {
    my $eps = $file eq 'finite.tsv' ? 2**-52 : 2**-23;
    my %counts;
    for my $row ( @{ read_fixture( File::Spec->catfile( $Bin, q{fixtures}, $file ) ) } ) {
        my $fn = $call{ $row->{function} } or next;
        $counts{ $row->{function} }++;
        my $label = "$file $row->{function} $row->{case}";
        my $args  = parse_list( $row->{args} );
        if ( $row->{o} =~ m{\Aerr:([^:]+)(?::(.+))?\z}msx ) {
            my ( $kind, $name ) = ( $1, $2 );
            my $error = dies { $fn->($args) };
            isa_ok( $error, ["Math::RiceMath::FiniteMath::Error::$kind"], $label );
            is( $error->{name}, $name, "$label input" ) if defined $name;
            next;
        }
        my $y     = $fn->($args);
        my $o     = parse_list( $row->{o} );
        my $scale = parse_list( $row->{scale} );
        my $x     = parse_list( $row->{x} );
        is( scalar @{$y}, scalar @{$o}, "$label result length" );
        for my $i ( 0 .. $#{$o} ) {
            my $s = $scale->[ @{$scale} == 1 ? 0 : $i ];
            ok( within_o( $y->[$i], $o->[$i], $row->{k}, $eps, $s ),           "$label O $i" );
            ok( within_x( $y->[$i], $o->[$i], $x->[$i], $row->{k}, $eps, $s ), "$label X $i" )
                if $x;
        }
    }
    is( [ sort keys %counts ], [ sort keys %call ], "$file replays every amortization function" );
    is( [ grep { $counts{$_} < 20 } sort keys %counts ],
        [], "$file has at least 20 rows per function" );
}

# Given zero rate, when iterated, then numbering, size and exact closure match Rust.
my $s = schedule( 0, 2, 100 );
isa_ok( $s, ['Math::RiceMath::FiniteMath::Schedule'] );
is( $s->size_hint, [ 2, 2 ], 'initial size' );
my $p = $s->next;
isa_ok( $p, ['Math::RiceMath::FiniteMath::Period'] );
is( [ @{$p}{qw(number payment interest principal balance)} ],
    [ 1, 50, 0, 50, 50 ],
    'first zero-rate period'
);
is( $s->size_hint,                 [ 1, 1 ], 'remaining size' );
is( $s->next->{balance},           0,        'last payment closes exactly' );
is( $s->size_hint,                 [ 0, 0 ], 'exhausted size' );
is( $s->next,                      undef,    'exhausted iterator' );
is( $s->next,                      undef,    'iterator stays exhausted' );
is( balance_after( 0, 2, 100, 1 ), 50,       'balance zero-rate edge' );
is( total_interest( 0, 2, 100 ),   0,        'interest zero-rate edge' );
is( total_paid( 0, 2, 100 ),       100,      'paid zero-rate edge' );

# Given overflowing valid inputs, when evaluated, then throw NoValue.
for my $fn ( \&schedule, \&total_interest, \&total_paid ) {
    isa_ok(
        dies { $fn->( 1e308, 2, 1e308 ) },
        ['Math::RiceMath::FiniteMath::Error::NoValue'],
        'overflow class'
    );
}

done_testing;

1;
