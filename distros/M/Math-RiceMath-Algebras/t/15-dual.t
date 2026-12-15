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
use Math::RiceMath::Algebras qw(scalar_type dual_sin dual_cos dual_tan dual_sinh dual_cosh
    dual_tanh dual_atan dual_sqrt dual_powf dual_asin dual_acos dual_asinh dual_acosh
    dual_atanh dual_exp_m1 dual_ln_1p);
my $nv  = 'Math::RiceMath::Algebras::Error::NoValue';
my $inv = 'Math::RiceMath::Algebras::Error::InvalidInput';
my $inf = num('inf');
my @bad = ( [ num('nan'), 1 ], [ 1, $inf ] );

# Given a NaN or infinite coefficient, each function throws InvalidInput x.
my @all = qw(sin cos tan sinh cosh tanh atan sqrt asin acos asinh acosh atanh exp_m1 ln_1p);
for my $name (@all) {
    my $f = Math::RiceMath::Algebras->can("dual_$name");
    for my $x (@bad) {
        my $e = dies { $f->($x) };
        isa_ok( $e, [$inv], "dual_$name invalid" );
        is( $e->name, 'x', "dual_$name names x" ) if ref $e;
    }
}

# Given Rust's edge inputs, each function gives the value or the error of the Rust unit tests.
is( dual_sin( [ 0, 1 ] ), [ 0,  1 ], 'sin at zero' );
is( dual_cos( [ 0, 1 ] ), [ 1, -0 ], 'cos at zero' );
is( dual_tan( [ 0, 1 ] ), [ 0,  1 ], 'tan at zero' );
is( dual_sinh( [ 0,   1 ] ),    [ 0, 1 ],    'sinh at zero' );
is( dual_cosh( [ 0,   1 ] ),    [ 1, 0 ],    'cosh at zero' );
is( dual_tanh( [ 800, 1 ] ),    [ 1, 0 ],    'tanh with overflowing cosh' );
is( dual_atan( [ 0,   1 ] ),    [ 0, 1 ],    'atan at zero' );
is( dual_sqrt( [ 4,   1 ] ),    [ 2, 0.25 ], 'sqrt of four' );
is( dual_powf( [ 2,   1 ], 3 ), [ 8, 12 ],   'powf cube' );
is( dual_asin( [ 0,   1 ] ),    [ 0, 1 ],    'asin at zero' );
is( dual_acos( [ 0, 1 ] )->[1],  -1,       'acos derivative' );
is( dual_asinh( [ 0, 1 ] ),      [ 0, 1 ], 'asinh at zero' );
is( dual_acosh( [ 2, 0 ] )->[1], 0,        'acosh zero seed' );
is( dual_atanh( [ 0, 1 ] ),      [ 0, 1 ], 'atanh at zero' );
is( dual_exp_m1( [ 0, 1 ] ),     [ 0, 1 ], 'exp_m1 at zero' );
is( dual_ln_1p( [ 0, 1 ] ),      [ 0, 1 ], 'ln_1p at zero' );

for my $case (
    [ 'sqrt',  [  0,  1 ] ],
    [ 'asin',  [  1,  1 ] ],
    [ 'acos',  [ -1,  1 ] ],
    [ 'acosh', [  1,  1 ] ],
    [ 'atanh', [  1,  1 ] ],
    [ 'ln_1p', [ -1,  1 ] ],
    [ 'sinh',  [ 800, 1 ] ]
    )
{
    my $f = Math::RiceMath::Algebras->can("dual_$case->[0]");
    isa_ok( dies { $f->( $case->[1] ) }, [$nv], "dual_$case->[0] domain edge" );
}
isa_ok( dies { dual_powf( [ -1, 1 ], 2 ) }, [$nv], 'powf negative base' );
is( ( dies { dual_powf( [ 1, 1 ], $inf ) } )->name, 'p', 'powf infinite exponent' );

# Given generated rows, replay every dual row within the Rust bound or with the same error class.
my %functions = map { ( "dual_$_" => 1 ) } @all, 'powf';
my @counts;
for my $file (qw(values.tsv values_f32.tsv)) {
    my $type = scalar_type( $file eq 'values.tsv' ? 'f64' : 'f32' );
    my @rows = grep { $functions{ $_->{function} } }
        @{ read_table( File::Spec->catfile( $FindBin::Bin, 'fixtures', $file ) ) };
    push @counts, scalar @rows;
    for my $row (@rows) {
        my $label = "$file $row->{function} $row->{case}";
        my ( $xs, $ps ) = split /\|/xms, $row->{args};
        my @x    = map { $type->from_f64( num($_) ) } split /;/xms, $xs;
        my @call = ( \@x, defined $ps ? $type->from_f64( num($ps) ) : () );
        my $got;
        my $error = dies { $got = Math::RiceMath::Algebras->can( $row->{function} )->(@call) };
        if ( $row->{error} ne q{-} ) {
            my ( $kind, $name ) = split /:/xms, $row->{error};
            isa_ok( $error, ["Math::RiceMath::Algebras::Error::$kind"], $label );
            is( $error->name, $name, "$label field" ) if defined $name && ref $error;
            next;
        }
        is( $error, undef, "$label succeeds" );
        next if $error;
        my @want  = map { num($_) } split /;/xms, $row->{o};
        my @scale = map { num($_) } split /;/xms, $row->{scale};
        for my $i ( 0 .. 1 ) {
            ok( within_bound(
                    abs( $got->[$i] - $want[$i] ),
                    $row->{k} * eps( $type->kind ) * $scale[$i]
                ),
                "$label component $i"
            );
        }
    }
}
is( \@counts, [ 77, 77 ], 'all 154 dual fixture rows replayed' );
done_testing;
1;
