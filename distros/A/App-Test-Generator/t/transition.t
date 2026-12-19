#!/usr/bin/env perl

# State transition tests: every state and edge of the =head1 STATE DIAGRAM
# in the POD of Mutator, CoverageGuidedFuzzer, SchemaExtractor,
# PodExampleExtractor, BenchmarkGenerator and Generator::generate.
#
# Each subtest is one edge, named "State: FROM -> Trigger: CALL -> State: TO",
# and checks both the state reached and the action the diagram gives the
# edge.  The state of an object is read from what the diagram says defines
# it (the corpus, the workspace, whether the file was read).
#
# A discrepancy between a diagram and the code is marked
# "# TODO: FSM Discrepancy - ..." and asserted as the code behaves.  The
# two found on 2026-12-18 (load_corpus of an empty file, minimize_corpus
# growing the corpus) were fixed in the CoverageGuidedFuzzer diagram.

use strict;
use warnings;

use Test::Most;
use Test::Returns;
use Capture::Tiny qw(capture capture_stdout);
use Cwd qw(getcwd);
use Encode ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use Readonly;
use Scalar::Util qw(refaddr weaken);
use Test::Mockingbird ();
use Test::Mockingbird::TimeTravel ();
use YAML::XS ();

BEGIN {
	use_ok('App::Test::Generator');
	use_ok('App::Test::Generator::BenchmarkGenerator');
	use_ok('App::Test::Generator::CoverageGuidedFuzzer');
	use_ok('App::Test::Generator::Mutator');
	use_ok('App::Test::Generator::PodExampleExtractor');
	use_ok('App::Test::Generator::SchemaExtractor');
}

Readonly my $CGF => 'App::Test::Generator::CoverageGuidedFuzzer';
Readonly my $MUT => 'App::Test::Generator::Mutator';
Readonly my $SE  => 'App::Test::Generator::SchemaExtractor';
Readonly my $PEE => 'App::Test::Generator::PodExampleExtractor';
Readonly my $BG  => 'App::Test::Generator::BenchmarkGenerator';

Readonly my %config => (
	seed           => 4242,
	iterations     => 10,
	seed_entries   => 5,
	timeout        => 3,
	frozen_at      => '2026-01-01T00:00:00Z',
	past_deadline  => 1,
	rand_draws     => 3,
	corpus_name    => 'corpus.json',
	module_file    => 'lib/Foo.pm',
	module_source  => "package Foo;\nsub f { return \$_[0] > 1 }\n1;\n",
	passing_test   => "use Test::Most;\nok(1);\ndone_testing();\n",
	failing_test   => "use Test::Most;\nok(0);\ndone_testing();\n",
	skip_unclosed  => "package Foo;\n## MUTANT_SKIP_BEGIN\nsub f { return \$_[0] > 1 }\n1;\n",
	workspace_err  => qr/^Workspace not prepared/,
	fd_dir         => '/proc/self/fd',
);

# ------------------------------------------------------------------
# Helpers
# ------------------------------------------------------------------

sub _spew {
	my ($path, $text) = @_;
	open(my $fh, '>:raw', $path) or die "Cannot write $path: $!";
	print {$fh} $text;
	close($fh) or die "Cannot write $path: $!";
	return $path;
}

sub _slurp {
	my ($path) = @_;
	open(my $fh, '<:raw', $path) or die "Cannot read $path: $!";
	local $/;
	my $text = <$fh>;
	close($fh);
	return $text;
}

sub _fd_count {
	return unless -d $config{fd_dir};
	opendir(my $dh, $config{fd_dir}) or return;
	my $n = grep { !/^\./ } readdir($dh);
	closedir($dh);
	return $n;
}

sub _listing {
	my ($dir) = @_;
	opendir(my $dh, $dir) or die "Cannot list $dir: $!";
	my @names = sort grep { !/^\.\.?\z/ } readdir($dh);
	closedir($dh);
	return \@names;
}

# Runs $code in $dir and always comes back
sub _in_dir {
	my ($dir, $code) = @_;
	my $cwd = getcwd();
	chdir($dir) or die "chdir $dir: $!";
	my $ok = eval { $code->(); 1 };
	my $err = $@;
	chdir($cwd) or die "chdir $cwd: $!";
	die $err unless $ok;
	return;
}

