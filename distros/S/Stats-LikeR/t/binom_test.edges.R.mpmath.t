#!/usr/bin/env perl
#
# binom_test(): the gaps a mutation analysis found on 2026-12-26, and the bugs
# that turned up beside them.  t/binom_test.R.scipy.t holds the corpora of R's
# and SciPy's own suites.
#
# Provenance:
#
#   * @EXACT: mpmath at mp.dps = 60, printed by t/binom_test.edges.py (beside
#     this file, which never runs it).  R 4.6.1 binom.test() agrees with these to
#     1e-14 except where a level rounds in the 1 - conf.level it starts from: the
#     two-sided upper bounds at 1 - 2^-53 (it returns 1) and the one-sided
#     bounds at 2^-60 (it returns 0 for the upper one).
#   * Which counts are refused: R's binom.test() stops on NA, a negative count,
#     and one that is not an integer to within 1e-7.
#   * Everything else is the calling convention of this module.

require 5.010;
use strict;
use warnings FATAL => 'all';
use Config;
use Test::More;
use Test::LeakTrace 'no_leaks_ok';
use Stats::LikeR 'binom_test';

# Tolerances, relative.  TOL_P: worst observed 1.0e-13 on a double build, for the
# far tails.  TOL_CI: worst observed 4.7e-15.
my $TOL_P  = 1e-11;
my $TOL_CI = 1e-13;

sub near {
	my ($got, $exp, $tol, $name) = @_;
	my $err = $exp == 0 ? abs($got) : abs($got - $exp) / $exp;
	ok($err <= $tol, $name) or diag("got $got, expected $exp, relative error $err");
}
# the last line of the error a call dies with, or 'lived'
sub error_of {
	my ($code) = @_;
	return 'lived' if eval { $code->(); 1 };
	my ($last) = $@ =~ /([^\n]*)\n?\z/;
	return $last;
}

{
	package Tied; # a scalar whose FETCH counts its calls and returns a value, or what a sub returns
	sub TIESCALAR { my ($class, $v) = @_; return bless { v => $v, n => 0 }, $class }
	sub FETCH { my $s = shift; $s->{n}++; return ref $s->{v} eq 'CODE' ? $s->{v}->() : $s->{v} }
	package Num; # an object with a numeric value, given by a sub
	use overload '0+' => sub { $_[0]{code}->() }, fallback => 1;
}

