package main;
use 5.020;
use strict;
use warnings;
use Test2::V0;
use File::Spec;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Fixture                 qw(rows parse_number check_value error_matches);
use Math::RiceMath::Expmath qw(pslq find_poly identify_linear);

sub execute {
    my ($r) = @_;
    my ( $max, $iter, @a ) = map { parse_number($_) } split /,/xms, $r->{args};
    if ( $r->{function} eq "pslq" ) {
        my @rel = (99) x ( @a - ( $r->{case} eq "short_rel" ? 1 : 0 ) );
        pslq( \@a, $max, $iter, \@rel );
        return \@rel;
    }
    my ( $n, $x ) = splice @a, 0, 2;
    my @co = (99) x ( $r->{function} eq "find_poly" ? $n + 1 : $n );
    if ( $r->{function} eq "find_poly" ) { find_poly( $x, $max, $iter, \@co ); }
    else                                 { identify_linear( $x, \@a, $max, $iter, \@co ); }
    return \@co;
}

# Given generated rows, when replayed, then exact coefficients and Rust error classes match.
my %count;
for my $file ( 'cases.tsv', 'cases_f32.tsv' ) {
    local $Math::RiceMath::Expmath::Pslq::F32 = $file =~ /f32/xms ? 1 : 0;
    my %cache;
    for my $r ( @{ rows( File::Spec->catfile( $Bin, 'fixtures', $file ) ) } ) {
        next if $r->{function} !~ /\A(?:pslq|find_poly|identify_linear)\z/xms;
        my $key = join q{:}, @{$r}{qw(function case args)};
        if ( !exists $cache{$key} ) {
            my $v = eval { execute($r) };
            $cache{$key} = [ $v, $@ ];
        }
        my ( $v, $e ) = @{ $cache{$key} };
        ok( defined $r->{error}
            ? error_matches( $r->{error}, $e )
            : !$e && check_value( $r, $v->[ $r->{index} ], 2**-52 ),
            "$file $key index $r->{index}"
        );
        $count{ $r->{function} }++;
    }
}
is( \%count, { pslq => 70, find_poly => 51, identify_linear => 38 }, "159 fixture rows replayed" );

# Given a zero entry, when iterations are disabled, then its unit vector costs no iterations.
my @out = (9) x 3;
is( pslq( [ 1.5, 0, 2 ], 10, 0, \@out ), 0,           "zero iterations" );
is( \@out,                               [ 0, 1, 0 ], "zero unit relation" );

# Given an exact relation above the bound, when searched, then output remains unchanged.
@out = ( 9, 9 );
ok( error_matches( "NoValue", dies { pslq( [ 1.5, 3 ], 1, 1000, \@out ) } ), "coefficient bound" );
is( \@out, [ 9, 9 ], "bound checked before writes" );
ok( error_matches( "NoValue", dies { pslq( [ 3, 3 ], 100, 0, \@out ) } ), "zero iteration limit" );

# Given a rational root, when identified, then the last coefficient is positive.
find_poly( 0.75, 100, 1000, \@out );
is( \@out, [ -3, 4 ], "polynomial sign" );

# Given a relation confined to the basis, when identified, then it cannot identify x.
@out = (0) x 3;
ok( error_matches(
        "NoValue",
        dies { identify_linear( 1.234, [ log(2), 2 * log(2) ], 100, 1000, \@out ) }
    ),
    "basis-only relation"
);

# Given i64 arithmetic, when updated, then digits stay exact and each overflow is rejected.
## no critic (Subroutines::ProtectPrivateSubs) -- Exercise checked arithmetic beyond the floating relation tolerance.
sub integer_edges {
    my $max = '9223372036854775807';
    is( Math::RiceMath::Expmath::Pslq::_mul_add( 1, $max, 0 ), $max, "i64 maximum exact" );
    is( Math::RiceMath::Expmath::Pslq::_mul_add( 1, '9007199254740992', 1 ),
        '9007199254740993', "beyond double integer precision" );
    is( Math::RiceMath::Expmath::Pslq::_mul_add( -1, $max, -1 ),
        '-9223372036854775808', "i64 minimum exact" );
    ok( error_matches( "NoValue", dies { Math::RiceMath::Expmath::Pslq::_mul_add( 1, $max, 1 ) } ),
        "addition overflow"
    );
    ok( error_matches(
            "NoValue",
            dies { Math::RiceMath::Expmath::Pslq::_mul_add( 2, $max, -$max ) }
        ),
        "product checked before cancellation"
    );
    return;
}
## use critic
integer_edges();
for my $x ( 1e300, 1e-300 ) {
    ok( error_matches( "NoValue", dies { pslq( [ $x, $x ], 100, 100, [ 0, 0 ] ) } ),
        "unrepresentable norm" );
}
done_testing;
1;
