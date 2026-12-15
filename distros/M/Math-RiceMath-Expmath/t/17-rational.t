package main;
use 5.020;
use strict;
use warnings;
use Test2::V0;
use File::Spec;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Fixture                 qw(rows parse_number check_value error_matches);
use Math::RiceMath::Expmath qw(farey_neighbors simplest_between best_rational rational_within);

my $total = 0;

# Given generated rows, when replayed, then exact digits and Rust error classes match.
for my $file ( 'cases.tsv', 'cases_f32.tsv' ) {
    my %cache;
    for my $r ( @{ rows( File::Spec->catfile( $Bin, 'fixtures', split m{/}xms, $file ) ) } ) {
        my $f = $r->{function};
        next if $f ne 'best_rational' && $f ne 'rational_within';
        my $key = join q{:}, $f, $r->{case}, $r->{args};
        $cache{$key} //= do {
            my @args = map { parse_number($_) } split /,/xms, $r->{args};
            $args[1] = ( split /,/xms, $r->{args} )[1] if $f eq 'best_rational';
            my $code = $f eq 'best_rational' ? \&best_rational : \&rational_within;
            my ( @got, $err );
            eval { @got = $code->(@args); 1 } or do { $err = $@ };
            [ \@got, $err ];
        };
        my ( $v, $e ) = @{ $cache{$key} };
        ok( defined $r->{error}
            ? error_matches( $r->{error}, $e )
            : !$e && check_value( $r, $v->[ $r->{index} ], 0 ),
            "$file $key index $r->{index}"
        );
        $total++;
    }
}

# Given farey rows, when replayed, then the fractions or the argument error match.
sub fractions {
    my ($text) = @_;
    return map { split m{/}xms } split /\s+/xms, $text;
}

for my $r ( @{ rows( File::Spec->catfile( $Bin, 'fixtures', 'data', 'farey.tsv' ) ) } ) {
    my @a    = split /,/xms, $r->{args};
    my $code = $r->{function} eq 'farey_neighbors' ? \&farey_neighbors : \&simplest_between;
    my @got  = eval { $code->(@a) };
    my $e    = $@;
    if ( $r->{result} =~ /\Aerror:(\w+)\z/xms ) {
        ok( error_matches( "InvalidInput:$1", $e ), "farey $r->{case} error" );
    }
    else {
        is( \@got, [ fractions( $r->{result} ) ], "farey $r->{function} $r->{case}" );
    }
    $total++;
}
ok( $total > 300, "replayed $total rows" );

# Given edge inputs, when called, then the Rust unit-test values return.
is( [ farey_neighbors( 2, 5, 10 ) ], [ 3, 8, 3, 7 ], 'farey_neighbors doc example' );
is( [ simplest_between( 1, 3, 1, 2 ) ], [ 2, 5 ], 'simplest_between doc example' );
is( [ best_rational( unpack( 'f', pack 'f', 0.1 ), 1 << 31 ) ],
    [ 13_421_773, 134_217_728 ],
    'best_rational f32 0.1'
);
is( [ best_rational( 3.141592653589793, 113 ) ],     [ 355, 113 ], 'best_rational pi' );
is( [ rational_within( 3.141592653589793, 0.002 ) ], [ 22,  7 ],   'rational_within pi' );
ok( error_matches( 'InvalidInput:max_den', dies { best_rational( 1.5, 0 ) } ),   'zero max_den' );
ok( error_matches( 'InvalidInput:tol',     dies { rational_within( 1.5, 0 ) } ), 'zero tol' );
done_testing;
1;
