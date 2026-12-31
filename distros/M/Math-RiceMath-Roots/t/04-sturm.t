package main;
use strict;
use warnings;
use Carp qw(croak);
use if !$^C, 'Test2::V0';
## no critic (Modules::ProhibitConditionalUseStatements) -- Syntax checks run without optional test dependencies.
use Cwd            qw(abs_path);
use File::Basename qw(dirname);
my $loaded = eval { require Math::RiceMath::Roots; 1; };

if ( !$loaded ) {
    my $error = $@;
    croak $error if $ENV{RICEMATH_ROOTS_LIB} || "$error" !~ /LibraryNotFound/x;
    plan( skip_all => 'native library is not installed' );
}
## no critic (ErrorHandling::RequireCheckingReturnValueOfEval, ErrorHandling::RequireCarping) -- Exception tests inspect the saved error directly.
Math::RiceMath::Roots->import(
    qw(count_real_roots count_positive_roots count_negative_roots has_multiple_root
        sign_changes root_bound count_real_roots_rational count_real_roots_in
        count_real_roots_in_rational isolate_real_roots refine_real_roots real_roots)
);
my $repo  = dirname( dirname( dirname( abs_path(__FILE__) ) ) );
my $path  = "$repo/tests/fixtures_sturm/sturm.tsv";
my $exact = 0;
if ( -f $path ) {
    open my $handle, '<', $path or croak "$path: $!";
    my @lines = grep { !/\A\#/x } <$handle>;
    close $handle or croak $!;
    shift @lines;

    for my $line (@lines) {
        chomp $line;
        my ( $id, undef, $coeffs, $count, $roots, $intervals ) = split /\t/x, $line, -1;
        my @c    = split /,/x, $coeffs;
        my @want = grep {length} split /;/x, $roots;
        my $got  = eval { count_real_roots( \@c ) };
        if ( defined $got ) { is( $got, $count, "$id count" ); $exact++; }
        else { isa_ok( $@, ['Math::RiceMath::Roots::Error::Overflow'], "$id count overflow" ); }
        for my $part ( split /;/x, $intervals ) {
            my ( $ends, $n ) = split /:/x, $part;
            my ( $a, $b ) = map { [ split m{/}x ] } split /,/x, $ends;
            my $in = eval { count_real_roots_in( \@c, $a, $b ) };
            if ( defined $in ) { is( $in, $n, "$id in" ); }
            else { isa_ok( $@, ['Math::RiceMath::Roots::Error::Overflow'], "$id in overflow" ); }
        }
        my $found = eval { real_roots( \@c ) };
        if ($found) {
            is( scalar @{$found}, scalar @want, "$id root count" );
            for my $i ( 0 .. $#want ) {
                my $w = $want[$i];
                my $x = $found->[$i]{root};
                ok( abs( $x - $w ) <= 1e-6 * ( abs($w) > 1 ? abs($w) : 1 ), "$id root $i" );
            }
        }
        else { isa_ok( $@, ['Math::RiceMath::Roots::Error::Overflow'], "$id roots overflow" ); }
    }
    ok( $exact >= 80, "at least 80 exact rows ($exact)" );
}
my @cubic = ( 1, -3, 0, 1 );
is( count_real_roots( \@cubic ), 3, 'cubic has 3 real roots' );
is( [ count_positive_roots( \@cubic ), count_negative_roots( \@cubic ) ], [ 2, 1 ], 'signs' );
is( sign_changes( \@cubic ),                                              2,   'sign changes' );
is( has_multiple_root( [ 2, -3, 0, 1 ] ),                                 1,   'multiple root' );
is( root_bound( \@cubic ),                                                4.0, 'bound' );
is( count_real_roots_rational( [ -1, 0, 1 ], [ 4, 1, 1 ] ),               2,   'rational' );
is( count_real_roots_in_rational( [ -1, 0, 1 ], [ 4, 1, 1 ], [ 0, 1 ], [ 1, 1 ] ),
    1, 'rational in' );
my $ivs = isolate_real_roots( \@cubic );
is( scalar @{$ivs}, 3, 'isolate' );
my $refined = refine_real_roots( \@cubic, $ivs, 1e-12 );
ok( abs( $refined->[0]{root} + 1.879385241571817 ) < 1e-9, 'refine' );
my @bad = ( (1) x 33 );
ok( !eval { count_real_roots( \@bad ); 1 }, 'degree 32 fails' );
isa_ok( $@, ['Math::RiceMath::Roots::Error::InvalidInput'], 'degree 32 is InvalidInput' );
ok( !eval { isolate_real_roots( [] ); 1 }, 'empty fails' );
isa_ok( $@, ['Math::RiceMath::Roots::Error::InvalidInput'], 'empty is InvalidInput' );
ok( !eval { count_real_roots( [ 1.5, 2 ] ); 1 }, 'non-integer fails' );
isa_ok( $@, ['Math::RiceMath::Roots::Error::InvalidInput'], 'non-integer is InvalidInput' );
done_testing();
1;
