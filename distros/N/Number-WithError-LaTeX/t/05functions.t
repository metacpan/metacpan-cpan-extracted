#!/usr/bin/perl -w

# Deterministic function tests for Number::WithError::LaTeX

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
use constant PI  => 4 * atan2(1, 1);

sub numeq {
    my ($got, $exp) = @_;
    return 0 if !defined($got) || !defined($exp);
    return abs($got - $exp) < EPS;
}

{
    my $s = sqrt(witherror(4, 0.4));
    isa_ok( $s, 'Number::WithError::LaTeX', 'sqrt preserves subclass' );
    ok( numeq($s->{num}, 2), 'sqrt(4) == 2' );
    ok( numeq($s->{errors}[0], 0.1), 'sqrt(4 +/- 0.4) err == 0.1' );

    my $l = log(witherror(exp(2), exp(2) * 0.05));
    isa_ok( $l, 'Number::WithError::LaTeX', 'log preserves subclass' );
    ok( numeq($l->{num}, 2), 'log(e^2) == 2' );
    ok( numeq($l->{errors}[0], 0.05), 'log err == 0.05' );

    my $sn = sin(witherror(0, 0.1));
    isa_ok( $sn, 'Number::WithError::LaTeX', 'sin preserves subclass' );
    ok( numeq($sn->{num}, 0), 'sin(0) == 0' );
    ok( numeq($sn->{errors}[0], 0.1), 'sin(0 +/- 0.1) err == 0.1' );

    my $cs = cos(witherror(0, 0.1));
    isa_ok( $cs, 'Number::WithError::LaTeX', 'cos preserves subclass' );
    ok( numeq($cs->{num}, 1), 'cos(0) == 1' );

    my $tn = witherror(PI / 4, 0.1)->tan();
    isa_ok( $tn, 'Number::WithError::LaTeX', 'tan preserves subclass' );
    ok( numeq($tn->{num}, 1), 'tan(pi/4) == 1' );
    ok( numeq($tn->{errors}[0], 0.2), 'tan(pi/4 +/- 0.1) err == 0.2' );

    my $ab = abs(witherror(-5, 0.2));
    isa_ok( $ab, 'Number::WithError::LaTeX', 'abs preserves subclass' );
    ok( numeq($ab->{num}, 5), 'abs(-5) == 5' );
}

srand(42);
for my $trial (1 .. 20) {
    my $o = witherror(0.3 + rand(1.0), rand(0.1));
    for my $res (sqrt($o), log($o), sin($o), cos($o), $o->tan(), abs($o)) {
        isa_ok( $res, 'Number::WithError::LaTeX', "trial $trial func" );
    }
}

{
    my $b = witherror_big('4', '0.4')->sqrt();
    isa_ok( $b, 'Number::WithError::LaTeX', 'big sqrt preserves subclass' );
    isa_ok( $b->{num}, 'Math::BigFloat', 'big sqrt preserves BigFloat' );
    ok( numeq($b->{num}, 2), 'big sqrt value' );
}

done_testing();