# A project with lib/Foo.pm and one test, as Mutator expects
sub _project {
	my (%args) = @_;
	my $root = tempdir(CLEANUP => 1);
	make_path(File::Spec->catdir($root, 'lib'), File::Spec->catdir($root, 't'));
	_spew(File::Spec->catfile($root, split m{/}, $config{module_file}), $args{source} // $config{module_source});
	_spew(File::Spec->catfile($root, 't', 'basic.t'), $args{test} // $config{passing_test});
	return $root;
}

# The diagram's state of a Mutator, read from what defines it
sub _mutator_state {
	my ($m) = @_;
	return 'CONSTRUCTED' unless defined $m->{_workspace};
	my $copy = File::Spec->catfile($m->{_workspace}, $m->{_lib_basename}, $m->{_relative});
	return _slurp($copy) eq _slurp($m->{file}) ? 'WORKSPACE CLEAN' : 'WORKSPACE MUTATED';
}

sub _fuzzer {
	my (%over) = @_;
	local $SIG{__WARN__} = sub { };	# the one-off "Devel::Cover not available"
	return $CGF->new(
		schema     => { input => { type => 'string' } },
		target_sub => sub { 1 },
		iterations => $config{iterations},
		seed       => $config{seed},
		%over,
	);
}

# The diagram's state of a fuzzer: EMPTY, or GROWING/MINIMIZED, which the
# corpus alone cannot tell apart; the caller knows which edge it took
sub _corpus_inputs {
	my ($f) = @_;
	return [ map { $_->{input} } @{ $f->corpus } ];
}

sub _pod_module {
	my ($dir) = @_;
	return _spew(File::Spec->catfile($dir, 'Ex.pm'), <<'END_PM');
package Ex;

=head1 SYNOPSIS

    my $x = Ex::double(2);

=cut

sub double { return $_[0] * 2 }

1;
END_PM
}

sub _schema_module {
	my ($dir, $package) = @_;
	$package //= 'Sx';
	return _spew(File::Spec->catfile($dir, 'Sx.pm'), <<"END_PM");
package $package;

=head2 double

=head3 API SPECIFICATION

=head4 input

    { n => { type => 'integer' } }

=cut

sub double { my (\$class, %args) = \@_; return \$args{n} * 2 }

1;
END_PM
}

# ==================================================================
# Mutator
#   NO OBJECT -> CONSTRUCTED -> WORKSPACE CLEAN <-> WORKSPACE MUTATED
# ==================================================================

subtest 'State: NO OBJECT -> Trigger: new(file => undef | missing) -> State: NO OBJECT (croak)' => sub {
	throws_ok { $MUT->new() } qr/file required/, 'new() without a file croaks';
	throws_ok { $MUT->new(file => File::Spec->catfile(tempdir(CLEANUP => 1), 'None.pm')) } qr/./, 'new() with a missing file croaks';
};

subtest 'State: NO OBJECT -> Trigger: new(file => existing) -> State: CONSTRUCTED' => sub {
	_in_dir(_project(), sub {
		my $m = $MUT->new(file => $config{module_file}, mutation_level => 'fast');
		isa_ok($m, $MUT);
		is(_mutator_state($m), 'CONSTRUCTED', 'no workspace yet');
		is_deeply([ @{$m}{qw(file lib_dir mutation_level)} ], [ $config{module_file}, 'lib', 'fast' ], 'action: file, lib_dir and mutation_level stored');
		is(scalar @{ $m->{mutations} }, 4, 'action: the four mutation strategies are built');
	});
};

subtest 'State: CONSTRUCTED -> Trigger: generate_mutants / run_tests / apply_mutant -> State: CONSTRUCTED' => sub {
	my $root = _project();
	_in_dir($root, sub {
		my $m = $MUT->new(file => $config{module_file});
		my $mutants = $m->generate_mutants();
		ok(scalar @{$mutants}, 'generate_mutants: returns the mutants');
		ok(ref($m->{skip_lines}) eq 'HASH', 'generate_mutants: action: skip_lines set');
		is(_mutator_state($m), 'CONSTRUCTED', 'generate_mutants: state stays the same');

		my $result;
		capture { $result = $m->run_tests() };
		returns_ok($result, { type => 'string' }, 'run_tests: returns a scalar');
		is($result, 1, "run_tests: returns 1 when 'prove -l t' passes");
		is(_mutator_state($m), 'CONSTRUCTED', 'run_tests: state stays the same');

		throws_ok { $m->apply_mutant($mutants->[0]) } $config{workspace_err}, "apply_mutant: action: croak 'Workspace not prepared'";
		is(_mutator_state($m), 'CONSTRUCTED', 'apply_mutant: the croak leaves the state as it was');
	});
	_in_dir(_project(test => $config{failing_test}), sub {
		my $result;
		capture { $result = $MUT->new(file => $config{module_file})->run_tests() };
		is($result, '', "run_tests: returns '' when the tests fail");
	});
};

subtest 'State: CONSTRUCTED -> Trigger: prepare_workspace -> State: WORKSPACE CLEAN' => sub {
	_in_dir(_project(), sub {
		my $m = $MUT->new(file => $config{module_file});
		my $ws = $m->prepare_workspace();
		ok(-d $ws, 'action: a temporary directory is made');
		is($m->{_workspace}, $ws, 'action: the workspace path is remembered');
		is($m->{_relative}, 'Foo.pm', 'action: the relative file path is remembered');
		is(_mutator_state($m), 'WORKSPACE CLEAN', 'the copy is the same as the original');
	});
};

subtest 'State: WORKSPACE CLEAN -> Trigger: generate_mutants / run_tests / prepare_workspace -> State: WORKSPACE CLEAN' => sub {
	_in_dir(_project(), sub {
		my $m = $MUT->new(file => $config{module_file});
		my $first = $m->prepare_workspace();
		$m->generate_mutants();
		is(_mutator_state($m), 'WORKSPACE CLEAN', 'generate_mutants: state stays the same');
		capture { $m->run_tests() };
		is(_mutator_state($m), 'WORKSPACE CLEAN', 'run_tests: state stays the same');
		my $second = $m->prepare_workspace();
		isnt($second, $first, 'prepare_workspace: action: a new directory');
		is(_mutator_state($m), 'WORKSPACE CLEAN', 'prepare_workspace: a new clean copy');
	});
};

subtest 'State: WORKSPACE CLEAN -> Trigger: apply_mutant(m) -> State: WORKSPACE MUTATED' => sub {
	_in_dir(_project(), sub {
		my $m = $MUT->new(file => $config{module_file});
		my ($mutant) = @{ $m->generate_mutants() };
		$m->prepare_workspace();
		is_deeply([ $m->apply_mutant($mutant) ], [], 'apply_mutant returns nothing');
		is(_mutator_state($m), 'WORKSPACE MUTATED', 'action: the workspace copy is rewritten with one mutation');
		is(_slurp($config{module_file}), $config{module_source}, 'the real project file is not changed');
	});
};

subtest 'State: WORKSPACE MUTATED -> Trigger: apply_mutant(m2) / generate_mutants / run_tests -> State: WORKSPACE MUTATED' => sub {
	_in_dir(_project(), sub {
		my $m = $MUT->new(file => $config{module_file});
		my ($m1, $m2) = @{ $m->generate_mutants() };
		my $ws = $m->prepare_workspace();
		$m->apply_mutant($m1);
		my $copy = File::Spec->catfile($ws, 'lib', 'Foo.pm');
		my $once = _slurp($copy);
		$m->apply_mutant($m2);
		is(_mutator_state($m), 'WORKSPACE MUTATED', 'apply_mutant(m2): still mutated');
		isnt(_slurp($copy), $once, 'apply_mutant(m2): action: a second mutation is added on top of the first');
		my $twice = _slurp($copy);
		$m->generate_mutants();
		capture { $m->run_tests() };
		is(_slurp($copy), $twice, 'generate_mutants, run_tests: the copy is unchanged');
		is(_mutator_state($m), 'WORKSPACE MUTATED', 'generate_mutants, run_tests: state stays the same');
		is(_slurp($config{module_file}), $config{module_source}, 'the real project file is not changed');
	});
};

subtest 'State: WORKSPACE MUTATED -> Trigger: prepare_workspace -> State: WORKSPACE CLEAN' => sub {
	_in_dir(_project(), sub {
		my $m = $MUT->new(file => $config{module_file});
		my ($mutant) = @{ $m->generate_mutants() };
		my $old = $m->prepare_workspace();
		$m->apply_mutant($mutant);
		my $new = $m->prepare_workspace();
		isnt($new, $old, 'action: a new directory');
		is(_mutator_state($m), 'WORKSPACE CLEAN', 'action: a new clean copy');
		isnt(_slurp(File::Spec->catfile($old, 'lib', 'Foo.pm')), $config{module_source}, 'action: the mutated copy is left behind');
	});
};

subtest 'Mutator: illegal transitions croak and leave the state as it was' => sub {
	_in_dir(_project(source => $config{skip_unclosed}), sub {
		my $m = $MUT->new(file => $config{module_file});
		throws_ok { $m->generate_mutants() } qr/MUTANT_SKIP_BEGIN at line 2 has no matching MUTANT_SKIP_END/, 'unbalanced markers croak';
		ok(!exists $m->{skip_lines}, 'and no skip_lines were recorded');
		is(_mutator_state($m), 'CONSTRUCTED', 'state: CONSTRUCTED as before');
	});
	_in_dir(_project(), sub {
		my $m = $MUT->new(file => $config{module_file});
		my ($mutant) = @{ $m->generate_mutants() };
		$m->prepare_workspace();
		my $dying = App::Test::Generator::Mutant->new(
			id => 'FSM', description => 'dies', original => '', line => 2,
			transform => sub { $mutant->transform->($_[0]); die "FSM: transform failed\n" },
		);
		throws_ok { $m->apply_mutant($dying) } qr/^FSM: transform failed/, 'a mutation that dies croaks';
		is(_mutator_state($m), 'WORKSPACE CLEAN', 'state: WORKSPACE CLEAN as before (only a successful mutation is saved)');
	});
};

subtest 'Mutator: from any state, program end -> every workspace directory deleted' => sub {
	my $root = _project();
	my $script = _spew(File::Spec->catfile($root, 'ws.pl'), <<'END_PL');
use strict;
use warnings;
use App::Test::Generator::Mutator;
my $m = App::Test::Generator::Mutator->new(file => 'lib/Foo.pm');
my ($mutant) = @{ $m->generate_mutants() };
print $m->prepare_workspace(), "\n";
print $m->prepare_workspace(), "\n";
$m->apply_mutant($mutant);
END_PL
	my $out;
	_in_dir($root, sub {
		srand();	# a fixed seed repeats File::Temp names in the child
		$out = capture_stdout { system($^X, (map { "-I$_" } grep { !ref } @INC), $script) };
	});
	my @dirs = split /\n/, $out;
	is(scalar @dirs, 2, 'the child made a clean and a mutated workspace');
	ok(!-e $_, "deleted at program end: $_") for @dirs;
};

# ==================================================================
# CoverageGuidedFuzzer
#   NO OBJECT -> EMPTY -> GROWING <-> MINIMIZED
# ==================================================================

subtest 'State: NO OBJECT -> Trigger: new(schema or target_sub missing or false) -> State: NO OBJECT (croak)' => sub {
	throws_ok { $CGF->new(target_sub => sub { 1 }) } qr/schema required/, 'no schema';
	throws_ok { $CGF->new(schema => 0, target_sub => sub { 1 }) } qr/schema required/, 'a false schema';
	throws_ok { $CGF->new(schema => { input => {} }) } qr/target_sub required/, 'no target_sub';
	throws_ok { $CGF->new(schema => { input => {} }, target_sub => 0) } qr/target_sub required/, 'a false target_sub';
};

subtest 'State: NO OBJECT -> Trigger: new(schema, target_sub) -> State: EMPTY' => sub {
	srand($config{seed});
	my @want = map { rand } 1 .. $config{rand_draws};
	my $f = _fuzzer();
	my @got = map { rand } 1 .. $config{rand_draws};
	is_deeply(\@got, \@want, 'action: srand(seed) was called');
	is_deeply($f->corpus, [], 'state: EMPTY');
	is_deeply($f->bugs, [], 'no bugs');
	ok(exists $f->{_cover_available}, 'action: Devel::Cover was tried');
};

subtest 'State: EMPTY -> Trigger: minimize_corpus / save_corpus -> State: EMPTY' => sub {
	my $f = _fuzzer();
	is_deeply($f->minimize_corpus(), { before => 0, after => 0, branches => 0 }, 'minimize_corpus: action: returns 0 / 0 / 0');
	is_deeply($f->corpus, [], 'minimize_corpus: state stays EMPTY');

	my $path = File::Spec->catfile(tempdir(CLEANUP => 1), $config{corpus_name});
	$f->save_corpus($path);
	my $reloaded = _fuzzer();
	$reloaded->load_corpus($path);
	is_deeply($reloaded->corpus, [], 'save_corpus: action: a file with no entries');
	is_deeply($f->corpus, [], 'save_corpus: state stays EMPTY');
};

subtest 'State: EMPTY -> Trigger: run -> State: GROWING' => sub {
	my $f = _fuzzer();
	my $report = $f->run();
	cmp_ok(scalar @{ $f->corpus }, '>=', $config{seed_entries}, "action: the $config{seed_entries} random inputs were added");
	is($report->{total_iterations}, $config{iterations}, "action: target_sub was called 'iterations' times");
	is($report->{corpus_size}, scalar @{ $f->corpus }, 'action: the report describes the corpus');
};

subtest 'State: EMPTY -> Trigger: load_corpus(path) [file has entries] -> State: GROWING; [no entries] -> State: EMPTY' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $path = File::Spec->catfile($dir, $config{corpus_name});
	my $src = _fuzzer();
	$src->run();
	$src->save_corpus($path);

	my $f = _fuzzer();
	$f->load_corpus($path);
	is_deeply(_corpus_inputs($f), _corpus_inputs($src), "action: the file's inputs were added");
	ok(!(grep { %{ $_->{coverage} } } @{ $f->corpus }), 'action: with no branch data');

	my $empty = File::Spec->catfile($dir, 'empty.json');
	_fuzzer()->save_corpus($empty);
	my $g = _fuzzer();
	$g->load_corpus($empty);
	is_deeply($g->corpus, [], 'a file with no entries: the state stays EMPTY');
};

subtest 'State: GROWING -> Trigger: run / load_corpus / save_corpus -> State: GROWING' => sub {
	my $path = File::Spec->catfile(tempdir(CLEANUP => 1), $config{corpus_name});
	my $f = _fuzzer();
	$f->run();
	my $size = scalar @{ $f->corpus };

	my $report = $f->run();
	cmp_ok(scalar @{ $f->corpus }, '>', $size, 'run: the corpus gets bigger');
	is($report->{total_iterations}, 2 * $config{iterations}, 'run: totals are added to the old totals');

	$f->save_corpus($path);
	my $before_save = _corpus_inputs($f);
	$f->save_corpus($path);
	is_deeply(_corpus_inputs($f), $before_save, 'save_corpus: action: write the file, no change');

	my $n = scalar @{ $f->corpus };
	$f->load_corpus($path);
	is(scalar @{ $f->corpus }, 2 * $n, "load_corpus: action: the file's inputs are added again (copies)");
};

subtest 'State: GROWING -> Trigger: minimize_corpus -> State: MINIMIZED' => sub {
	my $f = _fuzzer();
	$f->run();
	$f->run();
	my $old = $f->corpus;
	my $stats = $f->minimize_corpus();
	is_deeply([ sort keys %{$stats} ], [ qw(after before branches) ], 'action: returns before / after / branches');
	isnt(refaddr($f->corpus), refaddr($old), 'action: the corpus is replaced with a new list');
	cmp_ok($stats->{after}, '<=', $stats->{before}, 'with no bugs the new list is no bigger');

	# Bug inputs the corpus lacks are added, so the new list can be bigger
	my $buggy = _fuzzer(schema => { input => { type => 'integer', min => -50, max => 50 } },
		target_sub => sub { die "odd\n" if $_[0] % 2; 1 });
	$buggy->run();
	my $fp = \&App::Test::Generator::CoverageGuidedFuzzer::_fingerprint;
	my %distinct = map { ($fp->($_->{input}) => 1) } @{ $buggy->corpus };
	my $missing = grep { !$distinct{ $fp->($_->{input}) } } @{ $buggy->bugs };
	my $with_branches = grep { %{ $_->{coverage} } } @{ $buggy->corpus };
	my $grew = $buggy->minimize_corpus();
	cmp_ok($grew->{after}, '<=', $grew->{before} + $missing, 'action: the new list grows by at most the bug inputs it lacked');
	SKIP: {
		# Under Devel::Cover the entries carry branch data and some are
		# dropped, which can offset the bug inputs added
		skip 'entries have branch data (running under Devel::Cover)', 2 if $with_branches;
		ok($missing, 'some bug inputs were missing from the corpus');
		is($grew->{after}, scalar(keys %distinct) + $missing, 'action: with no branch data, every distinct entry is kept and the missing bug inputs are added');
	}
	my %kept = map { ($_->{input} => 1) } @{ $buggy->corpus };
	ok(!grep({ !$kept{ $_->{input} } } @{ $buggy->bugs }), 'action: every bug input is kept');
};

subtest 'State: MINIMIZED -> Trigger: minimize_corpus / save_corpus -> State: MINIMIZED' => sub {
	my $path = File::Spec->catfile(tempdir(CLEANUP => 1), $config{corpus_name});
	my $f = _fuzzer();
	$f->run();
	$f->minimize_corpus();
	my $minimized = _corpus_inputs($f);

	my $again = $f->minimize_corpus();
	is($again->{after}, $again->{before}, 'minimize_corpus: action: nothing changes (before = after)');
	is_deeply(_corpus_inputs($f), $minimized, 'minimize_corpus: the same inputs');

	$f->save_corpus($path);
	my $reloaded = _fuzzer();
	$reloaded->load_corpus($path);
	is_deeply(_corpus_inputs($reloaded), $minimized, 'save_corpus: action: write the smallest file');
	is_deeply(_corpus_inputs($f), $minimized, 'save_corpus: state stays MINIMIZED');
};

subtest 'State: MINIMIZED -> Trigger: run / load_corpus -> State: GROWING' => sub {
	my $path = File::Spec->catfile(tempdir(CLEANUP => 1), $config{corpus_name});
	my $f = _fuzzer();
	$f->run();
	$f->minimize_corpus();
	$f->save_corpus($path);
	my $n = scalar @{ $f->corpus };

	$f->run();
	cmp_ok(scalar @{ $f->corpus }, '>', $n, 'run: the corpus grows again');
	my $m = scalar @{ $f->corpus };
	$f->load_corpus($path);
	is(scalar @{ $f->corpus }, $m + $n, "load_corpus: the file's inputs are added");
	cmp_ok($f->minimize_corpus()->{before}, '>', $n, 'and minimize_corpus has spare entries to drop again: GROWING');
};

subtest 'CoverageGuidedFuzzer: in every state, corpus() and bugs() change nothing; croaking calls change nothing' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $path = File::Spec->catfile($dir, $config{corpus_name});
	my $f = _fuzzer();
	for my $phase ([ 'EMPTY', sub { } ], [ 'GROWING', sub { $f->run() } ], [ 'MINIMIZED', sub { $f->minimize_corpus() } ]) {
		my ($state, $enter) = @{$phase};
		$enter->();
		my $snapshot = [ _corpus_inputs($f), [ map { $_->{input} } @{ $f->bugs } ] ];
		$f->corpus;
		$f->bugs;
		is_deeply([ _corpus_inputs($f), [ map { $_->{input} } @{ $f->bugs } ] ], $snapshot, "$state: corpus() and bugs() change nothing");

		throws_ok { $f->save_corpus($dir) } qr/^Cannot write corpus to /, "$state: save_corpus(a directory) croaks";
		throws_ok { $f->load_corpus(File::Spec->catfile($dir, 'none.json')) } qr/^Cannot read corpus from /, "$state: load_corpus(a missing file) croaks";
		throws_ok { $f->save_corpus(undef) } qr/^path required/, "$state: save_corpus(undef) croaks";
		is_deeply([ _corpus_inputs($f), [ map { $_->{input} } @{ $f->bugs } ] ], $snapshot, "$state: the croaks changed nothing");
	}
};

