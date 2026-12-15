package main;
use 5.020;
use strict;
use warnings;
use Test2::V0;
use File::Basename qw(dirname);
use File::Spec;
use FindBin;
use lib File::Spec->catdir( dirname(__FILE__), 'lib' );
use Fixture qw(read_table num within_bound eps);
use Math::RiceMath::Algebras
    qw(Signature scalar_type inverse div_right div_left commutator associator
    moufang_left moufang_right moufang_middle);
my $nv   = 'Math::RiceMath::Algebras::Error::NoValue';
my $int  = scalar_type('i64');
my $real = Signature->REAL;
my @out  = ( 0, 9 );

# Given Rust's large and null inverse edges, scaling succeeds and a null norm throws NoValue.
inverse( Signature->COMPLEX, [ 1e300, 1e300 ], \@out );
ok( $out[0] > 0 && $out[1] < 0, 'large inverse stays finite' );
isa_ok( dies { inverse( Signature->SPLIT_COMPLEX, [ 1, 1 ], \@out ) }, [$nv], 'null inverse' );

# Given quotient argument edges, validation precedes inversion and preserves argument names.
for my $f ( \&div_right, \&div_left ) {
    is( ( dies { $f->( $real, [],  [ num('nan') ], [] ) } )->name, 'a', 'first quotient argument' );
    is( ( dies { $f->( $real, [1], [ num('nan') ], [] ) } )->name, 'b',
        'second quotient argument' );
    is( ( dies { $f->( $real, [1], [0], [] ) } )->name, 'out', 'output checked before inverse' );
}

# Given Rust's bracket edges, exact arithmetic preserves the output tail and rejects overflow.
@out = ( 0, 9 );
commutator( $real, [1], [1], \@out, $int );
is( \@out, [ 0, 9 ], 'real commutator' );
@out = ( 0, 9 );
associator( $real, [1], [1], [1], \@out, $int );
is( \@out, [ 0, 9 ], 'real associator retains tail' );
for my $pair ( [ [], [], [], 'a' ], [ [1], [], [], 'b' ], [ [1], [1], [], 'c' ] ) {
    is( ( dies { associator( $real, @{$pair}[ 0 .. 2 ], [] ) } )->name,
        $pair->[3], 'associator order' );
}

# Given the Rust Moufang short-input edges, each function checks x before out.
for my $f ( \&moufang_left, \&moufang_right, \&moufang_middle ) {
    is( ( dies { $f->( Signature->QUATERNION, [ (1) x 3 ], [ (1) x 4 ], [ (1) x 4 ], [] ) } )->name,
        'x',
        'Moufang short element'
    );
    is( ( dies { $f->( Signature->QUATERNION, [ (1) x 4 ], [ (1) x 4 ], [ (1) x 4 ], [] ) } )->name,
        'out',
        'Moufang short output'
    );
}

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
    my @o = (0) x $sig->dim;
    Math::RiceMath::Algebras->can($f)->( $sig, @a, \@o, $type );
    return \@o;
}

# Given generated rows, replay every division row with its exact or per-component Rust bound.
my @files = qw(exact.tsv values.tsv values_f32.tsv moufang.tsv);
my @kinds = qw(i64 f64 f32 i64);
my @counts;
my %functions = map { ( $_ => 1 ) } qw(inverse div_right div_left commutator associator
    moufang_left moufang_right moufang_middle);
for my $index ( 0 .. 3 ) {
    my $type = scalar_type( $kinds[$index] );
    my @rows = grep { $functions{ $_->{function} } }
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
            if ( $type->kind eq 'i64' ) { is( $got, \@want, "$label $route exact" ); next }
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
is( \@counts, [ 100, 345, 337, 36 ], 'all 818 division fixture rows replayed' );
done_testing;
1;
