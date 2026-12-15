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
use Math::RiceMath::Algebras qw(Signature scalar_type exp ln powf sin cos sinh cosh
    left_mul_matrix right_mul_matrix cross7 two_term_zero_divisors is_zero_divisor_pair);
my %wanted = map { ( $_ => 1 ) } qw(exp ln powf sin cos sinh cosh left_mul_matrix
    right_mul_matrix cross7 two_term_zero_divisors is_zero_divisor_pair);
my %counts;

sub evaluate {
    my ( $r, $sig, $args, $type ) = @_;
    my $f    = $r->{function};
    my @args = @{$args};
    my @out  = (9) x ( $f =~ /matrix/xms ? $sig->dim**2 : $sig->dim );
    @out = (9) if $r->{case} eq 'out';
    my $got;

    my $call = Math::RiceMath::Algebras->can($f);
    if    ( $f eq 'cross7' )               { $got = $call->( @args, $type ) }
    elsif ( $f eq 'is_zero_divisor_pair' ) { $got = [ $call->( $sig, @args, $type ) ] }
    elsif ( $f eq 'two_term_zero_divisors' ) {
        my @pairs = map { [ (0) x 6 ] } 1 .. 4;
        my $count = $call->( $sig, \@pairs );
        $got = [ $count, map { @{$_} } @pairs[ 0 .. ( $count < 4 ? $count : 4 ) - 1 ] ];
    }
    else {
        my @params = ( $sig, $args[0] );
        push @params, $args[1][0] if $f eq 'powf';
        $call->( @params, \@out, $type );
        $got = [ @out[ 0 .. ( $f =~ /matrix/xms ? $sig->dim**2 : $sig->dim ) - 1 ] ];
    }

    return $got;
}

sub replay {
    my ($file) = @_;
    my $kind   = $file =~ /f32/xms ? 'f32' : $file =~ /exact|zero_divisors/xms ? 'i64' : 'f64';
    my $type   = scalar_type($kind);
    for my $r ( grep { $wanted{ $_->{function} } }
        @{ read_table( File::Spec->catfile( $FindBin::Bin, 'fixtures', $file ) ) } )
    {
        $counts{$file}++;
        my $f     = $r->{function};
        my $label = "$file $f $r->{case}";
        my ( undef, $gammas ) = split /:/xms, $r->{sig};
        my $sig  = Signature->new( [ map { num($_) } split /,/xms, $gammas // q{} ] );
        my @args = map {
            [   map { $kind eq 'i64' ? num($_) : $type->from_f64( num($_) ) }
                    split /;/xms
            ]
        } split /\|/xms, $r->{args};
        my $got;
        my $error = dies { $got = evaluate( $r, $sig, \@args, $type ) };

        # Rust also checks these representable minima instead of the erroneous fixture error.
        if ( $f eq 'left_mul_matrix' && $r->{case} =~ /\A(?:dual|split_complex)_min\z/xms ) {
            is( $error, undef, "$label representable" );
            is( $got,   [ 0, $sig->gamma(1) ? $args[0][1] : 0, $args[0][1], 0 ], $label );
        }
        elsif ( $r->{error} ne q{-} ) {
            my ( $class, $name ) = split /:/xms, $r->{error};
            isa_ok( $error, ["Math::RiceMath::Algebras::Error::$class"], $label );
            is( $error->name, $name, "$label argument" ) if defined $name && ref $error;
        }
        else {
            is( $error, undef, "$label succeeds" );
            next if $error;
            for my $column ( grep { $r->{$_} ne q{-} } qw(o x) ) {
                my @want = map { num($_) } split /;/xms, $r->{$column};
                if ( $kind eq 'i64' ) { is( $got, \@want, "$label $column" ); next }
                my @scale = map { num($_) } split /;/xms, $r->{scale};
                is( scalar @{$got}, scalar @want, "$label length" );
                my $ok = 1;
                for my $i ( 0 .. $#want ) {
                    $ok &&= within_bound( abs( $got->[$i] - $want[$i] ),
                        $r->{k} * eps($kind) * $scale[$i] );
                }
                ok( $ok, "$label $column bound" );
            }
        }
    }
    return;
}
replay($_) for qw(exact.tsv values.tsv values_f32.tsv element_trig.tsv
    element_trig_f32.tsv zero_divisors.tsv);
is( [ map { $counts{$_} } sort keys %counts ],
    [ 37, 37, 58, 256, 253, 30 ],
    'all 671 fixture rows'
);

# Given Rust edge inputs, each public function retains its domain and output contract.
my $dual = Signature->new( [0] );
for my $f (qw(exp ln sin cos sinh cosh)) {
    my @out = ( 0, 0, 7 );
    Math::RiceMath::Algebras->can($f)->( $dual, [ $f eq 'ln' ? 1 : 0, 2 ], \@out );
    my $even = $f eq 'cos' || $f eq 'cosh';
    is( \@out, [ $even || $f eq 'exp' ? 1 : 0, $even ? 0 : 2, 7 ], "$f null vector and tail" );
}
isa_ok(
    dies { powf( $dual, [ -1, 0 ], 0, [ 0, 0 ] ) },
    ['Math::RiceMath::Algebras::Error::NoValue'],
    'power zero retains logarithm domain'
);
for my $f (qw(left_mul_matrix right_mul_matrix)) {
    is( ( dies { Math::RiceMath::Algebras->can($f)->( $dual, [1], [] ) } )->name,
        'a', "$f validation order" );
}
is( cross7( [ (0) x 7 ], [ (0) x 7 ] ),                 [ (0) x 7 ], 'cross zero' );
is( two_term_zero_divisors( Signature->new( [] ), [] ), 0,           'real search empty' );
is( is_zero_divisor_pair( $dual, [ 0, 0 ], [ 0, 1 ] ),  0, 'zero operand is not divisor pair' );
done_testing;
1;
