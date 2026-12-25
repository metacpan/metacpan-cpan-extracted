require 5.010;
use strict;
use warnings FATAL => 'all';
use Test::More;
use Stats::LikeR 't_test';

# t_test() behavior that a mutation run found no test for.  Apart from the
# first three rows, which are the reference for the scaled and tied cases, each
# block below fails on a mutant that every other file in t/ let through.
#
# PROVENANCE
# ----------
# The table in __DATA__ is R 4.3.3 (2024-02-29) stats::t.test(), each double
# written exactly as m * 2^e; R 4.6.2 (2026-10-29) gives the same bytes.  It is
# regenerated with
#
#     Rscript t/t_test.edges.R.R
#
# which is never run by this test.  The remaining expectations are either
# another t_test() call that must agree, or follow from the documentation of
# t_test() in lib/Stats/LikeR.pm; each block says which.
#
# The seven ill-conditioned values and their t of 3.0301... are the exact
# rational arithmetic of t/t_test.tails.R.t, whose header gives the source.
#
# TOLERANCE
# ---------
# The worst relative error measured on a double build (perl 5.38.2) is 3.5e-15.
# 1e-13 leaves a factor of 29 for other libms.  Do not widen it
# to make a failure go away.
my $TOL = 1e-13;

my $INF = 9**9**9;
my $NAN = $INF - $INF;
my $EPS = 2**-52; # DBL_EPSILON, which is what the constancy test uses at every NV width

my %R;
while (my $line = <DATA>) {
	chomp $line;
	next if $line eq '';
	my ($label, @v) = split /\t/, $line;
	$R{$label} = [map { /^(-?\d+)p(-?\d+)$/ ? $1 * 2**$2 : die "bad value '$_'" } @v];
}

sub rel_ok {
	my ($got, $exp, $name) = @_;
	my $err = !defined $got ? $INF : $exp == 0 ? abs($got) : abs($got - $exp) / abs($exp);
	return ok($err <= $TOL, $name)
		|| diag(sprintf 'got %s, expected %.17g, rel err %.3g', defined $got ? $got : 'undef', $exp, $err);
}

# $scale is what the data were multiplied by: the statistic, df and p-value do
# not depend on it, and everything else is proportional to it.
sub cmp_r {
	my ($label, $r, $tag, $scale) = @_;
	$scale = 1 unless defined $scale;
	my @exp  = @{ $R{$label} or die "no R row '$label'" };
	my $name = defined $tag ? "$label ($tag)" : $label;
	rel_ok($r->{statistic},     $exp[0],          "$name: statistic");
	rel_ok($r->{df},            $exp[1],          "$name: df");
	rel_ok($r->{'p_value'},     $exp[2],          "$name: p_value");
	rel_ok($r->{'conf_int'}[0], $exp[3] * $scale, "$name: conf_int[0]");
	rel_ok($r->{'conf_int'}[1], $exp[4] * $scale, "$name: conf_int[1]");
	rel_ok($r->{stderr},        $exp[5] * $scale, "$name: stderr");
	if (@exp == 8) {
		rel_ok($r->{'estimate_x'}, $exp[6] * $scale, "$name: estimate_x");
		rel_ok($r->{'estimate_y'}, $exp[7] * $scale, "$name: estimate_y");
	} else {
		rel_ok($r->{estimate},     $exp[6] * $scale, "$name: estimate");
	}
}

sub dies_like {
	my ($code, $re, $name) = @_;
	my $lived = eval { $code->(); 1 };
	return fail("$name: lived") if $lived;
	like($@, $re, $name);
}

sub is_nan { my $v = shift; defined $v && $v != $v }

cmp_r('124',            t_test([1, 2, 4]));
cmp_r('124|357',        t_test([1, 2, 4], [3, 5, 7]));
cmp_r('124|357|pooled', t_test([1, 2, 4], [3, 5, 7], var_equal => 1));