# 1. p-values and Clopper-Pearson bounds.  Up to 0.3508 the upper bound was
# searched for where the other tail is 1 - alpha, and near 1 neither number
# resolves alpha: 6 of 10 at 1 - 2**-53 came back as 1, two-sided.
#
# [ x, n, p = a / 2**b, conf_level = a / 2**b, alternative, p-value, lower, upper ]
my @EXACT = (
	[ 0, 1917, [1, 10], [1125899906842623, 50], 'two.sided', 0.274132814630771651032, 0, 0.0182715489757666296108 ],
	[ 0, 1917, [1, 10], [1125899906842623, 50], 'less', 0.153664287889732547264, 0, 0.0179165122794545341677 ],
	[ 0, 1917, [1, 10], [1125899906842623, 50], 'greater', 1, 0, 1 ],
	[ 0, 59, [3, 10], [281474976710655, 48], 'two.sided', 1.0, 0, 0.437668984869473675095 ],
	[ 0, 59, [3, 10], [281474976710655, 48], 'less', 0.841049082492227021089, 0, 0.431023616099711278748 ],
	[ 0, 59, [3, 10], [281474976710655, 48], 'greater', 1, 0, 1 ],
	[ 277, 505, [239, 8], [562949953421311, 49], 'two.sided', 5.95206303269804557771e-128, 0.372893564836671487978, 0.716209170355583265751 ],
	[ 277, 505, [239, 8], [562949953421311, 49], 'less', 5.95206303269804557771e-128, 0, 0.714552114641068687798 ],
	[ 277, 505, [239, 8], [562949953421311, 49], 'greater', 1, 0.374713266738920129139, 1 ],
	[ 29, 94, [1, 1], [1125899906842623, 50], 'two.sided', 0.000261683232376927084136, 0.0482428036315538783149, 0.714370363258102849653 ],
	[ 29, 94, [1, 1], [1125899906842623, 50], 'less', 0.000130841616188463542068, 0, 0.710652244864528368709 ],
	[ 29, 94, [1, 1], [1125899906842623, 50], 'greater', 0.999944439689896683516, 0.049557070156911152394, 1 ],
	[ 6, 10, [1, 1], [9007199254740991, 53], 'two.sided', 0.75390625, 0.000801479568653017360013, 0.999977324751657100512 ],
	[ 6, 10, [1, 1], [9007199254740991, 53], 'less', 0.828125, 0, 0.99997303429450010025 ],
	[ 6, 10, [1, 1], [9007199254740991, 53], 'greater', 0.376953125, 0.00089968091706378573732, 1 ],
	[ 0, 10, [1, 1], [9007199254740991, 53], 'two.sided', 0.001953125, 0, 0.976316928648275029963 ],
	[ 0, 10, [1, 1], [9007199254740991, 53], 'less', 0.0009765625, 0, 0.974617112613867639918 ],
	[ 0, 10, [1, 1], [9007199254740991, 53], 'greater', 1, 0, 1 ],
	[ 6, 10, [1, 1], [8589934591, 33], 'two.sided', 0.75390625, 0.00811234896986969080172, 0.999273779050917237439 ],
	[ 6, 10, [1, 1], [8589934591, 33], 'less', 0.828125, 0, 0.999136230247668130941 ],
	[ 6, 10, [1, 1], [8589934591, 33], 'greater', 0.376953125, 0.00911103802891691209882, 1 ],
	[ 1, 14, [3, 3], [140737488355327, 47], 'two.sided', 0.0235789184112036309671, 2.53765262771464770676e-16, 0.936559107006492452615 ],
	[ 1, 14, [3, 3], [140737488355327, 47], 'less', 0.01304512053934558935, 0, 0.933066928949996835046 ],
	[ 1, 14, [3, 3], [140737488355327, 47], 'greater', 0.998612221219218554324, 5.07530525542930378511e-16, 1 ],
	[ 13, 14, [3, 3], [140737488355327, 47], 'two.sided', 0.0000264630168658186448738, 0.0634408929935075473848, 0.999999999999999746235 ],
	[ 13, 14, [3, 3], [140737488355327, 47], 'less', 0.99999891247875893896, 0, 0.999999999999999492469 ],
	[ 13, 14, [3, 3], [140737488355327, 47], 'greater', 0.0000264630168658186448738, 0.0669330710500031649543, 1 ],
	[ 6, 12, [1, 4], [1, 34], 'two.sided', 0.0000396205003241334452468, 0.459507185770162142914, 0.540492814229837857086 ],
	[ 6, 12, [1, 4], [1, 34], 'less', 0.999997771589100636902, 0, 0.0134094392970402631643 ],
	[ 6, 12, [1, 4], [1, 34], 'greater', 0.0000396205003241334452468, 0.986590560702959736836, 1 ],
	[ 55, 254, [1, 1], [1, 33], 'two.sided', 2.49314612894470775837e-20, 0.214942141713413189336, 0.218873960983169911622 ],
	[ 55, 254, [1, 1], [1, 33], 'less', 1.24657306447235387918e-20, 0, 0.0877369586452079467022 ],
	[ 55, 254, [1, 1], [1, 33], 'greater', 0.999999999999999999997, 0.401752197834083052912, 1 ],
	[ 6, 10, [1, 1], [1, 60], 'two.sided', 0.75390625, 0.548305843776336917193, 0.644900032087511394942 ],
	[ 6, 10, [1, 1], [1, 60], 'less', 0.828125, 0, 0.0013271905186007359555 ],
	[ 6, 10, [1, 1], [1, 60], 'greater', 0.376953125, 0.999919204125533086814, 1 ],
	[ 3, 20, [3, 3], [15, 4], 'two.sided', 0.0387228507954605781147, 0.0349744395307152046082, 0.36796286922348457501 ],
	[ 3, 20, [3, 3], [15, 4], 'less', 0.0271017455896873987395, 0, 0.331480064252252946346 ],
	[ 3, 20, [3, 3], [15, 4], 'greater', 0.993266749813818354727, 0.0462061463029404892727, 1 ],
	[ 12, 20, [3, 3], [15, 4], 'two.sided', 0.0614049100597196572185, 0.370638705756290433328, 0.80101733942278734209 ],
	[ 12, 20, [3, 3], [15, 4], 'less', 0.988378894794226820625, 0, 0.773416922143742761634 ],
	[ 12, 20, [3, 3], [15, 4], 'greater', 0.034303164470032258479, 0.405400044522868724158, 1 ],
	[ 1, 20, [3, 5], [15, 4], 'two.sided', 1.0, 0.00158617560736800507013, 0.238470156145971973018 ],
	[ 1, 20, [3, 5], [15, 4], 'less', 0.42850155306889184573, 0, 0.205097545959658897364 ],
	[ 1, 20, [3, 5], [15, 4], 'greater', 0.860375898438226252515, 0.00322172512683322488717, 1 ],
	[ 5, 20, [3, 5], [15, 4], 'two.sided', 0.0339173967254851772521, 0.0917477880604689484106, 0.480103926637236907108 ],
	[ 5, 20, [3, 5], [15, 4], 'less', 0.991728650366227669453, 0, 0.443140424662166768517 ],
	[ 5, 20, [3, 5], [15, 4], 'greater', 0.0339173967254851772521, 0.110741032525978831112, 1 ],
	[ 19, 20, [29, 5], [15, 4], 'two.sided', 1.0, 0.761529843854028026982, 0.99841382439263199493 ],
	[ 19, 20, [29, 5], [15, 4], 'less', 0.860375898438226252515, 0, 0.996778274873166775113 ],
	[ 19, 20, [29, 5], [15, 4], 'greater', 0.42850155306889184573, 0.794902454040341102636, 1 ],
	[ 15, 20, [29, 5], [15, 4], 'two.sided', 0.0339173967254851772521, 0.519896073362763092892, 0.908252211939531051589 ],
	[ 15, 20, [29, 5], [15, 4], 'less', 0.0339173967254851772521, 0, 0.889258967474021168888 ],
	[ 15, 20, [29, 5], [15, 4], 'greater', 0.991728650366227669453, 0.556859575337833231483, 1 ],
	[ 0, 20, [3, 5], [15, 4], 'two.sided', 0.251013932210141482493, 0, 0.159103584746285456969 ],
	[ 0, 20, [3, 5], [15, 4], 'less', 0.139624101561773747485, 0, 0.129449436703875860864 ],
	[ 0, 20, [3, 5], [15, 4], 'greater', 1, 0, 1 ],
	[ 20, 20, [29, 5], [15, 4], 'two.sided', 0.251013932210141482493, 0.840896415253714543031, 1 ],
	[ 20, 20, [29, 5], [15, 4], 'less', 1, 0, 1 ],
	[ 20, 20, [29, 5], [15, 4], 'greater', 0.139624101561773747485, 0.870550563296124139136, 1 ],
	[ 0, 20, [29, 5], [15, 4], 'two.sided', 2.75058789888336342055e-21, 0, 0.159103584746285456969 ],
	[ 0, 20, [29, 5], [15, 4], 'less', 2.75058789888336342055e-21, 0, 0.129449436703875860864 ],
	[ 0, 20, [29, 5], [15, 4], 'greater', 1, 0, 1 ],
	[ 20, 20, [3, 5], [15, 4], 'two.sided', 2.75058789888336342055e-21, 0.840896415253714543031, 1 ],
	[ 20, 20, [3, 5], [15, 4], 'less', 1, 0, 1 ],
	[ 20, 20, [3, 5], [15, 4], 'greater', 2.75058789888336342055e-21, 0.870550563296124139136, 1 ],
	[ 0, 7, [3, 3], [15, 4], 'two.sided', 0.050462245941162109375, 0, 0.390493172897762279544 ],
	[ 0, 7, [3, 3], [15, 4], 'less', 0.037252902984619140625, 0, 0.327049903683821934029 ],
	[ 0, 7, [3, 3], [15, 4], 'greater', 1, 0, 1 ],
	[ 7, 7, [5, 3], [15, 4], 'two.sided', 0.050462245941162109375, 0.609506827102237720456, 1 ],
	[ 7, 7, [5, 3], [15, 4], 'less', 1, 0, 1 ],
	[ 7, 7, [5, 3], [15, 4], 'greater', 0.037252902984619140625, 0.672950096316178065971, 1 ],
	[ 40, 100, [5, 3], [15, 4], 'two.sided', 0.00000633647087658614395165, 0.30765872780873926625, 0.497926835634964593997 ],
	[ 40, 100, [5, 3], [15, 4], 'less', 0.00000422343194503019878865, 0, 0.481483247787128301909 ],
	[ 40, 100, [5, 3], [15, 4], 'greater', 0.999998378287690200666, 0.322586307247658502196, 1 ],
	[ 80, 100, [5, 3], [15, 4], 'two.sided', 0.00025658859235016718577, 0.712705546300439766934, 0.870305215163174358759 ],
	[ 80, 100, [5, 3], [15, 4], 'less', 0.999950237448822305431, 0, 0.85971560309682023988 ],
	[ 80, 100, [5, 3], [15, 4], 'greater', 0.0001256514161579927746, 0.727876518886925344814, 1 ],
	[ 62, 100, [5, 3], [15, 4], 'two.sided', 0.918035110678654628049, 0.522333486068540166535, 0.71095995132889205066 ],
	[ 62, 100, [5, 3], [15, 4], 'less', 0.496550073046061990967, 0, 0.696325429102250883491 ],
	[ 62, 100, [5, 3], [15, 4], 'greater', 0.584983422120960510605, 0.538787789010857351306, 1 ],
	[ 63, 100, [5, 3], [15, 4], 'two.sided', 1.0, 0.532522573717635966898, 0.72020953993814611154 ],
	[ 63, 100, [5, 3], [15, 4], 'less', 0.578514962367407362919, 0, 0.705731804242532855063 ],
	[ 63, 100, [5, 3], [15, 4], 'greater', 0.503449926953938009033, 0.54897209672295636675, 1 ],
	[ 3, 1000, [1, 10], [15, 4], 'two.sided', 0.0759514036420704135989, 0.000676130304875547192497, 0.00842319067297478876255 ],
	[ 3, 1000, [1, 10], [15, 4], 'less', 0.982473089090317134394, 0, 0.00739953267329856713845 ],
	[ 3, 1000, [1, 10], [15, 4], 'greater', 0.0759514036420704135989, 0.000898324783757546582784, 1 ],
	[ 0, 1000, [1, 10], [15, 4], 'two.sided', 1.0, 0, 0.00345973717213216577102 ],
	[ 0, 1000, [1, 10], [15, 4], 'less', 0.376423798056724035473, 0, 0.00276874864793051384898 ],
	[ 0, 1000, [1, 10], [15, 4], 'greater', 1, 0, 1 ],
	[ 999, 1000, [1023, 10], [15, 4], 'two.sided', 0.623576201943275964527, 0.994703946250954619907, 0.999968251805670008402 ],
	[ 999, 1000, [1023, 10], [15, 4], 'less', 0.623576201943275964527, 0, 0.999935463561427981999 ],
	[ 999, 1000, [1023, 10], [15, 4], 'greater', 0.744384499969455252944, 0.995535472129849422062, 1 ],
	[ 995, 1000, [1023, 10], [15, 4], 'two.sided', 0.00329200884365393468001, 0.98873189043689285091, 0.998272746582682469532 ],
	[ 995, 1000, [1023, 10], [15, 4], 'less', 0.00329200884365393468001, 0, 0.997894239994954918546 ],
	[ 995, 1000, [1023, 10], [15, 4], 'greater', 0.999479831324042021371, 0.989900869398080053917, 1 ],
	[ 330, 1000, [3, 3], [15, 4], 'two.sided', 0.00327169942841388019909, 0.302292139996514979453, 0.358627554817721549603 ],
	[ 330, 1000, [3, 3], [15, 4], 'less', 0.00169833509423208247456, 0, 0.353624654625270968706 ],
	[ 330, 1000, [3, 3], [15, 4], 'greater', 0.998631806466560211781, 0.307038916771173512927, 1 ],
	[ 420, 1000, [3, 3], [15, 4], 'two.sided', 0.0036331619870750235419, 0.390676548143561325117, 0.449755784440723570542 ],
	[ 420, 1000, [3, 3], [15, 4], 'less', 0.998426635665818202275, 0, 0.444579303891923295828 ],
	[ 420, 1000, [3, 3], [15, 4], 'greater', 0.00193482689284294106733, 0.39573257853268262576, 1 ],
	[ 8, 32, [1, 2], [15, 4], 'two.sided', 1, 0.119506914787641651041, 0.425385683406548824137 ],
	[ 8, 32, [1, 2], [15, 4], 'less', 0.593511651502669488223, 0, 0.396289567121055298042 ],
	[ 8, 32, [1, 2], [15, 4], 'greater', 0.567529157742466480415, 0.136986628948705425009, 1 ],
	[ 9, 20, [1, 1], [15, 4], 'two.sided', 0.823802947998046875, 0.239066579765523291531, 0.675081683988105356753 ],
	[ 9, 20, [1, 1], [15, 4], 'less', 0.4119014739990234375, 0, 0.641678760654884890783 ],
	[ 9, 20, [1, 1], [15, 4], 'greater', 0.7482776641845703125, 0.268890900339707725704, 1 ],
	[ 11, 20, [1, 1], [15, 4], 'two.sided', 0.823802947998046875, 0.324918316011894643247, 0.760933420234476708469 ],
	[ 11, 20, [1, 1], [15, 4], 'less', 0.7482776641845703125, 0, 0.731109099660292274296 ],
	[ 11, 20, [1, 1], [15, 4], 'greater', 0.4119014739990234375, 0.358321239345115109217, 1 ],
	[ 1, 3, [1, 1], [15, 4], 'two.sided', 1, 0.010527097579898630266, 0.894133683417802518282 ],
	[ 1, 3, [1, 1], [15, 4], 'less', 0.5, 0, 0.847726575507885787534 ],
	[ 1, 3, [1, 1], [15, 4], 'greater', 0.875, 0.0212830897077841011438, 1 ],
	[ 0, 1, [1, 2], [15, 4], 'two.sided', 1, 0, 0.96875 ],
	[ 0, 1, [1, 2], [15, 4], 'less', 0.75, 0, 0.9375 ],
	[ 0, 1, [1, 2], [15, 4], 'greater', 1, 0, 1 ],
	[ 1, 1, [1, 2], [15, 4], 'two.sided', 0.25, 0.03125, 1 ],
	[ 1, 1, [1, 2], [15, 4], 'less', 1, 0, 1 ],
	[ 1, 1, [1, 2], [15, 4], 'greater', 0.25, 0.0625, 1 ],
	[ 0, 256, [25, 8], [15, 4], 'two.sided', 8.86376078881705263285e-12, 0, 0.013446803872382843532 ],
	[ 0, 256, [25, 8], [15, 4], 'less', 3.76041462052921185409e-12, 0, 0.0107719868060245158709 ],
	[ 0, 256, [25, 8], [15, 4], 'greater', 1, 0, 1 ],
	[ 0, 235, [23, 8], [15, 4], 'two.sided', 5.95162061490344559618e-10, 0, 0.0146395960056979904792 ],
	[ 0, 235, [23, 8], [15, 4], 'less', 2.46745699890034942677e-10, 0, 0.0117289234431317714347 ],
	[ 0, 235, [23, 8], [15, 4], 'greater', 1, 0, 1 ],
	[ 256, 256, [231, 8], [15, 4], 'two.sided', 8.86376078881705263285e-12, 0.986553196127617156468, 1 ],
	[ 256, 256, [231, 8], [15, 4], 'less', 1, 0, 1 ],
	[ 256, 256, [231, 8], [15, 4], 'greater', 3.76041462052921185409e-12, 0.989228013193975484129, 1 ],
	[ 235, 235, [233, 8], [15, 4], 'two.sided', 5.95162061490344559618e-10, 0.985360403994302009521, 1 ],
	[ 235, 235, [233, 8], [15, 4], 'less', 1, 0, 1 ],
	[ 235, 235, [233, 8], [15, 4], 'greater', 2.46745699890034942677e-10, 0.988271076556868228565, 1 ],
	[ 190, 200, [1, 4], [15, 4], 'two.sided', 1.94836262032674638548e-213, 0.912069256529489909219, 0.974824924223297428565 ],
	[ 190, 200, [1, 4], [15, 4], 'less', 1, 0, 0.971459244210688428519 ],
	[ 190, 200, [1, 4], [15, 4], 'greater', 1.94836262032674638548e-213, 0.918945809620135123926, 1 ],
	[ 5, 200, [15, 4], [15, 4], 'two.sided', 2.89259776105677233434e-226, 0.00867600186171028820928, 0.0556321632041570659939 ],
	[ 5, 200, [15, 4], [15, 4], 'less', 2.89259776105677233434e-226, 0, 0.0499786470618138715354 ],
	[ 5, 200, [15, 4], [15, 4], 'greater', 1, 0.0105691733458974216754, 1 ],
);
for my $c (@EXACT) {
	my ($x, $n, $p, $conf, $alt, $pv, $lo, $hi) = @$c;
	my $r = binom_test($x, $n, p => $p->[0] / 2**$p->[1],
		conf_level => $conf->[0] / 2**$conf->[1], alternative => $alt);
	my $name = "$x of $n, p = $p->[0]/2^$p->[1], level $conf->[0]/2^$conf->[1], $alt";
	near($r->{'p_value'},     $pv, $TOL_P,  "$name: p-value");
	near($r->{'conf_int'}[0], $lo, $TOL_CI, "$name: lower bound");
	near($r->{'conf_int'}[1], $hi, $TOL_CI, "$name: upper bound");
}

