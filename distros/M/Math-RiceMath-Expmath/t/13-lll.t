package main;
use 5.020;
use strict;
use warnings;
use Test2::V0;
use File::Spec;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Fixture qw(rows check_value error_matches);
use Math::RiceMath::Expmath
    qw(lll_reduce hermite_normal_form smith_normal_form integer_kernel solve_integer);

sub execute {
    my ($r) = @_;
    my ( $c, @a ) = split /,/xms, $r->{args};
    my $f = $r->{function};
    return [ lll_reduce( \@a, $c ),          @a ] if $f eq 'lll_reduce';
    return [ hermite_normal_form( \@a, $c ), @a ] if $f eq 'hermite_normal_form';
    if ( $f eq 'smith_normal_form' ) {
        my $n = $c ? @a / $c : 0;
        $n = $c if $n > $c;
        $n-- if $r->{case} eq 'diag_short';
        my @d = (-1) x $n;
        return [ smith_normal_form( \@a, $c, \@d ), @d ];
    }
    my ( $n, $len ) = splice @a, 0, 2;
    my $end = $n * $c;
    $end = @a if $end > @a;
    my @matrix = splice @a, 0, $end;
    my @out    = (99) x $len;
    return [ integer_kernel( \@matrix, $c, \@out ), @out ] if $f eq 'integer_kernel';
    solve_integer( \@matrix, $c, \@a, \@out );
    return \@out;
}

# Given generated rows, when replayed, then exact results and Rust errors match.
my $count = 0;
for my $file ( 'cases.tsv', 'cases_f32.tsv', 'data/normal_forms.tsv', 'data/kernel.tsv' ) {
    my %cache;
    for my $r ( @{ rows( File::Spec->catfile( $Bin, 'fixtures', split m{/}xms, $file ) ) } ) {
        next if !Math::RiceMath::Expmath::Lll->can( $r->{function} );
        my $key = join q{:}, @{$r}{qw(function case args)};
        if ( !exists $cache{$key} ) {
            my $v = eval { execute($r) };
            $cache{$key} = [ $v, $@ ];
        }
        my ( $v, $e ) = @{ $cache{$key} };
        my $want = $r->{error};
        $want =~ s/\Ainvalid:/InvalidInput:/xms if defined $want;
        $want = 'NoValue'                       if defined $want && $want eq 'no_value';
        if    ( defined $want ) { ok( error_matches( $want, $e ), "$file $key error" ); }
        elsif ( exists $r->{o} ) {
            ok( !$e && check_value( $r, $v->[ $r->{index} ], 2**-52 ),
                "$file $key index $r->{index}" );
        }
        else { is( $e ? "$e" : $v, [ split /,/xms, $r->{result} ], "$file $key exact" ); }
        $count++;
    }
}
is( $count, 613, 'every fixture row replayed' );

# Given identity, when reduced, then there are no swaps and entries stay fixed.
my @id = ( 1, 0, 0, 1 );
is( [ lll_reduce( \@id, 2 ), @id ], [ 0, 1, 0, 0, 1 ], 'LLL identity' );

# Given a Hermite form, when reduced again, then rank and entries stay fixed.
my @h    = ( 2, 4, 4, -6 );
my $rank = hermite_normal_form( \@h, 2 );
my @copy = @h;
is( [ hermite_normal_form( \@h, 2 ), @h ], [ $rank, @copy ], 'HNF idempotent' );

# Given a nonsingular matrix, when Smith runs, then factors give its determinant.
my @s = ( 2, 4, 4, -6 );
my @d = (99) x 2;
smith_normal_form( \@s, 2, \@d );
is( $d[0] * $d[1], abs( 2 * -6 - 4 * 4 ), 'Smith determinant' );

# Given a system, when its integer kernel runs, then basis residuals vanish.
my @k = (99) x 6;
integer_kernel( [ 2, 3 ], 2, \@k );
is( 2 * $k[0] + 3 * $k[1], 0, 'kernel residual' );

# Given a soluble system, when solved, then the solution residual vanishes.
my @x = (99) x 4;
solve_integer( [ 2, 3 ], 2, [1], \@x );
is( 2 * $x[0] + 3 * $x[1], 1, 'solution residual' );
done_testing;
1;