subtest 'State: GROWING -> Trigger: run, target_sub passes its deadline -> State: GROWING (input recorded as a bug)' => sub {
	SKIP: {
		skip 'MSWin32 has no SIGALRM to raise', 5 if $^O eq 'MSWin32';

		# The timeout is an alarm(), which TimeTravel cannot move; the target
		# moves the frozen clock past the deadline and raises the SIGALRM
		# the kernel would, so the edge is taken without sleeping
		my ($called, $deadline_seen);
		my $f = _fuzzer(timeout => $config{timeout}, iterations => 1, target_sub => sub {
			return 1 if $called++;
			my $start = Test::Mockingbird::TimeTravel::now();
			Test::Mockingbird::TimeTravel::advance_time($config{timeout} + $config{past_deadline});
			$deadline_seen = Test::Mockingbird::TimeTravel::now() - $start;
			kill('ALRM', $$) if $deadline_seen > $config{timeout};
			select(undef, undef, undef, 0.01) for 1 .. 100;	# the signal is delivered here
			return 1;
		});
		my $wall = time();
		Test::Mockingbird::TimeTravel::with_frozen_time($config{frozen_at} => sub { $f->run() });
		cmp_ok($deadline_seen, '>', $config{timeout}, 'the simulated clock passed the deadline');
		my @timed_out = grep { ($_->{error} // '') =~ /timed out after $config{timeout}s/ } @{ $f->bugs };
		is(scalar @timed_out, 1, 'action: the input that timed out is recorded as a bug');
		cmp_ok(scalar @{ $f->corpus }, '>=', $config{seed_entries}, 'state: GROWING');
		is(alarm(0), 0, 'no alarm is left running');
		cmp_ok(time() - $wall, '<', $config{timeout}, 'no real waiting for the timeout');
	}
};

# ==================================================================
# SchemaExtractor
#   NO OBJECT -> READY -> EXTRACTED
# ==================================================================

subtest 'State: NO OBJECT -> Trigger: new(missing file | wrong strict_pod) -> State: NO OBJECT (croak)' => sub {
	my $dir = tempdir(CLEANUP => 1);
	throws_ok { $SE->new(input_file => File::Spec->catfile($dir, 'None.pm')) } qr/does not exist/, 'a missing file';
	throws_ok { $SE->new(input_file => _schema_module($dir), strict_pod => 'sometimes') } qr/Invalid value for --strict-pod: 'sometimes'/, 'a wrong strict_pod';
};

subtest 'State: NO OBJECT -> Trigger: new(input_file => existing) -> State: READY (file not read)' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $file = _schema_module($dir);
	my $e = $SE->new(input_file => $file, output_dir => File::Spec->catdir($dir, 'out'));
	ok(!defined $e->{_document}, 'state: READY, the file is not read');
	unlink($file) or die "unlink $file: $!";
	ok(!-e $file && $e, 'action: only the options were stored (the object outlives the file)');
};

subtest 'State: READY -> Trigger: extract_all [unparseable] / generate_pod_validation_report -> State: READY' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $out = File::Spec->catdir($dir, 'out');
	my $file = _schema_module($dir);
	my $e = $SE->new(input_file => $file, output_dir => $out);
	unlink($file) or die "unlink $file: $!";
	throws_ok { $e->extract_all() } qr/Failed to parse/, 'extract_all: a file that cannot be parsed croaks';
	ok(!-e $out, 'extract_all: action: nothing is written');
	ok(!defined $e->{_document}, 'extract_all: state stays READY');

	my $report = $e->generate_pod_validation_report({});
	ok(defined $report && !ref $report, 'generate_pod_validation_report: action: a report');
	ok(!defined $e->{_document}, 'generate_pod_validation_report: state stays READY');
};