# A group that is all zeros has no largest |value| to scale by, and takes a
# branch of its own in t_test_moments(); nothing looked at the mean it returns.
# The second row's y is shorter than its x, whose last value is still in the
# buffer both share.
cmp_r('000|123',      t_test([0, 0, 0], [1, 2, 3]));
cmp_r('5679|000',     t_test([5, 6, 7, 9], [0, 0, 0]));
cmp_r('00|123',       t_test([0, 0], [1, 2, 3]));
cmp_r('0|123|pooled', t_test([0], [1, 2, 3], var_equal => 1));

# A constant y: t/t_test.t has the constant sample in x only, so nothing saw
# the standard errors being compared the wrong way round.
cmp_r('123|555', t_test([1, 2, 3], [5, 5, 5]));

# The smallest samples allowed: a pooled test of one against two, and two pairs.
cmp_r('4|24|pooled', t_test([4], [1, 2], var_equal => 1));
cmp_r('24|4|pooled', t_test([1, 2], [4], var_equal => 1));
{
	my $r = t_test([1, 2], [3, 5], paired => 1);
	cmp_r('two pairs', $r);
	is(join(' ', sort keys %$r), 'conf_int df estimate p_value statistic stderr',
		'a paired test returns estimate, and no estimate_x or estimate_y');
}
dies_like(sub { t_test([], [1, 2, 3], var_equal => 1) }, qr/not enough 'x' observations/,
	'var_equal: an empty x dies');
dies_like(sub { t_test([1, 2, 3], [], var_equal => 1) }, qr/not enough 'y' observations/,
	'var_equal: an empty y dies');

# Data whose squares underflow or whose power-of-two ceiling is past DBL_MAX
# give the same test as the unscaled data.  2**1021 * 7 is within a factor of
# two of DBL_MAX, 2**1024.
for my $k (-600, 1021) {
	my $s  = 2**$k;
	my @x  = map { $_ * $s } 1, 2, 4;
	my @y  = map { $_ * $s } 3, 5, 7;
	cmp_r('124|357',        t_test(\@x, \@y),                 "data * 2**$k", $s);
	cmp_r('124|357|pooled', t_test(\@x, \@y, var_equal => 1), "data * 2**$k", $s);
}
{	# a group of one adds nothing to the pooled variance at any scale
	my $s = 2**-600;
	cmp_r('4|24|pooled', t_test([4 * $s], [$s, 2 * $s], var_equal => 1), 'data * 2**-600', $s);
	cmp_r('24|4|pooled', t_test([$s, 2 * $s], [4 * $s], var_equal => 1), 'data * 2**-600', $s);
}

{	# nor where 1 / sd overflows: the data are subnormal doubles there, whose sd
	# has 14 bits, so the statistic is only checked to 1e-4 (3e-6 measured)
	my $s = 2**-1060;
	for my $c (['4|24|pooled', [4 * $s], [$s, 2 * $s]], ['24|4|pooled', [$s, 2 * $s], [4 * $s]]) {
		my ($label, $x, $y) = @$c;
		my $t = t_test($x, $y, var_equal => 1)->{statistic};
		cmp_ok(abs($t / $R{$label}[0] - 1), '<', 1e-4, "$label (data * 2**-1060): statistic");
	}
}

# "Essentially constant" is stderr < 10 * DBL_EPSILON * |estimate|, R's own
# rule.  1 and 1 + k * eps have a stderr of k/2 eps, so 19 is 9.5 and dies, and
# 21 is 10.5 and is tested; R 4.3.3 does the same with both.
dies_like(sub { t_test([1, 1 + 19 * $EPS]) }, qr/essentially constant/, 'stderr of 9.5 eps dies');
ok(eval { t_test([1, 1 + 21 * $EPS]); 1 }, 'stderr of 10.5 eps is tested');
{	# mean 1, sd 30 eps, n = 9: stderr is 10 eps * mean exactly, and < is strict, as in R
	my @edge = ((1 + 30 * $EPS) x 4, 1, (1 - 30 * $EPS) x 4);
	ok(eval { t_test(\@edge); 1 }, 'stderr of exactly 10 eps is tested');
}
# The scale is a magnitude, so a negative mean is refused as a positive one is,
# in all three designs.  Of two samples it is the larger, whichever that is:
# 2**-41 is far above 10 eps of a mean of 1 and far below 10 eps of 1e6.
{
	my @noisy = (1e10, 1e10, 1e10, 1e10 + 1e-5);
	my @neg   = map { -$_ } @noisy;
	my @zero  = (0) x 4;
	my @near  = (1, 1 + 2**-40);
	my @far   = (1e6, 1e6);
	for my $c (
		['one-sample, negative mean',  \@neg],
		['paired, positive mean',      \@noisy, \@zero, paired => 1],
		['paired, negative mean',      \@neg,   \@zero, paired => 1],
		['two-sample, x the larger and negative', \@neg,  \@zero],
		['two-sample, y the larger and negative', \@zero, \@neg],
		['two-sample, the noise in the smaller x', \@near, \@far],
		['two-sample, the noise in the smaller y', \@far,  \@near],
	) {
		my ($name, @arg) = @$c;
		dies_like(sub { t_test(@arg) }, qr/essentially constant/, "constant: $name");
	}
}

