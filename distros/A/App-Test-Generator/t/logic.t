#!/usr/bin/env perl

use strict;
use warnings;

# ======================================================================
# t/logic.t - the boolean expressions, invariants and premises of the
# codebase, proved by exhausting their truth tables.
#
# Premises (from the POD and the Z specifications):
#
#   Provenance       documented(s) => valid(s);  checks_types(s) => valid(s)
#                    not (documented(s) and checks_types(s))
#   SideEffect       ext = globals or io or exec
#                    pure          <=> not self and not ext
#                    self_mutating <=> self and not ext
#                    impure        <=> ext
#   Mock             planned <=> calls_external or performs_io
#   Isolation        pure => shared_fixture;  dependency key kept <=> true
#   Fixture          shared <=> isolation fixture is shared_fixture
#   Sampling band    v -> max + 1 <=> ceiling, max and v defined and
#                    ceiling < v <= max
#   Confidence       low < 20 <= medium < 40 <= high, exactly one level
#   Skip markers     BEGIN and END alternate, starting with BEGIN and
#                    ending with END; anything else croaks
#   Numeric feedback the constraints for x > L and x <= L are complements
#   Fuzzer (Z)       interesting <= #corpus; total' = total + iterations;
#                    #corpus' - #corpus - 5 = interesting' - interesting;
#                    corpus and bugs only grow; covered only grows
# ======================================================================

use Test::Most;
use Readonly;
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);

use App::Test::Generator::Analyzer::SideEffect;
use App::Test::Generator::CoverageGuidedFuzzer;
use App::Test::Generator::Model::Method;
use App::Test::Generator::Mutation::Feedback;
use App::Test::Generator::Mutator;
use App::Test::Generator::Planner::Fixture;
use App::Test::Generator::Planner::Isolation;
use App::Test::Generator::Planner::Mock;
use App::Test::Generator::Provenance qw(
	sources documented_sources type_checks_source
	source_is_valid source_is_documented source_checks_types
);

Readonly my $CGF => 'App::Test::Generator::CoverageGuidedFuzzer';

Readonly my %config => (
	pure            => 'pure',
	self_mutating   => 'self_mutating',
	impure          => 'impure',
	mock_system     => 'mock_system',
	capture_io      => 'capture_io',
	shared_fixture  => 'shared_fixture',
	fresh_object    => 'fresh_object',
	isolated_block  => 'isolated_block',
	fixture_shared  => 'shared',
	fixture_new     => 'new_per_test',
	medium_at       => 20,	# POD: "medium if at least 20 but below 40"
	high_at         => 40,
	score_limit     => 60,
	seed_entries    => 5,	# run() adds this many seed inputs (POD)
	iterations      => 25,
	runs            => 3,
	seed            => 4242,
	band_ceiling    => 10,
	band_max        => 100,
	feedback_module => 'Logic::Feedback',
	feedback_file   => 'lib/Logic/Feedback.pm',
	skip_max_tokens => 4,
);

# One body fragment per SideEffect flag; each sets that flag and no other
Readonly my %EFFECT_CODE => (
	mutates_self    => '$self->{count} = 1;',
	mutates_globals => '$ENV{LOGIC_TEST} = 1;',
	performs_io     => 'print STDERR 1;',
	calls_external  => 'system(1);',
);
Readonly my @EFFECTS => sort keys %EFFECT_CODE;

# Every documented marker, plus values that are no marker at all
Readonly my @NOT_SOURCES => (undef, '', 'POD', 'Validator', ' pod', "pod\n", 'none', [], { pod => 1 }, \'pod');