subtest 'State: READY -> Trigger: extract_all [parseable] -> State: EXTRACTED' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $out = File::Spec->catdir($dir, 'out');
	my $e = $SE->new(input_file => _schema_module($dir), output_dir => $out);
	my $schemas = $e->extract_all();
	ok(exists $schemas->{double}, 'action: the schemas are returned');
	ok(-f File::Spec->catfile($out, 'double.yml'), 'action: the .yml files are written');
	ok(defined $e->{_document}, 'state: EXTRACTED');

	my $quiet = $SE->new(input_file => _schema_module(tempdir(CLEANUP => 1)));
	ok(exists $quiet->extract_all(no_write => 1)->{double}, 'no_write: the schemas are returned');
	ok(defined $quiet->{_document}, 'no_write: state: EXTRACTED');
};

subtest 'State: EXTRACTED -> Trigger: extract_all / generate_pod_validation_report -> State: EXTRACTED' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $out = File::Spec->catdir($dir, 'out');
	my $e = $SE->new(input_file => _schema_module($dir), output_dir => $out);
	my $first = $e->extract_all();
	my $yml = File::Spec->catfile($out, 'double.yml');
	unlink($yml) or die "unlink $yml: $!";
	my $second = $e->extract_all();
	is_deeply($second, $first, 'extract_all: action: the same schemas again');
	ok(-f $yml, 'extract_all: action: the files are written again');
	ok(defined $e->{_document}, 'extract_all: state stays EXTRACTED');
	ok(defined $e->generate_pod_validation_report($second), 'generate_pod_validation_report: action: a report');

	# "some facts about the first version are kept": a new package name
	# is not picked up by the same object
	_schema_module($dir, 'Renamed');
	$e->extract_all();
	is($e->{_package_name}, 'Sx', 'one object for one version: the first package name is kept');
	my $fresh = $SE->new(input_file => File::Spec->catfile($dir, 'Sx.pm'), output_dir => $out);
	$fresh->extract_all();
	is($fresh->{_package_name}, 'Renamed', 'a new object sees the change');
};