# What a paired test's mean leaves out is added to its statistic, as in the
# one-sample test on the same differences (t/t_test.tails.R.t, 'ill 1s').
{
	my @ill = map { 2**33 + $_ * 2**-13 } 0, 1, 2, 4, 5, 9, 10;
	my $r   = t_test(\@ill, [(0) x 7], paired => 1, mu => 2**33);
	rel_ok($r->{statistic}, 3.0301037378974968298, 'paired, ill-conditioned: statistic');
}

# estimate is the nearest NV to the mean of values an NV sum cannot add
# exactly: 1/3 a thousand times over, less and plus the same thing.
{
	my @v = map { 1 / 3 + ($_ % 2 ? 1 : -1) * 2**-20 } 1 .. 1000;
	my $m = t_test(\@v)->{estimate};
	cmp_ok($m, '==', 1 / 3, 'the mean of 1000 values is exact to the last bit'); # == and not is(), which compares 15 digits
}

# Missing values in a paired test: NaN and a hole each take the pair with them,
# on either side.  (undef is in t/t_test.t.)
{
	my @xh = (1, 2);
	$xh[3] = 4; # leaves $xh[2] nonexistent
	my @yh = (3, 5);
	$yh[3] = 8;
	my @x9 = (1, 2, 9, 4);
	my @y9 = (3, 5, 9, 8);
	my $l  = '124|357|paired';
	cmp_r($l, t_test([1, 2, $NAN, 4], \@y9,              paired => 1), 'NaN in x');
	cmp_r($l, t_test(\@x9,            [3, 5, $NAN, 8],   paired => 1), 'NaN in y');
	cmp_r($l, t_test(\@xh,            \@y9,              paired => 1), 'hole in x');
	cmp_r($l, t_test(\@x9,            \@yh,              paired => 1), 'hole in y');
	cmp_r($l, t_test(\@xh,            \@yh,              paired => 1), 'hole in both');
	cmp_r('124', t_test(\@xh), 'hole');
}

# An infinite value beside a constant sample: stderr, df and the statistic are
# NaN, which is not "essentially constant".  The infinite sample has to win the
# comparison of the two spreads from either side.  (R before 4.6 stops here
# with "missing value where TRUE/FALSE needed", PR#18901.)
for my $c (['x', [1, $INF, 2], [3, 3, 3]], ['y', [3, 3, 3], [1, $INF, 2]]) {
	my ($side, $x, $y) = @$c;
	for my $ve (0, 1) {
		my $r    = eval { t_test($x, $y, var_equal => $ve) } || {};
		my $name = "Inf in $side, the other constant, var_equal => $ve";
		ok(is_nan($r->{$_}), "$name: $_ is NaN") for qw(statistic p_value stderr);
		if ($ve) { is($r->{df}, 4, "$name: df") }
		else     { ok(is_nan($r->{df}), "$name: df is NaN") }
	}
}

