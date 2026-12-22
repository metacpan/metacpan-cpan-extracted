#!/usr/bin/perl -w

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
use Number::WithError::LaTeX qw(:all);

my @tests = (
    [3.14159, 0.12],
    [3],
    [3.123, 0],
    [123, undef, 0.123],
    [0, 0, 0, 0],
    [0],
    [3, 1],
    [3, 10.3],
    [3, 10.12312, [123, 0.000001]],
);

my %constructors = (
    '->new'         => sub { Number::WithError::LaTeX->new(@_) },
    '->new_big'     => sub { Number::WithError::LaTeX->new_big(@_) },
    'witherror'     => sub { witherror(@_) },
    'witherror_big' => sub { witherror_big(@_) },
);

foreach my $constructor (sort keys %constructors) {
    my $constr_sub = $constructors{$constructor};
    foreach my $t (@tests) {
        my $n = $constr_sub->(@$t);
        isa_ok($n, 'Number::WithError::LaTeX');
        isa_ok($n, 'Number::WithError');

        my $str = $n->latex();
        ok(defined($str) && $str ne '', "$constructor latex() returns string");
        like($str, qr/\\cdot/, "$constructor string contains cdot");

        my $str2 = $n->latex(enclose => '', radix => '.');
        is($str, $str2, "$constructor defaults work");

        my $str3 = $n->latex(enclose => '$', radix => '.');
        my $str4 = $n->latex_math();
        is($str3, $str4, "$constructor latex_math() matches");

        my $str5 = $n->latex(enclose => ["\\begin{equation}\n", "\n\\end{equation}"], radix => '.');
        my $str6 = $n->latex_equation();
        is($str5, $str6, "$constructor latex_equation() matches");
    }
}

# Exact formatting assertions
{
    my $sym = witherror(5.647, 0.31);
    is( $sym->latex(),
        '5.65 \cdot 10^{0} \pm 3.1 \cdot 10^{-1}',
        'exact symmetric latex()' );
    is( $sym->latex(radix => ',', enclose => '$'),
        '$5,\!65 \cdot 10^{0} \pm 3,\!1 \cdot 10^{-1}$',
        'exact radix => , and enclose => $' );
    is( $sym->latex_math(radix => ','),
        '$5,\!65 \cdot 10^{0} \pm 3,\!1 \cdot 10^{-1}$',
        'latex_math(radix => ,)' );
    is( $sym->latex_equation(),
        "\\begin{equation}\n5.65 \\cdot 10^{0} \\pm 3.1 \\cdot 10^{-1}\n\\end{equation}",
        'exact latex_equation()' );

    my $asym = witherror('0.00032678', ['2.5e-5', '3e-5'], 5e-6);
    is( $asym->latex(),
        '3.268 \cdot 10^{-4} + 2.50 \cdot 10^{-5} - 3.00 \cdot 10^{-5} \pm 5.0 \cdot 10^{-6}',
        'exact asymmetric + multi-error latex()' );

    my $no_err = witherror(5);
    is( $no_err->latex(), '5 \cdot 10^{0}', 'exact zero-error latex()' );

    my $neg = witherror(-12.345, 0.25);
    is( $neg->latex(), '-1.235 \cdot 10^{1} \pm 2.5 \cdot 10^{-1}', 'exact negative latex()' );

    # Invalid enclose arrayref length falls back to empty enclose
    is( $sym->latex(enclose => ['only_one']),
        '5.65 \cdot 10^{0} \pm 3.1 \cdot 10^{-1}',
        'enclose arrayref with != 2 elements ignored' );

    # Uneven args croak
    eval { $sym->latex('odd') };
    like( $@, qr/Uneven number of arguments/, 'uneven args croaks' );

    # mode => 'pdg'
    my $pdg = witherror(1.234, 0.355);
    is( $pdg->latex(mode => 'pdg'),
        '1.2 \cdot 10^{0} \pm 4 \cdot 10^{-1}',
        'latex(mode => "pdg")' );

    # shared_exponent => 1
    is( $sym->latex(shared_exponent => 1),
        '5.65 \pm 0.31',
        'latex(shared_exponent => 1) at exp 0' );
    is( $asym->latex(shared_exponent => 1),
        '(3.268 + 0.250 - 0.300 \pm 0.050) \cdot 10^{-4}',
        'latex(shared_exponent => 1) negative exp + asym' );
    is( $asym->latex(shared_exponent => 1, radix => ',', enclose => '$'),
        '$(3,\!268 + 0,\!250 - 0,\!300 \pm 0,\!050) \cdot 10^{-4}$',
        'latex(shared_exponent => 1, radix => ",", enclose => "$")' );
    is( $pdg->latex(shared_exponent => 1, mode => 'pdg'),
        '1.2 \pm 0.4',
        'latex(shared_exponent => 1, mode => "pdg")' );

    # Inf safety (via overflow arithmetic)
    my $inf = witherror(1e200, 0.1) * 1e200;
    like( $inf->latex(), qr/^Inf/, 'latex() handles Inf without dying' );
}

# encode() with UTF-8 accented characters
{
    my $foo = Number::WithError::LaTeX->new(1);
    my $enc = $foo->encode('caf' . chr(0xe9));
    ok( defined($enc) && $enc =~ /caf/, 'encode() encodes accented character' );
    like( $enc, qr/\\'e|\\'\{e\}/, 'encode() produces TeX acute e' );
}

# Win32-safe perl -w load-time warning check
{
    open my $fh, '-|', $^X, '-w', "-I$LIB_DIR", '-e',
        '$SIG{__WARN__}=sub{die(@_)};require(q(Number/WithError/LaTeX.pm));Number::WithError::LaTeX->import(q(:all));print(q(OK))'
        or die "open perl -w failed: $!";
    local $/;
    my $out = <$fh>;
    close $fh;
    is( $?, 0, 'perl -w load exited cleanly without warnings' );
    is( $out, 'OK', 'perl -w load printed expected output' );
}

done_testing();