subtest 'State: READY -> Trigger: extract_all [strict_pod fatal disagreement | no output_dir] -> State: EXTRACTED, nothing written' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $out = File::Spec->catdir($dir, 'out');
	my $file = _spew(File::Spec->catfile($dir, 'Bad.pm'), <<'END_PM');
package Bad;

=head2 ok

=head4 input

    { x => { type => 'integer' } }

=cut

sub ok { my ($class, %a) = @_; return $a{x} + 1 }

=head2 bad

=head4 input

    { name => { type => 'string' } }

=cut

sub bad { my ($class, %a) = @_; return $a{other} . 'x' }

1;
END_PM
	my $e = $SE->new(input_file => $file, output_dir => $out, strict_pod => 'fatal');
	my $got;
	throws_ok { $got = $e->extract_all() } qr/POD\/Code disagreement in method 'bad'/, 'strict_pod fatal: a disagreement croaks';
	ok(!defined $got, 'strict_pod fatal: no schemas');
	ok(!-e $out || !@{ _listing($out) }, 'strict_pod fatal: no file is written, not even the routine that agrees');
	ok(defined $e->{_document}, 'strict_pod fatal: state EXTRACTED');

	my $no_dir = $SE->new(input_file => _schema_module($dir));
	throws_ok { $no_dir->extract_all() } qr/output_dir must be provided/, 'no output_dir: croaks';
	ok(defined $no_dir->{_document}, 'no output_dir: state EXTRACTED');
};

