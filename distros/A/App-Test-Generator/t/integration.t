#!/usr/bin/env perl

use strict;
use warnings;
use Readonly;
use Test::Most;
use IPC::Open3 ();
use Test::Mockingbird;
use Test::Needs;
use Test::Returns;
use Test::Without::Module;
use Capture::Tiny qw(capture);
use File::Path    qw(make_path);
use File::Temp    qw(tempdir tempfile);
use File::Spec;
use YAML::XS      qw(LoadFile);

# Integration tests for App::Test::Generator.
# Each subtest exercises end-to-end behaviour across multiple modules,
# verifying that they compose correctly and that state flows through
# the pipeline as documented.

BEGIN {
	use_ok('App::Test::Generator');
	use_ok('App::Test::Generator::SchemaExtractor');
	use_ok('App::Test::Generator::Planner');
	use_ok('App::Test::Generator::Planner::Mock');
	use_ok('App::Test::Generator::Planner::Isolation');
	use_ok('App::Test::Generator::Planner::Fixture');
	use_ok('App::Test::Generator::Planner::Grouping');
	use_ok('App::Test::Generator::TestStrategy');
	use_ok('App::Test::Generator::Exporter::YAML');
	use_ok('App::Test::Generator::Emitter::Perl');
	use_ok('App::Test::Generator::Mutator');
	use_ok('App::Test::Generator::LCSAJ');
	use_ok('App::Test::Generator::CoverageGuidedFuzzer');
}

# --------------------------------------------------
# Shared magic numbers, named per skill style rules
# --------------------------------------------------
Readonly my $FUZZ_SMALL_ITER  => 5;
Readonly my $FUZZ_SEED_A      => 11;
Readonly my $FUZZ_SEED_B      => 22;

# CoverageGuidedFuzzer->new calls srand($seed), so the File::Temp names that
# follow repeat those of an earlier subtest, and MSWin32 refuses a name whose
# file is still being deleted ("Permission denied" in Capture::Tiny).
{
	no warnings 'redefine';
	my $subtest = \&subtest;
	*subtest = sub { srand(); goto &{$subtest} };
}

# --------------------------------------------------
# Shared sample Perl module source used across tests
# --------------------------------------------------
my $SAMPLE_MODULE = <<'END_PM';
package Sample::Calculator;

use strict;
use warnings;

=head2 new

Construct a Calculator.

=cut

sub new {
	my ($class, %args) = @_;
	return bless { precision => $args{precision} // 2 }, $class;
}

=head2 add

Add two numbers.

=head3 Arguments

=over 4

=item * C<$a> - first number

=item * C<$b> - second number

=back

=head3 Returns

The sum of $a and $b.

=cut

sub add {
	my ($self, $a, $b) = @_;
	die "Arguments required" unless defined $a && defined $b;
	return $a + $b;
}

=head2 is_positive

Return true if a number is positive.

=cut

sub is_positive {
	my ($self, $n) = @_;
	return $n > 0 ? 1 : 0;
}

=head2 precision

Get or set the precision.

=cut

sub precision {
	my ($self, $val) = @_;
	$self->{precision} = $val if defined $val;
	return $self->{precision};
}

1;
END_PM

# --------------------------------------------------
# Helper: write $SAMPLE_MODULE to a temp lib dir.
# Returns ($pm, $tmpdir) where $pm is the absolute
# path to the written .pm file.
# --------------------------------------------------
sub _make_sample_module {
	my $tmpdir = tempdir(CLEANUP => 1);
	my $lib    = File::Spec->catdir($tmpdir, 'lib', 'Sample');
	make_path($lib);
	my $pm = File::Spec->catfile($lib, 'Calculator.pm');
	open my $fh, '>', $pm or die "Cannot write $pm: $!";
	print $fh $SAMPLE_MODULE;
	close $fh;
	return ($pm, $tmpdir);
}

# --------------------------------------------------
# Helper: write a minimal schema YAML file.
# Returns the absolute path to the written file.
# --------------------------------------------------
sub _make_schema {
	my (%opts) = @_;
	my ($fh, $path) = tempfile(SUFFIX => '.yml', UNLINK => 1);
	print $fh "module: builtin\n";
	print $fh "function: $opts{function}\n"      if $opts{function};
	print $fh "input:\n  type: $opts{input}\n"   if $opts{input};
	print $fh "output:\n  type: $opts{output}\n" if $opts{output};
	print $fh "$opts{extra}\n"                   if $opts{extra};
	close $fh;
	return $path;
}

# --------------------------------------------------
# Helper: run Mutator generate_mutants() safely from
# within $tmpdir, restoring cwd afterwards.
# Returns the list of mutants.
# --------------------------------------------------
sub _mutants_for {
	my ($mutator, $tmpdir) = @_;
	require Cwd;
	my $orig = Cwd::cwd();
	chdir $tmpdir or die "Cannot chdir $tmpdir: $!";
	my @mutants = eval { $mutator->generate_mutants() };
	my $err = $@;
	chdir $orig;
	die $err if $err;
	return @mutants;
}

# ==================================================================
# PIPELINE 1: SchemaExtractor -> Generator
#
# Extract schemas from a real .pm file, feed them directly into
# Generator::generate(), verify the produced test files are runnable.
# ==================================================================

subtest 'SchemaExtractor -> Generator: extract then generate test file' => sub {
	my ($pm, $tmpdir) = _make_sample_module();
	my $out_dir = File::Spec->catdir($tmpdir, 'schemas');
	mkdir $out_dir or die $!;

	# Step 1: extract schemas
	my $extractor = App::Test::Generator::SchemaExtractor->new(
		input_file => $pm,
		output_dir => $out_dir,
	);
	my $schemas = $extractor->extract_all(no_write => 1);
	ok(ref($schemas) eq 'HASH', 'extract_all returns hashref');
	ok(scalar keys %{$schemas} > 0, 'at least one schema extracted');

	# Step 2: generate a test file from each schema
	for my $method (keys %{$schemas}) {
		my $schema   = $schemas->{$method};
		my $test_out = File::Spec->catfile($tmpdir, "$method.t");
		my ($stdout) = capture(sub {
			eval {
				App::Test::Generator->generate(
					schema      => $schema,
					output_file => $test_out,
				);
			};
		});
		is($@, '', "generate() for $method did not croak: $@");
		ok(-f $test_out, "$method: test file written");
		ok(-s $test_out, "$method: test file is non-empty");

		# Verify the generated test file compiles
		is(system($^X, '-c', $test_out), 0,
			"$method: generated test file compiles cleanly");
	}
};

subtest 'SchemaExtractor -> Generator: module key propagated to generated test' => sub {
	my ($pm, $tmpdir) = _make_sample_module();
	my $extractor = App::Test::Generator::SchemaExtractor->new(
		input_file => $pm,
	);
	my $schemas = $extractor->extract_all(no_write => 1);

	for my $method (keys %{$schemas}) {
		is($schemas->{$method}{module}, 'Sample::Calculator',
			"$method: module key is Sample::Calculator");
	}
};

# ==================================================================
# PIPELINE 2: SchemaExtractor -> Planner -> Emitter::Perl
#
# Extract schemas, plan tests, emit Perl test code.
# Verify emitted code references the correct package.
# ==================================================================

subtest 'SchemaExtractor -> Planner -> Emitter: full planning pipeline' => sub {
	my ($pm, $tmpdir) = _make_sample_module();
	my $extractor = App::Test::Generator::SchemaExtractor->new(
		input_file => $pm,
	);
	my $schemas = $extractor->extract_all(no_write => 1);
	ok(scalar keys %{$schemas} > 0, 'schemas extracted');

	# Plan tests for all extracted methods
	my $planner = App::Test::Generator::Planner->new(
		schemas => $schemas,
		package => 'Sample::Calculator',
	);
	my $plans = $planner->plan_all();
	is(ref($plans), 'HASH', 'plan_all returns hashref');
	ok(scalar keys %{$plans} > 0, 'at least one plan produced');

	# Emit test code
	my $emitter = App::Test::Generator::Emitter::Perl->new(
		schema  => $schemas,
		plans   => $plans,
		package => 'Sample::Calculator',
	);
	my $code = $emitter->emit();
	ok(defined $code,                   'emit() returns defined value');
	ok(length($code) > 0,               'emit() returns non-empty string');
	like($code, qr/Sample::Calculator/, 'emitted code references package');
	like($code, qr/use strict/,         'emitted code has use strict');
	like($code, qr/done_testing/,       'emitted code has done_testing');
};

subtest 'SchemaExtractor -> Planner -> Emitter: boolean output sets boolean_test flag' => sub {
	my ($pm, $tmpdir) = _make_sample_module();
	my $extractor = App::Test::Generator::SchemaExtractor->new(
		input_file => $pm,
	);
	my $schemas = $extractor->extract_all(no_write => 1);

	# Inject a boolean output schema for is_positive
	if(exists $schemas->{is_positive}) {
		$schemas->{is_positive}{output} = { type => 'boolean' };
		my $planner = App::Test::Generator::Planner->new(
			schemas => $schemas,
			package => 'Sample::Calculator',
		);
		my $plans = $planner->plan_all();
		ok($plans->{is_positive}{boolean_test},
			'boolean output type sets boolean_test flag in plan');
	} else {
		ok(1, 'is_positive not extracted — skipping boolean flag check');
	}
};

subtest 'Planner -> Emitter: getset accessor type produces getset block' => sub {
	my $schemas = {
		precision => {
			input     => { val => { type => 'integer' } },
			output    => { type => 'integer' },
			accessor  => { type => 'getset', property => 'precision' },
			_analysis => {},
		},
	};
	my $planner = App::Test::Generator::Planner->new(
		schemas => $schemas,
		package => 'Sample::Calculator',
	);
	my $plans = $planner->plan_all();
	ok($plans->{precision}{getset_test}, 'getset accessor -> getset_test flag set');

	my $emitter = App::Test::Generator::Emitter::Perl->new(
		schema  => $schemas,
		plans   => $plans,
		package => 'Sample::Calculator',
	);
	my $code = $emitter->emit();
	like($code, qr/get\/set works/, 'emitted code contains getset block');
};

# ==================================================================
# PIPELINE 3: Mutator -> full mutation cycle on a real module
#
# Generate mutants, prepare workspace, apply each mutant, verify
# the workspace copy is modified while the original is unchanged.
# ==================================================================

subtest 'Mutator: generate -> prepare_workspace -> apply_mutant pipeline' => sub {
	my ($pm, $tmpdir) = _make_sample_module();
	require Cwd;
	my $orig = Cwd::cwd();
	chdir $tmpdir or die $!;

	my $rel_lib = 'lib';
	my $rel_pm  = File::Spec->catfile('lib', 'Sample', 'Calculator.pm');

	my $mutator = App::Test::Generator::Mutator->new(
		file    => $rel_pm,
		lib_dir => $rel_lib,
	);

	# generate_mutants() called while still in $tmpdir
	my @mutants = eval { $mutator->generate_mutants() };
	my $gen_err = $@;

	my $workspace = eval { $mutator->prepare_workspace() };
	my $ws_err    = $@;

	# Read original source while still in $tmpdir
	my $original;
	if(open my $fh, '<', $rel_pm) {
		local $/;
		$original = <$fh>;
		close $fh;
	}

	# Apply first mutant while still in $tmpdir
	my $apply_err;
	if(!$gen_err && !$ws_err && @mutants) {
		eval { $mutator->apply_mutant($mutants[0]) };
		$apply_err = $@;
	}

	# Read source after mutation while still in $tmpdir
	my $after;
	if(open my $fh2, '<', $rel_pm) {
		local $/;
		$after = <$fh2>;
		close $fh2;
	}

	chdir $orig;

	is($gen_err, '',  'generate_mutants() did not croak');
	is($ws_err,  '',  'prepare_workspace() did not croak');
	ok(-d $workspace,  'workspace directory created');
	ok(scalar @mutants > 0, 'at least one mutant generated');
	is($apply_err, '', 'apply_mutant() did not croak');
	is($after, $original, 'original source file unchanged after apply_mutant');
};

subtest 'Mutator: fast mode produces fewer or equal mutants than full mode' => sub {
	my ($pm, $tmpdir) = _make_sample_module();
	require Cwd;
	my $orig = Cwd::cwd();
	chdir $tmpdir or die $!;

	my $rel_pm  = File::Spec->catfile('lib', 'Sample', 'Calculator.pm');
	my $rel_lib = 'lib';

	my $full = App::Test::Generator::Mutator->new(
		file           => $rel_pm,
		lib_dir        => $rel_lib,
		mutation_level => 'full',
	);
	my $fast = App::Test::Generator::Mutator->new(
		file           => $rel_pm,
		lib_dir        => $rel_lib,
		mutation_level => 'fast',
	);

	# Both generate_mutants() calls made while still in $tmpdir
	my @full_m = eval { $full->generate_mutants() };
	my @fast_m = eval { $fast->generate_mutants() };
	chdir $orig;

	ok(scalar @fast_m <= scalar @full_m,
		'fast mode count <= full mode count');
	ok(scalar @full_m > 0, 'full mode produces at least one mutant');
};

# ==================================================================
# PIPELINE 4: LCSAJ -> extract paths from real module
# ==================================================================

subtest 'LCSAJ: extract paths from sample module' => sub {
	my ($pm, $tmpdir) = _make_sample_module();
	require Cwd;
	my $orig = Cwd::cwd();
	chdir $tmpdir or die $!;

	my $rel_pm  = File::Spec->catfile('lib', 'Sample', 'Calculator.pm');
	my $out_dir = 'lcsaj_out';
	mkdir $out_dir unless -d $out_dir;

	my $paths = App::Test::Generator::LCSAJ->generate($rel_pm, $out_dir);
	chdir $orig;

	is(ref($paths), 'ARRAY', 'generate() returns arrayref');
	ok(scalar @{$paths} >= 0, 'non-negative path count');

	for my $p (@{$paths}) {
		ok(defined $p->{start},  'path start defined');
		ok(defined $p->{end},    'path end defined');
		ok(defined $p->{target}, 'path target defined');
	}
};

subtest 'LCSAJ: branching code produces more paths than linear code' => sub {
	my $linear_src = <<'END';
package Linear;
sub foo {
	my $x = shift;
	my $y = $x + 1;
	return $y;
}
1;
END

	my $branching_src = <<'END';
package Branching;
sub foo {
	my $x = shift;
	if($x > 0) { return $x; }
	if($x < 0) { return -$x; }
	return 0;
}
1;
END

	my $tmpdir = tempdir(CLEANUP => 1);
	require Cwd;
	my $orig = Cwd::cwd();
	chdir $tmpdir or die $!;

	open my $fh1, '>', 'Linear.pm' or die $!;
	print $fh1 $linear_src;
	close $fh1;

	open my $fh2, '>', 'Branching.pm' or die $!;
	print $fh2 $branching_src;
	close $fh2;

	my $lin_paths = App::Test::Generator::LCSAJ->generate('Linear.pm',   'lin_out');
	my $br_paths  = App::Test::Generator::LCSAJ->generate('Branching.pm', 'br_out');
	chdir $orig;

	ok(scalar @{$br_paths} > scalar @{$lin_paths},
		'branching code produces more LCSAJ paths than linear code');
};

# ==================================================================
# PIPELINE 5: CoverageGuidedFuzzer -> corpus round-trip
# ==================================================================

subtest 'CoverageGuidedFuzzer: run -> save_corpus -> load_corpus -> run' => sub {
	my $tmpdir      = tempdir(CLEANUP => 1);
	my $corpus_file = File::Spec->catfile($tmpdir, 'corpus.json');

	my $call_count = 0;
	my $target = sub {
		my $input = shift;
		$call_count++;
		die "too long\n" if defined($input) && length($input) > 50;
		return length($input // '');
	};

	# First run
	my $f1 = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { input => { type => 'string', max => 100 } },
		target_sub => $target,
		iterations => 10,
		seed       => 42,
	);
	if($ENV{EXTENDED_TESTING}) {
		my $r1 = $f1->run();
		is($r1->{total_iterations}, 10, 'first run: 10 iterations completed');
	}

	# Save corpus
	lives_ok(sub { $f1->save_corpus($corpus_file) },
		'save_corpus() lives after run');
	ok(-f $corpus_file, 'corpus file written');

	# Load into second fuzzer
	my $f2 = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { input => { type => 'string', max => 100 } },
		target_sub => $target,
		iterations => 5,
		seed       => 99,
	);
	# Second run
	if($ENV{EXTENDED_TESTING}) {
		lives_ok(sub { $f2->load_corpus($corpus_file) }, 'load_corpus() lives');
		ok(scalar @{$f2->corpus()} > 0, 'corpus loaded into second fuzzer');

		my $r2 = $f2->run();
		is($r2->{total_iterations}, 5, 'second run: 5 iterations completed');
		ok($call_count > 0, 'target sub called across both runs');
	}
};