# 2. p = 0 and p = 1, where the pmf is one point.
for my $c ([ 0, 0, 1, 1, 1 ], [ 3, 0, 0, 1, 0 ], [ 10, 0, 0, 1, 0 ],
           [ 10, 1, 1, 1, 1 ], [ 3, 1, 0, 0, 1 ], [ 0, 1, 0, 0, 1 ]) {
	my ($x, $p, @want) = @$c;
	my @got = map { binom_test($x, 10, p => $p, alternative => $_)->{'p_value'} } qw(two.sided less greater);
	is("@got", "@want", "$x of 10 at p = $p: two.sided, less, greater");
}

# 3. Magical arguments.  n was tested before its FETCH, so binom_test($1, $2)
# croaked that n was missing; so did a tied n, and a tied scalar holding the
# [successes, failures] pair was "not a number".
my $want = binom_test(6, 10, p => 0.25, alternative => 'less');
{
	'6/10' =~ m{(\d+)/(\d+)} or die;
	is_deeply(binom_test($1, $2, p => 0.25, alternative => 'less'), $want, 'counts from $1 and $2');
	'alternative=less' =~ /(\w+)=(\w+)/ or die;
	is_deeply(binom_test(6, 10, $1, $2, p => 0.25), $want, 'an option name and value from $1 and $2');
}
{
	tie my $x, 'Tied', 6;
	tie my $n, 'Tied', 10;
	tie my $p, 'Tied', 0.25;
	tie my $a, 'Tied', 'less';
	is_deeply(binom_test($x, $n, p => $p, alternative => $a), $want, 'tied x, n, p and alternative');
	is(join(',', map { $_->{n} } tied $x, tied $n, tied $p, tied $a), '1,1,1,1', 'each was FETCHed once');
	tie my $pair, 'Tied', [ 6, 4 ];
	is_deeply(binom_test($pair, p => 0.25, alternative => 'less'), $want, 'a tied scalar holding [successes, failures]');
	my @e = (0, 0);
	tie $e[0], 'Tied', 6;
	tie $e[1], 'Tied', 4;
	is_deeply(binom_test(\@e, p => 0.25, alternative => 'less'), $want, 'an array ref of tied elements');
	is(join(',', map { $_->{n} } tied $e[0], tied $e[1]), '1,1', 'each element was FETCHed once');
}
{
	# the FETCH of an element drops the last reference to the array it is in
	my $pair = [ 0, 4 ];
	tie $pair->[0], 'Tied', sub { undef $pair; 6 };
	my $r = eval { binom_test($pair) };
	is($r ? $r->{'parameter'} : $@, 10, 'an array freed by the FETCH of its first element');
}
SKIP: {
	skip 'needs a 64-bit IV', 3 if $Config{ivsize} < 8;
	my $big = '9007199254740993'; # 2**53 + 1, which a double cannot hold
	my @e = (0, 0);
	tie $e[0], 'Tied', $big;
	tie $e[1], 'Tied', 0 + $big;
	my $r = binom_test(\@e);
	is("$r->{'statistic'}", $big, 'a tied count past 2**53 is read exactly');
	is("$r->{'parameter'}", '18014398509481986', 'and so is the sum with one held as an integer');
	tie my $n, 'Tied', 0 + $big;
	is(binom_test($n, $n)->{'statistic'} . '', $big, 'a tied scalar holding an integer past 2**53');
}

