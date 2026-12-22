#!/usr/bin/perl -w

# Comparison tests for Number::WithError

use strict;
use warnings;
use File::Basename ();
use File::Spec;
use lib ();
BEGIN {
    $| = 1;
    unless ( $ENV{HARNESS_ACTIVE} ) {
        my $root = File::Spec->catdir( File::Basename::dirname(__FILE__), File::Spec->updir() );
        chdir $root or die "chdir($root): $!";
        lib->import(
            File::Spec->catdir( 'blib', 'lib' ),
            'lib',
        );
    }
}

use Test::More 0.88;
use Number::WithError qw(:all);

# 1. numeric_cmp and numeric comparison operators (<=>, ==, !=, <, <=, >, >=)
{
    my $a = witherror(5.001, 0.1);
    my $b = witherror(5.004, 0.1);
    my $c = witherror(6.0,   0.1);

    is( $a->numeric_cmp($b), 0,  'numeric_cmp: rounded-equal numbers -> 0' );
    is( $a->numeric_cmp($c), -1, 'numeric_cmp: a < c -> -1' );
    is( $c->numeric_cmp($a), 1,  'numeric_cmp: c > a -> 1' );
    is( $a->numeric_cmp(undef), undef, 'numeric_cmp(undef) -> undef' );
    is( $a->numeric_cmp(),      undef, 'numeric_cmp() -> undef' );

    is( $a <=> $b, 0,  '<=> rounded-equal' );
    is( $a <=> $c, -1, '<=> less' );
    is( $c <=> $a, 1,  '<=> greater' );

    ok( $a == $b,  '== rounded-equal' );
    ok( !($a != $b), '!= false on rounded-equal' );
    ok( $a != $c,  '!= different' );
    ok( $a < $c,   '< true' );
    ok( $a <= $b,  '<= true on equal' );
    ok( $a <= $c,  '<= true on less' );
    ok( $c > $a,   '> true' );
    ok( $c >= $a,  '>= true on greater' );
    ok( $a >= $b,  '>= true on equal' );

    # Scalar on LHS and RHS
    my $five = witherror(5.00, 0.1);
    ok( $five == 5,    'obj == scalar' );
    ok( 5 == $five,    'scalar == obj' );
    is( 4 <=> $five, -1, 'scalar <=> obj (less)' );
    is( 6 <=> $five,  1, 'scalar <=> obj (greater)' );
    ok( 4 < $five,     'scalar < obj' );
    ok( 6 > $five,     'scalar > obj' );
}

# 2. full_cmp and string comparison operators (cmp, eq, ne, lt, le, gt, ge)
{
    my $a1 = witherror(5.0, 0.1);
    my $a2 = witherror(5.0, 0.1);
    my $b  = witherror(5.0, 0.2);
    my $c  = witherror(6.0, 0.1);

    is( $a1->full_cmp($a2), 0,  'full_cmp: equal num & sym err -> 0' );
    is( $a1->full_cmp($b),  -1, 'full_cmp: smaller sym err -> -1' );
    is( $b->full_cmp($a1),  1,  'full_cmp: larger sym err -> 1' );
    is( $a1->full_cmp($c),  -1, 'full_cmp: smaller num -> -1' );
    is( $c->full_cmp($a1),  1,  'full_cmp: larger num -> 1' );
    is( $a1->full_cmp(undef), undef, 'full_cmp(undef) -> undef' );
    is( $a1->full_cmp(),      undef, 'full_cmp() -> undef' );

    is( $a1 cmp $a2, 0,  'cmp: equal' );
    is( $a1 cmp $b,  -1, 'cmp: smaller err' );
    is( $b  cmp $a1, 1,  'cmp: larger err' );
    ok( $a1 eq $a2, 'eq true' );
    ok( $a1 ne $b,  'ne true on different err' );
    ok( $a1 lt $b,  'lt true on smaller err' );
    ok( $a1 le $a2, 'le true on equal' );
    ok( $b  gt $a1, 'gt true on larger err' );
    ok( $b  ge $a1, 'ge true on larger err' );

    # Asymmetric vs asymmetric
    my $as1 = witherror(5.0, [0.1, 0.2]);
    my $as2 = witherror(5.0, [0.1, 0.2]);
    my $as3 = witherror(5.0, [0.1, 0.3]);
    my $as4 = witherror(5.0, [0.2, 0.1]);
    is( $as1->full_cmp($as2), 0,  'full_cmp: equal asym err -> 0' );
    is( $as1->full_cmp($as3), -1, 'full_cmp: asym lower err smaller -> -1' );
    is( $as3->full_cmp($as1), 1,  'full_cmp: asym lower err larger -> 1' );
    is( $as1->full_cmp($as4), -1, 'full_cmp: asym upper err smaller -> -1' );
    is( $as4->full_cmp($as1), 1,  'full_cmp: asym upper err larger -> 1' );

    # Differing error counts
    my $one_err = witherror(5.0, 0.1);
    my $two_err = witherror(5.0, 0.1, 0.2);
    is( $one_err->full_cmp($two_err), -1, 'full_cmp: fewer errors < more errors' );
    is( $two_err->full_cmp($one_err), 1,  'full_cmp: more errors > fewer errors' );

    # Scalar on LHS and RHS
    my $no_err = witherror(5);
    is( $no_err cmp 5, 0, 'obj cmp scalar (no err)' );
    is( 5 cmp $no_err, 0, 'scalar cmp obj (no err)' );
    is( $a1 cmp 5,     1, 'obj(with err) cmp scalar' );
    is( 5 cmp $a1,    -1, 'scalar cmp obj(with err)' );

    is( 'invalid' <=> $a1, undef, 'invalid <=> obj -> undef' );
    is( 'invalid' cmp $a1, undef, 'invalid cmp obj -> undef' );
    is( $a1 <=> 'invalid', undef, 'obj <=> invalid -> undef' );
    is( $a1 cmp 'invalid', undef, 'obj cmp invalid -> undef' );

    # Regression: asymmetric vs symmetric comparison is consistent and antisymmetric
    my $asym_tie = witherror(5, [0.2, 0.1]);
    my $sym_tie  = witherror(5, 0.2);
    is( $asym_tie cmp $sym_tie,  1, 'asym(0.2,0.1) cmp sym(0.2) == 1' );
    is( $sym_tie  cmp $asym_tie, -1, 'sym(0.2) cmp asym(0.2,0.1) == -1' );

    my $asym_lt = witherror(5, [0.1, 0.3]);
    is( $asym_lt cmp $sym_tie,  -1, 'asym(0.1,0.3) cmp sym(0.2) == -1' );
    is( $sym_tie cmp $asym_lt,   1, 'sym(0.2) cmp asym(0.1,0.3) == 1' );

    my $asym_gt = witherror(5, [0.3, 0.1]);
    is( $asym_gt cmp $sym_tie,   1, 'asym(0.3,0.1) cmp sym(0.2) == 1' );
    is( $sym_tie cmp $asym_gt,  -1, 'sym(0.2) cmp asym(0.3,0.1) == -1' );
}

done_testing();