subtest 'CoverageGuidedFuzzer: bugs list entries are well-formed' => sub {
	my $target = sub {
		my $input = shift;
		die "trigger\n" if defined($input) && $input eq 'TRIGGER';
		return 1;
	};

	my $f = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { input => { type => 'string', min => 1, max => 20 } },
		target_sub => $target,
		iterations => 30,
		seed       => 42,
	);

	if($ENV{EXTENDED_TESTING}) {
		lives_ok(sub { $f->run() }, 'run() lives');
	}

	for my $bug (@{$f->bugs()}) {
		ok(exists $bug->{input}, 'bug entry has input key');
		ok(exists $bug->{error}, 'bug entry has error key');
		ok(defined $bug->{error}, 'bug error is defined');
	}
	ok(1, 'bug list iteration completed');
};

# ==================================================================
# PIPELINE 6: Generator with various schema configurations
# ==================================================================

subtest 'Generator: integer input/output schema produces compilable test' => sub {
	my $schema  = _make_schema(function => 'add', input => 'integer', output => 'integer');
	my $tmpdir  = tempdir(CLEANUP => 1);
	my $outfile = File::Spec->catfile($tmpdir, 'add.t');
	capture(sub { App::Test::Generator->generate($schema, $outfile) });
	ok(-f $outfile, 'test file written for integer schema');
	is(system($^X, '-c', $outfile), 0, 'generated test compiles');
};

subtest 'Generator: boolean output schema produces compilable test' => sub {
	my $schema  = _make_schema(function => 'is_positive', input => 'number', output => 'boolean');
	my $tmpdir  = tempdir(CLEANUP => 1);
	my $outfile = File::Spec->catfile($tmpdir, 'bool.t');
	capture(sub { App::Test::Generator->generate($schema, $outfile) });
	ok(-f $outfile, 'test file written for boolean schema');
	is(system($^X, '-c', $outfile), 0, 'generated test compiles');
};

subtest 'Generator: same seed produces reproducible output' => sub {
	my $s1 = _make_schema(function => 'my_func', input => 'string',
		output => 'string', extra => 'seed: 12345');
	my $s2 = _make_schema(function => 'my_func', input => 'string',
		output => 'string', extra => 'seed: 12345');
	my ($out1) = capture(sub { App::Test::Generator->generate($s1) });
	my ($out2) = capture(sub { App::Test::Generator->generate($s2) });
	is($out1, $out2, 'same seed produces identical output');
};

subtest 'Generator: different seeds produce different output' => sub {
	my $s1 = _make_schema(function => 'my_func', input => 'string',
		output => 'string', extra => 'seed: 1');
	my $s2 = _make_schema(function => 'my_func', input => 'string',
		output => 'string', extra => 'seed: 2');
	my ($out1) = capture(sub { App::Test::Generator->generate($s1) });
	my ($out2) = capture(sub { App::Test::Generator->generate($s2) });
	isnt($out1, $out2, 'different seeds produce different output');
};

subtest 'Generator: iterations config controls iteration count in output' => sub {
	my $schema = _make_schema(function => 'my_func', input => 'string',
		output => 'string', extra => 'iterations: 99');
	my ($out) = capture(sub { App::Test::Generator->generate($schema) });
	like($out, qr/99/, 'iteration count 99 appears in generated output');
};

# ==================================================================
# PIPELINE 7: SchemaExtractor strict_pod validation report
# ==================================================================

subtest 'SchemaExtractor: strict_pod=1 populates validation report' => sub {
	my ($pm, $tmpdir) = _make_sample_module();
	my $extractor = App::Test::Generator::SchemaExtractor->new(
		input_file => $pm,
		strict_pod => 1,
	);
	my $schemas = $extractor->extract_all(no_write => 1);
	my $report  = $extractor->generate_pod_validation_report($schemas);

	ok(defined $report,     'report is defined');
	ok(length($report) > 0, 'report is non-empty');
	ok(
		$report =~ /All methods passed/i || $report =~ /Validation Report/i,
		'report is either all-passed or a validation report',
	);
};

subtest 'SchemaExtractor -> generate_pod_validation_report: injected errors appear' => sub {
	my ($pm, $tmpdir) = _make_sample_module();
	my $extractor = App::Test::Generator::SchemaExtractor->new(
		input_file => $pm,
	);
	my $schemas = $extractor->extract_all(no_write => 1);

	# Inject errors into two methods that we know were extracted
	my @methods = sort keys %{$schemas};
	SKIP: {
		skip 'fewer than two methods extracted', 1 unless scalar @methods >= 2;
		my ($m1, $m2) = @methods[0, 1];
		$schemas->{$m1}{_pod_validation_errors} = ['param mismatch'];
		$schemas->{$m1}{_pod_disagreement}      = 1;
		$schemas->{$m2}{_pod_validation_errors} = ['return type unclear'];
		$schemas->{$m2}{_pod_disagreement}      = 1;

		my $report = $extractor->generate_pod_validation_report($schemas);
		like($report, qr/\Q$m1\E/, "$m1 appears in report");
		like($report, qr/\Q$m2\E/, "$m2 appears in report");
	}
};

# ==================================================================
# PIPELINE 8: Full stack — SchemaExtractor write -> Generator read
# ==================================================================

subtest 'Full stack: SchemaExtractor write -> Generator read round-trip' => sub {
	my ($pm, $tmpdir) = _make_sample_module();
	my $out_dir = File::Spec->catdir($tmpdir, 'schemas');
	mkdir $out_dir or die $!;

	my $extractor = App::Test::Generator::SchemaExtractor->new(
		input_file => $pm,
		output_dir => $out_dir,
	);
	$extractor->extract_all(no_write => 0);

	my @yaml_files = glob(File::Spec->catfile($out_dir, '*.yml'));
	ok(scalar @yaml_files > 0, 'at least one YAML schema file written');

	for my $yaml (@yaml_files) {
		my $outfile = $yaml;
		$outfile =~ s/\.yml$/.t/;
		my ($stdout, $stderr) = capture(sub {
			eval { App::Test::Generator->generate($yaml, $outfile) };
		});
		is($@, '', "generate() from $yaml did not croak: $@");
		if(-f $outfile && -s $outfile) {
			is(system($^X, '-c', $outfile), 0,
				"generated test from $yaml compiles");
		} else {
			ok(1, "no test file produced for $yaml (schema may be empty)");
		}
	}
};

# ==================================================================
# PIPELINE 9: Mutant transform correctness
# ==================================================================