# ==================================================================
# PodExampleExtractor and BenchmarkGenerator
#   NO OBJECT -> READY -> GONE
# ==================================================================

subtest 'PodExampleExtractor: State: NO OBJECT -> Trigger: new(undef | missing) -> State: NO OBJECT (croak)' => sub {
	throws_ok { $PEE->new() } qr/file is required/, 'new() without a file';
	throws_ok { $PEE->new(file => File::Spec->catfile(tempdir(CLEANUP => 1), 'None.pm')) } qr/./, 'new() with a missing file';
};

subtest 'PodExampleExtractor: State: NO OBJECT -> Trigger: new(existing) -> State: READY -> Trigger: extract -> State: READY' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $file = _pod_module($dir);
	my $p = $PEE->new(file => $file);
	my %fields = %{$p};
	is_deeply(\%fields, { file => $file }, 'action: only the path is remembered (the file is not read)');

	my $fds = _fd_count();
	my ($stdout, $stderr, $first) = capture { $p->extract() };
	ok(scalar @{$first}, 'extract: action: a list of examples');
	is($stdout . $stderr, '', 'extract: prints nothing');
	SKIP: {
		skip "no $config{fd_dir}", 1 unless defined $fds;
		is(_fd_count(), $fds, 'extract: the file is closed again');
	}
	my $second = $p->extract();
	isnt(refaddr($second), refaddr($first), 'extract: a new list each time');
	is_deeply($second, $first, 'extract: with the same examples');
	is_deeply({ %{$p} }, \%fields, 'state stays READY (the object is unchanged)');
};