# 4. The alternative was kept as a pointer into the caller's string, so an
# option read after it could free or rewrite that string: this call gave the
# two-sided p-value and returned freed memory as the alternative.
{
	my $alt = join '', 'le', 'ss';
	my $p = bless { code => sub { $alt = 'x' x 5000; undef $alt; 0.25 } }, 'Num';
	is_deeply(binom_test(6, 10, alternative => $alt, p => $p), $want, 'an alternative that a later option frees');
}

# 5. Errors.  An n that is there but unusable was reported as missing.
my $NO_N = 'binom_test: error: number of trials n is required when x is a scalar';
my @ERR = (
	[ 'no arguments',         [],                 'binom_test: error: the number of successes is required' ],
	[ 'x alone',              [6],                $NO_N ],
	[ 'x and an option',      [6, p => 0.5],      $NO_N ],
	[ 'x and two options',    [6, p => 0.5, conf_level => 0.9], $NO_N ],
	[ 'n undef',              [6, undef],         'binom_test: error: n is undef' ],
	[ 'n undef, an option',   [6, undef, p => 0.5], 'binom_test: error: n is undef' ],
	[ 'n a word',             [6, 'ten'],         'binom_test: error: n is not a number' ],
	[ 'n a word, an option',  [6, 'ten', p => 0.5], 'binom_test: error: n is not a number' ],
	[ 'n empty',              [6, ''],            'binom_test: error: n is not a number' ],
	[ 'n a reference',        [6, [10]],          'binom_test: error: n is not a number' ],
	[ 'n a reference, an option', [6, {}, p => 0.5], 'binom_test: error: n is not a number' ],
	[ 'x undef',              [undef, 10],        'binom_test: error: x is undef' ],
	[ 'x a hash reference',   [{}, 10],           'binom_test: error: x is not a number' ],
	[ 'x negative, integer',  [-1, 10],           'binom_test: error: x must be a nonnegative integer' ],
	[ 'x negative, string',   ['-1', 10],         'binom_test: error: x must be a nonnegative integer' ],
	[ 'x negative, tiny',     [-1e-9, 10],        'binom_test: error: x must be a nonnegative integer' ],
	[ 'x off by 2e-7 above',  [6.0000002, 10],    'binom_test: error: x must be a nonnegative integer' ],
	[ 'x off by 2e-7 below',  [5.9999998, 10],    'binom_test: error: x must be a nonnegative integer' ],
	[ 'n zero',               [0, 0],             'binom_test: error: n must be a positive integer >= x' ],
	[ '[0, 0]',               [[0, 0]],           'binom_test: error: n must be a positive integer >= x' ],
	[ 'x one past n',         [11, 10],           'binom_test: error: number of successes cannot exceed trials' ],
	[ 'one-element pair',     [[6]],              'binom_test: error: x as an array ref must hold exactly 2 elements (successes, failures)' ],
	[ 'empty pair',           [[]],               'binom_test: error: x as an array ref must hold exactly 2 elements (successes, failures)' ],
	[ 'failures undef',       [[6, undef]],       'binom_test: error: failures is undef' ],
	[ 'an odd option',        [6, 10, 'p'],       'binom_test: error: odd number of named arguments' ],
	[ 'an odd option, pair',  [[6, 4], 'p'],      'binom_test: error: odd number of named arguments' ],
	[ 'p below 0',            [6, 10, p => -1e-9], 'binom_test: error: p must be between 0 and 1' ],
	[ 'p above 1',            [6, 10, p => 1.001], 'binom_test: error: p must be between 0 and 1' ],
	[ 'p NaN',                [6, 10, p => 'nan'], 'binom_test: error: p must be between 0 and 1' ],
	[ 'conf_level 0',         [6, 10, conf_level => 0], 'binom_test: error: conf_level must be between 0 and 1' ],
	[ 'conf_level 1',         [6, 10, conf_level => 1], 'binom_test: error: conf_level must be between 0 and 1' ],
	[ 'conf_level NaN',       [6, 10, conf_level => 'nan'], 'binom_test: error: conf_level must be between 0 and 1' ],
	[ 'alternative unknown',  [6, 10, alternative => 'two-sided'], "binom_test: error: alternative must be 'two.sided', 'less' or 'greater'" ],
	[ 'alternative undef',    [6, 10, alternative => undef], "binom_test: error: alternative must be 'two.sided', 'less' or 'greater'" ],
	[ 'an unknown option',    [6, 10, prob => 0.5], "binom_test: error: unknown argument 'prob'" ],
);
for my $c (@ERR) {
	my ($name, $args, $msg) = @$c;
	is(error_of(sub { binom_test(@$args) }), $msg, "error: $name");
}