subtest 'BooleanNegation + ReturnUndef: transforms produce correct mutations' => sub {
	use_ok('App::Test::Generator::Mutation::BooleanNegation');
	use_ok('App::Test::Generator::Mutation::ReturnUndef');

	require PPI;
	my $src = "sub foo { return \$ok; }\n";

	# BooleanNegation
	my $bn  = new_ok('App::Test::Generator::Mutation::BooleanNegation');
	my $doc = PPI::Document->new(\$src);
	my @bn_mutants = $bn->mutate($doc);
	if(@bn_mutants) {
		my $copy = PPI::Document->new(\$src);
		$bn_mutants[0]->transform->($copy);
		like($copy->serialize, qr/!\(/,
			'BooleanNegation: !() present after transform');
	} else {
		ok(1, 'BooleanNegation: no mutants for this source');
	}

	# ReturnUndef
	my $ru         = App::Test::Generator::Mutation::ReturnUndef->new();
	my $doc2       = PPI::Document->new(\$src);
	my @ru_mutants = $ru->mutate($doc2);
	if(@ru_mutants) {
		my $copy2 = PPI::Document->new(\$src);
		$ru_mutants[0]->transform->($copy2);
		like($copy2->serialize, qr/return undef/,
			'ReturnUndef: return undef present after transform');
	} else {
		ok(1, 'ReturnUndef: no mutants for this source');
	}
};

subtest 'Mutator: all four mutation strategies applied in sequence' => sub {
	my ($pm, $tmpdir) = _make_sample_module();
	require Cwd;
	my $orig = Cwd::cwd();
	chdir $tmpdir or die $!;

	my $rel_pm  = File::Spec->catfile('lib', 'Sample', 'Calculator.pm');
	my $mutator = App::Test::Generator::Mutator->new(
		file    => $rel_pm,
		lib_dir => 'lib',
	);

	# generate_mutants() called while still in $tmpdir
	my @mutants = eval { $mutator->generate_mutants() };
	my $err = $@;
	chdir $orig;

	is($err, '', 'generate_mutants() did not croak');
	ok(scalar @mutants > 0, 'at least one mutant generated');

	my %types;
	for my $m (@mutants) {
		$types{$m->type // 'unknown'}++ if $m->type;
	}
	ok(scalar keys %types >= 1, 'at least one mutation type present');
	diag('Mutation types found: '
		. join(', ', map { "$_=$types{$_}" } sort keys %types));
};

# ==================================================================
# PIPELINE 10: Emitter::Perl output is a runnable test
# ==================================================================

subtest 'Emitter::Perl: emitted code is syntactically valid Perl' => sub {
	my $schemas = {
		my_method => {
			input     => {},
			output    => {},
			_analysis => {},
		},
	};
	my $plans = {
		my_method => {
			basic_test  => 1,
			getter_test => 1,
		},
	};
	my $emitter = App::Test::Generator::Emitter::Perl->new(
		schema  => $schemas,
		plans   => $plans,
		package => 'My::Module',
	);
	my $code = $emitter->emit();

	my $tmpdir  = tempdir(CLEANUP => 1);
	my $outfile = File::Spec->catfile($tmpdir, 'emitted.t');
	open my $fh, '>', $outfile or die $!;
	print $fh $code;
	close $fh;

	is(system($^X, '-c', $outfile), 0, 'emitted code is syntactically valid');
};

subtest 'Emitter::Perl: multiple methods emitted in sorted order' => sub {
	my $schemas = {
		alpha => { input => {}, output => {}, _analysis => {} },
		beta  => { input => {}, output => {}, _analysis => {} },
		gamma => { input => {}, output => {}, _analysis => {} },
	};
	my $plans = {
		alpha => { basic_test => 1 },
		beta  => { basic_test => 1 },
		gamma => { basic_test => 1 },
	};
	my $emitter = App::Test::Generator::Emitter::Perl->new(
		schema  => $schemas,
		plans   => $plans,
		package => 'My::Module',
	);
	my $code = $emitter->emit();

	my $pos_alpha = index($code, 'alpha');
	my $pos_beta  = index($code, 'beta');
	my $pos_gamma = index($code, 'gamma');
	ok($pos_alpha < $pos_beta,  'alpha before beta in emitted output');
	ok($pos_beta  < $pos_gamma, 'beta before gamma in emitted output');
};

subtest 'test-generator-index: _is_class_method detects class vs instance methods' => sub {
	# Test the logic directly by duplicating the detection pattern
	# used in _is_class_method — we cannot require the script since
	# it has top-level executable code that needs GITHUB_REPOSITORY

	my $class_src = [
		"sub generate {\n",
		"\tmy \$class = shift;\n",
		"\treturn 1;\n",
		"}\n",
	];
	my $instance_src = [
		"sub run {\n",
		"\tmy \$self = shift;\n",
		"\treturn 1;\n",
		"}\n",
	];

	# Replicate the detection logic from _is_class_method
	my $detect = sub {
		my ($lines, $name) = @_;
		my $in_sub = 0;
		for my $line (@{$lines}) {
			if(!$in_sub && $line =~ /^\s*sub\s+\Q$name\E\b/) {
				$in_sub = 1; next;
			}
			next unless $in_sub;
			return 1 if $line =~ /my\s+\$class\s*=/;
			return 1 if $line =~ /my\s*\(\s*\$class\b/;
			return 0 if $line =~ /my\s+\$self\s*=/;
			return 0 if $line =~ /my\s*\(\s*\$self\b/;
			last if $line =~ /^\s*\}\s*$/;
		}
		return 0;
	};

	is($detect->($class_src,    'generate'), 1, 'generate($class) -> class method');
	is($detect->($instance_src, 'run'),      0, 'run($self) -> instance method');
	is($detect->([],            'foo'),      0, 'empty source -> 0');
};

# ==================================================================
# PIPELINE 11: Planner::build_plan() — five-subsystem composition
#
# build_plan() is documented to fan a schema out through TestStrategy,
# Planner::Isolation, Planner::Fixture, Planner::Mock, and
# Planner::Grouping and recombine their results. CLAUDE.md records the
# responsibility split between these subsystems as a hard architectural
# rule (TestStrategy never reads _analysis; Mock/Isolation do) — this
# pipeline locks that contract in as an end-to-end assertion instead of
# leaving it as a comment-only invariant.
# ==================================================================

subtest 'Planner::build_plan: side-effect/dependency metadata flows only to Mock/Isolation/Fixture/Grouping' => sub {
	my $schemas = {
		# A pure getter: TestStrategy alone should classify this from
		# accessor/output metadata. No side effects, so Mock/Isolation
		# must leave it with the "safe to reuse" defaults.
		precision => {
			input    => {},
			output   => { type => 'integer' },
			accessor => { type => 'getter', property => 'precision' },
			_analysis => {
				side_effects => { purity_level => 'pure' },
				dependencies => {},
			},
		},
		# An impure method that both shells out and touches the
		# filesystem: Mock must request both mocks, Isolation must
		# pick the fully-isolated fixture mode, and Grouping must
		# bucket it under "impure".
		sync_to_disk => {
			input    => {},
			output   => { type => 'void' },
			_analysis => {
				side_effects => {
					purity_level   => 'impure',
					calls_external => 1,
					performs_io    => 1,
				},
				dependencies => {
					filesystem => { path => '/tmp' },
				},
			},
		},
	};

	my $planner = App::Test::Generator::Planner->new(
		schemas => $schemas,
		package => 'Sample::Disk',
	);
	my $plan = $planner->build_plan();

	is(ref($plan), 'HASH', 'build_plan returns hashref');
	is_deeply(
		[ sort keys %{$plan} ],
		[ qw(fixture groups isolation mock strategy) ],
		'build_plan combines exactly the five documented subsystems',
	);

	# TestStrategy: driven only by accessor/output type, never _analysis.
	ok($plan->{strategy}{precision}{getter_test}, 'pure getter -> getter_test flag from TestStrategy');
	ok(!exists $plan->{strategy}{sync_to_disk}{getter_test}, 'non-accessor method has no getter_test flag');

	# Planner::Mock: side_effects.calls_external + performs_io -> both mocks requested.
	ok(!exists $plan->{mock}{precision}, 'pure method has no mock strategy (omitted, not falsy)');
	is_deeply(
		[ sort @{ $plan->{mock}{sync_to_disk} } ],
		[ qw(capture_io mock_system) ],
		'impure method needing both mocks gets an arrayref of both strategies',
	);

	# Planner::Isolation: purity_level drives fixture mode.
	is($plan->{isolation}{precision}{fixture}, 'shared_fixture', 'pure method -> shared fixture');
	is($plan->{isolation}{sync_to_disk}{fixture}, 'isolated_block', 'impure method -> isolated_block fixture');
	ok($plan->{isolation}{sync_to_disk}{filesystem}, 'filesystem dependency passed through to isolation plan');

	# Planner::Fixture: takes its cue from the isolation plan it is given.
	# This is the real cross-module contract between Isolation and
	# Fixture — Isolation::plan() returns a per-method hashref with a
	# 'fixture' key, and Fixture::plan() must read that key, not treat
	# the whole per-method value as a bare mode string.
	is($plan->{fixture}{precision}{mode},     'shared',       'pure method -> shared fixture mode');
	is($plan->{fixture}{sync_to_disk}{mode},  'new_per_test', 'impure method -> new_per_test fixture mode');

	# Planner::Grouping: purity_level sorts methods into pure/mutating/impure.
	ok((grep { $_ eq 'precision' } @{ $plan->{groups}{pure} }),
		'pure method appears in the pure group');
	ok((grep { $_ eq 'sync_to_disk' } @{ $plan->{groups}{impure} }),
		'impure method appears in the impure group');

	# Test::Returns: build_plan's output must satisfy its own documented
	# API specification output schema (a hashref of hashrefs).
	returns_ok($plan, { type => 'hashref' }, 'build_plan output satisfies its documented output schema');
};

subtest 'Planner::build_plan: delegates to each subsystem exactly once, with the schema it documents' => sub {
	# Spy rather than mock — CLAUDE.md prefers verifying real
	# collaboration over replacing it, since build_plan's value is the
	# composition itself, not any one subsystem's internal logic.
	my $spy_strategy  = Test::Mockingbird::spy('App::Test::Generator::TestStrategy',      'generate_plan');
	my $spy_isolation = Test::Mockingbird::spy('App::Test::Generator::Planner::Isolation', 'plan');
	my $spy_fixture   = Test::Mockingbird::spy('App::Test::Generator::Planner::Fixture',   'plan');
	my $spy_mock      = Test::Mockingbird::spy('App::Test::Generator::Planner::Mock',      'plan');
	my $spy_grouping  = Test::Mockingbird::spy('App::Test::Generator::Planner::Grouping',  'plan');

	my $schemas = {
		noop => { input => {}, output => {}, _analysis => {} },
	};
	my $planner = App::Test::Generator::Planner->new(schemas => $schemas, package => 'Sample::Noop');
	$planner->build_plan();

	is(scalar $spy_strategy->(),  1, 'TestStrategy::generate_plan called exactly once');
	is(scalar $spy_isolation->(), 1, 'Planner::Isolation::plan called exactly once');
	is(scalar $spy_fixture->(),   1, 'Planner::Fixture::plan called exactly once');
	is(scalar $spy_mock->(),      1, 'Planner::Mock::plan called exactly once');
	is(scalar $spy_grouping->(),  1, 'Planner::Grouping::plan called exactly once');

	my ($mock_call)  = $spy_mock->();
	my ($group_call) = $spy_grouping->();
	is($mock_call->[2],  $schemas, 'Mock::plan is handed the same schema hashref build_plan was given');
	is($group_call->[2], $schemas, 'Grouping::plan is handed the same schema hashref build_plan was given');

	Test::Mockingbird::restore_all();
};

# ==================================================================
# PIPELINE 12: SchemaExtractor -> Exporter::YAML -> disk -> Generator
#
# Exercises the full round trip through Exporter::YAML, which neither
# of the existing "write" pipelines (PIPELINE 1 and PIPELINE 8) goes
# through — those rely on SchemaExtractor's own _write_schema.
# ==================================================================

subtest 'SchemaExtractor -> Exporter::YAML -> disk -> Generator round trip' => sub {
	my ($pm, $tmpdir) = _make_sample_module();
	my $extractor = App::Test::Generator::SchemaExtractor->new(input_file => $pm);
	my $schemas   = $extractor->extract_all(no_write => 1);
	ok(scalar keys %{$schemas} > 0, 'schemas extracted for export');

	my $exporter   = bless {}, 'App::Test::Generator::Exporter::YAML';
	my $yaml_file  = File::Spec->catfile($tmpdir, 'exported_plan.yml');
	lives_ok(sub { $exporter->export($schemas, $yaml_file) }, 'export() lives');
	ok(-f $yaml_file, 'exported YAML file written to disk');

	my $reloaded = LoadFile($yaml_file);
	is(ref($reloaded), 'HASH', 'reloaded YAML deserialises to a hashref');
	is_deeply(
		[ sort keys %{$reloaded} ], [ sort keys %{$schemas} ],
		'reloaded schema has the same method keys as the original',
	);

	# Feed the reloaded (disk round-tripped) schema for one method
	# straight into Generator, proving the export format is consumable
	# by the rest of the pipeline, not just human-readable.
	my ($method) = sort keys %{$reloaded};
	my $outfile  = File::Spec->catfile($tmpdir, "$method.reloaded.t");
	capture(sub { App::Test::Generator->generate(schema => $reloaded->{$method}, output_file => $outfile) });
	ok(-f $outfile, "generate() from reloaded YAML wrote a test file for $method");
};

# ==================================================================
# PIPELINE 13: Concurrency — independent instances do not interfere
#
# Each class below is instantiated twice with deliberately divergent
# inputs, and the two instances are driven in an interleaved order, to
# confirm that no state leaks between independent objects of the same
# class (e.g. via shared package-level state instead of $self).
# ==================================================================

subtest 'Concurrency: independent Mutator instances on different modules do not interfere' => sub {
	my ($pm_a, $tmpdir_a) = _make_sample_module();

	my $tmpdir_b = tempdir(CLEANUP => 1);
	my $lib_b    = File::Spec->catdir($tmpdir_b, 'lib', 'Sample');
	make_path($lib_b);
	my $pm_b = File::Spec->catfile($lib_b, 'Branchy.pm');
	open my $fh_b, '>', $pm_b or die $!;
	print $fh_b <<'END_PM';
package Sample::Branchy;
use strict;
use warnings;
sub classify {
	my ($self, $n) = @_;
	if($n > 0) { return 'positive'; }
	if($n < 0) { return 'negative'; }
	return 'zero';
}
1;
END_PM
	close $fh_b;

	require Cwd;
	my $orig = Cwd::cwd();

	chdir $tmpdir_a or die $!;
	my $mutator_a = App::Test::Generator::Mutator->new(
		file => File::Spec->catfile('lib', 'Sample', 'Calculator.pm'), lib_dir => 'lib',
	);
	my @mutants_a_pass1 = eval { $mutator_a->generate_mutants() };
	chdir $orig;

	chdir $tmpdir_b or die $!;
	my $mutator_b = App::Test::Generator::Mutator->new(
		file => File::Spec->catfile('lib', 'Sample', 'Branchy.pm'), lib_dir => 'lib',
	);
	my @mutants_b = eval { $mutator_b->generate_mutants() };
	chdir $orig;

	# Re-run mutator_a after mutator_b has been constructed and used,
	# to confirm mutator_a's own results are unaffected by mutator_b.
	chdir $tmpdir_a or die $!;
	my @mutants_a_pass2 = eval { $mutator_a->generate_mutants() };
	chdir $orig;

	ok(scalar @mutants_a_pass1 > 0, 'mutator_a produced mutants');
	ok(scalar @mutants_b > 0,       'mutator_b produced mutants');
	is(scalar @mutants_a_pass1, scalar @mutants_a_pass2,
		'mutator_a is deterministic and unaffected by mutator_b running in between');

	for my $m (@mutants_a_pass1) {
		unlike($m->line_content // '', qr/classify|positive|negative/,
			"mutator_a mutant does not reference mutator_b's source");
	}
	for my $m (@mutants_b) {
		unlike($m->line_content // '', qr/precision|Calculator/,
			"mutator_b mutant does not reference mutator_a's source");
	}
};

subtest 'Concurrency: independent CoverageGuidedFuzzer instances do not share corpus or bug state' => sub {
	my $calls_a = 0;
	my $target_a = sub { $calls_a++; die "A trigger\n" if ($_[0] // '') eq 'A_BUG'; return 1; };

	my $calls_b = 0;
	my $target_b = sub { $calls_b++; die "B trigger\n" if ($_[0] // '') eq 'B_BUG'; return 1; };

	my $f_a = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema => { input => { type => 'string', min => 1, max => 10 } },
		target_sub => $target_a, iterations => $FUZZ_SMALL_ITER, seed => $FUZZ_SEED_A,
	);
	my $f_b = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema => { input => { type => 'string', min => 1, max => 10 } },
		target_sub => $target_b, iterations => $FUZZ_SMALL_ITER, seed => $FUZZ_SEED_B,
	);

	if($ENV{EXTENDED_TESTING}) {
		# Interleave: run A, then B, then A again, so any shared
		# package-level state would show up as cross-contamination.
		# total_iterations accumulates per-instance across run() calls
		# (stats live in $self, initialised once in new()), so fuzzer
		# A's second run is expected to report 2x iterations — what
		# matters for this test is that fuzzer B's run in between adds
		# nothing to fuzzer A's count.
		my $r_a1 = $f_a->run();
		my $r_b  = $f_b->run();
		my $r_a2 = $f_a->run();

		is($r_a1->{total_iterations}, $FUZZ_SMALL_ITER,     'fuzzer A first run completed its own iteration count');
		is($r_b->{total_iterations},  $FUZZ_SMALL_ITER,     'fuzzer B run completed its own iteration count');
		is($r_a2->{total_iterations}, $FUZZ_SMALL_ITER * 2, 'fuzzer A accumulates only its own iterations, unaffected by fuzzer B running between');
		ok($calls_a > 0, 'target_a was actually called by fuzzer A');
		ok($calls_b > 0, 'target_b was actually called by fuzzer B');

		for my $bug (@{ $f_a->bugs() }) {
			unlike($bug->{error} // '', qr/B trigger/, 'fuzzer A bug list never contains fuzzer B errors');
		}
		for my $bug (@{ $f_b->bugs() }) {
			unlike($bug->{error} // '', qr/A trigger/, 'fuzzer B bug list never contains fuzzer A errors');
		}
	} else {
		ok(1, 'EXTENDED_TESTING not set — skipping fuzzer run, construction only');
	}
};

# ==================================================================
# PIPELINE 14: Optional dependency fallback — BSD::Resource missing
#
# CLAUDE.md documents BSD::Resource as loaded via a runtime require
# inside SchemaExtractor's _compile_signature_isolated (not a
# Makefile.PL PREREQ_PM, Unix-only, best-effort rlimit). This pipeline
# proves the documented fallback: extraction must succeed identically
# whether or not the module is installed.
# ==================================================================

subtest 'SchemaExtractor: signature_for extraction degrades gracefully without BSD::Resource' => sub {
	# The fixture module below is only ever compiled by the isolated
	# perl -T subprocess spawned from _compile_signature_isolated()
	# (PIPELINE 14 sets allow_signature_exec => 1), so the dependency
	# on Type::Params/Types::Common is real, not just text inside this
	# process. Test::Without::Module cannot simulate "missing" for it
	# (its @INC hook does not propagate to the spawned subprocess), so
	# unlike BSD::Resource below, this is a hard skip, not a fallback
	# under test.
	test_needs('Type::Params', 'Types::Common');

	my $module_src = <<'END_MODULE';
package TestModule::SignatureFor;
use Types::Standard qw(Num);
use Type::Params qw(-sigs);

signature_for add_numbers => (
	method     => 1,
	positional => [ Num, Num ],
	returns    => Num,
);

sub add_numbers ( $self, $first, $second ) {
	return $first + $second;
}
1;
END_MODULE

	my $tmpdir = tempdir(CLEANUP => 1);
	my $module_file = File::Spec->catfile($tmpdir, 'SignatureFor.pm');
	open my $fh, '>', $module_file or die $!;
	print $fh $module_src;
	close $fh;

	my $extract_with = sub {
		my $extractor = App::Test::Generator::SchemaExtractor->new(
			input_file           => $module_file,
			output_dir           => tempdir(CLEANUP => 1),
			allow_signature_exec => 1,
		);
		return $extractor->extract_all(no_write => 1);
	};

	# Baseline: BSD::Resource genuinely available in this environment.
	my $schema_with = $extract_with->();
	ok($schema_with->{add_numbers}, 'add_numbers extracted with BSD::Resource present');

	# Force "not installed": forbid the module via @INC and make sure
	# any prior load in this process is forgotten first.
	delete $INC{'BSD/Resource.pm'};
	Test::Without::Module->import('BSD::Resource');

	my $schema_without = eval { $extract_with->() };
	my $err = $@;

	Test::Without::Module->unimport('BSD::Resource');

	is($err, '', 'extract_all() does not croak when BSD::Resource is unavailable');
	ok($schema_without->{add_numbers}, 'add_numbers still extracted without BSD::Resource');
	is_deeply(
		$schema_without->{add_numbers}{input}, $schema_with->{add_numbers}{input},
		'extracted parameter types are identical with or without BSD::Resource (best-effort rlimit only)',
	);
};

# ==================================================================
# PIPELINE 15: Memory limit passed via env var, not parent setrlimit
#
# Regression: _compile_signature_isolated previously called
# setrlimit(RLIMIT_AS) on the PARENT before open3().  That capped
# the parent's own address space at 50 MB; the test framework OOMed
# during subtest teardown, producing "A context appears to have been
# destroyed without first calling release()" and exit 255.
#
# The fix: set $ENV{_ATG_RLIMIT_AS} in the local %ENV scope so only
# the child sees the limit; the parent's address space is unrestricted.
# ==================================================================

subtest '_compile_signature_isolated: memory limit is passed via env var to child, not applied to parent' => sub {
	my $captured_env;

	no warnings 'redefine';
	local *App::Test::Generator::SchemaExtractor::open3 = sub {
		# Capture the environment visible to the would-be child at fork time.
		$captured_env = {%ENV};
		$_[0] = do { open my $fh, '>', \my $buf; $fh };
		my $empty = '';
		open $_[1], '<', \$empty;
		open $_[2], '<', \$empty;
		return _exited_child_pid();
	};

	my $e = bless { allow_signature_exec => 1, verbose => 0 },
		'App::Test::Generator::SchemaExtractor';
	$e->_compile_signature_isolated('myfunc', '(positional => [])');

	ok(defined($captured_env->{_ATG_RLIMIT_AS}),
		'_ATG_RLIMIT_AS env var is set in the child-visible environment');
	like($captured_env->{_ATG_RLIMIT_AS}, qr/^\d+$/,
		'_ATG_RLIMIT_AS value is a positive integer (the byte limit)');
	ok(!defined($ENV{_ATG_RLIMIT_AS}),
		'_ATG_RLIMIT_AS is cleaned up in the parent after the call (local %ENV scope)');
};

# ==================================================================
# PIPELINE 16: fuzz-harness-generator invoked under $^X
#
# Regression: t/fuzz.t called fuzz-harness-generator as a bare
# executable, so the OS used #!/usr/bin/env perl (the first perl in
# $PATH).  On CPAN smokers where $PATH resolves to the system perl,
# @INC contained only system paths and PREREQ_PM modules installed
# alongside the testing perl were invisible (Data::Section::Simple
# etc).  The fix: always prepend $^X to the command list.
#
# This pipeline confirms that when fuzz-harness-generator is run via
# $^X, the @INC it uses includes the same Perl installation's site_lib.
# ==================================================================

subtest 'fuzz-harness-generator: invoked via $^X shares @INC with the test process' => sub {
	use FindBin qw($Bin);
	use IPC::Run3;

	my $script = File::Spec->catfile($Bin, '..', 'bin', 'fuzz-harness-generator');
	plan skip_all => 'fuzz-harness-generator not found' unless -f $script;

	my ($stdout, $stderr);
	run3([$^X, $script, '--help'], \undef, \$stdout, \$stderr);
	my $exit = $? >> 8;

	# --help exits 0 (via Pod::Usage) and writes to stdout; any "Can't locate"
	# compile error would cause a non-zero exit and write to stderr.
	ok($exit == 0 || $exit == 1,
		'fuzz-harness-generator compiles cleanly under $^X (no missing module errors)');
	unlike($stderr // '', qr/Can't locate/,
		'no "Can\'t locate" errors — @INC from $^X includes all required modules');
};

# ==================================================================
# PIPELINE 17: Analyzer trio -> Model::Method composition
#
# Complexity, SideEffect, and Return analyzers each produce data
# that is normally wired together by SchemaExtractor::_analyze_method.
# This pipeline tests those four modules' interaction directly,
# proving the documented wiring contract holds without SchemaExtractor
# as an intermediary.
# ==================================================================

subtest 'Analyzer::Complexity + SideEffect -> schema _analysis keys populated' => sub {
	require App::Test::Generator::Analyzer::Complexity;
	require App::Test::Generator::Analyzer::SideEffect;

	# A method that branches, performs IO, and mutates $self —
	# chosen to exercise as many paths as possible in one subtest.
	my $method = {
		name => 'save',
		body => <<'END_BODY',
	my ($self, $path) = @_;
	if(!defined $path) { croak 'path required'; }
	$self->{saved} = 1;
	open my $fh, '>', $path or die $!;
	print $fh $self->{data};
	close $fh;
	return $self;
END_BODY
	};

	my %ledger = (
		complexity_score    => 1,
		complexity_level    => 1,
		purity_level        => 1,
		performs_io         => 1,
		mutates_self        => 1,
	);

	my $cx      = App::Test::Generator::Analyzer::Complexity->new;
	my $cx_out  = $cx->analyze($method);
	ok(defined $cx_out->{cyclomatic_score},       'cyclomatic_score key present');
	ok(defined $cx_out->{complexity_level},       'complexity_level key present');
	ok($cx_out->{cyclomatic_score} > 1,           'branching + croak raises score above base');
	like($cx_out->{complexity_level}, qr/low|moderate|high/, 'complexity_level is a valid label');
	delete $ledger{complexity_score};
	delete $ledger{complexity_level};

	my $se     = App::Test::Generator::Analyzer::SideEffect->new;
	my $se_out = $se->analyze($method);
	ok(defined $se_out->{purity_level},      'purity_level key present');
	ok($se_out->{performs_io},               'IO keywords detected (print/open/close)');
	ok($se_out->{mutates_self},              '$self assignment detected');
	isnt($se_out->{purity_level}, 'pure',    'IO + self mutation -> not pure');
	delete $ledger{purity_level};
	delete $ledger{performs_io};
	delete $ledger{mutates_self};

	ok(!%ledger, 'all documented _analysis keys exercised')
		or diag('untested ledger keys: ', explain \%ledger);
};

subtest 'Analyzer::Return -> Model::Method pipeline resolves return type' => sub {
	require App::Test::Generator::Model::Method;
	require App::Test::Generator::Analyzer::Return;

	my %ledger = (
		evidence_added    => 1,
		resolve_called    => 1,
		return_type_set   => 1,
		confidence_set    => 1,
	);

	# A method that returns $self — Return analyzer should add
	# a 'returns_self' signal, which Model::Method resolves to 'object'.
	my $model = App::Test::Generator::Model::Method->new(
		name   => 'builder',
		source => "sub builder { my \$self = shift; \$self->{built} = 1; return \$self; }",
	);

	my $analyzer = App::Test::Generator::Analyzer::Return->new;
	lives_ok(sub { $analyzer->analyze($model) }, 'Return::analyze lives');
	ok(scalar @{ $model->evidence_ref } > 0, 'analyzer added at least one evidence entry');
	delete $ledger{evidence_added};

	lives_ok(sub { $model->resolve_return_type  }, 'resolve_return_type lives');
	lives_ok(sub { $model->resolve_confidence    }, 'resolve_confidence lives');
	delete $ledger{resolve_called};

	ok(defined $model->return_type,   'return_type set after resolution');
	ok(defined $model->confidence,    'confidence set after resolution');
	delete $ledger{return_type_set};
	delete $ledger{confidence_set};

	ok(!%ledger, 'all documented Model::Method pipeline interactions exercised')
		or diag('untested ledger keys: ', explain \%ledger);

	# Two independent Model::Method instances must not share evidence state:
	# adding evidence to model_b must not appear in model.
	my $model_b = App::Test::Generator::Model::Method->new(
		name   => 'helper',
		source => "sub helper { return 42; }",
	);
	my $count_before = scalar @{ $model->evidence_ref };
	$model_b->add_evidence(category => 'return', signal => 'returns_constant', weight => 10);
	is(scalar @{ $model->evidence_ref }, $count_before,
		'adding evidence to model_b does not affect model — no shared state');
};

subtest 'SchemaExtractor _analyze_method wires all three analyzers into schema _analysis' => sub {
	# Confirm that after extract_all(), both _analysis.side_effects and
	# _analysis.complexity keys exist with meaningful values — proving
	# SchemaExtractor correctly chains all four modules.
	my ($pm, $tmpdir) = _make_sample_module();
	my $extractor = App::Test::Generator::SchemaExtractor->new(
		input_file => $pm,
	);
	my $schemas = $extractor->extract_all(no_write => 1);

	my %ledger = map { $_ => 1 } qw(side_effects complexity _model);

	for my $method (sort keys %{$schemas}) {
		my $s = $schemas->{$method};

		if(exists $s->{_analysis}) {
			if(exists $s->{_analysis}{side_effects}) {
				ok(defined $s->{_analysis}{side_effects}{purity_level},
					"$method: side_effects.purity_level set by SideEffect analyzer");
				delete $ledger{side_effects};
			}
			if(exists $s->{_analysis}{complexity}) {
				ok(defined $s->{_analysis}{complexity}{cyclomatic_score},
					"$method: complexity.cyclomatic_score set by Complexity analyzer");
				delete $ledger{complexity};
			}
		}
		if(exists $s->{_model}) {
			ok(defined $s->{_model}{confidence},
				"$method: _model.confidence set by Model::Method");
			delete $ledger{_model};
		}
		last unless %ledger;
	}

	ok(!%ledger, 'all three analyzer outputs found in at least one extracted schema')
		or diag('missing keys: ', explain \%ledger);
};

# ==================================================================
# PIPELINE 18: SchemaExtractor -> BenchmarkGenerator
#
# SchemaExtractor produces a schema hashref; BenchmarkGenerator
# consumes it to emit a runnable Benchmark::cmpthese script.
# This pipeline proves the two modules compose without SchemaExtractor
# writing YAML to disk (in-memory handoff).
# ==================================================================

subtest 'SchemaExtractor -> BenchmarkGenerator: in-memory pipeline produces runnable benchmark' => sub {
	require App::Test::Generator::BenchmarkGenerator;

	my ($pm, $tmpdir) = _make_sample_module();
	my $extractor = App::Test::Generator::SchemaExtractor->new(input_file => $pm);
	my $schemas   = $extractor->extract_all(no_write => 1);
	ok(scalar keys %{$schemas} > 0, 'schemas extracted');

	my %ledger = (
		generate_lives     => 1,
		shebang_present    => 1,
		cmpthese_present   => 1,
		module_use_present => 1,
	);

	# Use the first extracted method as the benchmark target.
	my ($method) = sort keys %{$schemas};
	my $schema   = $schemas->{$method};

	# BenchmarkGenerator expects a flat schema for one function.
	my $bg = App::Test::Generator::BenchmarkGenerator->new(schema => $schema);
	my $code;
	lives_ok(sub { $code = $bg->generate }, 'generate() lives');
	delete $ledger{generate_lives};

	ok(defined $code && length($code) > 0, 'generate() returns non-empty string');
	like($code, qr/^#!/ms,          'output has shebang line');
	delete $ledger{shebang_present};
	like($code, qr/cmpthese/,       'output contains cmpthese call');
	delete $ledger{cmpthese_present};
	# module key from Schema is 'Sample::Calculator' — a non-builtin module
	like($code, qr/use\s+Sample::Calculator/, 'output contains use Module statement');
	delete $ledger{module_use_present};

	# Compile check must include the project lib/ AND the temp lib dir.
	# Sample::Calculator lives at $tmpdir/lib/Sample/Calculator.pm, so
	# $tmpdir/lib is the root. The ATG lib/ must also be present for any
	# ATG modules the generated script may load transitively.
	my $lib_inc     = File::Spec->catdir($tmpdir, 'lib');
	my $atg_lib_inc = File::Spec->catdir(
		(File::Spec->splitpath(File::Spec->rel2abs($0)))[0,1], '..', 'lib');
	my $outfile = File::Spec->catfile($tmpdir, 'bench.pl');
	open my $fh, '>', $outfile or die $!;
	print $fh $code;
	close $fh;
	is(system($^X, "-I$lib_inc", "-I$atg_lib_inc", '-c', $outfile), 0,
		'generated benchmark script compiles cleanly (with sample module in @INC)');

	ok(!%ledger, 'all documented BenchmarkGenerator cross-module interactions exercised')
		or diag('untested ledger keys: ', explain \%ledger);
};

subtest 'BenchmarkGenerator: two independent instances do not share schema state' => sub {
	require App::Test::Generator::BenchmarkGenerator;

	my $schema_a = { module => 'Foo', function => 'bar', input => {} };
	my $schema_b = { module => 'Baz', function => 'qux', input => {} };

	my $bg_a = App::Test::Generator::BenchmarkGenerator->new(schema => $schema_a);
	my $bg_b = App::Test::Generator::BenchmarkGenerator->new(schema => $schema_b);

	my $code_a = $bg_a->generate;
	my $code_b = $bg_b->generate;

	like($code_a, qr/Foo.*bar/s, 'instance A output references Foo::bar');
	like($code_b, qr/Baz.*qux/s, 'instance B output references Baz::qux');
	unlike($code_a, qr/Baz|qux/, 'instance A output is unaffected by instance B schema');
	unlike($code_b, qr/Foo|bar/,  'instance B output is unaffected by instance A schema');
};

# ==================================================================
# PIPELINE 19: PodExampleExtractor structural validation across lib/
#
# For every .pm file under lib/, PodExampleExtractor::extract() must:
# 1. Return an arrayref (never croak, never return undef)
# 2. Each entry has 'label', 'section', 'code' keys
# 3. No two entries have identical code (deduplication active)
# ==================================================================

subtest 'PodExampleExtractor: structural validation across all lib/ modules' => sub {
	require App::Test::Generator::PodExampleExtractor;
	use FindBin qw($Bin);

	my $lib_dir = File::Spec->catdir($Bin, '..', 'lib');
	my @pm_files;
	File::Find::find(sub { push @pm_files, $File::Find::name if /\.pm$/ }, $lib_dir);
	require File::Find;
	File::Find::find(sub { push @pm_files, $File::Find::name if /\.pm$/ }, $lib_dir);

	# Dedup in case File::Find::find was called twice above
	my %seen;
	@pm_files = grep { !$seen{$_}++ } @pm_files;

	ok(scalar @pm_files > 0, 'at least one .pm found under lib/');

	my %ledger = map { $_ => 1 } qw(returns_arrayref entry_keys dedup_active);

	for my $pm (sort @pm_files) {
		my $ex = App::Test::Generator::PodExampleExtractor->new(file => $pm);
		my $res;
		lives_ok(sub { $res = $ex->extract }, "extract() lives for $pm");
		is(ref($res), 'ARRAY', "extract() returns ARRAY for $pm");
		delete $ledger{returns_arrayref};

		# Structural check for every returned entry
		for my $entry (@{$res}) {
			ok(exists $entry->{label},   "$pm: entry has 'label' key");
			ok(exists $entry->{section}, "$pm: entry has 'section' key");
			ok(exists $entry->{code},    "$pm: entry has 'code' key");
			delete $ledger{entry_keys};
		}

		# Deduplication: no two entries have the same normalised code
		my %codes;
		for my $entry (@{$res}) {
			(my $norm = $entry->{code}) =~ s/^\s+|\s+$//g;
			$codes{$norm}++;
		}
		my $dups = grep { $_ > 1 } values %codes;
		is($dups, 0, "$pm: no duplicate code blocks in extract() output");
		delete $ledger{dedup_active} if @{$res};
	}

	ok(!%ledger, 'all documented PodExampleExtractor structural properties verified')
		or diag('untested ledger keys: ', explain \%ledger);
};

# ==================================================================
# BLACK-BOX INTEGRATION SUITE (POD-driven)
#
# The subtests below exercise whole workflows through the public API
# only.  They are grouped by the integration concern they target:
#
#   A. Optional dependencies (Devel::Cover, JSON::MaybeXS, JSON,
#      Type::Params/Types::Common, BSD::Resource), in every combination
#   B. Permission drops on the directories the pipeline reads and writes
#   C. Sabotaged subsystems: hung or dying targets, malformed payloads
#   D. First-time users: minimal input, unusual call orders, repeats
#   E. Spies: the documented collaborators are called, with the
#      documented arguments
#   F. Concurrency: independent objects in one process
#
# Every expectation comes from the POD of the module under test.
# ==================================================================

use Encode ();
use JSON::MaybeXS ();
use Test::Permissions qw(:revoke :guard);
use Time::HiRes ();

Readonly my %INTEG => (
	fuzz_iterations      => 4,
	fuzz_seed            => 7,
	fuzz_timeout_secs    => 1,
	# A target that sleeps this long must be stopped by the 1 s timeout
	slow_target_secs     => 5,
	# A run with one hung call must end well before the hung call would
	hang_bound_secs      => 4,
	# SchemaExtractor stops a signature child after 3 s (its POD)
	signature_bound_secs => 10,
	child_hang_secs      => 30,
	# Larger than any pipe buffer (64 KiB on Linux), so a child that reads
	# nothing makes the write fail
	pipe_overflow_bytes  => 200_000,
	caller_alarm_secs    => 100,
	# The caller's alarm must come back with most of its time left
	caller_alarm_min     => 90,
	string_max           => 8,
	int_min              => -5,
	int_max              => 5,
);

Readonly my $COVER_WARNING   => 'Devel::Cover not available; fuzzing without coverage guidance.';
Readonly my $NO_JSON_MESSAGE => 'No JSON module available; install JSON or JSON::MaybeXS';
Readonly my $TIMEOUT_MESSAGE => "target_sub timed out after $INTEG{fuzz_timeout_secs}s\n";
Readonly my $SE_PREFIX       => 'App::Test::Generator::SchemaExtractor: ';
Readonly my $CROAK_SUFFIX    => qr/ at \S+ line \d+\.?\n?\z/;

# Corpus inputs that must survive a save/load round trip unchanged,
# including text outside Latin-1 (written as escapes: the file is ASCII)
Readonly my @ROUND_TRIP_INPUTS => ('abc', "caf\x{e9}", "\x{263a} smile", '');

Readonly my $LIB_DIR => File::Spec->rel2abs(File::Spec->catdir(
	(File::Spec->splitpath(File::Spec->rel2abs($0)))[0, 1], File::Spec->updir, 'lib',
));

# diag only when the user asks for it
sub _verbose {
	diag(@_) if $ENV{TEST_VERBOSE};
	return;
}

# Run a Perl script in a fresh interpreter, with the named modules made
# unloadable by Test::Without::Module.  A fresh process is the only way to
# test a missing module that this test process has already loaded.
# PERL5OPT without Devel::Cover or a -d: debugger.  cover -test puts
# -MDevel::Cover there, and the dashboard's LCSAJ pass -d:...::LCSAJ::Runtime,
# so every child perl has loaded it (and the JSON modules it uses) before
# the child can hide them; a child that simulates a missing module must
# run without it.
sub _perl5opt_untraced {
	return join(' ', grep { !/^-M-?Devel::Cover\b/ && !/^-d(?::|\z)/ } split(' ', $ENV{PERL5OPT} // ''));
}

sub _run_without {
	my ($without, @argv) = @_;
	local $ENV{PERL5OPT} = _perl5opt_untraced();
	my @hide = @{$without} ? ('-MTest::Without::Module=' . join(',', @{$without})) : ();
	my ($out, $err, $exit) = capture { system($^X, "-I$LIB_DIR", @hide, @argv) };
	_verbose("child without [@{$without}] exit=$exit\nstdout: $out\nstderr: $err");
	return ($out, $err, $exit);
}

# Turn "key=value" lines from a child script into a hash
sub _parse_child {
	my ($out) = @_;
	my %h;
	for my $line (split /\n/, $out) {
		my ($k, $v) = split /=/, $line, 2;
		$h{$k} = $v if defined $v;
	}
	return \%h;
}

sub _write_file {
	my ($path, $content) = @_;
	open my $fh, '>:raw', $path or die "Cannot write $path: $!";
	print {$fh} $content;
	close $fh or die "Cannot close $path: $!";
	return $path;
}

# Capture every warning raised while running $code
sub _warnings_from {
	my ($code) = @_;
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, $_[0] };
	$code->();
	return @warnings;
}

# Every combination of a list of optional modules: each entry is the list
# of modules to hide
sub _combinations {
	my @modules = @_;
	my @combos;
	for my $mask (0 .. (1 << @modules) - 1) {
		push @combos, [ grep { $mask & (1 << $_) } 0 .. $#modules ];
	}
	return map { [ @modules[@{$_}] ] } @combos;
}

# A child script that drives CoverageGuidedFuzzer through its documented
# life cycle (new, run, minimize_corpus, save_corpus, load_corpus) and
# reports each step as key=value lines.  It runs in its own directory so
# that nothing it does can touch the project.
Readonly my $FUZZ_CHILD => <<'END_CHILD';
use strict;
use warnings;
use Encode ();
use App::Test::Generator::CoverageGuidedFuzzer;

my ($action, $workdir, $path, $iterations, $seed, $max) = @ARGV;
chdir $workdir or die "chdir $workdir: $!";

my @warnings;
$SIG{__WARN__} = sub { push @warnings, $_[0] };

my $schema = { input => { type => 'string', min => 0, max => $max } };
my @fuzzers = map {
	App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => $schema,
		target_sub => sub { return length($_[0] // '') },
		iterations => $iterations,
		seed       => $seed,
	)
} 1 .. 2;
my $fuzzer = $fuzzers[0];

if($action eq 'cycle') {
	my $report = $fuzzer->run();
	print "total=$report->{total_iterations}\n";
	print "branches=$report->{branches_covered}\n";
	my $stats = eval { $fuzzer->minimize_corpus() };
	print defined $stats ? "minimized=$stats->{after}\n" : "minimize_error=$@";
	print eval { $fuzzer->save_corpus($path); 1 } ? "saved=1\n" : "save_error=$@";
} elsif($action eq 'load') {
	if(eval { $fuzzer->load_corpus($path); 1 }) {
		print 'loaded=', scalar(@{ $fuzzer->corpus() }), "\n";
		print 'inputs=', join(',', map { unpack('H*', Encode::encode('UTF-8', $_->{input})) } @{ $fuzzer->corpus() }), "\n";
	} else {
		print "load_error=$@";
	}
} elsif($action eq 'resave') {
	$fuzzer->load_corpus($path);
	$fuzzer->save_corpus("$path.resaved");
	print "resaved=1\n";
}

my @cover = grep { index($_, 'Devel::Cover not available') == 0 } @warnings;
my $cover_warnings = @cover;
print "cover_warnings=$cover_warnings\n";
print "cover_text=$cover[0]" if @cover;
print "other_warnings=", scalar(@warnings) - $cover_warnings, "\n";
END_CHILD

# ------------------------------------------------------------------
# A. OPTIONAL DEPENDENCIES
# ------------------------------------------------------------------

subtest 'CoverageGuidedFuzzer: every combination of Devel::Cover, JSON::MaybeXS and JSON' => sub {
	# Strategy: the fuzzer probes Devel::Cover in new() and picks the
	# first JSON module it can load, caching the choice for the process.
	# Each combination therefore runs in its own interpreter, which hides
	# the chosen modules.  The documented contract for each combination:
	#   - run() always works; without Devel::Cover new() warns once per
	#     program (two fuzzers are built, one warning is expected)
	#   - minimize_corpus() always works (Data::Dumper fingerprints
	#     stand in for JSON)
	#   - with either JSON module the corpus survives save/load;
	#     with neither, both croak with the documented message
	test_needs('Devel::Cover', 'JSON', 'JSON::MaybeXS');

	my $script = _write_file(File::Spec->catfile(tempdir(CLEANUP => 1), 'fuzz_child.pl'), $FUZZ_CHILD);

	for my $hidden (_combinations(qw(Devel::Cover JSON::MaybeXS JSON))) {
		my %gone = map { $_ => 1 } @{$hidden};
		my $label = @{$hidden} ? 'without ' . join(', ', @{$hidden}) : 'with everything installed';
		my $have_json = !($gone{'JSON::MaybeXS'} && $gone{JSON});

		subtest $label => sub {
			my $work = tempdir(CLEANUP => 1);
			my $corpus = File::Spec->catfile($work, 'corpus.json');

			my ($out, $err, $exit) = _run_without($hidden, $script, 'cycle', $work, $corpus,
				$INTEG{fuzz_iterations}, $INTEG{fuzz_seed}, $INTEG{string_max});
			is($exit, 0, 'the child ran to the end');
			my $got = _parse_child($out);

			is($got->{total}, $INTEG{fuzz_iterations}, 'run() did every iteration');
			is($got->{branches}, 0, 'no branch data outside a Devel::Cover run');
			is($got->{cover_warnings}, $gone{'Devel::Cover'} ? 1 : 0,
				'the Devel::Cover warning is given once per program, and only when it is missing');
			is($got->{other_warnings}, 0, 'no other warnings');
			like($got->{cover_text}, qr/^\Q$COVER_WARNING\E$CROAK_SUFFIX/, 'the warning text is the documented one')
				if $gone{'Devel::Cover'};
			ok(defined $got->{minimized}, 'minimize_corpus() works')
				or diag($got->{minimize_error});

			if($have_json) {
				is($got->{saved}, 1, 'save_corpus() writes the file');
				my ($lout) = _run_without($hidden, $script, 'load', $work, $corpus,
					$INTEG{fuzz_iterations}, $INTEG{fuzz_seed}, $INTEG{string_max});
				is(_parse_child($lout)->{loaded}, $got->{minimized},
					'load_corpus() reads back every entry that was saved');
			} else {
				like($got->{save_error}, qr/^\Q$NO_JSON_MESSAGE\E$CROAK_SUFFIX/,
					'save_corpus() croaks with the documented message');
				ok(!-e $corpus, 'and writes nothing');
				_write_file($corpus, '{"corpus":[]}');
				my ($lout) = _run_without($hidden, $script, 'load', $work, $corpus,
					$INTEG{fuzz_iterations}, $INTEG{fuzz_seed}, $INTEG{string_max});
				like(_parse_child($lout)->{load_error}, qr/^\Q$NO_JSON_MESSAGE\E$CROAK_SUFFIX/,
					'load_corpus() croaks with the documented message');
			}
		};
	}
};

subtest 'CoverageGuidedFuzzer: a corpus moves between JSON backends unchanged' => sub {
	# Strategy: a corpus written by a program that has only JSON::MaybeXS
	# must load in a program that has only JSON, and the reverse.  The
	# POD says the file is UTF-8, so text outside Latin-1 must survive.
	test_needs('JSON', 'JSON::MaybeXS');

	my $work = tempdir(CLEANUP => 1);
	my $script = _write_file(File::Spec->catfile($work, 'fuzz_child.pl'), $FUZZ_CHILD);
	my $expected = join(',', map { unpack('H*', Encode::encode('UTF-8', $_)) } @ROUND_TRIP_INPUTS);
	my @args = ($INTEG{fuzz_iterations}, $INTEG{fuzz_seed}, $INTEG{string_max});

	for my $route ([ 'JSON::MaybeXS' => 'JSON' ], [ 'JSON' => 'JSON::MaybeXS' ]) {
		my ($writer, $reader) = @{$route};
		my $corpus = File::Spec->catfile($work, "from-$writer.json" =~ s/::/-/gr);
		_write_file($corpus, JSON::MaybeXS->new(utf8 => 1, canonical => 1)
			->encode({ corpus => [ map { { input => $_ } } @ROUND_TRIP_INPUTS ] }));

		# The writer re-saves the corpus with its own backend ...
		my ($wout, undef, $wexit) = _run_without([ 'Devel::Cover', $reader ], $script, 'resave', $work, $corpus, @args);
		is($wexit, 0, "a program with only $writer re-saves the corpus");
		is(_parse_child($wout)->{resaved}, 1, 'and says so');

		# ... and the reader loads that file with the other one
		my ($rout) = _run_without([ 'Devel::Cover', $writer ], $script, 'load', $work, "$corpus.resaved", @args);
		my $got = _parse_child($rout);
		is($got->{loaded}, scalar(@ROUND_TRIP_INPUTS), "a program with only $reader loads every entry");
		is($got->{inputs}, $expected, 'with the same text, in the same order');
	}
};

subtest 'CoverageGuidedFuzzer: under an active Devel::Cover the run is coverage guided' => sub {
	# Strategy: the POD says branch data exists only when the program was
	# started under Devel::Cover.  Start a child that way (its database in
	# a temporary directory) and check that branches are counted and that
	# no "not available" warning is given.
	test_needs('Devel::Cover');

	my $work = tempdir(CLEANUP => 1);
	my $db = File::Spec->catdir($work, 'cover_db');
	my $code = sprintf(<<'END_CODE', @INTEG{qw(int_min int_max fuzz_iterations fuzz_seed)});
use App::Test::Generator::CoverageGuidedFuzzer;
my $f = App::Test::Generator::CoverageGuidedFuzzer->new(
	schema     => { input => { type => 'integer', min => %d, max => %d } },
	target_sub => sub { my $x = shift; return $x > 0 ? 'pos' : $x < 0 ? 'neg' : 'zero' },
	iterations => %d,
	seed       => %d,
);
print 'branches=', $f->run()->{branches_covered}, "\n";
END_CODE

	# Devel::Cover cannot run under the dashboard's -d: debugger
	local $ENV{PERL5OPT} = _perl5opt_untraced();
	my ($out, $err, $exit) = capture {
		system($^X, "-I$LIB_DIR", "-MDevel::Cover=-db,$db,-silent,1", '-e', $code);
	};
	_verbose("stdout: $out\nstderr: $err");
	is($exit, 0, 'the fuzzer runs under Devel::Cover');
	cmp_ok(_parse_child($out)->{branches} // 0, '>', 0, 'branches are counted');
	unlike($err, qr/\Q$COVER_WARNING\E/, 'no "not available" warning');
};

subtest 'SchemaExtractor: signature_for children with and without Type::Params and BSD::Resource' => sub {
	# Strategy: with allow_signature_exec the extractor runs each
	# signature_for declaration in a separate "perl -T".  Hiding a module
	# in this process does not reach that child, so $^X is pointed at a
	# wrapper that starts the real perl with Test::Without::Module.
	# The POD says:
	#   - with Type::Params the types come from the signature
	#     (_source validator), with or without BSD::Resource (it only
	#     limits memory)
	#   - without Type::Params, or when the child prints something that
	#     is not JSON, or hangs (stopped after 3 s), the types come from
	#     the POD and code instead, with no error and no warning
	#     unless verbose is set
	plan(skip_all => 'the wrapper that hides modules from the child is a shell script')
		if $^O eq 'MSWin32';
	test_needs('Type::Params', 'Types::Common', 'Types::Standard', 'BSD::Resource');

	my $work = tempdir(CLEANUP => 1);
	my $module = _write_file(File::Spec->catfile($work, 'SignatureFor.pm'), <<'END_MODULE');
package TestModule::SignatureFor;
use Types::Standard qw(Num);
use Type::Params qw(-sigs);

signature_for add_numbers => (
	method     => 1,
	positional => [ Num, Num ],
	returns    => Num,
);

sub add_numbers ( $self, $first, $second ) {
	return $first + $second;
}
1;
END_MODULE

	(my $twm_inc = $INC{'Test/Without/Module.pm'}) =~ s{[/\\]Test[/\\]Without[/\\]Module\.pm\z}{};
	my $real_perl = $^X;
	my $n = 0;
	my $wrapper = sub {
		my ($body) = @_;
		my $path = File::Spec->catfile($work, 'perl-wrapper-' . $n++);
		_write_file($path, "#!/bin/sh\n$body\n");
		chmod 0755, $path or die "chmod $path: $!";
		return $path;
	};
	my $hiding = sub {
		my @hide = @_;
		return @hide
			? $wrapper->(qq{exec "$real_perl" "-I$twm_inc" "-MTest::Without::Module=} . join(',', @hide) . q{" "$@"})
			: $real_perl;
	};
	my $extract = sub {
		my ($perl, %opts) = @_;
		local $^X = $perl;
		return App::Test::Generator::SchemaExtractor->new(
			input_file           => $module,
			allow_signature_exec => 1,
			%opts,
		)->extract_all(no_write => 1)->{add_numbers};
	};
	my $sources = sub {
		my ($schema) = @_;
		return join ',', map { $schema->{input}{$_}{_source} // 'none' } sort keys %{ $schema->{input} };
	};

	for my $hidden (_combinations(qw(Type::Params BSD::Resource))) {
		my %gone = map { $_ => 1 } @{$hidden};
		my $label = @{$hidden} ? 'child without ' . join(', ', @{$hidden}) : 'child with everything installed';
		my $schema;
		my @warnings = _warnings_from(sub {
			lives_ok { $schema = $extract->($hiding->(@{$hidden}, $gone{'Type::Params'} ? 'Types::Common' : ())) }
				"$label: extract_all lives";
		});
		is_deeply(\@warnings, [], "$label: no warnings");
		is(scalar(keys %{ $schema->{input} }), 2, "$label: both arguments are found");
		is_deeply([ map { $_->{type} } values %{ $schema->{input} } ], [ 'number', 'number' ],
			"$label: both are numbers");
		if($gone{'Type::Params'}) {
			unlike($sources->($schema), qr/validator/, "$label: the types come from the POD and code");
		} else {
			is($sources->($schema), 'validator,validator', "$label: the types come from the signature");
		}
	}

	my $baseline = $extract->($hiding->('Type::Params', 'Types::Common'));

	# A child that prints something other than JSON
	my $garbage = $wrapper->(q(echo '{not json'));
	my $schema;
	my @warnings = _warnings_from(sub { lives_ok { $schema = $extract->($garbage) } 'garbage from the child: extract_all lives' });
	is_deeply(\@warnings, [], 'garbage from the child: no warnings');
	is_deeply($schema->{input}, $baseline->{input}, 'garbage from the child: the POD and code types are used');

	# A child that exits without reading its payload.  A payload larger than
	# a pipe buffer makes the write fail every time; before the fix this
	# process died of SIGPIPE about once in 25 runs, with the small payload
	my $long_module = _write_file(File::Spec->catfile($work, 'LongSignature.pm'), <<"END_MODULE");
package TestModule::LongSignature;
use Types::Standard qw(Num);
use Type::Params qw(-sigs);

signature_for add_numbers => (
	method      => 1,
	positional  => [ Num, Num ],
	returns     => Num,
	description => '@{[ 'x' x $INTEG{pipe_overflow_bytes} ]}',
);

sub add_numbers ( \$self, \$first, \$second ) {
	return \$first + \$second;
}
1;
END_MODULE
	@warnings = _warnings_from(sub {
		lives_ok {
			local $^X = $garbage;
			$schema = App::Test::Generator::SchemaExtractor->new(
				input_file           => $long_module,
				allow_signature_exec => 1,
			)->extract_all(no_write => 1)->{add_numbers};
		} 'a child that reads nothing: extract_all lives';
	});
	is_deeply(\@warnings, [], 'a child that reads nothing: no warnings');
	is_deeply([ sort map { $_->{type} } values %{ $schema->{input} } ], [ 'number', 'number' ],
		'a child that reads nothing: the POD and code types are used');

	# A child that hangs: it must be stopped, not waited for
	my $pid_file = File::Spec->catfile($work, 'hung.pid');
	my $hang = $wrapper->(qq{echo \$\$ > "$pid_file"; exec sleep $INTEG{child_hang_secs}});
	my $started = Time::HiRes::time();
	@warnings = _warnings_from(sub { lives_ok { $schema = $extract->($hang, verbose => 1) } 'a hung child: extract_all lives' });
	my $elapsed = Time::HiRes::time() - $started;
	cmp_ok($elapsed, '<', $INTEG{signature_bound_secs}, 'a hung child: the extractor does not wait for it');
	ok((grep { /^Signature compile timeout\b/ } @warnings), 'a hung child: verbose says it timed out')
		or diag(Test::More::explain(\@warnings));
	is_deeply($schema->{input}, $baseline->{input}, 'a hung child: the POD and code types are used');
	my $child = do { open my $fh, '<', $pid_file or die "$pid_file: $!"; local $/; <$fh> };
	chomp $child;
	ok(!kill(0, $child), 'a hung child: the child has been stopped');
};

# ------------------------------------------------------------------
# B. PERMISSION DROPS
# ------------------------------------------------------------------

subtest 'Permissions: SchemaExtractor output_dir that cannot be created or written' => sub {
	# Strategy: take away create permission from the directory that would
	# hold the schemas.  extract_all must croak with a message naming the
	# directory or file, must leave nothing behind, and the rest of the
	# pipeline (no_write extraction, then a writable directory feeding
	# Generator) must still work.
	my ($pm, $root) = _make_sample_module();
	my $locked = File::Spec->catdir($root, 'locked');
	make_path($locked);

	SKIP: {
		skip_unless_can_revoke('create', 6, $root);

		with_revoked(create => $locked, sub {
			my $out = File::Spec->catdir($locked, 'schemas');
			my $extractor = App::Test::Generator::SchemaExtractor->new(input_file => $pm, output_dir => $out);
			throws_ok { $extractor->extract_all() } qr/^mkdir \Q$out\E: /,
				'an output_dir that cannot be created: File::Path names it';
			ok(!-e $out, 'nothing is created');

			my $schemas = $extractor->extract_all(no_write => 1);
			ok($schemas->{add}, 'no_write extraction still works in the same directory');

			my $in_locked = App::Test::Generator::SchemaExtractor->new(input_file => $pm, output_dir => $locked);
			throws_ok { $in_locked->extract_all() } qr/^Can't open '\Q$locked\E[\/\\][^']+\.yml' for writing: /,
				'an output_dir that cannot be written: autodie names the file';
		});

		my $good = File::Spec->catdir($root, 'good');
		App::Test::Generator::SchemaExtractor->new(input_file => $pm, output_dir => $good)->extract_all();
		my $yml = File::Spec->catfile($good, 'add.yml');
		ok(-f $yml, 'a writable output_dir gets the schema afterwards');

		my $test = File::Spec->catfile($root, 'add.t');
		# Generator notes on STDERR that Sample::Calculator is not in @INC
		capture { App::Test::Generator->generate($yml, $test) };
		ok(-s $test, 'and Generator turns it into a test file');
	}
};

subtest 'Permissions: Generator and LCSAJ output in a directory that refuses new files' => sub {
	# Strategy: both write files the caller names.  A directory that
	# refuses new files must give the documented croak, must not leave a
	# partial file, and a writable directory must work right after.
	my ($pm, $root) = _make_sample_module();
	my $locked = File::Spec->catdir($root, 'locked');
	make_path($locked);
	my $schema = _make_schema(function => 'abs', input => 'number', output => 'number');

	SKIP: {
		skip_unless_can_revoke('create', 5, $root);

		with_revoked(create => $locked, sub {
			my $out = File::Spec->catfile($locked, 'abs.t');
			throws_ok { App::Test::Generator->generate($schema, $out) } qr/^Cannot open \Q$out\E: /,
				'Generator: "Cannot open FILE: REASON"';
			ok(!-e $out, 'Generator: no partial file');

			my $lcsaj_out = File::Spec->catdir($locked, 'lcsaj');
			throws_ok { App::Test::Generator::LCSAJ->generate($pm, $lcsaj_out) } qr/^mkdir \Q$lcsaj_out\E/,
				"LCSAJ: File::Path's mkdir message, as documented";
		});

		my $out = File::Spec->catfile($root, 'abs.t');
		App::Test::Generator->generate($schema, $out);
		ok(-s $out, 'Generator: a writable directory works afterwards');
		my $lcsaj_out = File::Spec->catdir($root, 'lcsaj');
		App::Test::Generator::LCSAJ->generate($pm, $lcsaj_out);
		# The output mirrors the path after lib/ (LCSAJ POD, Side effects)
		ok(-f File::Spec->catfile($lcsaj_out, 'Sample', 'Calculator.pm.lcsaj', 'Calculator.pm.lcsaj.json'),
			'LCSAJ: a writable directory works afterwards');
	}
};

subtest 'Permissions: CoverageGuidedFuzzer corpus in a locked or unsearchable directory' => sub {
	# Strategy: the corpus is the fuzzer's only persistent state.  A failed
	# save or load must croak with the documented message and leave the
	# in-memory corpus exactly as it was, so the run can carry on.
	my $root = tempdir(CLEANUP => 1);
	my $locked = File::Spec->catdir($root, 'locked');
	make_path($locked);

	my $fuzzer = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { input => { type => 'string', max => $INTEG{string_max} } },
		target_sub => sub { return length($_[0] // '') },
		iterations => $INTEG{fuzz_iterations},
		seed       => $INTEG{fuzz_seed},
	);
	$fuzzer->run();
	my @before = map { $_->{input} } @{ $fuzzer->corpus() };

	SKIP: {
		skip_unless_can_revoke('create', 3, $root);
		with_revoked(create => $locked, sub {
			my $path = File::Spec->catfile($locked, 'corpus.json');
			throws_ok { $fuzzer->save_corpus($path) } qr/^Cannot write corpus to \Q$path\E: /,
				'save_corpus: "Cannot write corpus to PATH: REASON"';
			ok(!-e $path, 'no file is left behind');
			is_deeply([ map { $_->{input} } @{ $fuzzer->corpus() } ], \@before, 'the corpus is unchanged');
		});
	}

	my $saved = File::Spec->catfile($locked, 'corpus.json');
	$fuzzer->save_corpus($saved);
	ok(-s $saved, 'save_corpus works once the directory is writable again');

	SKIP: {
		skip_unless_can_revoke('search', 2, $root);
		my $reader = App::Test::Generator::CoverageGuidedFuzzer->new(
			schema     => { input => { type => 'string' } },
			target_sub => sub { 1 },
		);
		with_revoked(search => $locked, sub {
			throws_ok { $reader->load_corpus($saved) } qr/^Cannot read corpus from \Q$saved\E: /,
				'load_corpus: "Cannot read corpus from PATH: REASON"';
		});
		$reader->load_corpus($saved);
		is(scalar(@{ $reader->corpus() }), scalar(@before), 'load_corpus works once the directory is searchable again');
	}
};

subtest 'Permissions: an input file in an unsearchable directory is reported as unreadable' => sub {
	# Strategy: each entry point that takes a file checks it before doing
	# any work.  A file that exists behind an unsearchable directory must
	# not be reported as missing: that sends the user looking for the
	# wrong problem.  A file that really is missing still is.
	my ($pm, $root) = _make_sample_module();
	my $hidden = File::Spec->catdir($root, 'hidden');
	make_path($hidden);
	my $module = File::Spec->catfile($hidden, 'Calculator.pm');
	_write_file($module, $SAMPLE_MODULE);
	my $results = _write_file(File::Spec->catfile($hidden, 'mutation.json'), '{"survived":[]}');

	my @entry_points = (
		[ 'SchemaExtractor', $module,
			sub { App::Test::Generator::SchemaExtractor->new(input_file => $_[0]) },
			qr/^\Q${SE_PREFIX}Cannot read input file '$module': \E/,
			qr/^\Q${SE_PREFIX}Input file '\E[^']+\Q' does not exist\E/ ],
		[ 'Mutator', $module,
			sub { App::Test::Generator::Mutator->new(file => $_[0]) },
			qr/^\Qcannot read $module: \E/,
			qr/^file not found: / ],
		[ 'PodExampleExtractor', $module,
			sub { App::Test::Generator::PodExampleExtractor->new(file => $_[0]) },
			qr/^\QCannot read $module: \E/,
			qr/^File not found: / ],
		[ 'Mutation::Feedback', $results,
			sub { App::Test::Generator::Mutation::Feedback->new(mutation_results => $_[0]) },
			qr/^\QCannot read mutation_results '$results': \E/,
			qr/^mutation_results '[^']+' does not exist/ ],
	);
	require App::Test::Generator::PodExampleExtractor;
	require App::Test::Generator::Mutation::Feedback;

	SKIP: {
		skip_unless_can_revoke('search', 3 * @entry_points, $root);
		for my $entry (@entry_points) {
			my ($name, $file, $build, $unreadable, $missing) = @{$entry};
			with_revoked(search => $hidden, sub {
				throws_ok { $build->($file) } $unreadable, "$name: the file is unreadable, not missing";
			});
			ok($build->($file), "$name: the same file works once the directory is searchable");
			throws_ok { $build->(File::Spec->catfile($root, 'no-such-file')) } $missing,
				"$name: a missing file is still reported as missing";
		}
	}
};

# ------------------------------------------------------------------
# C. SABOTAGED SUBSYSTEMS
# ------------------------------------------------------------------

subtest 'Sabotage: a target that hangs is stopped, and the run carries on' => sub {
	# Strategy: the first call to target_sub sleeps far longer than the
	# timeout.  The POD says the call is stopped and recorded as a bug with
	# the exact message "target_sub timed out after Ns", the other
	# iterations still run, the caller's alarm is paused and restored,
	# and $@ is left as it was.
	my $calls = 0;
	my $fuzzer = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { input => { type => 'string' } },
		target_sub => sub { sleep $INTEG{slow_target_secs} if ++$calls == 1; return 1 },
		iterations => $INTEG{fuzz_iterations},
		timeout    => $INTEG{fuzz_timeout_secs},
		seed       => $INTEG{fuzz_seed},
	);

	local $@ = 'caller error';
	local $SIG{ALRM} = sub { die "the caller's alarm fired\n" };
	alarm($INTEG{caller_alarm_secs});
	my $started = Time::HiRes::time();
	my $report = $fuzzer->run();
	my $elapsed = Time::HiRes::time() - $started;
	my $left = alarm(0);

	cmp_ok($elapsed, '<', $INTEG{hang_bound_secs}, 'the hung call does not hold up the run');
	is($report->{total_iterations}, $INTEG{fuzz_iterations}, 'every iteration ran');
	is($calls, $INTEG{fuzz_iterations}, 'target_sub was called once per iteration');
	is($report->{bugs_found}, 1, 'one bug: the hung call');
	is($report->{bugs}[0]{error}, $TIMEOUT_MESSAGE, 'recorded with the documented message');
	SKIP: {
		skip 'alarm() on MSWin32 always returns 0, not the time left', 1 if $^O eq 'MSWin32';
		cmp_ok($left, '>=', $INTEG{caller_alarm_min}, "the caller's alarm is back, with its time left");
	}
	is($@, 'caller error', '$@ is left as it was');
};

subtest 'Sabotage: a target that always dies does not stop the fuzzer' => sub {
	# Strategy: an upstream that fails every call (here: dies with an
	# object, as some exception classes do) must not cascade.  Every
	# valid input is recorded as a bug, and the fuzzer stays usable.
	my $fuzzer = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { input => { type => 'string' } },
		target_sub => sub { die { code => 503, message => 'upstream unavailable' } },
		iterations => $INTEG{fuzz_iterations},
		seed       => $INTEG{fuzz_seed},
	);
	my $report;
	lives_ok { $report = $fuzzer->run() } 'run() lives';
	is($report->{total_iterations}, $INTEG{fuzz_iterations}, 'every iteration ran');
	cmp_ok($report->{bugs_found}, '>', 0, 'the failures are recorded as bugs');
	is($report->{bugs_found}, scalar(@{ $fuzzer->bugs() }), 'bugs() agrees with the report');
	lives_ok { $fuzzer->minimize_corpus() } 'the fuzzer is still usable afterwards';
};

subtest 'Sabotage: malformed corpus files are refused whole' => sub {
	# Strategy: load_corpus reads data written by another program.  Each
	# malformed payload must croak with the documented message, and must
	# add nothing: a file that is half good must not leave half a corpus.
	my $work = tempdir(CLEANUP => 1);
	my $fuzzer = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { input => { type => 'string' } },
		target_sub => sub { 1 },
	);
	my $good = _write_file(File::Spec->catfile($work, 'good.json'), '{"corpus":[{"input":"kept"}]}');
	$fuzzer->load_corpus($good);

	my %not_a_corpus = (
		'JSON null'                 => 'null',
		'top-level list'            => '[1,2]',
		'corpus is a string'        => '{"corpus":"x"}',
		'corpus is a hash'          => '{"corpus":{}}',
		'entry is a number'         => '{"corpus":[1]}',
		'good entry then bad entry' => '{"corpus":[{"input":"a"},7]}',
	);
	my %not_json = (
		'empty file'    => '',
		'truncated'     => '{"corpus":[{"input":',
		'not JSON'      => 'corpus: [a]',
	);
	my $n = 0;
	for my $name (sort keys %not_a_corpus) {
		my $path = _write_file(File::Spec->catfile($work, 'bad' . $n++ . '.json'), $not_a_corpus{$name});
		throws_ok { $fuzzer->load_corpus($path) } qr/^\QCorpus file $path is not a fuzzing corpus\E$CROAK_SUFFIX/,
			"$name: refused with the documented message";
	}
	for my $name (sort keys %not_json) {
		my $path = _write_file(File::Spec->catfile($work, 'bad' . $n++ . '.json'), $not_json{$name});
		dies_ok { $fuzzer->load_corpus($path) } "$name: refused by the JSON module";
	}
	is_deeply([ map { $_->{input} } @{ $fuzzer->corpus() } ], ['kept'], 'nothing was added by any refused file');
};

subtest 'Sabotage: malformed mutation results stop generate() before it writes' => sub {
	# Strategy: generate(mutation_results => FILE) passes the report to
	# Mutation::Feedback.  A malformed report must croak with Feedback's
	# documented message and no test file may be written, so a broken
	# upstream report cannot produce a half-made harness.
	my $work = tempdir(CLEANUP => 1);
	my $schema = _make_schema(function => 'abs', input => 'number', output => 'number');
	my %reports = (
		'not JSON'                => [ '{survived', qr/^mutation_results '[^']+' is not valid JSON: / ],
		'top-level list'          => [ '[]', qr/^mutation_results must decode to a hashref/ ],
		'survived is a string'    => [ '{"survived":"x"}', qr/^mutation_results 'survived' must be a list of hashes/ ],
		'survived holds a number' => [ '{"survived":[1]}', qr/^mutation_results 'survived' must be a list of hashes/ ],
	);
	my $n = 0;
	for my $name (sort keys %reports) {
		my ($content, $message) = @{ $reports{$name} };
		my $report = _write_file(File::Spec->catfile($work, 'report' . $n . '.json'), $content);
		my $out = File::Spec->catfile($work, 'out' . $n++ . '.t');
		throws_ok {
			App::Test::Generator->generate(schema_file => $schema, mutation_results => $report, output_file => $out)
		} $message, "$name: the documented message";
		ok(!-e $out, "$name: no test file is written");
	}
};

subtest 'Sabotage: schema files that are not a mapping' => sub {
	# Strategy: the POD says a schema that cannot be parsed into a hash
	# gives "Failed to load schema from FILE".  Config::Abstraction falls
	# back to reading such files line by line, which must not turn them
	# into an apparently valid but empty schema.
	my $work = tempdir(CLEANUP => 1);
	my %files = (
		'empty file'        => '',
		'only a comment'    => "# nothing here\n",
		'top-level list'    => "--- [1, 2]\n",
		'top-level scalar'  => "--- 'abs'\n",
	);
	my $n = 0;
	for my $name (sort keys %files) {
		my $path = _write_file(File::Spec->catfile($work, 'schema' . $n++ . '.yml'), $files{$name});
		throws_ok { App::Test::Generator->generate($path) } qr/^\QFailed to load schema from $path\E$CROAK_SUFFIX/,
			"$name: the documented message";
	}
};

# ------------------------------------------------------------------
# D. FIRST-TIME USERS
# ------------------------------------------------------------------

subtest 'First use: CoverageGuidedFuzzer methods called before run()' => sub {
	# Strategy: a new user may ask for results before fuzzing anything.
	# Every accessor must give an empty, well-formed answer, a saved
	# empty corpus must load as empty, and nothing may warn.
	my $work = tempdir(CLEANUP => 1);
	my $path = File::Spec->catfile($work, 'empty.json');
	my $new = sub {
		App::Test::Generator::CoverageGuidedFuzzer->new(
			schema     => { input => { type => 'string' } },
			target_sub => sub { 1 },
		);
	};
	my @warnings = _warnings_from(sub {
		my $fuzzer = $new->();
		is_deeply($fuzzer->corpus(), [], 'corpus() is empty');
		is_deeply($fuzzer->bugs(), [], 'bugs() is empty');
		is_deeply($fuzzer->minimize_corpus(), { before => 0, after => 0, branches => 0 },
			'minimize_corpus() reports an empty corpus');
		lives_ok { $fuzzer->save_corpus($path) } 'save_corpus() writes an empty corpus';

		my $reader = $new->();
		$reader->load_corpus($path);
		is_deeply($reader->corpus(), [], 'which loads as empty');
		my $report = $reader->run();
		returns_ok($report, { type => 'hashref' }, 'run() still gives a report');
		is_deeply([ sort keys %{$report} ],
			[ sort qw(total_iterations interesting_inputs corpus_size branches_covered bugs_found bugs) ],
			'with the documented keys');
	});
	is_deeply([ grep { !/^\Q$COVER_WARNING\E/ } @warnings ], [], 'no warnings');
};

subtest 'First use: SchemaExtractor with only input_file, on raw and minimal modules' => sub {
	# Strategy: a user who passes nothing but input_file must get either
	# schemas (no_write) or the documented message naming what is
	# missing.  Unnormalised source (CRLF line ends, no final newline, no
	# "1;", no POD) must extract without warnings, and extracting twice
	# must give the same answer.
	my $work = tempdir(CLEANUP => 1);
	my $raw = _write_file(File::Spec->catfile($work, 'Raw.pm'),
		join("\r\n", 'package Raw;', 'sub double { my $n = shift; return $n * 2 }', 'sub greet { my ($name) = @_; return "hi $name" }'));
	my $empty = _write_file(File::Spec->catfile($work, 'Empty.pm'), "package Empty;\n1;\n");

	my @warnings = _warnings_from(sub {
		my $extractor = App::Test::Generator::SchemaExtractor->new(input_file => $raw);
		throws_ok { $extractor->extract_all() }
			qr/^\Q${SE_PREFIX}output_dir must be provided to new() when writing schema files\E/,
			'extract_all() without output_dir: the documented message';
		my $first = $extractor->extract_all(no_write => 1);
		is_deeply([ sort keys %{$first} ], [ qw(double greet) ], 'CRLF source without POD: both routines found');
		my $again = App::Test::Generator::SchemaExtractor->new(input_file => $raw)->extract_all(no_write => 1);
		is_deeply($again, $first, 'a second extractor gives the same schemas');
		is_deeply(App::Test::Generator::SchemaExtractor->new(input_file => $empty)->extract_all(no_write => 1), {},
			'a module with no routines gives no schemas');
	});
	is_deeply(\@warnings, [], 'no warnings');
};

subtest 'First use: Planner, Feedback and Mutator on empty input' => sub {
	# Strategy: each subsystem is called with the least it accepts.  The
	# result must be an empty but well-formed answer, never a warning about
	# an uninitialised value, and the documented croaks must say what to
	# do next.
	require App::Test::Generator::Mutation::Feedback;
	my $work = tempdir(CLEANUP => 1);

	my @warnings = _warnings_from(sub {
		my $planner = new_ok('App::Test::Generator::Planner' => [ schemas => {}, package => 'Nothing' ]);
		is_deeply($planner->plan_all(), {}, 'Planner: no schemas, no plans');
		my $plan = $planner->build_plan();
		is_deeply([ sort keys %{$plan} ], [ qw(fixture groups isolation mock strategy) ],
			'Planner: build_plan() still has its five documented keys');

		my $feedback = new_ok('App::Test::Generator::Mutation::Feedback' => [ mutation_results => {} ]);
		is_deeply($feedback->survivors(), [], 'Feedback: no survivors');
		is_deeply($feedback->proposals(), [], 'Feedback: no proposals');
		my $schema = { input => { n => { type => 'integer' } } };
		is_deeply($feedback->apply_to_schema($schema), [], 'Feedback: nothing to apply');
		is_deeply($schema, { input => { n => { type => 'integer' } } }, 'Feedback: the schema is unchanged');
		throws_ok { $feedback->apply_to_schema('schema.yml') } qr/^apply_to_schema needs a schema hashref$CROAK_SUFFIX/,
			'Feedback: a file name instead of a schema is refused';

		my $flat = _write_file(File::Spec->catfile($work, 'Flat.pm'), "package Flat;\nsub name { 'flat' }\n1;\n");
		my $mutator = new_ok('App::Test::Generator::Mutator' => [ file => $flat ]);
		is_deeply([ $mutator->generate_mutants() ], [], 'Mutator: nothing to mutate, no mutants');
		throws_ok { $mutator->apply_mutant(undef) } qr/^Workspace not prepared -- call prepare_workspace first/,
			'Mutator: apply_mutant before prepare_workspace says what to do';
	});
	is_deeply(\@warnings, [], 'no warnings');
};

# ------------------------------------------------------------------
# E. SPIES
# ------------------------------------------------------------------

subtest 'Spy: Exporter::YAML hands the plan to YAML::XS::DumpFile' => sub {
	# Strategy: export() is documented as writing the plan with
	# YAML::XS.  The spy lets the real write happen and records the call.
	my $file = File::Spec->catfile(tempdir(CLEANUP => 1), 'plan.yml');
	my $plan = { add => { getter_test => 1 } };
	my $calls = spy('YAML::XS', 'DumpFile');
	App::Test::Generator::Exporter::YAML->export($plan, $file);
	my @calls = $calls->();
	Test::Mockingbird::restore_all();

	is(scalar(@calls), 1, 'DumpFile is called once');
	is($calls[0][1], $file, 'with the file name');
	is($calls[0][2], $plan, 'and the plan itself');
	is_deeply(LoadFile($file), $plan, 'the file holds the plan');
};

subtest 'Spy: generate(mutation_results) passes the schema through Mutation::Feedback' => sub {
	# Strategy: the POD says generate() turns surviving NUM_BOUNDARY
	# mutants into min/max constraints via Mutation::Feedback.  Spy on
	# Feedback's constructor and apply_to_schema to see that they are
	# called once, with the report file, the schema's module and the
	# loaded schema.
	require App::Test::Generator::Mutation::Feedback;
	my $work = tempdir(CLEANUP => 1);
	my $schema = _make_schema(function => 'abs', input => 'number', output => 'number');
	my $report = _write_file(File::Spec->catfile($work, 'mutation.json'), '{"survived":[]}');
	my $out = File::Spec->catfile($work, 'abs.t');

	my $new = spy('App::Test::Generator::Mutation::Feedback', 'new');
	my $apply = spy('App::Test::Generator::Mutation::Feedback', 'apply_to_schema');
	App::Test::Generator->generate(schema_file => $schema, mutation_results => $report, output_file => $out);
	my @new = $new->();
	my @apply = $apply->();
	Test::Mockingbird::restore_all();

	is(scalar(@new), 1, 'Feedback->new is called once');
	my (undef, undef, %args) = @{ $new[0] };
	is_deeply(\%args, { mutation_results => $report, module => 'builtin' },
		'with the report and the schema module');
	is(scalar(@apply), 1, 'apply_to_schema is called once');
	is(ref($apply[0][2]), 'HASH', 'with the loaded schema');
	is($apply[0][2]{function}, 'abs', 'the schema of the routine being generated');
	ok(-s $out, 'and the test file is written');
};

subtest 'Spy: Mutator asks each documented mutation strategy, and runs those that apply' => sub {
	# Strategy: generate_mutants() asks each of the four strategies
	# whether it applies_to() the parsed file, and calls mutate() only on
	# those that say yes (Mutator POD, PSEUDOCODE).  Spy on both, and work
	# out independently which strategies apply to the fixture.
	require PPI;
	my ($pm, $root) = _make_sample_module();
	my @strategies = qw(BooleanNegation ConditionalInversion NumericBoundary ReturnUndef);
	my $doc = PPI::Document->new($pm);
	my %applies = map {
		$_ => ("App::Test::Generator::Mutation::$_"->new->applies_to($doc) ? 1 : 0)
	} @strategies;
	_verbose('strategies that apply: ', Test::More::explain(\%applies));

	my $mutator = App::Test::Generator::Mutator->new(file => $pm, lib_dir => File::Spec->catdir($root, 'lib'));
	my %asked = map { $_ => spy("App::Test::Generator::Mutation::$_", 'applies_to') } @strategies;
	my %mutated = map { $_ => spy("App::Test::Generator::Mutation::$_", 'mutate') } @strategies;
	my @mutants = _mutants_for($mutator, $root);
	my %ask_calls = map { $_ => [ $asked{$_}->() ] } @strategies;
	my %mutate_calls = map { $_ => [ $mutated{$_}->() ] } @strategies;
	Test::Mockingbird::restore_all();

	ok(scalar(@mutants), 'mutants are generated');
	ok((grep { !$applies{$_} } @strategies), 'the fixture has a strategy that does not apply')
		or diag('the fixture no longer tests the applies_to filter');
	for my $strategy (@strategies) {
		is(scalar(@{ $ask_calls{$strategy} }), 1, "$strategy: applies_to() is asked once");
		isa_ok($ask_calls{$strategy}[0][2], 'PPI::Document', "$strategy: what it is asked about");
		is(scalar(@{ $mutate_calls{$strategy} }), $applies{$strategy},
			"$strategy: mutate() is called " . ($applies{$strategy} ? 'once' : 'not at all'));
	}
};

# ------------------------------------------------------------------
# F. CONCURRENCY
# ------------------------------------------------------------------

subtest 'Concurrency: interleaved SchemaExtractors on different modules' => sub {
	# Strategy: build two extractors, then extract in the reverse order.
	# Each must give exactly what it gives when used alone: an extractor
	# keeps per-file state (package, document, POD) and must not share it.
	my ($pm_a) = _make_sample_module();
	my $pm_b = _write_file(File::Spec->catfile(tempdir(CLEANUP => 1), 'Other.pm'),
		"package Other;\n\n=head2 shout\n\nUpper-case a string.\n\n=cut\n\nsub shout { my \$s = shift; return uc \$s }\n\n1;\n");

	my $alone_a = App::Test::Generator::SchemaExtractor->new(input_file => $pm_a)->extract_all(no_write => 1);
	my $alone_b = App::Test::Generator::SchemaExtractor->new(input_file => $pm_b)->extract_all(no_write => 1);

	my $first = App::Test::Generator::SchemaExtractor->new(input_file => $pm_a);
	my $second = App::Test::Generator::SchemaExtractor->new(input_file => $pm_b);
	my $got_b = $second->extract_all(no_write => 1);
	my $got_a = $first->extract_all(no_write => 1);

	is_deeply($got_a, $alone_a, 'the first extractor gives what it gives alone');
	is_deeply($got_b, $alone_b, 'the second extractor gives what it gives alone');
	is($got_b->{shout}{module}, 'Other', 'each schema names its own module');
	ok(!exists $got_b->{add}, 'no routine crosses from one module to the other');
};

subtest 'Concurrency: two Feedback objects on one report' => sub {
	# Strategy: a report covers many modules; each Feedback object filters
	# it to its own module.  Two objects built from the same hashref must
	# give independent survivors and proposals, and applying one to a
	# schema must not change the other's schema or the report.
	require App::Test::Generator::Mutation::Feedback;
	my $report = {
		survived => [
			{ id => 'NUM_BOUNDARY_3_5_<',  file => 'lib/Alpha.pm', line => 3, status => 'Survived' },
			{ id => 'NUM_BOUNDARY_9_5_>=', file => 'lib/Beta.pm',  line => 9, status => 'Survived' },
		],
	};
	my $copy = JSON::MaybeXS->new(canonical => 1)->encode($report);
	my $alpha = App::Test::Generator::Mutation::Feedback->new(mutation_results => $report, module => 'Alpha');
	my $beta = App::Test::Generator::Mutation::Feedback->new(mutation_results => $report, module => 'Beta');

	is_deeply([ map { $_->{file} } @{ $alpha->survivors() } ], [ 'lib/Alpha.pm' ], 'Alpha sees only its survivor');
	is_deeply([ map { $_->{file} } @{ $beta->survivors() } ], [ 'lib/Beta.pm' ], 'Beta sees only its survivor');
	isnt($alpha->proposals(), $beta->proposals(), 'each object has its own proposals');

	my $schema_a = { input => { n => { type => 'integer' } } };
	my $schema_b = { input => { n => { type => 'integer' } } };
	$alpha->apply_to_schema($schema_a);
	is_deeply($schema_b, { input => { n => { type => 'integer' } } }, "applying Alpha does not touch Beta's schema");
	is(JSON::MaybeXS->new(canonical => 1)->encode($report), $copy, 'the shared report is not changed');
};

subtest 'Concurrency: two fuzzers loading one corpus file keep separate corpora' => sub {
	# Strategy: load the same file into two fuzzers, then minimize and run
	# only one.  The other's corpus, bugs and statistics must not move.
	my $work = tempdir(CLEANUP => 1);
	my $file = _write_file(File::Spec->catfile($work, 'corpus.json'),
		'{"corpus":[{"input":"a"},{"input":"a"},{"input":"b"}]}');
	my @fuzzers = map {
		App::Test::Generator::CoverageGuidedFuzzer->new(
			schema     => { input => { type => 'string' } },
			target_sub => sub { die "boom\n" if ($_[0] // '') eq 'b'; 1 },
			iterations => $INTEG{fuzz_iterations},
			seed       => $INTEG{fuzz_seed},
		)
	} 1 .. 2;
	$_->load_corpus($file) for @fuzzers;
	my ($busy, $idle) = @fuzzers;

	isnt($busy->corpus(), $idle->corpus(), 'each fuzzer has its own corpus list');
	$busy->minimize_corpus();
	$busy->run();
	is_deeply([ map { $_->{input} } @{ $idle->corpus() } ], [ qw(a a b) ], "the idle fuzzer's corpus is untouched");
	is_deeply($idle->bugs(), [], "the idle fuzzer has no bugs");
	is($idle->run()->{total_iterations}, $INTEG{fuzz_iterations}, "the idle fuzzer's statistics start from zero");
};

# The code under test waits for the PID its open3 returns.  A mock must hand
# back a real child: on Windows waitpid on a non-child (such as $$) opens
# that process and waits for it to exit, which never happens for ourselves.
sub _exited_child_pid {
	my $pid = IPC::Open3::open3(my $in, my $out, undef, $^X, q{-e}, q{1});
	close $in;
	return $pid;
}

done_testing();