subtest 'PodExampleExtractor: State: READY -> Trigger: extract [file removed] -> State: READY (croak); last reference -> GONE' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $file = _pod_module($dir);
	my $p = $PEE->new(file => $file);
	my %fields = %{$p};
	unlink($file) or die "unlink $file: $!";
	throws_ok { $p->extract() } qr/\Q$file\E/, 'extract: croaks';
	is_deeply({ %{$p} }, \%fields, 'action: nothing changes');

	_pod_module($dir);
	ok(scalar @{ $p->extract() }, 'still READY: works once the file is back');

	my $weak = $p;
	weaken($weak);
	undef $p;
	ok(!defined $weak, 'last reference goes away: GONE');
};

subtest 'BenchmarkGenerator: State: NO OBJECT -> Trigger: new(undef | not a hashref) -> State: NO OBJECT (croak)' => sub {
	throws_ok { $BG->new(schema => undef) } qr/schema is required/, 'new(schema => undef)';
	throws_ok { $BG->new(schema => []) } qr/schema must be a hashref/, 'new(schema => [])';
	throws_ok { $BG->new(schema => 'x') } qr/schema must be a hashref/, 'new(schema => string)';
};

subtest 'BenchmarkGenerator: State: NO OBJECT -> Trigger: new(HASHREF) -> State: READY -> Trigger: generate -> State: READY -> GONE' => sub {
	my $schema = { module => 'POSIX', function => 'floor', input => { n => { type => 'number', position => 0 } },
		transforms => { small => { input => { n => { type => 'number', position => 0, max => 1 } } } } };
	my $copy = YAML::XS::Load(YAML::XS::Dump($schema));
	my $dir = tempdir(CLEANUP => 1);
	my ($g, $script, $out);
	_in_dir($dir, sub {
		$g = $BG->new(schema => $schema);
		is(refaddr($g->{schema}), refaddr($schema), 'action: a reference to the schema is kept');
		$out = capture_stdout { $script = $g->generate() };
		like($script, qr/cmpthese/, 'generate [good schema]: action: the script');
		is($g->generate(), $script, 'generate again: the same script (state unchanged)');
	});
	is($out, '', 'generate: prints nothing');
	is_deeply(_listing($dir), [], 'new and generate write no files');
	is_deeply($schema, $copy, 'the schema passed to new is never changed');

	my $weak = $g;
	weaken($weak);
	undef $g;
	ok(!defined $weak, 'last reference goes away: GONE');
};