# A pair infinite on both sides differs by Inf - Inf, a NaN that is not a
# missing value: the pair counts towards df and everything else is NaN.  Up to
# 0.3507 t_test() died with "data are essentially constant" when every other
# difference was 0.  The expectations are R 4.6.2's
# t.test(x, y, paired = TRUE), which gives these df and NaN for the rest.
for my $c (
	['every pair Inf',         [$INF, $INF],    [$INF, $INF],    1],
	['Inf beside equal pairs', [1, $INF, 2],    [1, $INF, 2],    2],
	['-Inf beside an equal pair', [-$INF, 5, -$INF], [-$INF, 5, -$INF], 2],
	['Inf beside unequal pairs', [1, $INF, 3],  [1, $INF, 2],    2],
) {
	my ($name, $x, $y, $df) = @$c;
	my $r = eval { t_test($x, $y, paired => 1) } || {};
	is($r->{df}, $df, "paired, $name: df");
	ok(is_nan($r->{$_}), "paired, $name: $_ is NaN") for qw(statistic p_value stderr estimate);
	ok(is_nan($r->{'conf_int'}[$_]), "paired, $name: conf_int[$_] is NaN") for 0, 1;
}

# Magic.  t/t_test.tails.R.t passes its tied scalars through `my (...) = @_`,
# which copies the plain reference out, so t_test() never saw one.  Here they
# are the arguments themselves, and everything is FETCHed once, as documented.
{
	package Counted;
	sub TIESCALAR { my ($c, $v) = @_; return bless { v => $v, n => 0 }, $c }
	sub FETCH     { my $s = shift; $s->{n}++; return $s->{v} }
}
{
	my $tie = sub { tie $_[0], 'Counted', $_[1]; return };
	my $n   = sub { tied($_[0])->{n} };

	$tie->(my $x1, [1, 2, 4]);
	cmp_r('124', t_test($x1), 'x a tied scalar');
	is($n->($x1), 1, 'a tied x is FETCHed once');

	$tie->(my $x2, [1, 2, 4]);
	$tie->(my $y2, [3, 5, 7]);
	cmp_r('124|357', t_test($x2, $y2), 'x and y tied scalars');
	is($n->($y2), 1, 'a tied y is FETCHed once');

	$tie->(my $x3, [1, 2, 4]);
	$tie->(my $y3, [3, 5, 7]);
	cmp_r('124|357', t_test(x => $x3, y => $y3), 'named x and y tied scalars');

	$tie->(my $mu, 1);
	$tie->(my $cl, 0.9);
	is_deeply(t_test([1, 2, 4], mu => $mu, conf_level => $cl), t_test([1, 2, 4], mu => 1, conf_level => 0.9),
		'mu and conf_level tied scalars');

	for my $paired (0, 1) {
		# The elements exist before they are tied. A perl as old as 5.18 passes
		# $tie a stand-in for one that does not, and the array stays empty.
		my @x = (0) x 3;
		my @y = (0) x 3;
		for my $i (0 .. 2) {
			$tie->($x[$i], (1, 2, 4)[$i]);
			$tie->($y[$i], (3, 5, 8)[$i]);
		}
		t_test(\@x, \@y, paired => $paired);
		is(join(' ', map { $n->($_) } @x, @y), '1 1 1 1 1 1',
			"tied elements are FETCHed once each, paired => $paired");
	}
}

