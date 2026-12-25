#!/usr/bin/env perl
#
# power_t_test() where its quadrature, its root finder and its argument
# handling were wrong up to 0.3507.  A mutation analysis of 2026-12-22 pointed
# at each of these; none was covered by the other t/power_t_test*.t.
#
# Provenance:
#   * mpmath 1.3.0 at mp.dps = 25, from t/power_t_test.edges.mpmath.py (run by
#     hand, never by this test), for the tables of powers and roots.
#   * R 4.6.2 stats::power.t.test(), options(digits = 17), with tol = 1e-12
#     where it solves, for the examples of src/library/stats/man/power.t.test.Rd
#     and the regression cases of tests/reg-tests-1a.R (PR#2993), reg-tests-1c.R
#     (PR#15792) and reg-tests-1d.R ("very small (unreasonable) n").
#
# Two of reg-tests-1d.R's three cases are not R's numbers here.  They have a
# noncentrality in the ten thousands and up, where R's pt(ncp =) is a normal
# approximation past 37.62 (nmath/pnt.c): for delta = 0.6, sd = 1e-5 R pins
# n = 1.00428 and mpmath gives 1.13071; for delta = 2, sd = 1e-8 R pins 1.12157
# and mpmath gives 1.12245.

require 5.010;
use strict;
use warnings FATAL => 'all';
use Stats::LikeR qw(power_t_test);
use Test::Exception;
use Test::LeakTrace 'no_leaks_ok';
use Test::More;

sub is_rel {
	my ($got, $want, $eps, $name) = @_;
	my $rel = abs($got - $want) / (abs($want) || 1);
	ok($rel <= $eps, sprintf('%s (rel %.2e <= %.0e)', $name, $rel, $eps))
		or diag(sprintf("got      %.17g\nexpected %.17g", $got, $want));
	return;
}
sub label {
	my %a = @_;
	return join ', ', map { "$_ => " . (defined $a{$_} ? $a{$_} : 'undef') } sort keys %a;
}

# The power.  1e-11: the worst row is 6e-13 off on a double build.
my %one = (type => 'one.sample', alternative => 'one.sided');
for my $c (
	# df under 1/16: up to 28% low, the first row being sig_level / 2 exactly
	[{ n => 1.003, delta => 0 },                                 0.025],
	[{ n => 1.003, delta => 1 },                                 0.038124185678940632],
	[{ n => 1.003, delta => 5 },                                 0.050547932833237135],
	[{ n => 1.003, delta => 150 },                               0.051614624619945415],
	[{ n => 1.005, delta => 1 },                                 0.038198787934700014],
	[{ n => 1.01,  delta => 1 },                                 0.038385796632361221],
	[{ n => 1.02,  delta => 5 },                                 0.053809983156700686],
	[{ n => 1.03,  delta => 1, %one },                           0.086036762127948042],
	[{ n => 1.05,  delta => 1 },                                 0.039908269713060573],
	# a large noncentrality: 1.2e-5, 1.6e-9 and 6e-5 off
	[{ n => 1.05,  delta => 1e3 },                               0.10233557094354813],
	[{ n => 1.05,  delta => 1e4 },                               0.12883286172371507],
	[{ n => 1.05,  delta => 1e6 },                               0.20418632568619923],
	[{ n => 2,     delta => 1e3, sig_level => 1e-9 },            0.00099950116512600792],
	[{ n => 2,     delta => 1e4, sig_level => 1e-9 },            0.095162582823635974],
	[{ n => 2,     delta => 1e5, sig_level => 1e-9 },            0.99995460007005592],
	# a tiny sig_level at a small df: 0 came back
	[{ n => 2,     delta => 1, sig_level => 1e-12, %one },       3.6339815577018124e-12],
	[{ n => 2,     delta => 1, sig_level => 1e-20, %one },       3.6339815577018973e-20],
	[{ n => 3,     delta => 2, sig_level => 1e-30 },             2.4999567821766688e-29],
	[{ n => 1.5,   delta => 1, sig_level => 1e-15, type => 'one.sample' }, 1.2310852295561603e-15],
	[{ n => 8,     delta => 3, sig_level => 1e-60, %one },       2.1702678243374559e-55],
) {
	my ($args, $want) = @$c;
	is_rel(power_t_test(%$args)->{power}, $want, 1e-11, 'power: ' . label(%$args));
}