subtest 'BenchmarkGenerator: State: READY -> Trigger: generate [module or function missing or not a name] -> State: READY (croak)' => sub {
	for my $case ([ 'no module', { function => 'f' } ], [ 'no function', { module => 'M' } ], [ 'a bad name', { module => 'M; system(1)', function => 'f' } ]) {
		my ($label, $schema) = @{$case};
		my $copy = { %{$schema} };
		my $g = $BG->new(schema => $schema);
		throws_ok { $g->generate() } qr/./, "$label: croaks";
		is_deeply($schema, $copy, "$label: action: nothing changes");
	}
};

# ==================================================================
# Generator::generate (stateless; one call's stages)
#   START -> LOAD SCHEMA -> VALIDATE -> RENDER -> WRITE -> DONE
#   any of LOAD SCHEMA, VALIDATE, WRITE -> CROAKED
# ==================================================================

sub _generate {
	my ($schema_file, $output) = @_;
	my ($stdout, $stderr, $ok);
	($stdout, $stderr) = capture { $ok = eval { App::Test::Generator->generate($schema_file, defined $output ? $output : ()); 1 } };
	return { ok => $ok, error => $@, stdout => $stdout };
}

subtest 'Generator: START -> LOAD SCHEMA -> CROAKED (no arguments, file not readable)' => sub {
	throws_ok { App::Test::Generator->generate() } qr/Usage/, 'no arguments';
	my $missing = File::Spec->catfile(tempdir(CLEANUP => 1), 'none.yml');
	my $r = _generate($missing);
	ok(!$r->{ok}, 'a file that cannot be read: croaks');
	unlike($r->{stdout}, qr/Generated/, 'and says nothing was generated');
};

subtest 'Generator: LOAD SCHEMA -> VALIDATE -> CROAKED (missing function, bad name, contradictory input spec)' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $output = File::Spec->catfile($dir, 'out.t');
	for my $case (
		[ 'missing function and module', { input => { n => { type => 'integer' } } }, qr/At least one of function and module must be defined/ ],
		[ 'a bad function name', { module => 'M', function => 'f; die', input => { n => { type => 'integer' } } }, qr/not a valid Perl identifier/ ],
		[ 'a contradictory input spec (enum and memberof)', { module => 'M', function => 'f', input => { n => { type => 'string', enum => [ 'a' ], memberof => [ 'a' ] } } }, qr/has both enum and memberof/ ],
		[ 'a contradictory input spec (sample_max above max)', { module => 'M', function => 'f', input => { n => { type => 'integer', max => 1, sample_max => 2 } } }, qr/sample_max for parameter 'n' is above max/ ],
	) {
		my ($label, $schema, $re) = @{$case};
		my $file = File::Spec->catfile($dir, 'schema.yml');
		YAML::XS::DumpFile($file, $schema);
		my $r = _generate($file, $output);
		ok(!$r->{ok}, "$label: croaks");
		like($r->{error}, $re, "$label: with the documented message");
		ok(!-e $output, "$label: no output file is written");
	}
};

subtest 'Generator: VALIDATE -> RENDER -> WRITE -> CROAKED (output_file cannot be opened)' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $file = File::Spec->catfile($dir, 'schema.yml');
	YAML::XS::DumpFile($file, { module => 'builtin', function => 'abs', input => { n => { type => 'integer', position => 0 } } });
	my $output = File::Spec->catfile($dir, 'no', 'such', 'dir', 'out.t');
	my $r = _generate($file, $output);
	ok(!$r->{ok}, 'croaks');
	like($r->{error}, qr/^Cannot open \Q$output\E/, 'with "Cannot open FILE"');
	unlike($r->{stdout}, qr/Generated/, 'no "Generated" line');
};

subtest 'Generator: START -> ... -> WRITE -> DONE (file written, or source printed)' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $file = File::Spec->catfile($dir, 'schema.yml');
	YAML::XS::DumpFile($file, { module => 'builtin', function => 'abs', input => { n => { type => 'integer', position => 0 } } });
	my $output = File::Spec->catfile($dir, 'abs.t');

	my $r = _generate($file, $output);
	ok($r->{ok}, 'with output_file: DONE') or diag($r->{error});
	ok(-s $output, 'action: output_file is written');
	is(scalar(() = $r->{stdout} =~ /\n/g), 1, 'action: one line is printed');
	like($r->{stdout}, qr/^Generated \Q$output\E/, 'saying so');

	my $source = _generate($file);
	ok($source->{ok}, 'without output_file: DONE');
	# Capture::Tiny reads back through STDOUT's layers, which may decode
	my $printed = utf8::is_utf8($source->{stdout}) ? Encode::encode('UTF-8', $source->{stdout}) : $source->{stdout};
	ok($printed eq _slurp($output), 'action: the test source is printed on STDOUT, the same bytes as the file');
};

done_testing();
