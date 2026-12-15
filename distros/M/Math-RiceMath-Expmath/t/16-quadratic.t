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
    qw(sqrt_cf pell quadratic_cf pell_negative pell_nth pell_general pell_general_next);

my $UNSET = '-9223372036854775808';

sub execute {
    my ($r) = @_;
    my @a   = split /,/xms, $r->{args};
    my $f   = $r->{function};
    if ( $f eq 'sqrt_cf' ) {
        my @t = (0) x $a[1];
        my ( $a0, $per ) = sqrt_cf( $a[0], \@t );
        return [ $a0, $per, @t[ 0 .. $per - 1 ] ];
    }
    if ( $f eq 'quadratic_cf' ) {
        my @t = ($UNSET) x $a[3];
        my ( $pre, $per ) = quadratic_cf( @a[ 0 .. 2 ], \@t );
        return [ $pre, $per, grep { $_ ne $UNSET } @t ];
    }
    if ( $f eq 'pell_general' ) {
        my @o     = ( [ $UNSET, $UNSET ] ) x $a[2];
        my $count = pell_general( @a[ 0, 1 ], \@o );
        return [ $count, map { @{$_} } @o[ 0 .. ( $count < @o ? $count : scalar @o ) - 1 ] ];
    }
    my %code = (
        pell              => \&pell,
        pell_negative     => \&pell_negative,
        pell_nth          => \&pell_nth,
        pell_general_next => \&pell_general_next,
    );
    return [ $code{$f}->(@a) ];
}

sub tsv_error {
    my ($e) = @_;
    return 'NoValue' if $e eq 'no_value';
    $e =~ s/\Ainvalid:/InvalidInput:/xms;
    return $e;
}

# Given generated rows, when replayed, then exact digits and Rust error classes match.
my $total = 0;
my %names = map { $_ => 1 }
    qw(sqrt_cf pell quadratic_cf pell_negative pell_nth pell_general pell_general_next);
for my $file ( 'cases.tsv', 'cases_f32.tsv', 'data/quadratic_cf.tsv', 'data/pell_general.tsv' ) {
    my %cache;
    for my $r ( @{ rows( File::Spec->catfile( $Bin, 'fixtures', split m{/}xms, $file ) ) } ) {
        next if !$names{ $r->{function} };
        my $key = join q{:}, @{$r}{qw(function case args)};
        $cache{$key} //= do {
            my $v = eval { execute($r) };
            [ $v, $@ ];
        };
        my ( $v, $e ) = @{ $cache{$key} };
        my $want = defined $r->{error} ? tsv_error( $r->{error} ) : undef;
        ok( defined $want ? error_matches( $want, $e ) : !$e
                && check_value( $r, $v->[ $r->{index} ], 0 ),
            "$file $key index $r->{index}"
        );
        $total++;
    }
}
is( $total, 889, '889 fixture rows replayed' );

# Given squares, when solved, then the argument name n is rejected.
ok( error_matches( 'InvalidInput:n', dies { pell(49) } ),                     'pell square' );
ok( error_matches( 'NoValue',        dies { pell_negative(3) } ),             'even period' );
ok( error_matches( 'InvalidInput:k', dies { pell_nth( 2, 0 ) } ),             'zero k' );
ok( error_matches( 'NoValue',        dies { pell_nth( 61, 3 ) } ),            'power overflow' );
ok( error_matches( 'InvalidInput:c', dies { pell_general( 13, 4, [] ) } ),    'c bound' );
ok( error_matches( 'InvalidInput:y', dies { pell_general_next( 2, 1, 0 ) } ), 'zero y' );
ok( error_matches( 'InvalidInput:d', dies { quadratic_cf( 0, 1, 9, [] ) } ),  'square d' );

# Given an empty slice, when expanded, then the full lengths return and nothing is written.
is( [ quadratic_cf( 0, 1, 2, [] ) ], [ 1,            1 ],           'quadratic_cf empty slice' );
is( [ sqrt_cf( 7, [] ) ],            [ 2,            4 ],           'sqrt_cf empty slice' );
is( [ pell(61) ],                    [ '1766319049', '226153980' ], 'pell 61' );
done_testing;
1;