# With delta = 0 a test rejects at its own level, on either side of each switch
# between exact_pnt()'s methods: df = 1/16, and df = 16 with a critical value
# of 4000 (0.01 |t| = 40).
for my $nu (0.0624, 0.0626, 15.9, 16.1) {
	for my $sig (0.3, 0.05, 1e-3, 1e-12) {
		my %a = (n => 1 + $nu, delta => 0, sig_level => $sig, type => 'one.sample');
		is_rel(power_t_test(%a, alternative => 'one.sided')->{power}, $sig, 1e-11, "delta = 0, df = $nu, sig_level = $sig");
		is_rel(power_t_test(%a, strict => 1)->{power}, $sig, 1e-11, "delta = 0, df = $nu, sig_level = $sig, strict");
	}
}
# ... and at |ncp| = 200 the power is continuous: a step of 2e-9 in delta
{
	my @p = map { power_t_test(n => 2, delta => $_, sig_level => 1e-5)->{power} } 200 * (1 - 1e-9), 200 * (1 + 1e-9);
	is_rel($p[0], $p[1], 1e-8, 'the two methods meet at ncp = 200');
}

# The upper tail for a negative critical value (a one-sided sig_level above 0.5)
# at a df under 1/16: 1 minus the level of the mirrored test.
is_rel(power_t_test(n => 1.01, delta => 0, sig_level => 0.9, %one)->{power}, 0.9, 1e-11, 'one-sided sig_level => 0.9 at df = 0.01');
is_rel(power_t_test(n => 1.01, delta => -1, sig_level => 0.9, %one)->{power},
	1 - power_t_test(n => 1.01, delta => 1, sig_level => 0.1, %one)->{power}, 1e-11, '... and its mirror image');
# both signs negative, past |ncp| = 200
is_rel(power_t_test(n => 2, delta => -1e3, sig_level => 1 - 1e-3, %one)->{power},
	1 - power_t_test(n => 2, delta => 1e3, sig_level => 1e-3, %one)->{power}, 1e-9, 'the same at ncp = -1414');

# opposite signs past |ncp| = 200: nothing is left of one tail
is(power_t_test(n => 2, delta => -1e3, %one)->{power}, 0, 'ncp = -1414 against a positive critical value');
is_rel(power_t_test(n => 2, delta => 1e3, sig_level => 0.9, %one)->{power}, 1, 1e-11, 'ncp = 1414 against a negative one');
# The same where the critical value is -1e80 and the gamma is taken in logs.
is_rel(power_t_test(n => 1.05, delta => -1e3, sig_level => 0.9999, %one)->{power},
	1 - power_t_test(n => 1.05, delta => 1e3, sig_level => 1e-4, %one)->{power}, 1e-9, '... and at df = 0.05');
# strict counts both tails: 'greater' and 'less' at half the level.  The far
# tail is exact_pnt()'s lower one, and 'less' reaches the same number as an
# upper tail at -delta.
for my $c ([1.003, 1], [1.01, 0.5], [1.5, 0.5], [30, 0.1], [600, 0.02], [3e5, 1e-3]) {
	my ($n, $delta) = @$c;
	my ($up, $down) = map { power_t_test(n => $n, delta => $delta, sig_level => 0.05, alternative => $_)->{power} } qw(greater less);
	is_rel(power_t_test(n => $n, delta => $delta, sig_level => 0.1, strict => 1)->{power}, $up + $down, 1e-11, "strict is both tails: n = $n, delta = $delta");
}

