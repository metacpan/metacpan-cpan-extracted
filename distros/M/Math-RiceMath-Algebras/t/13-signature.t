package main;
use 5.020;
use strict;
use warnings;
use Test2::V0;
use File::Basename qw(dirname);
use File::Spec;
use FindBin;
use lib File::Spec->catdir( dirname(__FILE__), 'lib' );
use Fixture                  qw(read_table num within_bound eps);
use Math::RiceMath::Algebras qw(Signature scalar_type basis_product mul conj norm);
my $ii  = 'Math::RiceMath::Algebras::Error::InvalidInput';
my $nv  = 'Math::RiceMath::Algebras::Error::NoValue';
my $int = scalar_type('i64');
my $q   = Signature->QUATERNION;

# Given Rust's signature edges, construction preserves dimensions and rejects invalid gammas.
is( Signature->REAL->dim,                1,         'real dimension' );
is( Signature->standard(6)->dim,         64,        'maximum dimension' );
is( Signature->new( [ -1, 1 ] )->gammas, [ -1, 1 ], 'gammas' );
for my $bad (
    dies { Signature->new( [2] ) },
    dies { Signature->new( [ (0) x 7 ] ) },
    dies { Signature->standard(7) }
    )
{
    isa_ok( $bad, [$ii], 'invalid signature' );
}
my @named
    = qw(REAL COMPLEX QUATERNION OCTONION SEDENION SPLIT_COMPLEX DUAL SPLIT_QUATERNION SPLIT_OCTONION);
is( [ map { Signature->$_()->levels } @named ], [ 0, 1, 2, 3, 4, 1, 1, 2, 3 ], 'named levels' );
my $copy = $q->gammas;
$copy->[0] = 0;
is( $q->gammas, [ -1, -1 ], 'gammas returns a copy' );

# Given Rust unit-test edge inputs, each CD function returns the same value or variant.
is( basis_product( $q, 1, 2 ),                    [ 1, 3 ], 'quaternion units' );
is( basis_product( Signature->DUAL, 1, 1 ),       [ 0, 0 ], 'dual square' );
is( ( dies { basis_product( $q, 4, 0 ) } )->name, 'i',      'basis index error' );
is( ( dies { basis_product( $q, 0, 4 ) } )->name, 'j',      'second basis index error' );
my @out = (0) x 4;
mul( $q, [ 1, 2, 3, 4 ], [ 5, 6, 7, 8 ], \@out, $int );
is( \@out, [ -60, 12, 30, 24 ], 'quaternion product' );
conj( $q, [ 1, 2, 3, 4 ], \@out, $int );
is( \@out, [ 1, -2, -3, -4 ], 'conjugate' );
is( norm( Signature->DUAL, [ 3, 99 ], $int ), 9, 'degenerate norm' );
isa_ok( dies { conj( $q, [ 0, '-9223372036854775808', 0, 0 ], \@out, $int ) },
    [$nv], 'conjugate overflow' );
isa_ok( dies { norm( Signature->COMPLEX, [ 1e200, 0 ] ) }, [$nv], 'norm overflow' );
is( ( dies { mul( $q, [1],         [2], [] ) } )->name, 'a', 'argument validation order' );
is( ( dies { mul( $q, [ (0) x 4 ], [2], [] ) } )->name, 'b', 'second argument validation' );
is( ( dies { conj( $q, [ (0) x 4 ], [] ) } )->name, 'out', 'short output' );
my @tail = ( 0, 0, 7 );
conj( Signature->COMPLEX, [ 1, 2 ], \@tail );
is( \@tail, [ 1, -2, 7 ], 'output tail retained' );

sub call_row {
    my ( $row, $type ) = @_;
    my ( undef, $g ) = split /:/xms, $row->{sig}, 2;
    my $sig = Signature->new( [ map { num($_) } split /,/xms, $g ] );
    my @a   = map {
        [   map { $type->kind eq 'i64' ? num($_) : $type->from_f64( num($_) ) }
                split /;/xms, $_
        ]
    } split /\|/xms, $row->{args};
    my $f = $row->{function};
    return basis_product( $sig, $a[0][0], $a[1][0] ) if $f eq 'basis_product';
    return [ norm( $sig, $a[0], $type ) ]            if $f eq 'norm';
    my @o = (0) x $sig->dim;
    if ( $f eq 'mul' ) { mul( $sig, $a[0], $a[1], \@o, $type ) }
    else               { conj( $sig, $a[0], \@o, $type ) }
    return \@o;
}

# Given named algebras, multiplication by the conjugate agrees with the independent norm identity.
for my $name (@named) {
    my $sig = Signature->$name();
    my @a   = map { ( $_ % 7 ) - 3 } 0 .. $sig->dim - 1;
    my @c   = (0) x $sig->dim;
    my @p   = @c;
    conj( $sig, \@a, \@c, $int );
    mul( $sig, \@a, \@c, \@p, $int );
    is( \@p, [ norm( $sig, \@a, $int ), (0) x ( $sig->dim - 1 ) ], "$name conjugate identity" );
}
is( [ map { Signature->SPLIT_QUATERNION->weight($_) } 0 .. 3 ], [ 1, 1, -1, -1 ], 'norm weights' );
is( [ map { $q->gamma($_) } 0 .. 3 ], [ 0, -1, -1, 0 ], 'one-based gamma' );

# Given generated rows, replay every CD row with its exact or per-component Rust bound.
my @files = qw(exact.tsv values.tsv values_f32.tsv);
my @kinds = qw(i64 f64 f32);
my @counts;
for my $index ( 0 .. 2 ) {
    my $type = scalar_type( $kinds[$index] );
    my @rows = grep { $_->{function} =~ /\A(?:basis_product|mul|conj|norm)\z/xms }
        @{ read_table( File::Spec->catfile( $FindBin::Bin, 'fixtures', $files[$index] ) ) };
    push @counts, scalar @rows;
    for my $row (@rows) {
        my $label = "$files[$index] $row->{function} $row->{case} $row->{sig}";
        my $got;
        my $error = dies { $got = call_row( $row, $type ) };
        if ( $row->{error} ne q{-} ) {
            my ( $kind, $name ) = split /:/xms, $row->{error};
            isa_ok( $error, ["Math::RiceMath::Algebras::Error::$kind"], $label );
            is( $error->name, $name, "$label field" ) if defined $name && ref $error;
            next;
        }
        is( $error, undef, "$label succeeds" );
        next if $error;
        for my $route (qw(o x)) {
            next if $row->{$route} eq q{-};
            my @want = map { num($_) } split /;/xms, $row->{$route};
            is( scalar @{$got}, scalar @want, "$label length" );
            if ( $index == 0 ) { is( $got, \@want, "$label $route exact" ); next }
            my @scale = map { num($_) } split /;/xms, $row->{scale};
            for my $i ( 0 .. $#want ) {
                ok( within_bound(
                        abs( $got->[$i] - $want[$i] ),
                        $row->{k} * eps( $kinds[$index] ) * $scale[$i]
                    ),
                    "$label $route component $i"
                );
            }
        }
    }
}
is( \@counts, [ 557, 247, 247 ], 'all 1051 CD fixture rows replayed' );
done_testing;
1;