# 6. Counts R's 1e-7 lets through, and the spellings of an integer.
for my $c ([ 6.00000005, 'above by 5e-8' ], [ 5.99999995, 'below by 5e-8' ], [ '6', 'a string' ],
           [ ' 6 ', 'a string with spaces' ], [ '6.0', 'a decimal string' ], [ '0.6e1', 'an exponent' ]) {
	is(binom_test($c->[0], 10)->{'statistic'}, 6, "x = 6 as $c->[1]");
}
is(binom_test('-0', 10)->{'statistic'}, 0, 'x = "-0" is 0');
is(binom_test('0 but true', 10)->{'statistic'}, 0, 'x = "0 but true" is 0');
is(binom_test($_, 10)->{'statistic'}, 0, "x = '$_' is 0") for '1e-8', '0.0';
{
	# the limit is IV_MAX - 1, whatever a count is held as
	my $max = ~0 >> 1; # IV_MAX
	my $lim = "is too large (the limit is " . ($max - 1) . ")";
	is(binom_test([ $max - 2, 1 ])->{'parameter'}, $max - 1, 'successes + failures = IV_MAX - 1');
	for my $c ([ [[ $max - 1, 1 ]], 'successes + failures' ], [ [[ $max, 0 ]], 'successes' ], [ [[ $max + 1, 0 ]], 'successes' ],
	           [ [[ 0, "$max" ]], 'failures' ], [ [ 3, 1e30 ], 'n' ],
	           [ [ 3, $Config{ivsize} < 8 ? '2.147483648e9' : '9.223372036854775808e18' ], 'n' ], # IV_MAX + 1, read as an NV
	           [ [ 3, '1' . '0' x 30 ], 'n' ]) {
		my ($args, $what) = @$c;
		my $shown = ref $args->[0] ? "[@{ $args->[0] }]" : "@$args";
		is(error_of(sub { binom_test(@$args) }), "binom_test: error: $what $lim", "too large: $shown");
	}
}
{
	my $r = binom_test([ 6, 4 ], alternative => 'two.sided', conf_level => 0.75, p => 0.25);
	is(join(',', sort keys %$r), 'alternative,conf_int,conf_level,estimate,method,null_value,p_value,parameter,statistic',
		'the fields of the result');
	is($r->{'method'}, 'Exact binomial test', 'method');
	is($r->{'alternative'}, 'two.sided', 'alternative');
	is($r->{'conf_level'}, 0.75, 'conf_level');
	is($r->{'null_value'}, 0.25, 'null_value');
	is(scalar @{ $r->{'conf_int'} }, 2, 'conf_int has two ends');
}

unless ($INC{'Devel/Cover.pm'}) {
	tie my $n, 'Tied', 10;
	tie my $pair, 'Tied', [ 6, 4 ];
	my @e = (0, 4);
	tie $e[0], 'Tied', 6;
	no_leaks_ok { binom_test(6, $n) } 'no leaks: a tied n';
	no_leaks_ok { binom_test($pair) } 'no leaks: a tied pair';
	no_leaks_ok { binom_test(\@e) } 'no leaks: a tied element';
	no_leaks_ok { eval { binom_test(\@e, p => 2) } } 'no leaks: a croak after a tied element';
	no_leaks_ok { eval { binom_test(6, undef) } } 'no leaks: an undef n';
}
done_testing();