# sig_level => 1.  R: 1 one-sided, 0.943076850996671 two-sided, 1 strict; the
# one-sided power came back 0.
for my $alt (qw(one.sided greater less)) {
	is(power_t_test(n => 20, delta => 0.5, sig_level => 1, alternative => $alt)->{power}, 1, "sig_level => 1, $alt, always rejects");
}
is_rel(power_t_test(n => 20, delta => 0.5, sig_level => 1)->{power}, 0.943076850996671, 1e-12, 'sig_level => 1, two-sided');
is_rel(power_t_test(n => 20, delta => 0.5, sig_level => 1, strict => 1)->{power}, 1, 1e-12, 'sig_level => 1, two-sided and strict');
is(power_t_test(n => 20, delta => 0.5, sig_level => 0, alternative => $_)->{power}, 0, "sig_level => 0, $_, never rejects") for qw(one.sided two.sided);

# An infinite effect.  R: 1, 1, 0 and NaN.
is_rel(power_t_test(n => 20, delta => 9**9**9)->{power}, 1, 1e-14, 'delta => Inf');
is_rel(power_t_test(n => 20, delta => 1, sd => 0)->{power}, 1, 1e-14, 'sd => 0');
is(power_t_test(n => 20, delta => -1, sd => 0, alternative => 'one.sided')->{power}, 0, 'sd => 0, wrong side');
{
	my $p = power_t_test(n => 20, delta => 0, sd => 0)->{power};
	ok($p != $p, 'delta => 0 and sd => 0 is NaN');
}

# The roots, against mpmath.  1e-9: the worst is 1.5e-10 off on a double build, the n for a
# power of 0.9999, where the power is nearly flat in n.
my @roots = (
	['n',         { delta => 0.6, sd => 1e-5, power => 0.9 },                    1.1307131417047465],
	['n',         { delta => 2, sd => 1e-8, power => 0.99, sig_level => 0.01 },  1.122445079497043],
	['n',         { delta => 10, power => 0.9 },                                 1.7628852508552332],
	['n',         { delta => 0.5, power => 0.9999 },                             258.97217603986073],
	['n',         { delta => -0.5, power => 0.01, alternative => 'one.sided' },  4.4808541343134844],
	['n',         { delta => 0.5, power => 0.01, alternative => 'less' },        4.4808541343134844],
	['delta',     { n => 20, power => 0.9999 },                                  1.8440411906792156],
	# below sig_level: R -0.219359270500241; croaked
	['delta',     { n => 20, power => 0.01, alternative => 'one.sided' },        -0.21935927050008661],
	['delta',     { n => 20, power => 0.01, alternative => 'less' },             0.21935927050008661],
	# below 1e-10, the bottom of R's bracket: croaked "no 'sig_level' in (0, 1)"
	['sig_level', { n => 100, delta => 2, power => 0.9 },                        3.0980993232579129e-27],
	['sig_level', { n => 100, delta => 4, power => 0.9 },                        2.9495731491789449e-66],
	['sig_level', { n => 100, delta => 25, power => 0.9 },                       1.4061260790852078e-214],
	['sig_level', { n => 20, delta => 0.5, power => 1e-9 },                      8.4024343771632747e-13],
);
for my $c (@roots) {
	my ($what, $args, $want) = @$c;
	is_rel(power_t_test(%$args, $what => undef)->{$what}, $want, 1e-9, "$what: " . label(%$args));
}

# Roots outside the bracket the search starts from, checked by feeding them
# back.  delta for n => 1e16 croaked, being under 1e-7 sd.
for my $c (
	['sd',    { n => 1e16, delta => 1, power => 0.8 },  1e7,  9**9**9],
	['sd',    { n => 1.08, delta => 1, power => 0.9 },  0,    1e-7],
	['delta', { n => 1.08, power => 0.9 },              1e7,  9**9**9],
	['delta', { n => 1e16, power => 0.8 },              0,    1e-7],
	['delta', { n => 2, power => 1e-6, alternative => 'one.sided' }, -9**9**9, -1],
) {
	my ($what, $args, $min, $max) = @$c;
	my $root = power_t_test(%$args, $what => undef)->{$what};
	ok($root > $min && $root < $max, "$what is past the first bracket: " . label(%$args)) or diag($root);
	is_rel(power_t_test(%$args, $what => $root, power => undef)->{power}, $args->{power}, 1e-9, '... and gives the power back');
}

