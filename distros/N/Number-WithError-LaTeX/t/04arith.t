#!/usr/bin/perl -w

# Deterministic arithmetic tests for Number::WithError::LaTeX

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
use Number::WithError::LaTeX qw(:all);

use constant EPS => 1e-8;

sub numeq {
    my ($got, $exp) = @_;
    return 0 if !defined($got) || !defined($exp);
    return abs($got - $exp) < EPS;
}

{
    my $a = witherror(3, 4);
    my $b = witherror(5, 3);
    for my $res ($a + $b, $a->add($b)) {
        isa_ok( $res, 'Number::WithError::LaTeX', 'addition preserves subclass' );
        ok( numeq($res->{num}, 8), 'add value' );
        ok( numeq($res->{errors}[0], 5), 'add err' );
    }

    my $sub = witherror(10, 4) - witherror(3, 3);
    isa_ok( $sub, 'Number::WithError::LaTeX', 'subtraction preserves subclass' );
    ok( numeq($sub->{num}, 7), 'sub value' );
    ok( numeq($sub->{errors}[0], 5), 'sub err' );

    my $mul = witherror(10, 1) * witherror(2, 0.5);
    isa_ok( $mul, 'Number::WithError::LaTeX', 'multiplication preserves subclass' );
    ok( numeq($mul->{num}, 20), 'mul value' );
    ok( numeq($mul->{errors}[0], sqrt(4 + 25)), 'mul err' );

    my $div = witherror(10, 1) / witherror(2, 0.5);
    isa_ok( $div, 'Number::WithError::LaTeX', 'division preserves subclass' );
    ok( numeq($div->{num}, 5), 'div value' );
    ok( numeq($div->{errors}[0], sqrt(0.25 + 1.5625)), 'div err' );

    my $pow = witherror(2, 0.1) ** witherror(3, 0.2);
    isa_ok( $pow, 'Number::WithError::LaTeX', 'exponentiation preserves subclass' );
    ok( numeq($pow->{num}, 8), 'pow value' );

    my $sc = 5 + $a;
    isa_ok( $sc, 'Number::WithError::LaTeX', 'scalar + obj preserves subclass' );
    ok( numeq($sc->{num}, 8), 'scalar + obj value' );
}

srand(42);
for my $trial (1 .. 25) {
    my $o1 = witherror(1 + rand(20), rand(0.5), [rand(0.5), rand(0.5)]);
    my $o2 = witherror(1 + rand(20), rand(0.5));
    for my $res ($o1 + $o2, $o1 - $o2, $o1 * $o2, $o1 / $o2) {
        isa_ok( $res, 'Number::WithError::LaTeX', "trial $trial op" );
    }
}

{
    my $b1 = witherror_big('10', '0.3');
    my $b2 = witherror_big('2',  '0.4');
    my $sum = $b1 + $b2;
    isa_ok( $sum, 'Number::WithError::LaTeX', 'big + preserves subclass' );
    isa_ok( $sum->{num}, 'Math::BigFloat', 'big + preserves BigFloat' );
    ok( numeq($sum->{num}, 12), 'big + value' );
    ok( numeq($sum->{errors}[0], 0.5), 'big + err' );
}

done_testing();