# Every assignment of true/false to the given names
sub _truth_table {
	my (@names) = @_;
	my @rows;
	for my $bits (0 .. (2 ** @names) - 1) {
		push @rows, { map { ($names[$_] => ($bits >> $_) & 1) } 0 .. $#names };
	}
	return @rows;
}

sub _row_label {
	my ($row) = @_;
	return join(',', map { "$_=$row->{$_}" } sort keys %{$row});
}

sub _show {
	my ($value) = @_;
	return 'undef' unless defined $value;
	return ref($value) . ' ref' if ref $value;
	(my $shown = $value) =~ s/\n/\\n/g;
	return "'$shown'";
}

sub _write {
	my ($path, $content) = @_;
	open(my $fh, '>:raw', $path) or die "Cannot write $path: $!";
	print {$fh} $content;
	close($fh) or die "Cannot write $path: $!";
	return $path;
}

sub _fuzzer {
	my (%args) = @_;
	local $SIG{__WARN__} = sub { };	# the one-off Devel::Cover warning
	return $CGF->new(
		schema     => { input => { type => 'string', max => 8 } },
		target_sub => sub { die "odd\n" if length($_[0] // '') % 2; 1 },
		iterations => $config{iterations},
		seed       => $config{seed},
		%args,
	);
}

# ------------------------------------------------------------------
# Provenance: the documented and type-checking markers are both valid,
# and no marker is both.
# ------------------------------------------------------------------

subtest 'Provenance: documented(s) => valid(s), checks_types(s) => valid(s), never both' => sub {
	for my $s (sources(), @NOT_SOURCES) {
		my ($valid, $doc, $checks) = (source_is_valid($s), source_is_documented($s), source_checks_types($s));
		my $label = _show($s);

		# Each predicate is two-valued: 1 or 0, never undef or a count above 1
		ok((grep { defined($_) && ($_ eq '0' || $_ eq '1') } $valid, $doc, $checks) == 3, "$label: every answer is 0 or 1");

		# Major premise: documentation is a kind of valid marker
		ok(!$doc || $valid, "$label: documented => valid");
		ok(!$checks || $valid, "$label: checks types => valid");

		# Contradiction: a marker cannot be documentation and a check at once;
		# by De Morgan, not(doc and checks) == (not doc) or (not checks)
		ok(!($doc && $checks), "$label: not both documented and type-checking");
		is(!($doc && $checks), (!$doc || !$checks), "$label: De Morgan holds for the pair");
	}
};

subtest 'Provenance: the valid markers are partitioned into documented, checking and neither' => sub {
	my %class;
	for my $s (sources()) {
		my @kinds = grep { $_->[1] } ([ documented => source_is_documented($s) ], [ checks => source_checks_types($s) ]);
		push @{ $class{ @kinds ? $kinds[0][0] : 'neither' } }, $s;
		ok(@kinds <= 1, "'$s' is in exactly one class");
	}
	is_deeply([ sort @{ $class{documented} } ], [ sort(documented_sources()) ], 'documented is exactly documented_sources()');
	is_deeply($class{checks}, [ type_checks_source() ], 'checks_types is true for type_checks_source() alone');
	is(scalar(map { @{$_} } values %class), scalar(sources()), 'every marker is classified, none twice');

	# Syllogism: every documented marker is valid; every valid marker is in
	# sources(); so every documented marker is in sources()
	my %all = map { $_ => 1 } sources();
	ok((!grep { !$all{$_} } documented_sources(), type_checks_source()), 'documented_sources() and type_checks_source() are subsets of sources()');
};

# ------------------------------------------------------------------
# Analyzer::SideEffect: purity_level over all 16 combinations
# ------------------------------------------------------------------

subtest 'SideEffect: every effect fragment sets its own flag and no other' => sub {
	my $an = App::Test::Generator::Analyzer::SideEffect->new();
	for my $effect (@EFFECTS) {
		my $r = $an->analyze({ body => $EFFECT_CODE{$effect} });
		is_deeply({ map { ($_ => $r->{$_}) } @EFFECTS }, { map { ($_ => ($_ eq $effect ? 1 : 0)) } @EFFECTS }, "only $effect");
	}
};

subtest 'SideEffect: pure <=> not self and not ext; self_mutating <=> self and not ext; impure <=> ext' => sub {
	my $an = App::Test::Generator::Analyzer::SideEffect->new();
	for my $row (_truth_table(@EFFECTS)) {
		my $body = join("\n", map { $EFFECT_CODE{$_} } grep { $row->{$_} } @EFFECTS);
		my $r = $an->analyze({ body => $body });
		my $label = _row_label($row);

		is_deeply({ map { ($_ => $r->{$_}) } @EFFECTS }, $row, "$label: the flags are as written");

		my $self = $row->{mutates_self};
		my $ext  = $row->{mutates_globals} || $row->{performs_io} || $row->{calls_external};
		my $expect = (!$self && !$ext) ? $config{pure} : ($self && !$ext) ? $config{self_mutating} : $config{impure};
		is($r->{purity_level}, $expect, "$label: $expect");

		# De Morgan: pure <=> not(self or ext) <=> (not self) and (not ext)
		is($r->{purity_level} eq $config{pure}, !($self || $ext), "$label: pure <=> not(self or ext)");
		is(!($self || $ext), (!$self && !$ext), "$label: De Morgan holds for purity");
	}
};

# ------------------------------------------------------------------
# Planner::Mock and Planner::Isolation
# ------------------------------------------------------------------

subtest 'Mock: planned <=> calls_external or performs_io, with both kept when both hold' => sub {
	my $mock = App::Test::Generator::Planner::Mock->new();
	for my $row (_truth_table(qw(calls_external performs_io))) {
		my $plan = $mock->plan({ m => { _analysis => { side_effects => { %{$row} } } } });
		my ($ext, $io) = @{$row}{qw(calls_external performs_io)};
		my $label = _row_label($row);

		my $expect = ($ext && $io) ? [ $config{mock_system}, $config{capture_io} ]
			: $ext ? $config{mock_system}
			: $io  ? $config{capture_io}
			: undef;
		is_deeply($plan->{m}, $expect, "$label: " . (defined $expect ? 'planned' : 'not planned'));

		# De Morgan: absent <=> not(ext or io) <=> not ext and not io
		is(!exists $plan->{m}, (!$ext && !$io), "$label: absent <=> not ext and not io");
	}
	throws_ok { $mock->plan([]) } qr/^schema must be a hashref/, 'a schema that is not a hash is refused at once';
};

subtest 'Isolation: a dependency is recorded <=> it is true, independently of the others' => sub {
	my $iso = App::Test::Generator::Planner::Isolation->new();
	my %value = (env => { HOME => 1 }, filesystem => { '/tmp' => 1 }, time => 1, network => 1);
	for my $row (_truth_table(qw(env filesystem network time))) {
		my %deps = map { ($_ => ($row->{$_} ? $value{$_} : 0)) } keys %{$row};
		my $plan = $iso->plan({ m => { _analysis => { dependencies => \%deps } } }, { m => {} })->{m};
		for my $key (sort keys %{$row}) {
			is(exists($plan->{$key}) ? 1 : 0, $row->{$key}, _row_label($row) . ": $key recorded <=> true");
		}
	}
	throws_ok { $iso->plan({}, undef) } qr/^strategy must be a hashref/, 'a missing strategy is refused at once';
	throws_ok { $iso->plan([], {}) } qr/^schema must be a hashref/, 'a schema that is not a hash is refused at once';
};

subtest 'Syllogism: pure => shared_fixture; shared_fixture => one shared object; so pure => one shared object' => sub {
	my $an  = App::Test::Generator::Analyzer::SideEffect->new();
	my $iso = App::Test::Generator::Planner::Isolation->new();
	my $fix = App::Test::Generator::Planner::Fixture->new();
	my %bodies = (none => '', map { ($_ => $EFFECT_CODE{$_}) } @EFFECTS);

	for my $name (sort keys %bodies) {
		my $effects = $an->analyze({ body => $bodies{$name} });
		my $isolation = $iso->plan({ m => { _analysis => { side_effects => $effects } } }, { m => {} });
		my $mode = $fix->plan({}, $isolation)->{m}{mode};
		my $pure = $effects->{purity_level} eq $config{pure};

		# Minor premise and conclusion, each read off the real objects
		is($isolation->{m}{fixture} eq $config{shared_fixture}, $pure, "$name: shared_fixture <=> pure");
		is($mode eq $config{fixture_shared}, $pure, "$name: one shared object <=> pure");
	}

	# The third case: an unknown purity is the most defensive choice
	my $unknown = $iso->plan({ m => { _analysis => { side_effects => { purity_level => 'unheard of' } } } }, { m => {} });
	is($unknown->{m}{fixture}, $config{isolated_block}, 'an unknown purity gets an isolated block');
	throws_ok { $fix->plan({}, 'not a hash') } qr/^isolation must be a hashref/, 'Fixture refuses an isolation that is not a hash';
};

# ------------------------------------------------------------------
# CoverageGuidedFuzzer::_outside_sampling_band
# ------------------------------------------------------------------

subtest 'Sampling band: v -> max + 1 <=> ceiling, max, v defined and ceiling < v <= max' => sub {
	my $f = _fuzzer();
	my ($c, $m) = @config{qw(band_ceiling band_max)};
	for my $ceiling (undef, $c) {
		for my $max (undef, $m) {
			for my $v (undef, $c - 1, $c, $c + 1, $m, $m + 1) {
				my $spec = { (defined $ceiling ? (sample_max => $ceiling) : ()), (defined $max ? (max => $max) : ()) };
				my $got = $f->_outside_sampling_band($v, $spec);
				my $label = join(' ', map { _show($_) } $ceiling, $max, $v);

				my $moved = defined($ceiling) && defined($max) && defined($v) && ($v > $ceiling) && ($v <= $max);
				# De Morgan: kept <=> any premise fails
				my $kept = !defined($ceiling) || !defined($max) || !defined($v) || ($v <= $ceiling) || ($v > $max);
				is(!$moved, !!$kept, "ceiling/max/v = $label: De Morgan holds");

				if($moved) {
					is($got, $max + 1, "ceiling/max/v = $label: moved to max + 1");
				} else {
					is($got, $v, "ceiling/max/v = $label: unchanged");
				}

				# Invariant: nothing comes back inside the band
				ok(!(defined($got) && defined($ceiling) && defined($max) && $got > $ceiling && $got <= $max),
					"ceiling/max/v = $label: the result is outside (ceiling, max]");
			}
		}
	}
	is($f->_outside_sampling_band(50, [ 10, 100 ]), 50, 'a spec that is not a hash is no band');
};

# ------------------------------------------------------------------
# Model::Method::resolve_confidence
# ------------------------------------------------------------------

subtest 'Confidence: exactly one level, monotonic in the score, with the documented edges' => sub {
	my %rank = (low => 0, medium => 1, high => 2);
	my $previous = -1;
	for my $score (0 .. $config{score_limit}) {
		my $m = App::Test::Generator::Model::Method->new(name => 'm', source => '');
		$m->add_evidence(category => 'return', signal => 'returns_self', weight => $score);
		my $level = $m->resolve_confidence()->{level};

		my @holds = grep { $_ } ($score < $config{medium_at}, ($score >= $config{medium_at} && $score < $config{high_at}), $score >= $config{high_at});
		is(scalar(@holds), 1, "score $score: the three ranges are exclusive and exhaustive");

		my $expect = $score >= $config{high_at} ? 'high' : $score >= $config{medium_at} ? 'medium' : 'low';
		is($level, $expect, "score $score: $expect");
		cmp_ok($rank{$level}, '>=', $previous, "score $score: never lower than for a lower score");
		$previous = $rank{$level};
	}
	throws_ok { App::Test::Generator::Model::Method->new(name => 'm', source => '')->add_evidence(category => 'neither', signal => 'returns_self') }
		qr/^Invalid evidence category 'neither'/, 'evidence in no category is refused at once';
};

# ------------------------------------------------------------------
# Mutator: MUTANT_SKIP_BEGIN / MUTANT_SKIP_END
# ------------------------------------------------------------------

# What the documented rules say about a sequence of markers: undef when it
# is accepted, otherwise the message and the 1-based marker it fails at
sub _skip_verdict {
	my (@tokens) = @_;
	my ($inside, $start) = (0, 0);
	for my $i (0 .. $#tokens) {
		if($tokens[$i] eq 'B') {
			return [ 'BEGIN at line %d with no prior MUTANT_SKIP_END', $i ] if $inside;
			($inside, $start) = (1, $i);
		} else {
			return [ 'END at line %d with no matching MUTANT_SKIP_BEGIN', $i ] unless $inside;
			$inside = 0;
		}
	}
	return $inside ? [ 'BEGIN at line %d has no matching MUTANT_SKIP_END', $start ] : undef;
}

subtest 'Skip markers: accepted <=> BEGIN and END alternate, starting with BEGIN and ending with END' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my @sequences = ([]);
	for my $len (1 .. $config{skip_max_tokens}) {
		push @sequences, map { my $n = $_; [ map { ($n >> $_) & 1 ? 'E' : 'B' } 0 .. $len - 1 ] } 0 .. (2 ** $len) - 1;
	}

	for my $tokens (@sequences) {
		# Line 1 is the package; each marker is followed by a line with a
		# comparison, so there is something to mutate inside and outside
		my @lines = ('package Logic::Skip;');
		my %marker_line;
		for my $i (0 .. $#{$tokens}) {
			push @lines, $tokens->[$i] eq 'B' ? '## MUTANT_SKIP_BEGIN' : '## MUTANT_SKIP_END';
			$marker_line{$i} = scalar @lines;
			push @lines, "sub f$i { return \$_[0] > $i }";
		}
		push @lines, 'sub last_one { return $_[0] > 9 }', '1;';
		my $file = _write(File::Spec->catfile($dir, 'Skip.pm'), join("\n", @lines) . "\n");

		my $label = '<' . join(' ', @{$tokens}) . '>';
		my $verdict = _skip_verdict(@{$tokens});
		my $mutator = App::Test::Generator::Mutator->new(file => $file);

		if($verdict) {
			# Contradiction: a broken pairing must stop generation at once
			my $message = sprintf($verdict->[0], $marker_line{ $verdict->[1] });
			throws_ok { $mutator->generate_mutants() } qr/^\Q$file\E: MUTANT_SKIP_\Q$message\E/, "$label is refused: $message";
			next;
		}

		my $mutants = $mutator->generate_mutants();
		my %skip = %{ $mutator->{skip_lines} };

		# The lines from each BEGIN to its END, both included, and no others
		my %expect;
		for(my $i = 0; $i < @{$tokens}; $i += 2) {
			$expect{$_} = 1 for $marker_line{$i} .. $marker_line{ $i + 1 };
		}
		is_deeply(\%skip, \%expect, "$label: skip_lines is every line from BEGIN to END");
		ok(!(grep { $skip{ $_->line } } @{$mutants}), "$label: no mutant is on a skipped line");
		ok((grep { !$skip{ $_->line } } @{$mutants}), "$label: lines outside the blocks are still mutated");
	}
};

# ------------------------------------------------------------------
# Mutation::Feedback: the boundary constraints of complementary
# comparisons are complements
# ------------------------------------------------------------------

sub _constraints_for {
	my (@comparisons) = @_;
	my $root = tempdir(CLEANUP => 1);
	my ($dir) = $config{feedback_file} =~ m{^(.*)/};
	make_path(File::Spec->catdir($root, split m{/}, $dir));
	_write(File::Spec->catfile($root, split m{/}, $config{feedback_file}),
		"package $config{feedback_module};\n" . join('', map { "x() if \$n $_;\n" } @comparisons) . "1;\n");

	my $line = 1;
	my @survived = map {
		$line++;
		my ($op) = /^(\S+)/;
		{ id => "NUM_BOUNDARY_${line}_1_x", file => $config{feedback_file}, line => $line, description => "Numeric boundary flip $op to x" }
	} @comparisons;
	my $proposals = App::Test::Generator::Mutation::Feedback->new(
		mutation_results => { survived => \@survived }, source_root => $root,
	)->proposals();
	return map { $_->{constraint} } @{$proposals};
}

sub _admits {
	my ($constraint, $v) = @_;
	return (!defined($constraint->{min}) || $v >= $constraint->{min})
		&& (!defined($constraint->{max}) || $v <= $constraint->{max});
}

subtest 'Feedback: x > L and x <= L, x < L and x >= L give complementary constraints' => sub {
	for my $literal (-1, 0, 7) {
		my ($gt, $le, $lt, $ge) = _constraints_for("> $literal", "<= $literal", "< $literal", ">= $literal");
		for my $v ($literal - 2 .. $literal + 2) {
			# Each constraint admits v exactly when its comparison is true
			is(_admits($gt, $v) ? 1 : 0, ($v > $literal) ? 1 : 0, "L=$literal v=$v: > admits <=> v > L");
			is(_admits($ge, $v) ? 1 : 0, ($v >= $literal) ? 1 : 0, "L=$literal v=$v: >= admits <=> v >= L");

			# Excluded middle: of two complementary comparisons, exactly one holds
			ok((_admits($gt, $v) xor _admits($le, $v)), "L=$literal v=$v: exactly one of > and <=");
			ok((_admits($lt, $v) xor _admits($ge, $v)), "L=$literal v=$v: exactly one of < and >=");
		}
	}
};

# ------------------------------------------------------------------
# CoverageGuidedFuzzer: the schema invariants of the Z specification
# ------------------------------------------------------------------

subtest 'Fuzzer invariants: true before, between and after runs' => sub {
	my $f = _fuzzer();
	my $holds = sub {
		my ($when) = @_;
		my $covered = $f->{covered} // {};
		ok((!grep { !$covered->{$_} } map { keys %{ $_->{coverage} } } @{ $f->corpus }), "$when: every entry's coverage is in covered");
		cmp_ok($f->{stats}{interesting} // 0, '<=', scalar @{ $f->corpus }, "$when: interesting <= #corpus");
	};
	$holds->('after new');

	my ($total, $interesting) = (0, 0);
	for my $run (1 .. $config{runs}) {
		my @corpus = @{ $f->corpus };
		my @bugs = @{ $f->bugs };
		my %covered = %{ $f->{covered} // {} };

		my $report = $f->run();
		$holds->("after run $run");

		is($report->{total_iterations}, $total + $config{iterations}, "run $run: total' = total + iterations");
		is(scalar(@{ $f->corpus }) - @corpus - $config{seed_entries}, $report->{interesting_inputs} - $interesting,
			"run $run: #corpus' - #corpus - 5 = interesting' - interesting");
		ok((!grep { $f->corpus->[$_] != $corpus[$_] } 0 .. $#corpus), "run $run: corpus is a prefix of corpus'");
		ok((!grep { $f->bugs->[$_] != $bugs[$_] } 0 .. $#bugs), "run $run: bugs is a prefix of bugs'");
		ok((!grep { !$f->{covered}{$_} } keys %covered), "run $run: covered is a subset of covered'");
		is($report->{bugs_found}, scalar @{ $f->bugs }, "run $run: bugs_found = #bugs'");
		($total, $interesting) = @{$report}{qw(total_iterations interesting_inputs)};
	}
	ok(scalar @{ $f->bugs }, 'the target found bugs, so the bug invariants were not vacuous');

	# MinimizeCorpus post-conditions, read off the Z schema
	my $fp = \&App::Test::Generator::CoverageGuidedFuzzer::_fingerprint;
	my $union = sub { my %u = map { %{ $_->{coverage} } } @{ $_[0] }; return [ sort keys %u ] };
	my @corpus = @{ $f->corpus };
	my @bugs = @{ $f->bugs };
	my @without = grep { !%{ $_->{coverage} } } @corpus;
	my @state = (scalar(@bugs), $f->{stats}{total}, $f->{stats}{interesting});

	my $first = $f->minimize_corpus();
	$holds->('after minimize_corpus');
	my %kept = map { ($fp->($_->{input}) => 1) } @{ $f->corpus };
	is($first->{before}, scalar(@corpus), 'minimize: before = #corpus');
	is($first->{after}, scalar(@{ $f->corpus }), "minimize: after = #corpus'");
	is_deeply($union->($f->corpus), $union->(\@corpus), "minimize: corpus' covers the same branches");
	ok((!grep { !$kept{ $fp->($_->{input}) } } @without), "minimize: every entry without coverage is kept (by fingerprint)");
	ok((!grep { !$kept{ $fp->($_->{input}) } } @bugs), "minimize: every bug input is kept (by fingerprint)");
	is_deeply([ scalar(@{ $f->bugs }), $f->{stats}{total}, $f->{stats}{interesting} ], \@state, "minimize: bugs, total and interesting are unchanged");
	isnt($f->corpus, \@corpus, "minimize: corpus' is a new list");

	# Derived bound: corpus' is drawn from corpus and bugs, so it can grow
	# only by the bug inputs that were not in the corpus
	my %in_corpus = map { ($fp->($_->{input}) => 1) } @corpus;
	my $outside = grep { !$in_corpus{ $fp->($_->{input}) } } @bugs;
	cmp_ok($first->{after}, '<=', $first->{before} + $outside, 'minimize: after <= before + bug inputs not in the corpus');

	my $second = $f->minimize_corpus();
	is($second->{before}, $second->{after}, 'minimize twice: the second call changes nothing');
};

subtest 'Fuzzer precondition: schema and target_sub must both be true' => sub {
	for my $row (_truth_table(qw(schema target_sub))) {
		my %args = (schema => ($row->{schema} ? {} : 0), target_sub => ($row->{target_sub} ? sub { 1 } : 0));
		my $label = _row_label($row);
		if($row->{schema} && $row->{target_sub}) {
			local $SIG{__WARN__} = sub { };
			isa_ok($CGF->new(%args), $CGF, "$label: accepted");
		} else {
			# Contradiction: the first false premise is named
			my $missing = $row->{schema} ? 'target_sub' : 'schema';
			throws_ok { $CGF->new(%args) } qr/^\Q$missing\E required/, "$label: refused with '$missing required'";
		}
	}
};

done_testing();