# R's own examples and regression cases.
is_rel(power_t_test(n => 20, delta => 1)->{power}, 0.86895280169249778, 1e-11, 'power.t.test.Rd: n = 20, delta = 1');
is_rel(power_t_test(power => 0.90, delta => 1)->{n}, 22.021095570093962, 1e-9, 'power.t.test.Rd: power = .90, delta = 1');
is_rel(power_t_test(power => 0.90, delta => 1, alternative => 'one.sided')->{n}, 17.847120626536707, 1e-9, 'power.t.test.Rd: one.sided');
is_rel(power_t_test(n => 10, delta => undef, power => 0.9)->{delta}, 1.5336922619993389, 1e-9, 'PR#2993: delta = NULL');
is_rel(power_t_test(delta => 1e-4, sd => 0.35, power => 0.8)->{n}, 192297000, 1e-5, 'PR#15792: an n past 1e7, to its own tolerance of 1e-5');

# tol bounds the relative error of the root.  Under a loose one the search
# stopped at the end of its bracket: n => undef, power => 0.9999, tol => 1e-3
# gave an n of 1e7.
for my $c (
	['n',         { delta => 0.5, power => 0.9999 },             258.97217603986073],
	['delta',     { n => 20, power => 0.9999 },                  1.8440411906792156],
	['delta',     { n => 20, power => 0.01, alternative => 'one.sided' }, -0.21935927050008661],
	['sig_level', { n => 100, delta => 2, power => 0.9 },        3.0980993232579129e-27],
) {
	my ($what, $args, $want) = @$c;
	for my $tol (1e-2, 1e-3, 1.2e-4) {
		is_rel(power_t_test(%$args, $what => undef, tol => $tol)->{$what}, $want, $tol, "$what under tol => $tol: " . label(%$args));
	}
}
{	# sd near its floor: the power is within 1e-3 of sig_level / 2 over most of the bracket
	my %a = (n => 20, delta => 0.5, power => 0.0253);
	my $sd = power_t_test(%a, sd => undef)->{sd};
	is_rel(power_t_test(%a, sd => $sd, power => undef)->{power}, 0.0253, 1e-11, 'sd round trip near the floor');
	is_rel(power_t_test(%a, sd => undef, tol => 1e-3)->{sd}, $sd, 1e-3, 'sd under tol => 1e-3');
}
# the default tol had the same fault within 1e-12 of 1; 1e-13 is about 450 NV_EPSILON
is_rel(power_t_test(power => 1 - 1e-13, delta => 0.5)->{n}, 695.4, 1e-2, 'n for a power of 1 - 1e-13 is near 695, not 1e7');
is_rel(power_t_test(delta => 0.5, power => 0.8, tol => 0)->{n}, 63.76576372485063, 1e-11, 'tol => 0 asks for the last bit');
for my $bad (-1, 9**9**9, -9**9**9, -sin(9**9**9)) {
	throws_ok { power_t_test(delta => 0.5, power => 0.8, tol => $bad) } qr/'tol' must be a finite number, 0 or more/, "tol => $bad croaks";
}

