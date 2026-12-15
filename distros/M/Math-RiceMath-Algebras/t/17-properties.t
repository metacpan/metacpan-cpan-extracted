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
use Math::RiceMath::Algebras qw(Signature scalar_type is_commutative is_associative
    is_alternative is_flexible is_composition split_polar split_from_polar to_null_basis
    from_null_basis split_sqrt split_sin split_cos split_quaternion_to_matrix
    split_quaternion_from_matrix split_quaternion_kind);
my %wanted = map { ( $_ => 1 ) } qw(is_commutative is_associative is_alternative is_flexible
    is_composition split_polar split_from_polar to_null_basis from_null_basis split_sqrt
    split_sin split_cos split_quaternion_to_matrix split_quaternion_from_matrix
    split_quaternion_kind);
my %counts;

sub evaluate {
    my ( $f, $sig, $args, $type ) = @_;
    my $call = Math::RiceMath::Algebras->can($f);
    return $call->($sig) if $f =~ /\Ais_/xms;
    return $call->( ( map { $_->[0] } @{$args} ), $type ) if $f eq 'split_from_polar';
    return $call->( $args->[0], $type );
}

sub check_values {
    my ( $r, $kind, $got, $label ) = @_;
    for my $column ( grep { $r->{$_} ne q{-} } qw(o x) ) {
        my @want = map { num($_) } split /;/xms, $r->{$column};
        my @out  = ref $got ? @{$got} : ($got);
        if ( $kind eq 'i64' || $r->{function} =~ /\Ais_|_kind\z/xms ) {
            is( \@out, \@want, "$label $column" );
            next;
        }
        my @scale = map { num($_) } split /;/xms, $r->{scale};
        my @orig  = map { num($_) } split /;/xms, $r->{o};
        my $ok    = @out == @want ? 1 : 0;
        for my $i ( 0 .. $#want ) {
            my $extra = $column eq 'x' ? abs( $want[$i] - $orig[$i] ) : 0;
            $ok &&= within_bound( abs( $out[$i] - $want[$i] ),
                $r->{k} * eps($kind) * $scale[$i] + $extra );
        }
        ok( $ok, "$label $column bound" );
    }
    return;
}

sub replay {
    my ($file) = @_;
    my $kind   = $file =~ /f32/xms ? 'f32' : $file =~ /exact/xms ? 'i64' : 'f64';
    my $type   = scalar_type($kind);
    for my $r ( grep { $wanted{ $_->{function} } }
        @{ read_table( File::Spec->catfile( $FindBin::Bin, 'fixtures', $file ) ) } )
    {
        $counts{$file}++;
        my $label = "$file $r->{function} $r->{case}";
        my ( undef, $gammas ) = split /:/xms, $r->{sig};
        my $sig  = Signature->new( [ map { num($_) } split /,/xms, $gammas // q{} ] );
        my @args = map {
            [   map { $kind eq 'i64' ? num($_) : $type->from_f64( num($_) ) }
                    split /;/xms
            ]
        } split /\|/xms, $r->{args};
        my $got;
        my $error = dies { $got = evaluate( $r->{function}, $sig, \@args, $type ) };

        if ( $r->{error} ne q{-} ) {
            my ( $class, $name ) = split /:/xms, $r->{error};
            isa_ok( $error, ["Math::RiceMath::Algebras::Error::$class"], $label );
            is( $error->name, $name, "$label argument" ) if defined $name && ref $error;
            next;
        }
        is( $error, undef, "$label succeeds" );
        check_values( $r, $kind, $got, $label ) if !$error;
    }
    return;
}
my @files = qw(exact.tsv values.tsv values_f32.tsv split_functions.tsv
    split_functions_f32.tsv);
replay($_) for @files;
is( [ map { $counts{$_} } @files ], [ 672, 57, 57, 28, 28 ], 'all 842 fixture rows' );

# Given Rust edge inputs, each function keeps its contract.
my $f64  = scalar_type('f64');
my $i64  = scalar_type('i64');
my $sig3 = Signature->OCTONION;
is( is_commutative( Signature->QUATERNION ), 0, 'quaternions do not commute' );

is( is_associative($sig3), 0, 'octonions are not associative' );

is( is_alternative($sig3), 1, 'octonions are alternative' );

is( is_alternative( Signature->SEDENION ), 0, 'sedenions are not alternative' );

is( is_flexible( Signature->SEDENION ), 1, 'sedenions are flexible' );

is( is_composition( Signature->SEDENION ), 0, 'sedenions have no composition' );

is( split_polar( [ 1, 0 ] ), [ 1, 0 ], 'polar of one' );

is( split_from_polar( 2, 0 ), [ 2, 0 ], 'from polar at zero angle' );

is( to_null_basis( [ 3, 1 ], $i64 ), [ 4, 2 ], 'null basis exact' );

is( from_null_basis( [ 4, 2 ] ), [ 3, 1 ], 'from null basis' );

is( split_sqrt( [ 4, 0 ] ), [ 2, 0 ], 'sqrt of four' );

is( split_sin( [ 0, 0 ] ), [ 0, 0 ], 'sin of zero' );

is( [ map { 0 + $_ } @{ split_cos( [ 0, 0 ] ) } ], [ 1, 0 ], 'cos of zero' );

is( split_quaternion_to_matrix( [ 1, 2, 3, 4 ], $i64 ), [ 5, 5, 1, -3 ], 'to matrix' );

is( split_quaternion_from_matrix( [ 5, 5, 1, -3 ] ), [ 1, 2, 3, 4 ], 'from matrix' );

is( split_quaternion_kind( [ 0, 1, 0, 0 ], $i64 ), 1, 'elliptic kind' );

isa_ok( dies { split_sqrt( [ 1, 2, 3 ] ) },
    ['Math::RiceMath::Algebras::Error::InvalidInput'], 'length' );
done_testing;
1;
