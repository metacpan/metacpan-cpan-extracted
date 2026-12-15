package main;
use 5.020;
use strict;
use warnings;
use Test2::V0;
use File::Spec;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Fixture                 qw(rows parse_number check_value error_matches);
use Math::RiceMath::Expmath qw(pade pade_eval series_reciprocal series_exp series_log);

sub execute {
    my ($r) = @_;
    my @a   = map { parse_number($_) } split /,/xms, $r->{args};
    my $fn  = Math::RiceMath::Expmath->can( $r->{function} );
    if ( $r->{function} =~ /\Aseries_/xms ) {
        my $n   = shift @a;
        my @out = (99) x $n;
        $fn->( \@a, \@out );
        return \@out;
    }
    my ( $l, $m ) = splice @a, 0, 2;
    if ( $r->{function} eq 'pade' ) {
        my $w    = shift @a;
        my @num  = (0) x ( $l + 1 );
        my @den  = (0) x ( $m + 1 );
        my @work = (0) x $w;
        pade( \@a, \@num, \@den, \@work );
        return [ @num, @den ];
    }
    my @num = splice @a, 0, $l + 1;
    my @den = splice @a, 0, $m + 1;
    return [ pade_eval( \@num, \@den, $a[0] ) ];
}

# Given generated rows, when replayed, then O/X bounds and Rust error classes match.
my %counts;
my %functions     = map { $_ => 1 } qw(pade pade_eval series_reciprocal series_exp series_log);
my $f32_overflows = 0;
for my $file ( 'cases.tsv', 'cases_f32.tsv', 'data/series.tsv', 'data/series_f32.tsv' ) {
    my %cache;
    for my $r ( @{ rows( File::Spec->catfile( $Bin, 'fixtures', split m{/}xms, $file ) ) } ) {
        next if !$functions{ $r->{function} };
        my $key = join q{:}, @{$r}{qw(function case args)};
        if ( !exists $cache{$key} ) {
            my $v = eval { execute($r) };
            $cache{$key} = [ $v, $@ ];
        }
        my ( $v, $e ) = @{ $cache{$key} };
        my $want = $r->{error};
        $want =~ s/\Ainvalid:/InvalidInput:/xms if defined $want;
        $want = 'NoValue'                       if defined $want && $want eq 'no_value';

        # Perl uses doubles: f32-only overflow is observable on conversion, not a Perl error.
        if ( defined $want && $want eq 'NoValue' && !$e && $file =~ /f32/xms ) {
            $f32_overflows++;
            ok( ( grep { !POSIX::isfinite( unpack 'f', pack 'f', $_ ) } @{$v} ),
                "$file $key overflows f32 output" );
        }
        elsif ( defined $want ) { ok( error_matches( $want, $e ), "$file $key error" ); }
        else {
            ok( !$e && check_value( $r, $v->[ $r->{index} ], $file =~ /f32/xms ? 2**-23 : 2**-52 ),
                "$file $key index $r->{index}"
            );
        }
        $counts{ $r->{function} }++;
    }
}
is( \%counts,
    {   pade              => 178,
        pade_eval         => 24,
        series_reciprocal => 282,
        series_exp        => 280,
        series_log        => 284
    },
    'every fixture row replayed'
);

# Given short work, when Pade runs, then it rejects before any output writes.
is( $f32_overflows, 3, 'three f32-only overflow rows checked by conversion' );

my @num   = ( 7, 7 );
my @den   = ( 8, 8 );
my @work  = (9);
my $error = dies { pade( [ 1, 1, 0.5 ], \@num, \@den, \@work ) };
ok( error_matches( 'InvalidInput:work', $error ), 'short work error' );
is( [ @num, @den, @work ], [ 7, 7, 8, 8, 9 ], 'buffers unchanged' );

# Given a pole, when evaluated, then there is no value.
$error = dies { pade_eval( [1], [ 1, -1 ], 1 ) };
ok( error_matches( 'NoValue', $error ), 'pole' );

# Given geometric or elementary series, when transformed, then defining coefficients agree.
my @out = (0) x 4;
series_reciprocal( [ 1, -1, 0, 0 ], \@out );
is( \@out, [ 1, 1, 1, 1 ], 'geometric reciprocal' );
series_exp( [ 0, 1, 0, 0 ], \@out );
is( \@out, [ 1, 1, 0.5, 1 / 6 ], 'exponential' );
series_log( [ 1, 1, 0, 0 ], \@out );
is( \@out, [ 0, 1, -0.5, 1 / 3 ], 'logarithm' );

# Given an invalid used input, when transformed, then validation preserves output.
for my $fn ( \&series_reciprocal, \&series_exp, \&series_log ) {
    my @buffer = ( 7, 7 );
    $error = dies { $fn->( [ 1, parse_number('nan') ], \@buffer ) };
    ok( error_matches( 'InvalidInput:f', $error ), 'nonfinite input' );
    is( \@buffer, [ 7, 7 ], 'validation before writes' );
    $fn->( [ 1, 0, parse_number('nan') ], \@buffer );
    is( $buffer[1], 0, 'unused input ignored' );
}

# Given integer-valued coefficients, when evaluated, then each operation rounds as a double.
is( pade_eval( [ -9_007_199_254_740_992, 9_007_199_254_740_992, 1 ], [1], 1 ),
    0, 'Horner rounds before cancellation' );

# Given a zero reciprocal coefficient, when computed, then its sign matches Rust.
my @zero = (0) x 2;
series_reciprocal( [ 1, 0 ], \@zero );
is( pack( 'd', $zero[1] ), pack( 'd', -0.0 ), 'reciprocal preserves negative zero' );

done_testing;
1;