# Powers no argument reaches.  power => 1 gave an n of 1e7, as R's does.
for my $c (
	['n', { delta => 0.5 }], ['delta', { n => 20 }], ['sd', { n => 20, delta => 0.5 }], ['sig_level', { n => 20, delta => 0.5 }],
	['n', { delta => -0.5, alternative => 'one.sided' }], ['sd', { n => 20, delta => -0.5, alternative => 'one.sided' }],
) {
	my ($what, $args) = @$c;
	for my $p (0, 1) {
		throws_ok { power_t_test(%$args, $what => undef, power => $p) } qr/no '$what' in .* gives a power of $p /, "$what for a power of $p croaks: " . label(%$args);
	}
}
# The power is about sig_level / 2 or more at every n with a finite critical
# value, and 0 below, so 0.01 is stepped over.  R: 1.00209606487599.
throws_ok { power_t_test(delta => 0, power => 0.01) } qr/no 'n' in \[1\.\d+, 2\] gives a power of 0\.01/, 'an n for a power below the level croaks';
throws_ok { power_t_test(delta => 1, sd => 0, power => 0.8) } qr/no 'n' in \[1\.\d+, 2\] gives a power of 0\.8/, 'an n for sd => 0 croaks';
# a two-sided test uses |delta|, so no delta takes it below its level
throws_ok { power_t_test(n => 20, power => 0.01) } qr/no 'delta' in/, 'a two-sided delta for a power below the level croaks';

# Under 'less' delta is negated inside; the messages showed the negated one.
throws_ok { power_t_test(delta => 0.5, power => 0.8, alternative => 'less') } qr/no 'n' .*\(delta = 0\.5, /, "'less', n: the caller's delta";
throws_ok { power_t_test(n => 20, sd => undef, delta => 0.5, power => 0.8, alternative => 'less') } qr/no 'sd' .*delta = 0\.5, /, "'less', sd: the caller's delta";
throws_ok { power_t_test(n => 20, sig_level => undef, delta => -0.5, power => 1, alternative => 'less') } qr/no 'sig_level' .*delta = -0\.5, /, "'less', sig_level: the caller's delta";
throws_ok { power_t_test(n => 20, power => 1, alternative => 'less') } qr/no 'delta' in \[-1e\+0?07, -1e-0?07\]/, "'less', delta: the range has the caller's sign";

# Arguments with get magic.  SvOK() was asked before the magic ran, so a tied
# scalar or $1 read as undef and the call croaked "exactly one of".
{
	package Counted;
	sub TIESCALAR { my ($class, $value) = @_; return bless { value => $value, fetched => 0 }, $class }
	sub FETCH { my $self = shift; $self->{fetched}++; return $self->{value} }
}
for my $k (qw(n delta sd sig_level power type alternative strict tol)) {
	my %a = (n => 20, delta => 0.5, sd => 1.5, sig_level => 0.1, type => 'paired', alternative => 'one.sided', strict => 1, tol => 1e-9);
	if ($k eq 'power') { delete $a{n}; $a{power} = 0.8 }
	my $want = power_t_test(%a);
	my $obj = tie my $tied, 'Counted', $a{$k};
	my @rest = map { $_ eq $k ? () : ($_ => $a{$_}) } sort keys %a;
	is_deeply(power_t_test(@rest, $k => $tied), $want, "a tied '$k'");
	is($obj->{fetched}, 1, "... is fetched once");
}
{
	tie my $undef, 'Counted', undef;
	is_rel(power_t_test(n => 20, delta => 0.5, sd => $undef, power => 0.8)->{sd}, power_t_test(n => 20, delta => 0.5, sd => undef, power => 0.8)->{sd}, 1e-15, 'a tied undef is the unknown');
	'n=20' =~ /(\d+)/ or die;
	is(power_t_test(n => $1, delta => 0.5)->{power}, power_t_test(n => 20, delta => 0.5)->{power}, 'n => $1');
}

unless ($INC{'Devel/Cover.pm'}) {
	tie my $n, 'Counted', 20;
	no_leaks_ok { power_t_test(n => $n, delta => 0.5) } 'no leaks: a tied argument';
	no_leaks_ok { eval { power_t_test(delta => 0, power => 0.01) } } 'no leaks: no such n';
	no_leaks_ok { eval { power_t_test(delta => 1, power => 0.5, tol => -1) } } 'no leaks: a bad tol';
	no_leaks_ok { power_t_test(n => 100, delta => 2, power => 0.9, sig_level => undef) } 'no leaks: a sig_level searched in logs';
}

done_testing();