# Arguments that are not what the slot wants.  Each used only a string or a
# number where the code dereferences after checking, or no reference of the
# wrong type at all.
{
	my $x_msg = qr/^t_test: error: 'x' is a required argument and must be an ARRAY reference$/m;
	my $p_msg = qr/^t_test: error: options must be key => value pairs$/m;
	dies_like(sub { t_test() },                    $x_msg, 'no arguments');
	dies_like(sub { t_test(x => 5) },              $x_msg, 'x => 5');
	dies_like(sub { t_test(x => { a => 1 }) },     $x_msg, 'x => a hash ref');
	dies_like(sub { t_test(x => sub { 1 }) },      $x_msg, 'x => a code ref');
	dies_like(sub { t_test(x => undef) },          $x_msg, 'x => undef');
	dies_like(sub { t_test(5) },                   $p_msg, 'a lone number');
	dies_like(sub { t_test({ a => 1 }) },          $p_msg, 'a lone hash ref');
	dies_like(sub { t_test([1, 2, 4], 5) },        $p_msg, 'an array and a number');
	dies_like(sub { t_test([1, 2, 4], { a => 1 }) }, $p_msg, 'an array and a hash ref');
	dies_like(sub { t_test([1, 2, 4], mu => 'abc') }, qr/^t_test: error: mu is not a number$/m,
		"mu => 'abc' names t_test");
}
SKIP: {	# the copy of the data is freed: 300 calls on 1e5 values
	skip 'no /proc/self/statm to read the resident size from', 1 unless -r '/proc/self/statm';
	skip 'AddressSanitizer\'s quarantine grows RSS whether or not memory leaks', 1
		if do { open my $f, '<', '/proc/self/maps'; $f && grep { /lib(?:clang_rt\.)?asan/ } <$f> };
	my $rss = sub { open my $f, '<', '/proc/self/statm' or return 0; return (split ' ', scalar <$f>)[1] };
	# 0.8 MB a call on a double build, so 240 MB when it is not freed; no
	# growth was measured when it is.  32 MB allows for allocator noise.
	my @big = map { $_ / 7 } 1 .. 100_000;
	t_test(\@big) for 1 .. 5; # let the allocator settle
	my $before = $rss->();
	t_test(\@big) for 1 .. 300;
	my $grown_mb = ($rss->() - $before) * 4096 / 2**20;
	cmp_ok($grown_mb, '<', 32, sprintf 'RSS grew by %.1f MB over 300 calls, not ~240', $grown_mb);
}

done_testing();

__DATA__
124	5957702309312746p-51	4503599627370496p-51	8508769405258647p-56	-6580883605601614p-52	6899420466665983p-50	7943603079083661p-53	5254199565265579p-51
124|357	-8265572908579126p-52	8423831427361395p-51	5234904773541430p-55	-7671150483908127p-50	6665403922989865p-52	6543578552625142p-52	5254199565265579p-51	5629499534213120p-50
124|357|pooled	-8265572908579126p-52	4503599627370496p-50	5056907792608003p-55	-7544371412308664p-50	6158287636592016p-52	6543578552625142p-52	5254199565265579p-51	5629499534213120p-50
4|24|pooled	6500386142961636p-51	4503599627370496p-52	7648755621199036p-55	-4787267906196481p-49	7602017673303041p-49	7800463371553962p-53	4503599627370496p-50	6755399441055744p-52
24|4|pooled	-6500386142961636p-51	4503599627370496p-52	7648755621199036p-55	-7602017673303041p-49	4787267906196481p-49	7800463371553962p-53	6755399441055744p-52	4503599627370496p-50
000|123	-7800463371553963p-51	4503599627370496p-51	5345225136363484p-56	-5048690231929193p-50	8721449672939159p-54	5200308914369308p-53	0p0	4503599627370496p-51
5679|000	8900002989885754p-50	6755399441055744p-51	4865501425668061p-60	4540156602279824p-50	5329746070047800p-49	7691360608543244p-53	7599824371187712p-50	0p0
00|123	-7800463371553963p-51	4503599627370496p-51	5345225136363484p-56	-5048690231929193p-50	8721449672939159p-54	5200308914369308p-53	0p0	4503599627370496p-51
0|123|pooled	-7800463371553963p-52	4503599627370496p-51	8121010851296991p-55	-7845580650173139p-50	6683962045605285p-51	5200308914369308p-52	0p0	4503599627370496p-51
123|555	-5850347528665472p-50	4503599627370496p-51	5058258438887627p-57	-6174590138771817p-50	-4646474418271411p-53	5200308914369308p-53	4503599627370496p-51	5629499534213120p-50
two pairs	-5629499534213120p-50	4503599627370496p-52	4527591793385146p-55	-4983853565748879p-49	8676415194569276p-51	4503599627370496p-53	-5629499534213120p-51
124|357|paired	-5850347528665472p-50	4503599627370496p-51	5058258438887627p-57	-6174590138771817p-50	-4646474418271411p-53	5200308914369308p-53	-6755399441055744p-51
