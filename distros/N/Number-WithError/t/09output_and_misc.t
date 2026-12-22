#!/usr/bin/perl -w

# Output, rounding, cloning, overloading, and subclassing tests for Number::WithError

use strict;
use warnings;
use File::Basename ();
use File::Spec;
use lib ();
my $LIB_DIR;
BEGIN {
    $| = 1;
    $LIB_DIR = File::Spec->catdir( File::Basename::dirname(__FILE__), File::Spec->updir(), 'lib' );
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

# 1. round() and stringification ""
{
    my $no_err = witherror(5);
    is( $no_err->round(), '5', 'round() with no errors' );
    is( "$no_err",        '5', '"" with no errors' );

    my $sym = witherror(5.647, 0.31);
    is( $sym->round(), '5.65e+00 +/- 3.1e-01', 'round() symmetric' );
    is( "$sym",        '5.65e+00 +/- 3.1e-01', '"" symmetric' );

    my $asym = witherror('0.00032678', ['2.5e-5', '3e-5'], 5e-6);
    is( $asym->round(), '3.268e-04 + 2.50e-05 - 3.00e-05 +/- 5.0e-06', 'round() multi + asym' );

    my $neg = witherror(-12.345, 0.25);
    is( $neg->round(), '-1.235e+01 +/- 2.5e-01', 'round() negative number' );

    my $big = witherror_big('5.647', '0.31');
    is( "$big", '5.65e+00 +/- 3.1e-01', '"" witherror_big' );
}

# 2. significant_digit()
{
    is( witherror(5)->significant_digit(), undef, 'significant_digit() with 0 errors -> undef' );
    is( witherror(5, 0.0132)->significant_digit(), -3, 'significant_digit(0.0132) -> -3' );
    is( witherror(5, 0.0132, [0.5, 1])->significant_digit(), -3, 'significant_digit() picks minimum' );
    is( witherror(500, 25)->significant_digit(), 0, 'significant_digit(25) -> 0' );
    is( witherror(5000, 250)->significant_digit(), 1, 'significant_digit(250) -> 1' );

    # Regression: zero/undef errors skipped in significant_digit()
    is( witherror(5, 0)->significant_digit(),       undef, 'significant_digit(0) -> undef' );
    is( witherror(5, undef)->significant_digit(),   undef, 'significant_digit(undef) -> undef' );
    is( witherror(500, 0, 25)->significant_digit(), 0,     'zero error does not drag down sig digit' );
}

# 3. round_a_number()
{
    is( Number::WithError::round_a_number(12.345, undef), '12.345', 'round_a_number undef digit' );
    is( Number::WithError::round_a_number('NaN', -2),     'NaN',    'round_a_number NaN' );
    is( Number::WithError::round_a_number(12.01234567, -3), '1.2012e+01', 'round_a_number exp >= 0' );
    is( Number::WithError::round_a_number(0.000523, -3),  '1e-3',   'round_a_number exp == -1, >= 5' );
    is( Number::WithError::round_a_number(-0.000523, -3), '-1e-3',  'round_a_number exp == -1, >= 5 neg' );
    is( Number::WithError::round_a_number(0.000423, -3),  '0e-3',   'round_a_number exp == -1, < 5' );
    is( Number::WithError::round_a_number(1.23, 3),       '0e3',    'round_a_number exp <= -2' );
}

# 4. raw_number(), error() deep-copy isolation, as_array() deep-copy isolation
{
    my $o = witherror(1.2345, [0.1, 0.2], 0.3);
    is( $o->raw_number(), 1.2345, 'raw_number() returns unrounded value' );

    my $errs = $o->error();
    $errs->[0][0] = 999;
    $errs->[1]    = 888;
    isnt( $o->raw_error()->[0][0], 999, 'mutating error() inner array does not affect object' );
    isnt( $o->raw_error()->[1],    888, 'mutating error() outer array does not affect object' );

    my $big = witherror_big('1.2345', ['0.1', '0.2'], '0.3');
    isa_ok( $big->raw_number(), 'Math::BigFloat', 'raw_number() on new_big' );
    my ($bnum, $berr1, $berr2) = $big->as_array();
    isa_ok( $bnum, 'Math::BigFloat', 'as_array() big num' );
    $bnum->badd(100);
    $berr1->[0]->badd(100);
    $berr2->badd(100);
    is( $big->raw_number()->bstr(), '1.2345', 'as_array() clones Math::BigFloat num' );
    is( $big->raw_error()->[0][0]->bstr(), '0.1', 'as_array() clones Math::BigFloat asym err' );
    is( $big->raw_error()->[1]->bstr(), '0.3', 'as_array() clones Math::BigFloat sym err' );
}

# 5. Numeric (0+) and boolean (bool, !) overloading
{
    my $nz = witherror(5.647, 0.31);
    is( sprintf('%.2f', $nz), '5.65', '0+ numification via sprintf %f returns rounded number' );
    is( int($nz), 5, '0+ numification via int() returns 5' );
    ok( $nz ? 1 : 0, 'non-zero is truthy' );
    ok( !$nz ? 0 : 1, '!non-zero is false' );

    my $zero = witherror(0);
    is( int($zero), 0, '0+ on witherror(0) is 0' );
    ok( !$zero, 'witherror(0) is falsy' );

    my $zero_err = witherror(0, 0.1);
    ok( !$zero_err, 'witherror(0, 0.1) is falsy in boolean context' );
}

# 6. Subclassing preservation
{
    package MyTestWithError;
    our @ISA = ('Number::WithError');
    package main;

    my $sub1 = MyTestWithError->new(4, 0.2);
    my $sub2 = MyTestWithError->new(9, 0.3);
    isa_ok( $sub1, 'MyTestWithError', 'subclass new' );
    isa_ok( $sub1->new(), 'MyTestWithError', 'subclass clone' );
    isa_ok( $sub1 + $sub2, 'MyTestWithError', 'subclass +' );
    isa_ok( $sub1->sqrt(), 'MyTestWithError', 'subclass sqrt' );
    isa_ok( $sub1->abs(), 'MyTestWithError', 'subclass abs' );
}

# 7. Subprocess load-time warning check (list-form open, Win32-safe -e)
{
    open my $fh, '-|', $^X, '-w', "-I$LIB_DIR", '-e',
        '$SIG{__WARN__}=sub{die(@_)};require(q(Number/WithError.pm));Number::WithError->import(q(:all));print(q(OK))'
        or die "open perl -w failed: $!";
    local $/;
    my $out = <$fh>;
    close $fh;
    is( $?, 0, 'perl -w load exited cleanly without warnings' );
    is( $out, 'OK', 'perl -w load printed expected output' );
}

done_testing();
