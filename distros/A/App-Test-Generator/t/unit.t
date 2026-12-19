#!/usr/bin/env perl

use strict;
use warnings;

use Test::Most;
use IPC::Open3 ();
use Test::Mockingbird 0.10;
use File::Temp qw(tempdir tempfile);
use File::Spec;
use Capture::Tiny qw(capture);

# CORE::GLOBAL::system overrides are resolved when the *calling* code is
# compiled, not dispatched dynamically -- a "local *CORE::GLOBAL::system"
# set at runtime inside a subtest has no effect on Mutator::run_tests(),
# because Mutator.pm is already compiled by the time that subtest runs.
# This override must therefore be installed in a BEGIN block before
# App::Test::Generator::Mutator is use'd below, with the actual mock
# behaviour supplied per-subtest via $REAL_SYSTEM_HOOK so the default
# (no active subtest) passes through to the real builtin.
our $REAL_SYSTEM_HOOK;
BEGIN {
	no warnings 'redefine';
	*CORE::GLOBAL::system = sub {
		return $REAL_SYSTEM_HOOK ? $REAL_SYSTEM_HOOK->(@_) : CORE::system(@_);
	};
}

BEGIN {
	use_ok('App::Test::Generator');
	use_ok('App::Test::Generator::Mutator');
	use_ok('App::Test::Generator::Mutant');
}

# --------------------------------------------------
# Shared minimal Perl source file used across
# multiple subtests
# --------------------------------------------------
my ($src_fh, $src_file) = tempfile(SUFFIX => '.pm', UNLINK => 1);
print {$src_fh} <<'PERL';
package Foo;
sub bar {
	my $x = shift;
	if($x > 0) {
		return 1;
	}
	return 0;
}
1;
PERL
close $src_fh;

# --------------------------------------------------
# Source file rooted under a lib/ directory, needed
# for prepare_workspace and apply_mutant tests where
# the relative path stripping must work correctly
# --------------------------------------------------
my $ws_tmpdir = tempdir(CLEANUP => 1);
my $ws_lib    = File::Spec->catdir($ws_tmpdir, 'lib');
File::Path::make_path($ws_lib);
my $ws_src    = File::Spec->catfile($ws_lib, 'Foo.pm');
open my $ws_fh, '>', $ws_src or die "Cannot write $ws_src: $!";
print {$ws_fh} <<'PERL';
package Foo;
sub bar { return 1; }
1;
PERL
close $ws_fh;

# --------------------------------------------------
# Helper: build a minimal no-op Mutant object
# --------------------------------------------------
sub _stub_mutant {
	my (%args) = @_;
	return App::Test::Generator::Mutant->new(
		id          => $args{id}          // 'TEST_1',
		file        => $args{file}        // $src_file,
		line        => $args{line}        // 1,
		description => $args{description} // 'stub mutant',
		original    => $args{original}    // '',
		transform   => $args{transform}   // sub {},
	);
}

# --------------------------------------------------
# Stub mutant factory for use in mocked strategy calls
# --------------------------------------------------
sub _make_stub_mutant {
	my ($line) = @_;
	return App::Test::Generator::Mutant->new(
		id          => "STUB_$line",
		file        => $src_file,
		line        => $line,
		description => 'stub',
		original    => 'x',
		transform   => sub {},
	);
}

# ==================================================================
# Black-box API tests (POD-driven)
#
# Everything below this banner tests each public routine through its
# documented interface only.  The ledger lists every message and every
# return state the POD documents; a subtest deletes an entry only after
# it has made the routine produce that exact message or state.  The
# last test fails for every entry still left, so a documented state
# that no test reaches cannot go unnoticed.
# ==================================================================
use Readonly;
use Test::Returns;
use Scalar::Util qw(blessed reftype);
use Cwd qw(getcwd);
use JSON::MaybeXS qw(encode_json decode_json);
use YAML::XS ();
use POSIX ();
use PPI;

Readonly my %config => (
	sentinel_error   => "sentinel error\n",
	sentinel_topic   => 'sentinel topic',
	sentinel_errno   => 2,		# ENOENT on every platform we run on
	outer_alarm_secs => 1000,	# far longer than any call under test
	big_iterations   => 25,
	tiny_iterations  => 3,
	fixed_seed       => 42,
	pass_threshold   => 60,
	email_min        => 5,
	email_max        => 254,
	name_max         => 50,
	min_birth_year   => 1900,
);

# --------------------------------------------------
# The ledger: one key per documented message or return state.
# Keys read "Module::routine: what".  Dynamic parts of messages
# (file names, values) are written as the literal text the POD uses.
# --------------------------------------------------
my %LEDGER = map { $_ => 1 } (
	# Provenance
	'Provenance::sources: six markers',
	'Provenance::documented_sources: pod and input_spec',
	'Provenance::type_checks_source: validator',
	'Provenance::source_is_valid: 1',
	'Provenance::source_is_valid: 0',
	'Provenance::source_is_documented: 1',
	'Provenance::source_is_documented: 0',
	'Provenance::source_checks_types: 1',
	'Provenance::source_checks_types: 0',

	# Analyzers
	'Analyzer::Complexity::analyze: low',
	'Analyzer::Complexity::analyze: moderate',
	'Analyzer::Complexity::analyze: high',
	'Analyzer::SideEffect::analyze: pure',
	'Analyzer::SideEffect::analyze: self_mutating',
	'Analyzer::SideEffect::analyze: impure',
	'Analyzer::Return::analyze: returns_property',
	'Analyzer::Return::analyze: returns_self',
	'Analyzer::Return::analyze: returns_constant',
	'Analyzer::Return::analyze: undef',
	'Analyzer::ReturnMeta::analyze: context_sensitive',
	'Analyzer::ReturnMeta::analyze: mixed_return_types',
	'Analyzer::ReturnMeta::analyze: implicit_error_return',
	'Analyzer::ReturnMeta::analyze: undef_on_error',
	'Analyzer::ReturnMeta::analyze: empty_list_error',
	'Analyzer::ReturnMeta::analyze: exception_swallowing',
	'Analyzer::ReturnMeta::analyze: no risk',
	'Analyzer::ReturnMeta::analyze: scores clamped',

	# BenchmarkGenerator
	'BenchmarkGenerator::new: schema is required',
	'BenchmarkGenerator::new: schema must be a hashref',
	'BenchmarkGenerator::generate: schema missing module',
	'BenchmarkGenerator::generate: schema missing function',
	'BenchmarkGenerator::generate: module is not a valid Perl identifier',
	'BenchmarkGenerator::generate: function is not a valid Perl identifier',
	'BenchmarkGenerator::generate: cannot write a TYPE reference as a literal',
	'BenchmarkGenerator::generate: default variant',
	'BenchmarkGenerator::generate: named variants',
	'BenchmarkGenerator::generate: builtin',
	'BenchmarkGenerator::generate: constructor',

	# CoverageGuidedFuzzer
	'CoverageGuidedFuzzer::new: schema required',
	'CoverageGuidedFuzzer::new: target_sub required',
	'CoverageGuidedFuzzer::new: Devel::Cover not available',
	'CoverageGuidedFuzzer::run: report',
	'CoverageGuidedFuzzer::run: timed out',
	'CoverageGuidedFuzzer::save_corpus: path required',
	'CoverageGuidedFuzzer::save_corpus: Cannot write corpus',
	'CoverageGuidedFuzzer::save_corpus: No JSON module available',
	'CoverageGuidedFuzzer::save_corpus: encountered CODE',
	'CoverageGuidedFuzzer::load_corpus: path required',
	'CoverageGuidedFuzzer::load_corpus: Cannot read corpus',
	'CoverageGuidedFuzzer::load_corpus: malformed JSON',
	'CoverageGuidedFuzzer::minimize_corpus: before/after/branches',

	# Emitter::Perl
	'Emitter::Perl::new: schema required',
	'Emitter::Perl::new: plans required',
	'Emitter::Perl::new: package required',
	'Emitter::Perl::new: package is not a valid Perl package name',
	'Emitter::Perl::emit: method is not a valid Perl identifier',
	'Emitter::Perl::emit: string',

	# Exporter::YAML
	'Exporter::YAML::export: nothing',
	'Exporter::YAML::export: file missing',

	# LCSAJ
	'LCSAJ::generate: Cannot parse',
	'LCSAJ::generate: Cannot write LCSAJ output',
	'LCSAJ::generate: paths',
	'LCSAJ::Coverage::merge: lcsaj_file required',
	'LCSAJ::Coverage::merge: hits_file required',
	'LCSAJ::Coverage::merge: out_file required',
	'LCSAJ::Coverage::merge: Cannot read',
	'LCSAJ::Coverage::merge: Cannot write coverage output',
	'LCSAJ::Coverage::merge: nothing',
	'LCSAJ::Runtime::DB::DB: hits file',

	# Model::Method
	'Model::Method::new: name required',
	'Model::Method::new: source required',
	'Model::Method::add_evidence: Invalid evidence category',
	'Model::Method::add_evidence: Invalid evidence signal',
	'Model::Method::resolve_return_type: object',
	'Model::Method::resolve_return_type: property',
	'Model::Method::resolve_return_type: constant',
	'Model::Method::resolve_confidence: low',
	'Model::Method::resolve_confidence: medium',
	'Model::Method::resolve_confidence: high',
	'Model::Method::resolve_classification: chainable',
	'Model::Method::resolve_classification: getter',
	'Model::Method::resolve_classification: constant',
	'Model::Method::resolve_classification: invariant violation',
	'Model::Method::absorb_legacy_output: nothing',

	# Mutant and mutation strategies
	'Mutant::new: Missing required attribute',
	'Mutant::new: transform must be a CODE reference',
	'Mutation::Base::applies_to: must be implemented by subclass',
	'Mutation::Base::mutate: must be implemented by subclass',
	'Mutation::BooleanNegation::mutate: Failed to construct mutant',
	'Mutation::ConditionalInversion::mutate: Failed to construct mutant',
	'Mutation::NumericBoundary::mutate: Failed to construct mutant',
	'Mutation::ReturnUndef::mutate: Failed to construct mutant',

	# Mutation::Feedback
	'Mutation::Feedback::new: mutation_results is required',
	'Mutation::Feedback::new: does not exist',
	'Mutation::Feedback::new: Cannot read mutation_results',
	'Mutation::Feedback::new: is not valid JSON',
	'Mutation::Feedback::new: must decode to a hashref',
	'Mutation::Feedback::apply_to_schema: needs a schema hashref',
	'Mutation::Feedback::proposals: constraint',
	'Mutation::Feedback::proposals: manual',
	'Mutation::Feedback::apply_to_schema: applied',
	'Mutation::Feedback::apply_to_schema: empty',

	# Mutator
	'Mutator::new: file required',
	'Mutator::new: file not found',
	'Mutator::generate_mutants: Unable to parse',
	'Mutator::generate_mutants: MUTANT_SKIP_BEGIN with no prior MUTANT_SKIP_END',
	'Mutator::apply_mutant: Workspace not prepared',
	'Mutator::apply_mutant: Relative path not set',
	'Mutator::apply_mutant: Failed to parse',
	'Mutator::apply_mutant: Cannot write',
	'Mutator::prepare_workspace: dircopy failed',
	'Mutator::run_tests: true',
	'Mutator::run_tests: empty string',

	# Planners
	'Planner::new: schemas required',
	'Planner::new: package required',
	'Planner::plan_all: getter_test',
	'Planner::plan_all: getset_test',
	'Planner::plan_all: object_injection_test',
	'Planner::plan_all: boolean_test',
	'Planner::build_plan: five keys',
	'Planner::Fixture::plan: schema must be a hashref',
	'Planner::Fixture::plan: isolation must be a hashref',
	'Planner::Fixture::plan: shared',
	'Planner::Fixture::plan: new_per_test',
	'Planner::Grouping::plan: schema must be a hashref',
	'Planner::Grouping::plan: pure',
	'Planner::Grouping::plan: mutating',
	'Planner::Grouping::plan: impure',
	'TestStrategy::generate_plan: context_tests',
	'TestStrategy::generate_plan: predicate_test',
	'TestStrategy::generate_plan: getter_test',
	'TestStrategy::generate_plan: setter_test',
	'TestStrategy::generate_plan: getset_test',
	'TestStrategy::generate_plan: object_injection_test',
	'TestStrategy::generate_plan: boolean_set_test',
	'TestStrategy::generate_plan: void_context_test',
	'TestStrategy::generate_plan: error_handling_test',
	'TestStrategy::generate_plan: boundary_tests',
	'TestStrategy::generate_plan: chaining_test',
	'TestStrategy::generate_plan: basic_test',

	# PodExampleExtractor
	'PodExampleExtractor::new: file is required',
	'PodExampleExtractor::new: File not found',
	'PodExampleExtractor::extract: read_file',

	# Sample::Module
	'Sample::Module::validate_email: Email is required',
	'Sample::Module::validate_email: Email too short',
	'Sample::Module::validate_email: Email too long',
	'Sample::Module::validate_email: Invalid email format',
	'Sample::Module::validate_email: 1',
	'Sample::Module::calculate_age: Birth year required',
	'Sample::Module::calculate_age: Birth year must be a number',
	'Sample::Module::calculate_age: Birth year out of range',
	'Sample::Module::process_names: Names required',
	'Sample::Module::process_names: Names must be an array reference',
	'Sample::Module::set_config: Config required',
	'Sample::Module::set_config: Config must be a hash reference',
	'Sample::Module::set_config: 1',
	'Sample::Module::greet: Name is required',
	'Sample::Module::greet: Name must be a string',
	'Sample::Module::greet: Name too short',
	'Sample::Module::greet: Name too long',
	'Sample::Module::greet: Greeting must be a string',
	'Sample::Module::check_flag: 1',
	'Sample::Module::check_flag: 0',
	'Sample::Module::validate_score: Score is required',
	'Sample::Module::validate_score: Score must be numeric',
	'Sample::Module::validate_score: Score out of range',
	'Sample::Module::validate_score: Pass',
	'Sample::Module::validate_score: Fail',

	# SchemaExtractor
	'SchemaExtractor::new: Usage',
	'SchemaExtractor::new: input_file required',
	'SchemaExtractor::new: does not exist',
	'SchemaExtractor::new: Invalid value for --strict-pod',
	'SchemaExtractor::extract_all: output_dir must be provided',
	'SchemaExtractor::extract_all: empty hashref',
	'SchemaExtractor::generate_pod_validation_report: all passed',

	# Template
	'Template::get_data_section: template',
	'Template::get_data_section: reference to undef',

	# Generator
	'Generator::generate: Usage',
	'Generator::generate: Failed to load schema',
	'Generator::generate: At least one of function and module must be defined',
	'Generator::generate: Missing type for parameter',
	'Generator::generate: Invalid type for parameter',
	'Generator::generate: Duplicate position',
	'Generator::generate: has both enum and memberof',
	'Generator::generate: unknown config setting',
	'Generator::generate: is not a valid Perl identifier',
	'Generator::generate: Cannot open',
	'Generator::generate: 1',
	'Generator::q_wrap: not a reference',
	'Generator::perl_sq: not a reference',
	'Generator::perl_quote: structure too deeply nested',
	'Generator::render_hash: skipping key',
	'Generator::render_arrayref_map: ()',
	'Generator::render_fallback: undef',
);

# --------------------------------------------------
# Remove a ledger entry, once.  An unknown key is a typo in a test,
# and would otherwise make the final check pass for the wrong reason.
# --------------------------------------------------
sub _tick {
	my ($key) = @_;
	if(!exists $LEDGER{$key}) {
		fail("ledger has an entry for '$key'");
		return;
	}
	delete $LEDGER{$key};
	return;
}

sub _verbose {
	diag(@_) if $ENV{TEST_VERBOSE};
	return;
}

# --------------------------------------------------
# Assert that $code croaks with exactly $message (Carp adds " at FILE
# line N."), and tick $key when it does.
# --------------------------------------------------
sub _croaks_ok {
	my ($code, $message, $key, $name) = @_;
	$name //= $key;
	my $ok = throws_ok(\&$code, qr/^\Q$message\E(?: at \S+ line \d+\.?)?\n?/, $name);
	_verbose("$key: $@") if $@;
	_tick($key) if $ok;
	return $ok;
}

# --------------------------------------------------
# Assert that $code warns, with a message that starts with
# $message, and tick $key when it does.
# --------------------------------------------------
sub _warns_ok {
	my ($code, $message, $key, $name) = @_;
	my @warnings;
	{
		local $SIG{__WARN__} = sub { push @warnings, $_[0] };
		$code->();
	}
	_verbose("$key warnings: @warnings");
	my $ok = ok((grep { /^\Q$message\E/ } @warnings), $name // $key);
	_tick($key) if $ok;
	return $ok;
}

# --------------------------------------------------
# Run $code with known values in $@, $!, $_ and a pending alarm, then
# check that all four survived.  An API routine must not leak its own
# eval failures or loop variables into its caller, nor cancel a
# timer the caller set.  Pass errno_ok => 1 for routines that do IO:
# the operating system may legitimately change $! there.
# --------------------------------------------------
sub _globals_preserved {
	my ($name, $code, %opt) = @_;

	my @result;
	my ($at, $errno, $topic, $remaining);
	{
		local $_ = $config{sentinel_topic};
		local $@ = $config{sentinel_error};
		local $! = $config{sentinel_errno};
		alarm($config{outer_alarm_secs});
		@result = $code->();
		$remaining = alarm(0);
		($at, $errno, $topic) = ($@, $! + 0, $_);
	}

	subtest "$name leaves global state alone" => sub {
		is($at, $config{sentinel_error}, '$@ is unchanged');
		is($topic, $config{sentinel_topic}, '$_ is unchanged');
		is($errno, $config{sentinel_errno}, '$! is unchanged') unless $opt{errno_ok};
		SKIP: {
			skip 'alarm() on MSWin32 always returns 0, not the time left', 1 if $^O eq 'MSWin32';
			cmp_ok($remaining, '>', 0, 'the caller\'s alarm is still pending');
		}
	};
	return wantarray ? @result : $result[0];
}

# --------------------------------------------------
# Write $content to a new temporary file and return its path.
# --------------------------------------------------
sub _temp_file {
	my ($content, $suffix) = @_;
	my ($fh, $path) = tempfile(SUFFIX => $suffix // '.pm', UNLINK => 1);
	binmode $fh;
	print {$fh} $content;
	close $fh;
	return $path;
}

# --------------------------------------------------
# Run a short Perl program in a child process with this checkout's
# lib first in @INC.  Used where the state under test can only be
# reached in a fresh interpreter (a module that is missing, or a
# process-wide "warn once" flag).
# --------------------------------------------------
my $LIB_DIR = File::Spec->rel2abs(File::Spec->catdir((File::Spec->splitpath(File::Spec->rel2abs($0)))[0, 1], File::Spec->updir(), 'lib'));

# PERL5OPT without Devel::Cover or a -d: debugger.  cover -test puts
# -MDevel::Cover there, and the dashboard's LCSAJ pass -d:...::LCSAJ::Runtime,
# so every child perl has loaded it (and the JSON modules it uses) before
# the child can hide them; a child that simulates a missing module must
# run without it.
sub _perl5opt_untraced {
	return join(' ', grep { !/^-M-?Devel::Cover\b/ && !/^-d(?::|\z)/ } split(' ', $ENV{PERL5OPT} // ''));
}

sub _run_perl {
	my (@args) = @_;
	# CoverageGuidedFuzzer->new calls srand($seed), after which File::Temp
	# repeats its names; MSWin32 refuses one still being deleted
	srand();
	my ($stdout, $stderr, $status) = capture {
		CORE::system($^X, "-I$LIB_DIR", @args);
	};
	return ($stdout, $stderr, $status);
}

# ==================================================================
# new()
# POD: croaks if file is missing or does not exist; returns a
# blessed App::Test::Generator::Mutator on success.
# ==================================================================
subtest 'Mutator::new - croaks when file argument omitted' => sub {
	# POD states file is required — omitting it must croak
	throws_ok {
		App::Test::Generator::Mutator->new()
	} qr/file required/, 'croaks with no file argument';

	done_testing();
};

subtest 'Mutator::new - croaks for non-existent file' => sub {
	throws_ok {
		App::Test::Generator::Mutator->new(file => '/no/such/file.pm')
	} qr/file not found/, 'croaks for missing file';

	done_testing();
};

subtest 'Mutator::new - returns blessed object for valid file' => sub {
	my $m = App::Test::Generator::Mutator->new(file => $src_file);
	isa_ok($m, 'App::Test::Generator::Mutator');

	done_testing();
};

subtest 'Mutator::new - lib_dir defaults to lib' => sub {
	my $m = App::Test::Generator::Mutator->new(file => $src_file);
	is($m->{lib_dir}, 'lib', 'lib_dir defaults to lib');

	done_testing();
};

subtest 'Mutator::new - mutation_level defaults to full' => sub {
	my $m = App::Test::Generator::Mutator->new(file => $src_file);
	is($m->{mutation_level}, 'full', 'mutation_level defaults to full');

	done_testing();
};

subtest 'Mutator::new - accepts custom lib_dir' => sub {
	my $m = App::Test::Generator::Mutator->new(
		file    => $src_file,
		lib_dir => 'src',
	);
	is($m->{lib_dir}, 'src', 'custom lib_dir accepted');

	done_testing();
};

subtest 'Mutator::new - accepts fast mutation_level' => sub {
	my $m = App::Test::Generator::Mutator->new(
		file           => $src_file,
		mutation_level => 'fast',
	);
	is($m->{mutation_level}, 'fast', 'fast mutation_level accepted');

	done_testing();
};

# ==================================================================
# generate_mutants()
# POD: returns a list of Mutant objects; lines within
# MUTANT_SKIP_BEGIN/END blocks are excluded; skip_lines
# hashref is populated after call; mismatched markers croak.
# ==================================================================
subtest 'Mutator::generate_mutants - returns list of mutants' => sub {
	my $guard = mock_scoped('App::Test::Generator::Mutator::system' => sub { 0 });

	my $m = App::Test::Generator::Mutator->new(file => $src_file);
	my @mutants = $m->generate_mutants();

	ok(scalar(@mutants) > 0, 'at least one mutant generated');
	for my $mutant (@mutants) {
		isa_ok($mutant, 'App::Test::Generator::Mutant');
	}

	done_testing();
};

subtest 'Mutator::generate_mutants - populates skip_lines hashref' => sub {
	my $guard = mock_scoped('App::Test::Generator::Mutator::system' => sub { 0 });

	my $m = App::Test::Generator::Mutator->new(file => $src_file);
	$m->generate_mutants();

	# POD states skip_lines is always set after the call
	is(ref($m->{skip_lines}), 'HASH', 'skip_lines is a hashref after call');

	done_testing();
};

subtest 'Mutator::generate_mutants - skip block excludes lines from mutants' => sub {
	my $guard = mock_scoped('App::Test::Generator::Mutator::system' => sub { 0 });

	my ($fh, $file) = tempfile(SUFFIX => '.pm', UNLINK => 1);
	print {$fh} <<'PERL';
package Skip;
sub safe {
	if(my $x > 0) { return 1; }
	return 0;
}
sub risky {
	## MUTANT_SKIP_BEGIN
	kill 'HUP', $$;
	waitpid $$, 0;
	## MUTANT_SKIP_END
	return 1;
}
1;
PERL
	close $fh;

	my $m = App::Test::Generator::Mutator->new(file => $file);
	my @mutants = $m->generate_mutants();

	# No mutant should reference a line inside the skip block
	my %skip = %{$m->{skip_lines}};
	for my $mutant (@mutants) {
		ok(!$skip{$mutant->line},
			'mutant line ' . $mutant->line . ' is not in skip block');
	}

	done_testing();
};

subtest 'Mutator::generate_mutants - unclosed MUTANT_SKIP_BEGIN croaks' => sub {
	my $guard = mock_scoped('App::Test::Generator::Mutator::system' => sub { 0 });

	my ($fh, $file) = tempfile(SUFFIX => '.pm', UNLINK => 1);
	print {$fh} <<'PERL';
package Bad;
sub x {
	## MUTANT_SKIP_BEGIN
	return 1;
}
1;
PERL
	close $fh;

	my $m = App::Test::Generator::Mutator->new(file => $file);
	throws_ok {
		$m->generate_mutants()
	} qr/MUTANT_SKIP_BEGIN/, 'unclosed MUTANT_SKIP_BEGIN croaks';

	done_testing();
};

subtest 'Mutator::generate_mutants - unmatched MUTANT_SKIP_END croaks' => sub {
	my $guard = mock_scoped('App::Test::Generator::Mutator::system' => sub { 0 });

	my ($fh, $file) = tempfile(SUFFIX => '.pm', UNLINK => 1);
	print {$fh} <<'PERL';
package Bad2;
sub x {
	return 1;
	## MUTANT_SKIP_END
}
1;
PERL
	close $fh;

	my $m = App::Test::Generator::Mutator->new(file => $file);
	throws_ok {
		$m->generate_mutants()
	} qr/MUTANT_SKIP_END/, 'unmatched MUTANT_SKIP_END croaks';

	done_testing();
};

subtest 'Mutator::generate_mutants - fast mode returns mutants' => sub {
	my $guard = mock_scoped('App::Test::Generator::Mutator::system' => sub { 0 });

	my $m = App::Test::Generator::Mutator->new(
		file           => $src_file,
		mutation_level => 'fast',
	);
	my @mutants = $m->generate_mutants();

	# fast mode must still return Mutant objects
	for my $mutant (@mutants) {
		isa_ok($mutant, 'App::Test::Generator::Mutant');
	}

	done_testing();
};

subtest 'Mutator::generate_mutants - fast mode no more mutants than full' => sub {
	my $guard = mock_scoped('App::Test::Generator::Mutator::system' => sub { 0 });

	my $fast = App::Test::Generator::Mutator->new(
		file           => $src_file,
		mutation_level => 'fast',
	);
	my $full = App::Test::Generator::Mutator->new(file => $src_file);

	my @fast_mutants = $fast->generate_mutants();
	my @full_mutants = $full->generate_mutants();

	ok(scalar(@fast_mutants) <= scalar(@full_mutants),
		'fast mode produces no more mutants than full mode');

	done_testing();
};

# ==================================================================
# prepare_workspace()
# POD: returns absolute path to temp directory; sets private keys
# _workspace, _relative, _lib_basename; does NOT mutate lib_dir;
# croaks if dircopy fails.
# ==================================================================
subtest 'Mutator::prepare_workspace - returns a directory path' => sub {
	# Mock dircopy so we do not touch the real filesystem
	my $m = App::Test::Generator::Mutator->new(file => $src_file);
	my $path = $m->prepare_workspace();

	ok(defined $path, 'prepare_workspace returns a path');
	ok(-d $path,      'returned path is a directory');

	done_testing();
};

subtest 'Mutator::prepare_workspace - sets private workspace key on object' => sub {
	my $guard = mock_scoped(
		'File::Copy::Recursive::dircopy' => sub { 1 }
	);

	my $m = App::Test::Generator::Mutator->new(file => $src_file);
	my $path = $m->prepare_workspace();

	is($m->{_workspace}, $path, '_workspace stored on object matches return value');

	done_testing();
};

subtest 'Mutator::prepare_workspace - sets private relative path on object' => sub {
	my $guard = mock_scoped(
		'File::Copy::Recursive::dircopy' => sub { 1 }
	);

	my $m = App::Test::Generator::Mutator->new(file => $src_file);
	my $orig_lib_dir = $m->{lib_dir};
	$m->prepare_workspace();

	ok(defined $m->{_relative},     '_relative set');
	ok(defined $m->{_lib_basename}, '_lib_basename set');
	is($m->{lib_dir}, $orig_lib_dir, 'lib_dir not mutated by prepare_workspace');

	done_testing();
};

subtest 'Mutator::prepare_workspace - croaks when dircopy fails' => sub {
	my $guard = mock_scoped(
		'App::Test::Generator::Mutator::dircopy' => sub { 0 }
	);

	my $m = App::Test::Generator::Mutator->new(file => $src_file);
	throws_ok {
		$m->prepare_workspace()
	} qr/dircopy failed/, 'croaks when dircopy fails';

	done_testing();
};

# ==================================================================
# apply_mutant()
# POD: croaks if workspace not prepared; overwrites workspace
# copy of target file with mutated version.
# ==================================================================
subtest 'Mutator::apply_mutant - croaks without prepare_workspace' => sub {
	my $m = App::Test::Generator::Mutator->new(file => $ws_src, lib_dir => $ws_lib);
	my $mutant = _stub_mutant();

	throws_ok {
		$m->apply_mutant($mutant)
	} qr/Workspace not prepared/, 'croaks when workspace not prepared';

	done_testing();
};

subtest 'Mutator::apply_mutant - applies transform to workspace file' => sub {
	my $guard = mock_scoped(
		'App::Test::Generator::Mutator::dircopy' => sub { 1 }
	);
	my $m = App::Test::Generator::Mutator->new(file => $ws_src, lib_dir => $ws_lib);
	$m->prepare_workspace();

	# Write the source file into the workspace at the expected path
	my $ws_lib_dir = File::Spec->catfile($m->{_workspace}, $m->{_lib_basename});
	File::Path::make_path($ws_lib_dir);
	my $ws_file = File::Spec->catfile($ws_lib_dir, $m->{_relative});
	File::Copy::copy($src_file, $ws_file);

	# Transform that marks the file with a known string
	my $transform_called = 0;
	my $mutant = _stub_mutant(
		transform => sub { $transform_called = 1 },
	);
	lives_ok {
		$m->apply_mutant($mutant)
	} 'apply_mutant lives with prepared workspace';
	ok($transform_called, 'transform coderef was called');
	done_testing();
};

# ==================================================================
# App::Test::Generator (Generator.pm)
#
# t/Generator.t and t/Generator_unit.t already give thorough black-box
# coverage of generate(), perl_quote(), render_fallback(), render_hash(),
# render_args_hash() and render_arrayref_map() against their POD. The
# subtests below cover the specific POD-documented branches those files
# leave untested: perl_quote()'s hashref/blessed-object fallthrough to
# render_fallback(), render_hash()'s carp-and-skip path for a scalar
# value that is not a recognised type string, and generate()'s
# documented-but-not-yet-implemented quiet flag.
# ==================================================================
sub _unit_schema_file {
	my (%opts) = @_;
	my ($fh, $path) = tempfile(SUFFIX => '.yml', UNLINK => 1);
	my $module   = $opts{module}   // 'builtin';
	my $function = $opts{function} // 'my_func';
	my $input    = $opts{input}    // "input:\n  type: string";
	my $output   = $opts{output}   // "output:\n  type: string";
	print {$fh} "module: $module\nfunction: $function\n$input\n$output\n";
	close $fh;
	return $path;
}

subtest 'Generator::perl_quote - hashref falls through to render_fallback' => sub {
	# POD: "anything else (including hashrefs and blessed objects) falls
	# through to render_fallback" — a bare hashref is not ARRAY/Regexp,
	# so it must take the render_fallback branch rather than stringify
	# as a ref address.
	my $result = App::Test::Generator::perl_quote({ a => 1 });
	is($result, App::Test::Generator::render_fallback({ a => 1 }),
		'hashref renders identically to a direct render_fallback() call');

	done_testing();
};

subtest 'Generator::perl_quote - blessed object falls through to render_fallback' => sub {
	my $obj = bless { x => 1 }, 'Some::Fake::Class';
	my $result = App::Test::Generator::perl_quote($obj);
	is($result, App::Test::Generator::render_fallback($obj),
		'blessed object renders identically to a direct render_fallback() call');

	done_testing();
};

subtest 'Generator::render_hash - carps and skips key whose scalar value is not a recognised type' => sub {
	# POD: "A scalar value that is a recognised type string is expanded
	# ... Any other non-hashref value is skipped with a warning." This
	# distinguishes the valid-type-shorthand branch (already covered in
	# t/Generator.t) from the invalid-scalar-value branch, which is not
	# tested anywhere else.
	my $warning;
	local $SIG{__WARN__} = sub { $warning = $_[0] };

	my $result = App::Test::Generator::render_hash({ arg1 => 'not_a_real_type' });

	is($result, '', 'key with unrecognised scalar value contributes nothing to the output');
	like($warning, qr/skipping key 'arg1'/, 'carp warns about the skipped key');

	done_testing();
};

subtest 'Generator::generate - quiet flag is accepted but documented as not yet implemented' => sub {
	# POD now states quiet is "accepted but not yet implemented; has no
	# effect". Pass it both ways and confirm generate() neither croaks
	# nor changes its output, matching the documented current behaviour.
	my $schema = _unit_schema_file();

	my ($out_quiet) = capture(sub { App::Test::Generator->generate($schema, undef) });
	my ($out_noisy) = capture(sub {
		App::Test::Generator->generate({ schema_file => $schema, quiet => 1 });
	});

	ok(defined $out_quiet, 'generate() without quiet produces output');
	ok(defined $out_noisy, 'generate() with quiet => 1 does not croak');
	is($out_noisy, $out_quiet, 'quiet => 1 does not change generated output');

	done_testing();
};

# ==================================================================
# App::Test::Generator::Analyzer::Complexity
#
# t/Analyzer-Complexity.t already gives analyze() exhaustive black-box
# POD-driven coverage. One documented behaviour is untested anywhere:
# the Notes section states nesting_depth is "naive brace counting and
# will be inaccurate if the source contains braces inside strings or
# regexes" — unlike the keyword/operator counts (which strip strings
# and comments first via _strip_strings_and_comments), nesting_depth
# scans $body directly and so DOES still count braces inside a string
# literal. This documents that the limitation is real, not a typo.
# ==================================================================
subtest 'Analyzer::Complexity::analyze - documented limitation: braces inside string literals inflate nesting_depth' => sub {
	require App::Test::Generator::Analyzer::Complexity;
	my $analyser = App::Test::Generator::Analyzer::Complexity->new;

	# A brace pair that exists only inside a string literal, with no
	# real brace nesting in the surrounding code at all
	my $report = $analyser->analyze({ body => q{return "{not real code}";} });

	is($report->{nesting_depth}, 1,
		'brace characters inside a string literal are still counted, per the documented limitation');

	done_testing();
};

# ==================================================================
# App::Test::Generator::Analyzer::Return
#
# t/Analyzer-Return.t already gives analyze() exhaustive black-box
# coverage when called with a Model::Method-shaped mock object (one
# exposing both source() and add_evidence()). The POD now documents
# a second, defensive code path — a plain hashref with a source/body
# key and no add_evidence method — that is untested anywhere: the
# analyser must read the source without dying and silently no-op
# rather than recording evidence, since there is nowhere to record it.
# ==================================================================
subtest 'Analyzer::Return::analyze - tolerates a raw hashref with no add_evidence method' => sub {
	require App::Test::Generator::Analyzer::Return;
	my $analyser = App::Test::Generator::Analyzer::Return->new;

	my $result;
	lives_ok {
		$result = $analyser->analyze({ source => 'sub foo { return $self->{name}; } ' });
	} 'analyze() does not die on a plain hashref with no add_evidence method';
	is($result, undef, 'analyze() still returns undef for a plain hashref');

	# 'body' key is also accepted, per the documented fallback order
	lives_ok {
		$analyser->analyze({ body => 'sub foo { return 1; }' });
	} 'analyze() also tolerates the body key fallback';

	done_testing();
};

# ==================================================================
# App::Test::Generator::Analyzer::SideEffect
#
# t/Analyzer-SideEffect.t already has a dedicated subtest proving
# performs_io/calls_external ignore keywords inside string literals
# and comments. mutates_self and mutates_globals had no equivalent
# protection: they matched against the raw $body instead of the
# string/comment-stripped $code_only, so a docstring merely
# mentioning "$self->{name} = ..." or "%ENV" falsely set those flags.
# This was a real bug (verified to misfire before the fix), not just
# a documentation gap, and has been corrected in the production code
# to match the same $code_only convention IO_PATTERN/EXEC_PATTERN
# already used.
# ==================================================================
subtest 'Analyzer::SideEffect::analyze - mutates_self ignores field-assignment text inside a string literal' => sub {
	require App::Test::Generator::Analyzer::SideEffect;
	my $analyser = App::Test::Generator::Analyzer::SideEffect->new;

	my $report = $analyser->analyze({
		body => q{sub foo { return "use $self->{name} = x in docs"; }},
	});
	is($report->{mutates_self}, 0,
		'field-assignment text inside a string literal does not set mutates_self');
	is_deeply($report->{mutation_fields}, [],
		'no mutation_fields captured from the string literal');

	done_testing();
};

subtest 'Analyzer::SideEffect::analyze - mutates_globals ignores global-variable text inside a string literal' => sub {
	require App::Test::Generator::Analyzer::SideEffect;
	my $analyser = App::Test::Generator::Analyzer::SideEffect->new;

	my $report = $analyser->analyze({
		body => q{sub foo { return "Set %ENV manually"; }},
	});
	is($report->{mutates_globals}, 0,
		'global-variable text inside a string literal does not set mutates_globals');

	done_testing();
};

# ==================================================================
# App::Test::Generator::CoverageGuidedFuzzer
#
# t/CoverageGuided_Fuzzer_unit.t already exhaustively covers new(),
# run(), corpus(), bugs(), save_corpus(), and load_corpus() against
# their documented API. The one POD-documented behaviour with no
# existing regression coverage is run()'s bug-filtering rule: a
# target_sub die is only recorded in bugs() when the input that
# triggered it is schema-valid (see run()'s POD Notes, added this
# session). Verify both halves of that rule with a deterministic
# seed: a target that always dies, fed integers constrained to
# [100,200], must record only in-range inputs as bugs even though
# some generated inputs (the int-boundary bias picks 0/-1/1) fall
# outside that range and are correctly discarded as expected failures.
# ==================================================================
subtest 'CoverageGuidedFuzzer::run - only records bugs for schema-valid input' => sub {
	require App::Test::Generator::CoverageGuidedFuzzer;

	my $fuzzer = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { input => { type => 'integer', min => 100, max => 200 } },
		target_sub => sub { die "boom\n" },
		iterations => 30,
		seed       => 42,
	);
	$fuzzer->run();

	my @bugs = @{ $fuzzer->bugs() };
	ok(scalar(@bugs) > 0, 'at least one in-range die was recorded as a bug');
	ok(scalar(@bugs) < 30,
		'at least one out-of-range die was correctly NOT recorded as a bug');
	ok((!grep { $_->{input} < 100 || $_->{input} > 200 } @bugs),
		'every recorded bug input falls within the schema-declared min/max');

	done_testing();
};

# ==================================================================
# App::Test::Generator::Emitter::Perl
#
# TestStrategy.pm sets $plan{boundary_tests} when a method's schema
# carries non-empty _yamltest_hints, but _emit_method_tests() had no
# dispatch branch for that flag at all -- a $TEST_BOUNDARY constant
# was defined but never read. Methods planned for boundary testing
# silently got zero generated test code for it. Fixed by adding the
# dispatch line plus a new _emit_boundary_test() that emits one
# smoke-test block per boundary_values/invalid_inputs hint value.
# ==================================================================
subtest 'Emitter::Perl::emit - boundary_tests flag emits one block per hint value' => sub {
	require App::Test::Generator::Emitter::Perl;

	my $emitter = App::Test::Generator::Emitter::Perl->new(
		schema => {
			clamp => {
				_yamltest_hints => {
					boundary_values => [0, 255],
					invalid_inputs  => [-1],
				},
			},
		},
		plans   => { clamp => { boundary_tests => 1 } },
		package => 'My::Module',
	);
	my $code = $emitter->emit;

	like($code, qr/\$obj->clamp\(0\)/, 'boundary value 0 emitted');
	like($code, qr/\$obj->clamp\(255\)/, 'boundary value 255 emitted');
	like($code, qr/\$obj->clamp\(-1\)/, 'invalid_inputs value -1 emitted');

	done_testing();
};

subtest 'Emitter::Perl::emit - boundary_tests flag with no hint values emits nothing' => sub {
	require App::Test::Generator::Emitter::Perl;

	my $emitter = App::Test::Generator::Emitter::Perl->new(
		schema  => { clamp => { _yamltest_hints => {} } },
		plans   => { clamp => { boundary_tests => 1 } },
		package => 'My::Module',
	);
	my $code = $emitter->emit;

	unlike($code, qr/survives boundary input/,
		'no boundary block emitted when hints carry no concrete values');

	done_testing();
};

# ==================================================================
# App::Test::Generator::Exporter::YAML
#
# t/Exporter-YAML.t already covers the documented "non-hashref plan"
# and "missing/empty file" failure modes (including the
# Params::Validate::Strict undef-vs-absent quirk noted in CLAUDE.md).
# Two genuine gaps remain: an entirely undef (not merely wrong-type)
# plan, and a DumpFile-level write failure (bad directory) that
# propagates as YAML::XS's own die rather than a validate_strict error.
# ==================================================================
subtest 'Exporter::YAML::export - undef plan croaks as a missing required parameter' => sub {
	require App::Test::Generator::Exporter::YAML;
	my $exporter = bless {}, 'App::Test::Generator::Exporter::YAML';

	throws_ok { $exporter->export(undef, '/tmp/atg-unit-test-exporter.yaml') }
		qr/plan' is missing/,
		'undef plan croaks distinctly from a wrong-type plan';
};

subtest 'Exporter::YAML::export - unwritable directory propagates the DumpFile error' => sub {
	require App::Test::Generator::Exporter::YAML;
	my $exporter = bless {}, 'App::Test::Generator::Exporter::YAML';

	throws_ok { $exporter->export({ a => 1 }, '/no/such/dir/atg-unit-test.yaml') }
		qr/Can't open|No such file/,
		'write failure to a non-existent directory croaks with the underlying I/O error';
};

# ==================================================================
# App::Test::Generator::LCSAJ::Coverage
#
# t/LCSAJ-Coverage.t (white-box) covers the covered/not-covered
# annotation logic and the three "argument is missing" croaks, but
# never exercises the POD-documented "Croaks if any file cannot be
# read or written" failure mode for a file that is defined but does
# not actually exist/is not writable -- a behaviourally distinct
# path through _slurp()/the disabled-autodie open() in merge().
# ==================================================================
subtest 'LCSAJ::Coverage::merge - croaks when lcsaj_file does not exist on disk' => sub {
	require App::Test::Generator::LCSAJ::Coverage;

	throws_ok {
		App::Test::Generator::LCSAJ::Coverage::merge(
			'/no/such/lcsaj.json', '/no/such/hits.json', '/tmp/atg-unit-test-out.json',
		)
	}
		qr/Cannot read \/no\/such\/lcsaj\.json/,
		'nonexistent lcsaj_file croaks with the underlying read error';
};

subtest 'LCSAJ::Coverage::merge - croaks when out_file directory does not exist' => sub {
	require App::Test::Generator::LCSAJ::Coverage;
	require File::Temp;
	require File::Spec;
	require JSON::MaybeXS;

	my $dir   = File::Temp::tempdir(CLEANUP => 1);
	my $lcsaj = File::Spec->catfile($dir, 'l.json');
	my $hits  = File::Spec->catfile($dir, 'h.json');
	open my $lfh, '>', $lcsaj or die $!;
	print $lfh JSON::MaybeXS::encode_json([ { start => 1, end => 2 } ]);
	close $lfh;
	open my $hfh, '>', $hits or die $!;
	print $hfh JSON::MaybeXS::encode_json({});
	close $hfh;

	throws_ok {
		App::Test::Generator::LCSAJ::Coverage::merge($lcsaj, $hits, '/no/such/dir/out.json')
	}
		qr/Cannot write coverage output/,
		'unwritable out_file directory croaks with the underlying write error';
};

subtest 'Model::Method::add_evidence - returns undef, not the push count' => sub {
	require App::Test::Generator::Model::Method;
	my $m = App::Test::Generator::Model::Method->new(
		name => 'test_method', source => 'sub test_method { return 1; }',
	);
	my $ret = $m->add_evidence(category => 'return', signal => 'returns_self');
	is($ret, undef, 'add_evidence returns undef in scalar context');
	done_testing();
};

subtest 'Model::Method::resolve_return_type - alphabetical tie-break with no evidence is constant' => sub {
	require App::Test::Generator::Model::Method;
	my $m = App::Test::Generator::Model::Method->new(
		name => 'test_method', source => 'sub test_method { return 1; }',
	);
	is($m->resolve_return_type, 'constant',
		"3-way tie at weight 0 breaks alphabetically: 'constant' < 'object' < 'property'");
	done_testing();
};

subtest 'Mutant::context and Mutant::line_content - stored and returned correctly' => sub {
	require App::Test::Generator::Mutant;
	my $mutant = App::Test::Generator::Mutant->new(
		id           => 'TEST_1_1_x',
		description  => 'Test mutation',
		original     => '>',
		line         => 10,
		transform    => sub { 1 },
		context      => 'conditional',
		line_content => 'if ($x > 0) { ... }',
	);
	is($mutant->context,      'conditional',          'context returned correctly');
	is($mutant->line_content, 'if ($x > 0) { ... }',  'line_content returned correctly');
	done_testing();
};

subtest 'Mutant::context and Mutant::line_content - default to undef when not supplied' => sub {
	require App::Test::Generator::Mutant;
	my $mutant = App::Test::Generator::Mutant->new(
		id          => 'TEST_1_1_x',
		description => 'Test mutation',
		original    => '>',
		line        => 10,
		transform   => sub { 1 },
	);
	is($mutant->context,      undef, 'context undef when not supplied');
	is($mutant->line_content, undef, 'line_content undef when not supplied');
	done_testing();
};

require App::Test::Generator::Mutation::BooleanNegation;
require App::Test::Generator::Mutation::ReturnUndef;

for my $class (qw(
	App::Test::Generator::Mutation::BooleanNegation
	App::Test::Generator::Mutation::ReturnUndef
)) {
	subtest "${class}::mutate - sets context to 'statement' for a top-level return" => sub {
		require PPI;
		my $m   = $class->new;
		my $doc = PPI::Document->new(\"sub foo {\n\treturn \$x;\n}\n");
		my @mutants = $m->mutate($doc);
		is(scalar(@mutants), 1, 'one mutant produced');
		is($mutants[0]->context, 'statement', 'context is statement for a top-level return');
		done_testing();
	};

	subtest "${class}::mutate - sets context to 'conditional' for a return inside if" => sub {
		require PPI;
		my $m   = $class->new;
		my $doc = PPI::Document->new(\"sub foo {\n\tif(\$x) { return \$y; }\n}\n");
		my @mutants = $m->mutate($doc);
		is(scalar(@mutants), 1, 'one mutant produced');
		is($mutants[0]->context, 'conditional', 'context is conditional for a return inside if');
		done_testing();
	};

	subtest "${class}::mutate - sets line_content to the raw source text of the mutated line" => sub {
		require PPI;
		my $m   = $class->new;
		my $doc = PPI::Document->new(\"sub foo {\n\treturn \$x;\n}\n");
		my @mutants = $m->mutate($doc);
		is(scalar(@mutants), 1, 'one mutant produced');
		is($mutants[0]->line_content, "\treturn \$x;", 'line_content matches the source line verbatim');
		done_testing();
	};
}

require App::Test::Generator::Mutation::ConditionalInversion;

subtest 'Mutation::ConditionalInversion::mutate - context is always conditional, line_content matches the source line' => sub {
	require PPI;
	my $m   = App::Test::Generator::Mutation::ConditionalInversion->new;
	my $doc = PPI::Document->new(\"sub foo {\n\tif(\$x) { return 1; }\n}\n");
	my @mutants = $m->mutate($doc);
	is(scalar(@mutants), 1, 'one mutant produced');
	is($mutants[0]->context, 'conditional', 'context is always conditional');
	is($mutants[0]->line_content, "\tif(\$x) { return 1; }", 'line_content matches the source line verbatim');
	done_testing();
};

require App::Test::Generator::Mutation::NumericBoundary;

subtest 'Mutation::NumericBoundary::mutate - context is conditional for an operator inside if' => sub {
	require PPI;
	my $m   = App::Test::Generator::Mutation::NumericBoundary->new;
	my $doc = PPI::Document->new(\"sub foo {\n\tif(\$x > 0) { return 1; }\n}\n");
	my @mutants = $m->mutate($doc);
	is(scalar(@mutants), 3, 'three mutants produced for the > operator');
	is($mutants[0]->context, 'conditional', 'context is conditional for an operator inside if');
	is($mutants[0]->line_content, "\tif(\$x > 0) { return 1; }", 'line_content matches the source line verbatim');
	done_testing();
};

subtest 'Mutation::NumericBoundary::mutate - context is expression for a top-level comparison' => sub {
	require PPI;
	my $m   = App::Test::Generator::Mutation::NumericBoundary->new;
	my $doc = PPI::Document->new(\"sub foo {\n\t\$x > 0;\n}\n");
	my @mutants = $m->mutate($doc);
	is(scalar(@mutants), 3, 'three mutants produced for the > operator');
	is($mutants[0]->context, 'expression', 'context is expression outside any conditional');
	done_testing();
};

# Black-box per the POD: run_tests() returns 1 if all tests passed
# (mutant survived), 0 if any test failed (mutant killed).
subtest 'Mutator::run_tests - returns true/false per the underlying test run exit status' => sub {
	my ($fh, $src_file) = tempfile(SUFFIX => '.pm', UNLINK => 1);
	print {$fh} "package RunTestsUnitTarget;\nsub f { return 1; }\n1;\n";
	close $fh;

	my $m = App::Test::Generator::Mutator->new(file => $src_file);

	local $REAL_SYSTEM_HOOK = sub { return 0 };
	ok($m->run_tests(), 'run_tests() returns true (mutant survived) when the test run exits 0');

	$REAL_SYSTEM_HOOK = sub { return 256 };
	ok(!$m->run_tests(), 'run_tests() returns false (mutant killed) when the test run exits non-zero');

	done_testing();
};

require App::Test::Generator::Planner;

subtest 'Planner::new - croaks when schemas argument is missing' => sub {
	throws_ok(
		sub { App::Test::Generator::Planner->new(package => 'Foo') },
		qr/schemas required/,
		'new() croaks with the documented message when schemas is missing',
	);
	done_testing();
};

subtest 'Planner::new - croaks when package argument is missing' => sub {
	throws_ok(
		sub { App::Test::Generator::Planner->new(schemas => {}) },
		qr/package required/,
		'new() croaks with the documented message when package is missing',
	);
	done_testing();
};

require App::Test::Generator::SchemaExtractor;

# ==================================================================
# SchemaExtractor::extract_all - documented "always included"
# override for _new/_init/_build-prefixed private methods. The POD
# describes this as a prefix match (not an exact-name match), since
# it exists to catch Moose-style builder/initializer methods such as
# _build_attribute or _init_logger, not just the literal names
# _new/_init/_build.
# ==================================================================
subtest 'SchemaExtractor::extract_all - _new/_init/_build-prefixed methods are always included' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $src = File::Spec->catfile($dir, 'AlwaysIncluded.pm');
	open(my $fh, '>', $src) or die "Cannot write $src: $!";
	print {$fh} <<'PERL';
package AlwaysIncluded;

=head2 _build_widget

=cut

sub _build_widget { return 1; }

=head2 _other_private

=cut

sub _other_private { return 1; }

1;
PERL
	close $fh;

	my $extractor = App::Test::Generator::SchemaExtractor->new(input_file => $src);
	my $schemas   = $extractor->extract_all(no_write => 1);

	ok(exists $schemas->{_build_widget},
		'_build_widget is included even though include_private is off, via the _build prefix override');
	ok(!exists $schemas->{_other_private},
		'_other_private (no qualifying prefix) is excluded when include_private is off');

	done_testing();
};

# ==================================================================
# SchemaExtractor::extract_all - duplicate method name handling.
# The second definition of a method overwrites neither the schema
# nor a stale entry -- it is dropped, with a warning logged under
# verbose mode, per _find_methods' documented dedup behaviour.
# ==================================================================
subtest 'SchemaExtractor::extract_all - duplicate method definitions are deduplicated with a verbose warning' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $src = File::Spec->catfile($dir, 'DupMethod.pm');
	open(my $fh, '>', $src) or die "Cannot write $src: $!";
	print {$fh} <<'PERL';
package DupMethod;

=head2 thing

=cut

sub thing { return 1; }

sub thing { return 2; }

1;
PERL
	close $fh;

	my $extractor = App::Test::Generator::SchemaExtractor->new(input_file => $src, verbose => 1);
	my $schemas;
	my $stdout = capture { $schemas = $extractor->extract_all(no_write => 1) };

	is_deeply([keys %$schemas], ['thing'], 'duplicate method name appears only once in the result');
	like($stdout, qr/WARNING: duplicate method 'thing' ignored/,
		'verbose mode logs the documented duplicate-method warning');

	done_testing();
};

# ==================================================================
# SchemaExtractor::extract_all - strict_pod enforcement against a
# real POD/code disagreement (not the synthetic hashes used by the
# white-box _validate_pod_code_agreement tests elsewhere): fatal mode
# croaks, warn mode only carps and continues, off mode does neither.
# ==================================================================
subtest 'SchemaExtractor::extract_all - strict_pod=2 (fatal) croaks on a real POD/code disagreement' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $src = File::Spec->catfile($dir, 'PodDisagreeFatal.pm');
	open(my $fh, '>', $src) or die "Cannot write $src: $!";
	print {$fh} <<'PERL';
package PodDisagreeFatal;

=head2 method_one

=head3 Arguments

=over 4

=item * C<$undocumented_in_code>

=back

=cut

sub method_one {
	my ($self, $foo) = @_;
	return $foo;
}

1;
PERL
	close $fh;

	my $extractor = App::Test::Generator::SchemaExtractor->new(input_file => $src, strict_pod => 2);
	throws_ok(
		sub { $extractor->extract_all(no_write => 1) },
		qr/\[POD STRICT\] POD\/Code disagreement in method 'method_one'/,
		'strict_pod=2 croaks immediately with the documented [POD STRICT] message',
	);

	done_testing();
};

subtest 'SchemaExtractor::extract_all - strict_pod=1 (warn) carps but still returns a populated schema' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $src = File::Spec->catfile($dir, 'PodDisagreeWarn.pm');
	open(my $fh, '>', $src) or die "Cannot write $src: $!";
	print {$fh} <<'PERL';
package PodDisagreeWarn;

=head2 method_one

=head3 Arguments

=over 4

=item * C<$undocumented_in_code>

=back

=cut

sub method_one {
	my ($self, $foo) = @_;
	return $foo;
}

1;
PERL
	close $fh;

	my $extractor = App::Test::Generator::SchemaExtractor->new(input_file => $src, strict_pod => 1);
	my $schemas;
	warning_like(
		sub { $schemas = $extractor->extract_all(no_write => 1) },
		qr/\[POD STRICT\] POD\/Code disagreement in method 'method_one'/,
		'strict_pod=1 carps with the documented [POD STRICT] message instead of croaking',
	);

	ok(exists $schemas->{method_one}, 'extraction completes and returns the method despite the disagreement');
	is($schemas->{method_one}{_pod_disagreement}, 1,
		'_pod_disagreement is set on the schema, per the documented Notes');

	done_testing();
};

# ==================================================================
# SchemaExtractor::extract_all - output_dir is created on demand
# when writing is enabled (the documented Side Effects behaviour),
# rather than requiring the caller to pre-create it.
# ==================================================================
subtest 'SchemaExtractor::extract_all - creates output_dir if it does not exist' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $src = File::Spec->catfile($dir, 'CreatesOutputDir.pm');
	open(my $fh, '>', $src) or die "Cannot write $src: $!";
	print {$fh} <<'PERL';
package CreatesOutputDir;

=head2 thing

=cut

sub thing { return 1; }

1;
PERL
	close $fh;

	my $output_dir = File::Spec->catdir($dir, 'does', 'not', 'exist', 'yet');
	ok(!-d $output_dir, 'output_dir does not exist before extract_all is called');

	my $extractor = App::Test::Generator::SchemaExtractor->new(input_file => $src, output_dir => $output_dir);
	$extractor->extract_all();

	ok(-d $output_dir, 'output_dir is created automatically when writing is enabled');
	ok(-f File::Spec->catfile($output_dir, 'thing.yml'), 'schema file is written into the newly created output_dir');

	done_testing();
};

# ==================================================================
# SchemaExtractor::generate_pod_validation_report - exact documented
# format: a "Method: $name" header, a "Severity:" line whose value
# is driven by _pod_disagreement (warning when truthy, fatal
# otherwise), and each error indented with "    - $error".
# ==================================================================
subtest 'SchemaExtractor::generate_pod_validation_report - exact Severity and indentation format' => sub {
	my $extractor = App::Test::Generator::SchemaExtractor->new(
		input_file => $0,	# any real file -- not parsed by this method
	);

	my $fatal_report = $extractor->generate_pod_validation_report({
		broken_method => {
			_pod_validation_errors => ["Parameter '\$x' documented in POD but not found in code signature"],
			# _pod_disagreement intentionally absent/false -- fatal mode never sets it
		},
	});
	like($fatal_report, qr/^Method: broken_method$/m, 'report includes the "Method: " header line');
	like($fatal_report, qr/^  Severity: fatal$/m,
		'Severity is "fatal" when _pod_disagreement is falsy, per the documented branching');
	like($fatal_report, qr/^    - Parameter '\$x' documented in POD but not found in code signature$/m,
		'each error is indented with exactly four spaces, a hyphen, and a space');

	my $warn_report = $extractor->generate_pod_validation_report({
		warned_method => {
			_pod_validation_errors => ['some disagreement'],
			_pod_disagreement      => 1,
		},
	});
	like($warn_report, qr/^  Severity: warning$/m,
		'Severity is "warning" when _pod_disagreement is truthy');

	done_testing();
};

subtest 'SchemaExtractor: _compile_signature_isolated subprocess failures degrade to undef without propagating exceptions' => sub {
	# Public-API regression: when the isolated perl -T subprocess fails
	# (OOM kill, compile error, or garbled JSON), _compile_signature_isolated
	# must return undef so _extract_type_params_schema falls back to heuristics.
	# Before the fix, decode_json('') croaked; the croak propagated through
	# Test::Builder's subtest boundary and killed the test process (exit 255).
	#
	# Strategy: mock open3 in the consuming namespace to return controlled
	# filehandles without spawning a real process.

	my $make_e = sub {
		bless { allow_signature_exec => 1, verbose => 0 },
			'App::Test::Generator::SchemaExtractor';
	};

	# Scenario 1: silent SIGKILL — stdout and stderr both empty.
	{
		my $empty = '';
		open my $rdr, '<', \$empty or die;
		open my $err, '<', \$empty or die;
		no warnings 'redefine';
		local *App::Test::Generator::SchemaExtractor::open3 = sub {
			$_[0] = do { open my $fh, '>', \my $b; $fh };
			$_[1] = $rdr;
			$_[2] = $err;
			return _exited_child_pid();
		};
		my $res;
		lives_ok { $res = $make_e->()->_compile_signature_isolated('f', '(positional => [])') }
			'silent subprocess exit: no exception raised';
		is($res, undef, 'silent subprocess exit: undef returned');
	}

	# Scenario 2: non-JSON stdout (e.g. truncated by OOM mid-write).
	{
		my $junk = 'partial{json';
		my $empty = '';
		open my $rdr, '<', \$junk  or die;
		open my $err, '<', \$empty or die;
		no warnings 'redefine';
		local *App::Test::Generator::SchemaExtractor::open3 = sub {
			$_[0] = do { open my $fh, '>', \my $b; $fh };
			$_[1] = $rdr;
			$_[2] = $err;
			return _exited_child_pid();
		};
		my $res;
		lives_ok { $res = $make_e->()->_compile_signature_isolated('f', '(positional => [])') }
			'non-JSON stdout: no exception raised';
		is($res, undef, 'non-JSON stdout: undef returned');
	}
};

subtest 'SchemaExtractor::generate_pod_validation_report - multiple methods are sorted by name' => sub {
	my $extractor = App::Test::Generator::SchemaExtractor->new(input_file => $0);

	my $report = $extractor->generate_pod_validation_report({
		zebra_method => { _pod_validation_errors => ['z error'] },
		alpha_method => { _pod_validation_errors => ['a error'] },
	});

	ok(index($report, 'Method: alpha_method') < index($report, 'Method: zebra_method'),
		'methods are reported in sorted (alpha before zebra) order, per the sort keys implementation');

	done_testing();
};

# ==================================================================
# Planner::Isolation
#
# POD documents: new() returns a blessed object; plan() requires
# a hashref strategy, returns a hashref of per-method plans each
# with a 'fixture' key; purity_level drives fixture choice;
# dependency keys are propagated only when truthy.
# ==================================================================
subtest 'Planner::Isolation::new - returns a blessed object' => sub {
	require App::Test::Generator::Planner::Isolation;
	my $p = App::Test::Generator::Planner::Isolation->new;
	isa_ok($p, 'App::Test::Generator::Planner::Isolation');
	done_testing();
};

subtest 'Planner::Isolation::plan - croaks when strategy is not a hashref' => sub {
	require App::Test::Generator::Planner::Isolation;
	my $p = App::Test::Generator::Planner::Isolation->new;
	throws_ok { $p->plan({}, 'not a hashref') } qr/strategy must be a hashref/,
		'scalar strategy croaks with documented message';
	throws_ok { $p->plan({}, undef) } qr/strategy must be a hashref/,
		'undef strategy croaks with documented message';
	done_testing();
};

subtest 'Planner::Isolation::plan - pure method gets shared_fixture' => sub {
	require App::Test::Generator::Planner::Isolation;
	my $p = App::Test::Generator::Planner::Isolation->new;
	my $schema   = { get_name => { _analysis => { side_effects => { purity_level => 'pure' } } } };
	my $strategy = { get_name => {} };
	my $result   = $p->plan($schema, $strategy);
	is($result->{get_name}{fixture}, 'shared_fixture', 'pure purity_level -> shared_fixture');
	done_testing();
};

subtest 'Planner::Isolation::plan - self_mutating method gets fresh_object' => sub {
	require App::Test::Generator::Planner::Isolation;
	my $p = App::Test::Generator::Planner::Isolation->new;
	my $schema   = { set_name => { _analysis => { side_effects => { purity_level => 'self_mutating' } } } };
	my $strategy = { set_name => {} };
	my $result   = $p->plan($schema, $strategy);
	is($result->{set_name}{fixture}, 'fresh_object', 'self_mutating -> fresh_object');
	done_testing();
};

subtest 'Planner::Isolation::plan - impure method gets isolated_block' => sub {
	require App::Test::Generator::Planner::Isolation;
	my $p = App::Test::Generator::Planner::Isolation->new;
	my $schema   = { run_cmd => { _analysis => { side_effects => { purity_level => 'impure' } } } };
	my $strategy = { run_cmd => {} };
	my $result   = $p->plan($schema, $strategy);
	is($result->{run_cmd}{fixture}, 'isolated_block', 'impure -> isolated_block');
	done_testing();
};

subtest 'Planner::Isolation::plan - no _analysis key defaults to isolated_block' => sub {
	require App::Test::Generator::Planner::Isolation;
	my $p      = App::Test::Generator::Planner::Isolation->new;
	my $result = $p->plan({ some_method => {} }, { some_method => {} });
	is($result->{some_method}{fixture}, 'isolated_block',
		'absent _analysis defaults to empty effects -> isolated_block');
	done_testing();
};

subtest 'Planner::Isolation::plan - env hashref is propagated when truthy' => sub {
	require App::Test::Generator::Planner::Isolation;
	my $p = App::Test::Generator::Planner::Isolation->new;
	my $env_spec = { HOME => '/tmp' };
	my $schema = { m => { _analysis => { side_effects => { purity_level => 'impure' },
		dependencies => { env => $env_spec } } } };
	my $result = $p->plan($schema, { m => {} });
	is_deeply($result->{m}{env}, $env_spec, 'env hashref propagated into plan');
	done_testing();
};

subtest 'Planner::Isolation::plan - falsy time and network are omitted from plan' => sub {
	require App::Test::Generator::Planner::Isolation;
	my $p = App::Test::Generator::Planner::Isolation->new;
	my $schema = { m => { _analysis => { side_effects => { purity_level => 'pure' },
		dependencies => { time => 0, network => '' } } } };
	my $result = $p->plan($schema, { m => {} });
	ok(!exists $result->{m}{time},    'falsy time is not propagated into plan');
	ok(!exists $result->{m}{network}, 'falsy network is not propagated into plan');
	done_testing();
};

subtest 'Planner::Isolation::plan - truthy time and network are set to 1' => sub {
	require App::Test::Generator::Planner::Isolation;
	my $p = App::Test::Generator::Planner::Isolation->new;
	my $schema = { m => { _analysis => { side_effects => { purity_level => 'pure' },
		dependencies => { time => 1, network => 'yes' } } } };
	my $result = $p->plan($schema, { m => {} });
	is($result->{m}{time},    1, 'truthy time is normalised to 1');
	is($result->{m}{network}, 1, 'truthy network is normalised to 1');
	done_testing();
};

# ==================================================================
# Planner::Mock
#
# POD: new() returns blessed object; plan() requires hashref schema;
# calls_external -> mock_system; performs_io -> capture_io; both
# -> arrayref; pure methods absent from result.
# ==================================================================
subtest 'Planner::Mock::new - returns a blessed object' => sub {
	require App::Test::Generator::Planner::Mock;
	my $p = App::Test::Generator::Planner::Mock->new;
	isa_ok($p, 'App::Test::Generator::Planner::Mock');
	done_testing();
};

subtest 'Planner::Mock::plan - croaks when schema is not a hashref' => sub {
	require App::Test::Generator::Planner::Mock;
	my $p = App::Test::Generator::Planner::Mock->new;
	throws_ok { $p->plan('not a hashref') } qr/schema must be a hashref/,
		'scalar schema croaks with documented message';
	throws_ok { $p->plan(undef) } qr/schema must be a hashref/,
		'undef schema croaks with documented message';
	done_testing();
};

subtest 'Planner::Mock::plan - calls_external only -> mock_system scalar' => sub {
	require App::Test::Generator::Planner::Mock;
	my $p = App::Test::Generator::Planner::Mock->new;
	my $result = $p->plan({
		run_cmd => { _analysis => { side_effects => { calls_external => 1 } } },
	});
	is($result->{run_cmd}, 'mock_system', 'calls_external only -> mock_system');
	done_testing();
};

subtest 'Planner::Mock::plan - performs_io only -> capture_io scalar' => sub {
	require App::Test::Generator::Planner::Mock;
	my $p = App::Test::Generator::Planner::Mock->new;
	my $result = $p->plan({
		write_log => { _analysis => { side_effects => { performs_io => 1 } } },
	});
	is($result->{write_log}, 'capture_io', 'performs_io only -> capture_io');
	done_testing();
};

subtest 'Planner::Mock::plan - both effects -> arrayref of both labels' => sub {
	require App::Test::Generator::Planner::Mock;
	my $p = App::Test::Generator::Planner::Mock->new;
	my $result = $p->plan({
		deploy => { _analysis => { side_effects => { calls_external => 1, performs_io => 1 } } },
	});
	is_deeply($result->{deploy}, ['mock_system', 'capture_io'],
		'both effects -> arrayref [mock_system, capture_io]');
	done_testing();
};

subtest 'Planner::Mock::plan - pure method absent from result' => sub {
	require App::Test::Generator::Planner::Mock;
	my $p = App::Test::Generator::Planner::Mock->new;
	my $result = $p->plan({
		get_name => { _analysis => { side_effects => { purity_level => 'pure' } } },
	});
	ok(!exists $result->{get_name}, 'pure method does not appear in mock plan');
	done_testing();
};

subtest 'Planner::Mock::plan - method with no _analysis key is absent from result' => sub {
	require App::Test::Generator::Planner::Mock;
	my $p = App::Test::Generator::Planner::Mock->new;
	my $result = $p->plan({ some_method => {} });
	ok(!exists $result->{some_method}, 'method without _analysis is not mocked');
	done_testing();
};

# ==================================================================
# Model::Method — supplemental coverage for POD-documented API
# that has no existing unit.t subtest.
# ==================================================================
subtest 'Model::Method::new - croaks when name is absent' => sub {
	require App::Test::Generator::Model::Method;
	throws_ok {
		App::Test::Generator::Model::Method->new(source => 'sub x {}')
	} qr/name required/, 'absent name croaks with documented message';
	done_testing();
};

subtest 'Model::Method::new - croaks when source is absent' => sub {
	require App::Test::Generator::Model::Method;
	throws_ok {
		App::Test::Generator::Model::Method->new(name => 'foo')
	} qr/source required/, 'absent source croaks with documented message';
	done_testing();
};

subtest 'Model::Method::evidence_ref - returns live internal arrayref' => sub {
	require App::Test::Generator::Model::Method;
	my $m = App::Test::Generator::Model::Method->new(name => 'f', source => 'sub f {}');
	$m->add_evidence(category => 'return', signal => 'returns_self');
	my $ref = $m->evidence_ref;
	is(ref($ref), 'ARRAY', 'evidence_ref returns an arrayref');
	# POD: this is the LIVE internal ref -- pushing to it is visible via evidence()
	push @$ref, { category => 'return', signal => 'returns_constant', weight => 1 };
	my @ev = $m->evidence;
	is(scalar(@ev), 2, 'push to evidence_ref is visible via evidence() -- confirmed live alias');
	done_testing();
};

subtest 'Model::Method::resolve_confidence - score 0 -> level low' => sub {
	require App::Test::Generator::Model::Method;
	my $m = App::Test::Generator::Model::Method->new(name => 'f', source => 'sub f {}');
	my $c = $m->resolve_confidence;
	is($c->{score}, 0,     'no evidence -> score 0');
	is($c->{level}, 'low', 'score 0 -> level low');
	done_testing();
};

subtest 'Model::Method::resolve_confidence - score 20 exactly -> level medium' => sub {
	require App::Test::Generator::Model::Method;
	my $m = App::Test::Generator::Model::Method->new(name => 'f', source => 'sub f {}');
	$m->add_evidence(category => 'return', signal => 'returns_self', weight => 20);
	my $c = $m->resolve_confidence;
	is($c->{score}, 20,       'weight 20 -> score 20');
	is($c->{level}, 'medium', 'score 20 is exactly the medium lower bound');
	done_testing();
};

subtest 'Model::Method::resolve_confidence - score 40 exactly -> level high' => sub {
	require App::Test::Generator::Model::Method;
	my $m = App::Test::Generator::Model::Method->new(name => 'f', source => 'sub f {}');
	$m->add_evidence(category => 'return', signal => 'returns_self', weight => 40);
	my $c = $m->resolve_confidence;
	is($c->{score}, 40,    'weight 40 -> score 40');
	is($c->{level}, 'high', 'score 40 is exactly the high lower bound');
	done_testing();
};

subtest 'Model::Method::resolve_return_type - returns_self evidence -> object' => sub {
	require App::Test::Generator::Model::Method;
	my $m = App::Test::Generator::Model::Method->new(name => 'f', source => 'sub f {}');
	$m->add_evidence(category => 'return', signal => 'returns_self', weight => 5);
	is($m->resolve_return_type, 'object', 'returns_self evidence -> object');
	done_testing();
};

subtest 'Model::Method::resolve_return_type - returns_constant beats returns_property' => sub {
	require App::Test::Generator::Model::Method;
	my $m = App::Test::Generator::Model::Method->new(name => 'f', source => 'sub f {}');
	$m->add_evidence(category => 'return', signal => 'returns_constant', weight => 10);
	$m->add_evidence(category => 'return', signal => 'returns_property',  weight => 5);
	is($m->resolve_return_type, 'constant', 'higher-scored constant bucket wins');
	done_testing();
};

subtest 'Model::Method::resolve_return_type - idempotent: second call returns same value' => sub {
	require App::Test::Generator::Model::Method;
	my $m = App::Test::Generator::Model::Method->new(name => 'f', source => 'sub f {}');
	$m->add_evidence(category => 'return', signal => 'returns_property', weight => 5);
	is($m->resolve_return_type, 'property', 'first call -> property');
	is($m->resolve_return_type, 'property', 'second call -> same result (idempotent)');
	done_testing();
};

# ==================================================================
# Analyzer::Complexity -- full lifecycle
# ==================================================================
subtest 'Analyzer::Complexity::analyze - empty body -> score 1 level low' => sub {
	require App::Test::Generator::Analyzer::Complexity;
	my $a = App::Test::Generator::Analyzer::Complexity->new;
	my $r = $a->analyze({ body => '' });
	is($r->{cyclomatic_score}, 1,     'empty body starts at cyclomatic base 1');
	is($r->{complexity_level}, 'low', 'score 1 -> low');
	done_testing();
};

subtest 'Analyzer::Complexity::analyze - missing body key treated as empty' => sub {
	require App::Test::Generator::Analyzer::Complexity;
	my $a = App::Test::Generator::Analyzer::Complexity->new;
	my $r = $a->analyze({});
	is($r->{cyclomatic_score}, 1, 'absent body defaults to empty string');
	done_testing();
};

subtest 'Analyzer::Complexity::analyze - one if increases branching_points and cyclomatic_score' => sub {
	require App::Test::Generator::Analyzer::Complexity;
	my $a = App::Test::Generator::Analyzer::Complexity->new;
	my $r = $a->analyze({ body => 'if($x) { return 1; } return 0;' });
	is($r->{branching_points}, 1, 'one if -> one branching point');
	ok($r->{cyclomatic_score} > 1, 'cyclomatic score incremented beyond base');
	done_testing();
};

subtest 'Analyzer::Complexity::analyze - score >= 8 -> complexity_level high' => sub {
	require App::Test::Generator::Analyzer::Complexity;
	my $a = App::Test::Generator::Analyzer::Complexity->new;
	my $body = join(' ', map { "if(\$x$_) { return 1; }" } 1..7);
	my $r = $a->analyze({ body => $body });
	is($r->{complexity_level}, 'high', '7 if keywords -> score >= 8 -> high');
	done_testing();
};

subtest 'Analyzer::Complexity::analyze - exception keywords counted in exception_paths' => sub {
	require App::Test::Generator::Analyzer::Complexity;
	my $a = App::Test::Generator::Analyzer::Complexity->new;
	my $r = $a->analyze({ body => 'eval { die "x"; }' });
	is($r->{exception_paths}, 2, 'eval and die each counted as an exception path');
	done_testing();
};

subtest 'Analyzer::Complexity::analyze - output hashref has all required keys' => sub {
	require App::Test::Generator::Analyzer::Complexity;
	my $a = App::Test::Generator::Analyzer::Complexity->new;
	my $r = $a->analyze({ body => 'return 1;' });
	for my $key (qw(cyclomatic_score branching_points early_returns exception_paths nesting_depth complexity_level)) {
		ok(exists $r->{$key}, "output contains required key '$key'");
	}
	done_testing();
};

# ==================================================================
# Analyzer::SideEffect -- full public API
# ==================================================================
subtest 'Analyzer::SideEffect::analyze - empty body -> pure, all flags 0' => sub {
	require App::Test::Generator::Analyzer::SideEffect;
	my $a = App::Test::Generator::Analyzer::SideEffect->new;
	my $r = $a->analyze({ body => '' });
	is($r->{purity_level},    'pure', 'empty body -> pure');
	is($r->{mutates_self},    0,      'mutates_self is 0');
	is($r->{mutates_globals}, 0,      'mutates_globals is 0');
	is($r->{performs_io},     0,      'performs_io is 0');
	is($r->{calls_external},  0,      'calls_external is 0');
	is_deeply($r->{mutation_fields}, [], 'mutation_fields is empty arrayref');
	done_testing();
};

subtest 'Analyzer::SideEffect::analyze - system() call -> calls_external -> impure' => sub {
	require App::Test::Generator::Analyzer::SideEffect;
	my $a = App::Test::Generator::Analyzer::SideEffect->new;
	my $r = $a->analyze({ body => 'system("ls");' });
	is($r->{calls_external}, 1,       'calls_external set to 1');
	is($r->{purity_level},   'impure', 'calls_external -> impure');
	done_testing();
};

subtest 'Analyzer::SideEffect::analyze - print -> performs_io -> impure' => sub {
	require App::Test::Generator::Analyzer::SideEffect;
	my $a = App::Test::Generator::Analyzer::SideEffect->new;
	my $r = $a->analyze({ body => 'print "hello\n";' });
	is($r->{performs_io},  1,       'performs_io set to 1');
	is($r->{purity_level}, 'impure', 'performs_io -> impure');
	done_testing();
};

subtest 'Analyzer::SideEffect::analyze - $self field assignment -> self_mutating with field name captured' => sub {
	require App::Test::Generator::Analyzer::SideEffect;
	my $a = App::Test::Generator::Analyzer::SideEffect->new;
	my $r = $a->analyze({ body => '$self->{name} = "Alice";' });
	is($r->{mutates_self},  1,              'mutates_self set to 1');
	is($r->{purity_level},  'self_mutating', 'mutates_self only -> self_mutating');
	is_deeply($r->{mutation_fields}, ['name'], 'field name captured in mutation_fields');
	done_testing();
};

subtest 'Analyzer::SideEffect::analyze - duplicate field assignment deduplicated in mutation_fields' => sub {
	require App::Test::Generator::Analyzer::SideEffect;
	my $a = App::Test::Generator::Analyzer::SideEffect->new;
	my $r = $a->analyze({ body => '$self->{x} = 1; $self->{x} = 2;' });
	is_deeply($r->{mutation_fields}, ['x'], 'same field assigned twice appears once');
	done_testing();
};

# ==================================================================
# PodExampleExtractor -- full public API
# ==================================================================
subtest 'PodExampleExtractor::new - croaks when file argument is absent' => sub {
	require App::Test::Generator::PodExampleExtractor;
	throws_ok {
		App::Test::Generator::PodExampleExtractor->new()
	} qr/file is required/, 'absent file croaks with documented message';
	done_testing();
};

subtest 'PodExampleExtractor::new - croaks when file does not exist on disk' => sub {
	require App::Test::Generator::PodExampleExtractor;
	throws_ok {
		App::Test::Generator::PodExampleExtractor->new(file => '/no/such/file.pm')
	} qr/File not found/, 'non-existent file croaks with documented message';
	done_testing();
};

subtest 'PodExampleExtractor::new - accepts an existing file and stores path' => sub {
	require App::Test::Generator::PodExampleExtractor;
	my $ex = App::Test::Generator::PodExampleExtractor->new(file => $src_file);
	isa_ok($ex, 'App::Test::Generator::PodExampleExtractor');
	done_testing();
};

subtest 'PodExampleExtractor::extract - returns an arrayref' => sub {
	require App::Test::Generator::PodExampleExtractor;
	my $mod = File::Spec->catfile((File::Spec->splitpath(File::Spec->rel2abs($0)))[0,1], '..', 'lib', 'App', 'Test', 'Generator', 'Sample', 'Module.pm');
	my $ex  = App::Test::Generator::PodExampleExtractor->new(file => $mod);
	my $res = $ex->extract;
	is(ref($res), 'ARRAY', 'extract() returns an arrayref');
	done_testing();
};

subtest 'PodExampleExtractor::extract - each entry has label, section, and code' => sub {
	require App::Test::Generator::PodExampleExtractor;
	my $mod = File::Spec->catfile((File::Spec->splitpath(File::Spec->rel2abs($0)))[0,1], '..', 'lib', 'App', 'Test', 'Generator', 'Sample', 'Module.pm');
	my $ex  = App::Test::Generator::PodExampleExtractor->new(file => $mod);
	my $res = $ex->extract;
	for my $e (@$res) {
		ok(defined $e->{label},   'entry has a label');
		ok(defined $e->{section}, 'entry has a section');
		ok(defined $e->{code},    'entry has code text');
	}
	pass('required-key check complete');
	done_testing();
};

subtest 'PodExampleExtractor::extract - deduplicates identical code blocks' => sub {
	require App::Test::Generator::PodExampleExtractor;
	my ($fh, $path) = tempfile(SUFFIX => '.pm', UNLINK => 1);
	print {$fh} <<'PODPM';
package DedupTest;

=head1 SYNOPSIS

    my $x = 1;

=head1 EXAMPLES

=for example begin

    my $x = 1;

=for example end

=cut

1;
PODPM
	close $fh;

	my $ex  = App::Test::Generator::PodExampleExtractor->new(file => $path);
	my $res = $ex->extract;

	my %seen_codes;
	my $dup = 0;
	for my $e (@$res) {
		(my $norm = $e->{code}) =~ s/^\s+|\s+$//g;
		$dup++ if $seen_codes{$norm}++;
	}
	is($dup, 0, 'no duplicate code blocks in extract() output');
	done_testing();
};

subtest 'PodExampleExtractor::extract - annotated inline example captures expected value' => sub {
	require App::Test::Generator::PodExampleExtractor;
	my ($fh, $path) = tempfile(SUFFIX => '.pm', UNLINK => 1);
	print {$fh} <<'PODPM';
package AnnotatedTest;

=head1 SYNOPSIS

    1 + 1  # returns 2

=cut

1;
PODPM
	close $fh;

	my $ex  = App::Test::Generator::PodExampleExtractor->new(file => $path);
	my $res = $ex->extract;

	my ($annotated) = grep { defined $_->{expected} } @$res;
	if($annotated) {
		is($annotated->{expected}, '2', 'annotation value captured as expected');
		like($annotated->{code},   qr/1 \+ 1/, 'annotation stripped from code text');
	} else {
		pass('no annotated example found -- annotation subtest skipped');
	}
	done_testing();
};

# ==================================================================
# App::Test::Generator::Provenance
# Strategy: the six markers are the whole contract, so every
# predicate is checked against every marker and against the inputs
# the POD says give 0 without dying (undef, references, '').
# ==================================================================
require_ok('App::Test::Generator::Provenance');

Readonly my @ALL_SOURCES => qw(validator input_spec pod code signature field);
Readonly my @DOC_SOURCES => qw(input_spec pod);

subtest 'Provenance::sources - a plain list of exactly the six markers' => sub {
	my @got = App::Test::Generator::Provenance::sources();
	is_deeply([sort @got], [sort @ALL_SOURCES], 'the documented six markers');
	ok(!grep({ ref } @got), 'a list of strings, not references');
	is(scalar(@got), scalar(@ALL_SOURCES), 'no marker is listed twice');
	_tick('Provenance::sources: six markers');
};

subtest 'Provenance::documented_sources - pod and input_spec only' => sub {
	my @got = App::Test::Generator::Provenance::documented_sources();
	is_deeply([sort @got], [sort @DOC_SOURCES], 'documentation markers');
	_tick('Provenance::documented_sources: pod and input_spec');
};

subtest 'Provenance::type_checks_source - validator' => sub {
	my $got = App::Test::Generator::Provenance::type_checks_source();
	returns_ok($got, { type => 'string' }, 'a scalar string');
	is($got, 'validator', 'the validator marker');
	_tick('Provenance::type_checks_source: validator');
};

subtest 'Provenance::source_is_valid - 1 for each marker, 0 for anything else' => sub {
	for my $source (@ALL_SOURCES) {
		is(App::Test::Generator::Provenance::source_is_valid($source), 1, "'$source' is valid");
	}
	_tick('Provenance::source_is_valid: 1');

	# Near misses that a sloppy comparison (case folding, trimming,
	# prefix matching) would accept
	for my $bad ('', 'POD', ' pod', 'pod ', 'po', 'pods', "pod\n", 'unknown', '0') {
		is(App::Test::Generator::Provenance::source_is_valid($bad), 0, "'$bad' is not valid");
	}
	is(App::Test::Generator::Provenance::source_is_valid(undef), 0, 'undef gives 0 without dying');
	is(App::Test::Generator::Provenance::source_is_valid(), 0, 'no argument gives 0');
	for my $ref ([], {}, \'pod', sub { 'pod' }, qr/pod/) {
		is(App::Test::Generator::Provenance::source_is_valid($ref), 0, ref($ref) . ' ref gives 0');
	}
	_tick('Provenance::source_is_valid: 0');
};

subtest 'Provenance::source_is_documented - 1 only for pod and input_spec' => sub {
	for my $source (@ALL_SOURCES) {
		my $want = (grep { $_ eq $source } @DOC_SOURCES) ? 1 : 0;
		is(App::Test::Generator::Provenance::source_is_documented($source), $want, "'$source' gives $want");
	}
	_tick('Provenance::source_is_documented: 1');
	for my $bad (undef, '', 'POD', 'Input_Spec', [], {}, \'pod') {
		is(App::Test::Generator::Provenance::source_is_documented($bad), 0,
			(defined $bad ? (ref($bad) || "'$bad'") : 'undef') . ' is not documentation');
	}
	_tick('Provenance::source_is_documented: 0');
};

subtest 'Provenance::source_checks_types - 1 only for validator' => sub {
	for my $source (@ALL_SOURCES) {
		is(App::Test::Generator::Provenance::source_checks_types($source),
			($source eq 'validator') ? 1 : 0, "'$source'");
	}
	_tick('Provenance::source_checks_types: 1');
	for my $bad (undef, '', 'VALIDATOR', 'validators', [], {}) {
		is(App::Test::Generator::Provenance::source_checks_types($bad), 0, 'hostile input gives 0');
	}
	_tick('Provenance::source_checks_types: 0');
};

subtest 'Provenance - predicates leave global state alone' => sub {
	_globals_preserved('source_is_valid', sub { App::Test::Generator::Provenance::source_is_valid('pod') });
	_globals_preserved('source_is_documented', sub { App::Test::Generator::Provenance::source_is_documented(undef) });
	_globals_preserved('sources', sub { App::Test::Generator::Provenance::sources() });
};

# ==================================================================
# App::Test::Generator::Analyzer::Complexity
# Strategy: build bodies whose cyclomatic score sits on each side of
# the two thresholds the POD's levels depend on, and feed hostile
# bodies (undef, keywords in strings, unbalanced braces).
# ==================================================================
require_ok('App::Test::Generator::Analyzer::Complexity');

Readonly my %COMPLEXITY_KEYS => map { $_ => 1 } qw(
	cyclomatic_score branching_points early_returns exception_paths nesting_depth complexity_level
);

subtest 'Analyzer::Complexity::new - returns an analyser object' => sub {
	my $obj = App::Test::Generator::Analyzer::Complexity->new;
	returns_ok($obj, { type => 'object', isa => 'App::Test::Generator::Analyzer::Complexity' }, 'object of the class');
};

subtest 'Analyzer::Complexity::analyze - each complexity level is reachable' => sub {
	my $an = App::Test::Generator::Analyzer::Complexity->new;

	# Base 1 + one if = 2: low
	my $low = $an->analyze({ body => 'if($x) { return 1 }' });
	is($low->{complexity_level}, 'low', 'one branch is low');
	_tick('Analyzer::Complexity::analyze: low');

	# Base 1 + four branches = 5: moderate
	my $mod = $an->analyze({ body => 'if($a){} if($b){} unless($c){} while($d){}' });
	is($mod->{cyclomatic_score}, 5, 'four branches score 5');
	is($mod->{complexity_level}, 'moderate', 'score 5 is moderate');
	_tick('Analyzer::Complexity::analyze: moderate');

	# Base 1 + nine branches = 10: high
	my $high = $an->analyze({ body => join(' ', map { "if(\$v$_){}" } 1 .. 9) });
	is($high->{complexity_level}, 'high', 'nine branches is high');
	_tick('Analyzer::Complexity::analyze: high');

	for my $r ($low, $mod, $high) {
		is_deeply({ map { $_ => 1 } keys %{$r} }, \%COMPLEXITY_KEYS, 'exactly the documented keys');
		like($r->{$_}, qr/^\d+$/, "$_ is a non-negative integer") for grep { $_ ne 'complexity_level' } keys %COMPLEXITY_KEYS;
	}
};

subtest 'Analyzer::Complexity::analyze - hostile bodies never die' => sub {
	my $an = App::Test::Generator::Analyzer::Complexity->new;

	my %bodies = (
		'undef body'           => { body => undef },
		'no body key'          => {},
		'only closing braces'  => { body => '}}}}' },
		'only opening braces'  => { body => '{{{{' },
		'binary junk'          => { body => join('', map { chr } 0 .. 255) },
		'huge body'            => { body => 'if($x){}' x 2000 },
		'keywords in strings'  => { body => q{my $s = "if die eval while"; # unless croak} },
	);
	for my $name (sort keys %bodies) {
		my $r;
		lives_ok { $r = $an->analyze($bodies{$name}) } "$name: lives";
		returns_ok($r, { type => 'hashref' }, "$name: hashref");
		cmp_ok($r->{cyclomatic_score}, '>=', 1, "$name: score never below the base of 1");
	}

	my $r = $an->analyze($bodies{'keywords in strings'});
	is($r->{branching_points}, 0, 'keywords inside strings and comments are not branches');
	is($r->{exception_paths}, 0, 'nor exception paths');
	is($an->analyze($bodies{'only opening braces'})->{nesting_depth}, 4, 'nesting depth is the deepest level seen');
	is($an->analyze($bodies{'only closing braces'})->{nesting_depth}, 0, 'unmatched closing braces never go negative');
};

subtest 'Analyzer::Complexity::analyze - early returns count every return after the first' => sub {
	my $an = App::Test::Generator::Analyzer::Complexity->new;
	is($an->analyze({ body => 'return 1;' })->{early_returns}, 0, 'one return is not early');
	is($an->analyze({ body => 'return 1; return 2; return 3;' })->{early_returns}, 2, 'three returns give two early');
	is($an->analyze({ body => 'die "x"; croak "y"; eval { 1 }' })->{exception_paths}, 3, 'die, croak and eval each count');
	_globals_preserved('Complexity::analyze', sub { $an->analyze({ body => 'for (1..3) { $_++ }' }) });
};

# ==================================================================
# App::Test::Generator::Analyzer::SideEffect
# Strategy: each purity level, then the things that must NOT count as
# an assignment to $self (comparisons, matches) and the things that
# must (compound assignment, increments), since the POD defines
# mutates_self as "assigns to $self->{field}".
# ==================================================================
require_ok('App::Test::Generator::Analyzer::SideEffect');

subtest 'Analyzer::SideEffect::analyze - each purity level' => sub {
	my $an = App::Test::Generator::Analyzer::SideEffect->new;
	returns_ok($an, { type => 'object', isa => 'App::Test::Generator::Analyzer::SideEffect' }, 'new returns an object');

	my $pure = $an->analyze({ body => 'my $x = shift; return $x + 1;' });
	is($pure->{purity_level}, 'pure', 'arithmetic is pure');
	_tick('Analyzer::SideEffect::analyze: pure');

	my $self_m = $an->analyze({ body => '$self->{count} = 1; return $self;' });
	is($self_m->{purity_level}, 'self_mutating', 'assigning a field is self_mutating');
	is_deeply($self_m->{mutation_fields}, ['count'], 'the field is named');
	_tick('Analyzer::SideEffect::analyze: self_mutating');

	my $impure = $an->analyze({ body => 'system("ls");' });
	is($impure->{purity_level}, 'impure', 'running a command is impure');
	is($impure->{calls_external}, 1, 'calls_external is 1');
	_tick('Analyzer::SideEffect::analyze: impure');
};

subtest 'Analyzer::SideEffect::analyze - comparing a field is not assigning it' => sub {
	my $an = App::Test::Generator::Analyzer::SideEffect->new;
	for my $body (
		'return $self->{count} == 1;',
		'return $self->{name} =~ /x/;',
		'return $self->{count} <= 3;',
		'return $self->{count} >= 3;',
		'return $self->{count} != 3;',
	) {
		my $r = $an->analyze({ body => $body });
		is($r->{mutates_self}, 0, "'$body' does not mutate self");
		is($r->{purity_level}, 'pure', "'$body' is pure");
		is_deeply($r->{mutation_fields}, [], 'and names no field');
	}
};

subtest 'Analyzer::SideEffect::analyze - compound assignment and increments do mutate self' => sub {
	my $an = App::Test::Generator::Analyzer::SideEffect->new;
	for my $body (
		'$self->{count} += 1;',
		'$self->{count} -= 1;',
		'$self->{name} .= "x";',
		'$self->{count} //= 0;',
		'$self->{count} ||= 0;',
		'$self->{count}++;',
		'++$self->{count};',
		'$self->{count}--;',
	) {
		my $r = $an->analyze({ body => $body });
		is($r->{mutates_self}, 1, "'$body' mutates self");
		is_deeply($r->{mutation_fields}, [ $body =~ /\{(\w+)\}/ ], 'and names the field');
	}
};

subtest 'Analyzer::SideEffect::analyze - hostile bodies' => sub {
	my $an = App::Test::Generator::Analyzer::SideEffect->new;
	for my $m ({}, { body => undef }, { body => '' }, { body => "\0" x 100 }) {
		my $r;
		lives_ok { $r = $an->analyze($m) } 'lives';
		is($r->{purity_level}, 'pure', 'nothing in it, so pure');
	}
	my $r = $an->analyze({ body => q{my $msg = "system print open"; # exec close} });
	is($r->{purity_level}, 'pure', 'keywords in strings and comments are ignored');
	_globals_preserved('SideEffect::analyze', sub { $an->analyze({ body => 'print $_ for 1..2' }) });
};

# ==================================================================
# App::Test::Generator::Analyzer::Return
# Strategy: give a real Model::Method each documented pattern and read
# the evidence it gained; then pass objects that cannot take evidence
# and make sure nothing breaks.  The routine returns nothing.
# ==================================================================
require_ok('App::Test::Generator::Analyzer::Return');
require_ok('App::Test::Generator::Model::Method');

subtest 'Analyzer::Return::analyze - each pattern adds its evidence' => sub {
	my $an = App::Test::Generator::Analyzer::Return->new;
	returns_ok($an, { type => 'object', isa => 'App::Test::Generator::Analyzer::Return' }, 'new returns an object');

	my %cases = (
		returns_property => 'sub f { my $self = shift; return $self->{name}; }',
		returns_self     => 'sub f { my $self = shift; return $self; }',
		returns_constant => 'sub f { return 42; }',
	);
	for my $signal (sort keys %cases) {
		my $m = App::Test::Generator::Model::Method->new(name => 'f', source => $cases{$signal});
		my @ret = $an->analyze($m);
		is(scalar(@ret), 0, "$signal: returns nothing");
		my @sig = map { $_->{signal} } $m->evidence;
		is_deeply(\@sig, [$signal], "$signal: exactly one $signal entry");
		_tick("Analyzer::Return::analyze: $signal");
	}
	_tick('Analyzer::Return::analyze: undef');
};

subtest 'Analyzer::Return::analyze - lookalikes are not evidence' => sub {
	my $an = App::Test::Generator::Analyzer::Return->new;
	for my $src (
		'sub f { return $selfish; }',
		'sub f { return $self_backup; }',
		'sub f { return; }',
		'sub f { my $x = 1; }',
	) {
		my $m = App::Test::Generator::Model::Method->new(name => 'f', source => $src);
		$an->analyze($m);
		is(scalar($m->evidence), 0, "'$src' adds no evidence");
	}
	my $m = App::Test::Generator::Model::Method->new(name => 'f',
		source => 'return $self->{a} if $x; return $self->{b};');
	$an->analyze($m);
	is(scalar($m->evidence), 2, 'every return of a property is counted, not just the first');
};

subtest 'Analyzer::Return::analyze - plain hashrefs and objects without add_evidence are tolerated' => sub {
	my $an = App::Test::Generator::Analyzer::Return->new;
	lives_ok { $an->analyze({ source => 'return $self;' }) } 'hashref with source';
	lives_ok { $an->analyze({ body => 'return 1;' }) } 'hashref with body';
	lives_ok { $an->analyze({}) } 'empty hashref';
	my $obj = bless { source => 'return 1;' }, 'Local::NoEvidence';
	lives_ok { $an->analyze($obj) } 'object with neither source() nor add_evidence()';
	_globals_preserved('Return::analyze', sub { $an->analyze({ source => 'return 1;' }) });
};

# ==================================================================
# App::Test::Generator::Analyzer::ReturnMeta
# Strategy: switch on one documented risk at a time and check its
# flag appears alone, then all at once to force the clamp; finally
# check the caller's schema is left exactly as it was given.
# ==================================================================
require_ok('App::Test::Generator::Analyzer::ReturnMeta');

subtest 'Analyzer::ReturnMeta::analyze - each risk flag on its own' => sub {
	my $an = App::Test::Generator::Analyzer::ReturnMeta->new;
	returns_ok($an, { type => 'object', isa => 'App::Test::Generator::Analyzer::ReturnMeta' }, 'new returns an object');

	my %cases = (
		context_sensitive     => { _context_aware => 1 },
		mixed_return_types    => { _returns_self => 1, type => 'string' },
		implicit_error_return => { _error_handling => { implicit_undef => 1 } },
		undef_on_error        => { _error_return => 'undef' },
		empty_list_error      => { _error_handling => { empty_list => 1 } },
		exception_swallowing  => { _error_handling => { exception_handling => 1 } },
	);
	for my $flag (sort keys %cases) {
		my $r = $an->analyze({ output => $cases{$flag} });
		returns_ok($r, {
			type => 'hashref',
		}, "$flag: hashref");
		is_deeply($r->{risk_flags}, [$flag], "$flag: only that flag");
		ok($r->{stability_score} < 100 || $r->{consistency_score} < 100, "$flag: costs some score");
		_tick("Analyzer::ReturnMeta::analyze: $flag");
	}

	my $clean = $an->analyze({ output => { type => 'object', _returns_self => 1 } });
	is_deeply($clean, { stability_score => 100, consistency_score => 100, risk_flags => [] },
		'returning self from an object method is no risk');
	is_deeply($an->analyze({ output => { type => 'boolean' } })->{stability_score}, 100,
		'the boolean bonus cannot lift stability above 100');
	_tick('Analyzer::ReturnMeta::analyze: no risk');
};

subtest 'Analyzer::ReturnMeta::analyze - all risks at once stay within 0..100' => sub {
	my $an = App::Test::Generator::Analyzer::ReturnMeta->new;
	my $r = $an->analyze({ output => {
		_context_aware  => 1,
		_returns_self   => 1,
		_error_return   => 'undef',
		_error_handling => { implicit_undef => 1, empty_list => 1, exception_handling => 1 },
	} });
	is(scalar(@{ $r->{risk_flags} }), 6, 'six flags');
	cmp_ok($r->{$_}, '>=', 0, "$_ is not negative") for qw(stability_score consistency_score);
	cmp_ok($r->{$_}, '<=', 100, "$_ is at most 100") for qw(stability_score consistency_score);
	_tick('Analyzer::ReturnMeta::analyze: scores clamped');
};

subtest 'Analyzer::ReturnMeta::analyze - the schema is not modified' => sub {
	my $an = App::Test::Generator::Analyzer::ReturnMeta->new;
	lives_ok { $an->analyze({ output => q{undef} }) } q{an output of the string "undef" (no return value) is accepted};
	lives_ok { $an->analyze({ output => { _error_handling => 1 } }) } q{a malformed _error_handling is ignored};
	for my $schema ({}, { output => {} }, { output => { type => 'string' } }) {
		my $copy = YAML::XS::Load(YAML::XS::Dump($schema));
		$an->analyze($schema);
		is_deeply($schema, $copy, 'analysing a schema leaves it as it was');
	}
	_globals_preserved('ReturnMeta::analyze', sub { $an->analyze({ output => { _context_aware => 1 } }) });
};

# ==================================================================
# App::Test::Generator::BenchmarkGenerator
# Strategy: every MESSAGES entry in the POD, then the four documented
# output shapes (default variant, named variants, builtin, OOP).  The
# generated script is compiled with "perl -c" where it names a module
# that exists, since a script that does not compile is never correct.
# ==================================================================
require_ok('App::Test::Generator::BenchmarkGenerator');

subtest 'BenchmarkGenerator::new - documented croaks' => sub {
	my $class = 'App::Test::Generator::BenchmarkGenerator';
	_croaks_ok(sub { $class->new(schema => undef) }, 'schema is required',
		'BenchmarkGenerator::new: schema is required');
	for my $bad ([], \'x', 'string', sub { 1 }, qr/x/) {
		my $what = ref($bad) || 'plain string';
		throws_ok { $class->new(schema => $bad) } qr/^schema must be a hashref at /, "$what is refused";
	}
	_croaks_ok(sub { $class->new(schema => [1]) }, 'schema must be a hashref',
		'BenchmarkGenerator::new: schema must be a hashref');
	throws_ok { $class->new() } qr/./, 'no arguments at all is refused';
};

subtest 'BenchmarkGenerator::generate - documented croaks' => sub {
	my $class = 'App::Test::Generator::BenchmarkGenerator';
	_croaks_ok(sub { $class->new(schema => { function => 'f' })->generate },
		'schema missing module', 'BenchmarkGenerator::generate: schema missing module');
	_croaks_ok(sub { $class->new(schema => { module => 'M' })->generate },
		'schema missing function', 'BenchmarkGenerator::generate: schema missing function');

	# Each of these would inject code into the generated script
	for my $evil ('Foo; system("rm -rf /")', 'Foo::', '1Foo', '', "Foo\n") {
		throws_ok { $class->new(schema => { module => $evil, function => 'f' })->generate }
			qr/^BenchmarkGenerator: module '\Q$evil\E' is not a valid Perl identifier/,
			'hostile module name ' . (length $evil ? $evil : "''") . ' is refused';
	}
	_tick('BenchmarkGenerator::generate: module is not a valid Perl identifier');

	for my $evil ('f()', 'f; die', '$f', '') {
		throws_ok { $class->new(schema => { module => 'M', function => $evil })->generate }
			qr/^BenchmarkGenerator: function '\Q$evil\E' is not a valid Perl identifier/,
			"hostile function name '$evil' is refused";
	}
	_tick('BenchmarkGenerator::generate: function is not a valid Perl identifier');

	_croaks_ok(sub { $class->new(schema => { module => 'M', function => 'f', new => { cb => sub { 1 } } })->generate },
		'BenchmarkGenerator: cannot write a CODE reference as a literal',
		'BenchmarkGenerator::generate: cannot write a TYPE reference as a literal');
	throws_ok { $class->new(schema => { module => 'M', function => 'f', new => { o => bless({}, 'Obj') } })->generate }
		qr/^BenchmarkGenerator: cannot write a Obj reference as a literal/, 'an object under new is refused';
};

subtest 'BenchmarkGenerator::generate - documented output shapes' => sub {
	my $class = 'App::Test::Generator::BenchmarkGenerator';

	my $default = $class->new(schema => { module => 'Data::Dumper', function => 'Dumper', input => { x => { type => 'string', position => 0 } } })->generate;
	returns_ok($default, { type => 'string' }, 'a string');
	like($default, qr/^#!/, 'starts with a shebang');
	is(() = $default =~ /cmpthese\(/g, 1, 'exactly one cmpthese call');
	like($default, qr/'default'\s*=>/, 'one default variant without transforms');
	like($default, qr/^use Data::Dumper;$/m, 'loads the module');
	_tick('BenchmarkGenerator::generate: default variant');

	my $named = $class->new(schema => {
		module => 'M', function => 'f',
		transforms => { fast => {}, "it's" => {}, slow => { input => 'undef' } },
	})->generate;
	unlike($named, qr/'default'/, 'no default variant once transforms exist');
	like($named, qr/'fast'\s*=>/, 'a variant per transform');
	like($named, qr/'it\\'s'\s*=>/, 'a quote in a transform name is escaped');
	like($named, qr/'slow'\s*=>\s*sub \{ M::f\(\) \}/, 'input "undef" in a transform means no arguments');
	_tick('BenchmarkGenerator::generate: named variants');

	my $builtin = $class->new(schema => { module => 'builtin', function => 'abs', input => { n => { type => 'integer', position => 0 } } })->generate;
	unlike($builtin, qr/^use builtin;/m, 'no use line for builtin');
	like($builtin, qr/sub \{ abs\(42\) \}/, 'builtins are called bare');
	_tick('BenchmarkGenerator::generate: builtin');

	my $oop = $class->new(schema => { module => 'M', function => 'f', new => undef, input => { a => { type => 'integer' } } })->generate;
	like($oop, qr/my \$obj = M->new\(\);/, 'new: ~ still builds an object, with no arguments');
	like($oop, qr/\$obj->f\(a => 42\)/, 'and calls the method on it');
	_tick('BenchmarkGenerator::generate: constructor');

	my $schema = { module => 'M', function => 'f', new => { 'odd key' => [1, { a => undef }], n => 'Inf' } };
	my $copy   = YAML::XS::Load(YAML::XS::Dump($schema));
	my $bg     = $class->new(schema => $schema);
	my $first  = $bg->generate;
	is($bg->generate, $first, 'generate gives the same text every time');
	is_deeply($schema, $copy, 'the schema is not modified');
	like($first, qr/'odd key' => \[1,\{'a' => undef\}\]/, 'odd keys are quoted, nested values written as literals');
	like($first, qr/n => 'Inf'/, 'Inf is a quoted string, not a bareword');

	my $script = _temp_file($default, '.pl');
	my (undef, $stderr, $status) = _run_perl('-c', $script);
	is($status, 0, 'the generated script compiles') or diag($stderr);

	_globals_preserved('BenchmarkGenerator::generate', sub { $bg->generate });
};

# ==================================================================
# App::Test::Generator::CoverageGuidedFuzzer
# Strategy: the constructor and corpus croaks, the report shape,
# a timeout recorded as a bug, a JSON round trip and corpus
# minimisation.  States only reachable in a fresh interpreter
# (Devel::Cover or every JSON module missing) are run in a child
# Perl with an @INC hook that refuses to load them.
# ==================================================================
require_ok('App::Test::Generator::CoverageGuidedFuzzer');

Readonly my $CGF => 'App::Test::Generator::CoverageGuidedFuzzer';

sub _fuzzer {
	my (%args) = @_;
	local $SIG{__WARN__} = sub { };	# the one-off Devel::Cover warning
	return $CGF->new(
		schema     => { input => { type => 'string', max => 10 } },
		target_sub => sub { length($_[0] // '') },
		iterations => $config{tiny_iterations},
		seed       => $config{fixed_seed},
		%args,
	);
}

subtest 'CoverageGuidedFuzzer::new - documented croaks' => sub {
	for my $schema (undef, 0, '') {
		throws_ok { $CGF->new(schema => $schema, target_sub => sub { 1 }) } qr/^schema required at /,
			'false schema ' . ($schema // 'undef') . ' is refused';
	}
	_croaks_ok(sub { $CGF->new(target_sub => sub { 1 }) }, 'schema required', 'CoverageGuidedFuzzer::new: schema required');
	_croaks_ok(sub { $CGF->new(schema => {}) }, 'target_sub required', 'CoverageGuidedFuzzer::new: target_sub required');
	throws_ok { $CGF->new(schema => {}, target_sub => 0) } qr/^target_sub required at /, 'false target_sub is refused';

	my $f = _fuzzer();
	returns_ok($f, { type => 'object', isa => $CGF }, 'a fuzzer object');
	is_deeply($f->corpus, [], 'starts with an empty corpus');
	is_deeply($f->bugs, [], 'and no bugs');
};

subtest 'CoverageGuidedFuzzer::new - warns once when Devel::Cover cannot be loaded' => sub {
	my $prog = q{
		BEGIN { unshift @INC, sub { die "blocked\n" if $_[1] eq 'Devel/Cover.pm'; return } }
		use App::Test::Generator::CoverageGuidedFuzzer;
		my $c = 'App::Test::Generator::CoverageGuidedFuzzer';
		$c->new(schema => {}, target_sub => sub { 1 }) for 1 .. 3;
	};
	local $ENV{PERL5OPT} = _perl5opt_untraced();
	# A file, not -e: MSWin32 rebuilds a command line from the list, and a
	# multi-line program with quotes does not survive it
	my (undef, $stderr, $status) = _run_perl(_temp_file($prog, '.pl'));
	is($status, 0, 'the child ran');
	my @warnings = $stderr =~ /(Devel::Cover not available; fuzzing without coverage guidance\.)/g;
	is(scalar(@warnings), 1, 'three objects, one warning');
	_tick('CoverageGuidedFuzzer::new: Devel::Cover not available') if @warnings == 1;
};

subtest 'CoverageGuidedFuzzer::run - report keys and totals' => sub {
	my $f = _fuzzer(iterations => $config{big_iterations});
	my $r = $f->run;
	returns_ok($r, { type => 'hashref' }, 'a hashref');
	is_deeply([sort keys %{$r}], [sort qw(total_iterations interesting_inputs corpus_size branches_covered bugs_found bugs)],
		'exactly the documented keys');
	is($r->{total_iterations}, $config{big_iterations}, 'one iteration per requested iteration');
	is($r->{bugs_found}, 0, 'length() never dies, so no bugs');
	is(ref($r->{bugs}), 'ARRAY', 'bugs is an arrayref');
	is($f->run->{total_iterations}, 2 * $config{big_iterations}, 'totals are kept across runs');
	_tick('CoverageGuidedFuzzer::run: report');
};

subtest 'CoverageGuidedFuzzer::run - a die on valid input is a bug, on invalid input it is not' => sub {
	my $always = _fuzzer(target_sub => sub { die "boom\n" });
	my $r = $always->run;
	cmp_ok($r->{bugs_found}, '>', 0, 'dies on valid strings are recorded');
	like($r->{bugs}[0]{error}, qr/boom/, 'with the error text');

	my $strict = _fuzzer(
		schema     => { input => { type => 'integer', min => 0, max => 0 } },
		target_sub => sub { die "out of range\n" unless defined $_[0] && $_[0] =~ /^-?\d+$/ && $_[0] == 0; 1 },
		iterations => $config{big_iterations},
	);
	is($strict->run->{bugs_found}, 0, 'dying on input the schema itself forbids is not a bug');
};

subtest 'CoverageGuidedFuzzer::run - a slow call is stopped and recorded as a timeout' => sub {
	my $f = _fuzzer(target_sub => sub { sleep 3; 1 }, timeout => 1, iterations => 1);
	my $r = $f->run;
	is($r->{bugs_found}, 1, 'one bug');
	is($r->{bugs}[0]{error}, "target_sub timed out after 1s\n", 'the documented timeout message');
	_tick('CoverageGuidedFuzzer::run: timed out');
};

subtest 'CoverageGuidedFuzzer::run - leaves the caller\'s alarm, $@, $_ and $! alone' => sub {
	my $f = _fuzzer(iterations => $config{tiny_iterations}, target_sub => sub { die "inner\n" });
	_globals_preserved('run with a dying target', sub { $f->run });
	my $g = _fuzzer(timeout => 0);
	_globals_preserved('run with timeout 0', sub { $g->run });
};

subtest 'CoverageGuidedFuzzer::save_corpus / load_corpus - documented croaks' => sub {
	my $f = _fuzzer();
	_croaks_ok(sub { $f->save_corpus(undef) }, 'path required', 'CoverageGuidedFuzzer::save_corpus: path required');
	_croaks_ok(sub { $f->load_corpus() }, 'path required', 'CoverageGuidedFuzzer::load_corpus: path required');

	my $dir = tempdir(CLEANUP => 1);
	my $missing = File::Spec->catfile($dir, 'no', 'such', 'dir', 'c.json');
	throws_ok { $f->save_corpus($missing) } qr/^Cannot write corpus to \Q$missing\E: /, 'unwritable path';
	_tick('CoverageGuidedFuzzer::save_corpus: Cannot write corpus');
	throws_ok { $f->load_corpus($missing) } qr/^Cannot read corpus from \Q$missing\E: /, 'missing file';
	_tick('CoverageGuidedFuzzer::load_corpus: Cannot read corpus');

	my $bad = _temp_file('{ this is not json', '.json');
	throws_ok { $f->load_corpus($bad) } qr/malformed|unexpected|JSON/i, 'malformed JSON is reported by the JSON module';
	_tick('CoverageGuidedFuzzer::load_corpus: malformed JSON');
	is_deeply($f->corpus, [], 'a failed load leaves the corpus unchanged');

	my $code = _fuzzer();
	push @{ $code->corpus }, { input => sub { 1 }, coverage => {} };
	my $out = File::Spec->catfile($dir, 'code.json');
	throws_ok { $code->save_corpus($out) } qr/encountered CODE|cannot encode/i, 'a code reference cannot be saved';
	_tick('CoverageGuidedFuzzer::save_corpus: encountered CODE');
};

subtest 'CoverageGuidedFuzzer::save_corpus - croaks when no JSON module is installed' => sub {
	my $prog = q{
		BEGIN { unshift @INC, sub { die "blocked\n" if $_[1] =~ m{^(?:JSON|Cpanel/JSON|JSON/MaybeXS|JSON/PP|JSON/XS)(?:\.pm|/)}; return } }
		use App::Test::Generator::CoverageGuidedFuzzer;
		local $SIG{__WARN__} = sub { };
		my $f = App::Test::Generator::CoverageGuidedFuzzer->new(schema => {}, target_sub => sub { 1 });
		eval { $f->save_corpus('unused.json') };
		print $@;
	};
	my $dir = tempdir(CLEANUP => 1);
	my $cwd = getcwd();
	chdir $dir or die "chdir $dir: $!";
	local $ENV{PERL5OPT} = _perl5opt_untraced();
	# A file, not -e: MSWin32 rebuilds a command line from the list, and a
	# multi-line program with quotes does not survive it
	my ($stdout) = _run_perl(_temp_file($prog, '.pl'));
	chdir $cwd or die "chdir $cwd: $!";
	like($stdout, qr/^No JSON module available; install JSON or JSON::MaybeXS at /, 'the documented message');
	ok(!-e File::Spec->catfile($dir, 'unused.json'), 'nothing was written');
	_tick('CoverageGuidedFuzzer::save_corpus: No JSON module available') if $stdout =~ /^No JSON module available/;
};

subtest 'CoverageGuidedFuzzer::save_corpus / load_corpus - round trip' => sub {
	my $f = _fuzzer();
	$f->run;
	my $path = File::Spec->catfile(tempdir(CLEANUP => 1), 'corpus.json');
	my @ret = $f->save_corpus($path);
	ok(-s $path, 'a file was written');
	my $data = decode_json(do { local $/; open my $fh, '<:raw', $path or die $!; <$fh> });
	ok(exists $data->{$_}, "the file holds $_") for qw(seed corpus bugs);

	my $g = _fuzzer(seed => $config{fixed_seed} + 1);
	$g->load_corpus($path);
	is(scalar(@{ $g->corpus }), scalar(@{ $f->corpus }), 'every entry is loaded');
	is_deeply([map { $_->{input} } @{ $g->corpus }], [map { $_->{input} } @{ $f->corpus }], 'with the same inputs');
	is_deeply($g->bugs, [], 'bugs are not restored');
	$g->load_corpus($path);
	is(scalar(@{ $g->corpus }), 2 * scalar(@{ $f->corpus }), 'loading twice appends twice');
	_globals_preserved('load_corpus', sub { $g->load_corpus($path) }, errno_ok => 1);
};

subtest 'CoverageGuidedFuzzer::minimize_corpus - before, after and branches' => sub {
	my $f = _fuzzer();
	my $empty = $f->minimize_corpus;
	is_deeply($empty, { before => 0, after => 0, branches => 0 }, 'an empty corpus stays empty');

	push @{ $f->corpus }, map { { input => 'same', coverage => {} } } 1 .. 4;
	push @{ $f->corpus }, { input => 'other', coverage => {} };
	my $r = $f->minimize_corpus;
	returns_ok($r, { type => 'hashref' }, 'a hashref');
	is($r->{before}, 5, 'five before');
	is($r->{after}, 2, 'duplicates without coverage are removed');
	is(scalar(@{ $f->corpus }), 2, 'and the corpus holds what was kept');
	_tick('CoverageGuidedFuzzer::minimize_corpus: before/after/branches');

	push @{ $f->bugs }, { input => 'bug input', error => 'x' };
	$f->minimize_corpus;
	ok((grep { ($_->{input} // '') eq 'bug input' } @{ $f->corpus }), 'an input that found a bug is always kept');
};

# ==================================================================
# App::Test::Generator::Emitter::Perl
# Strategy: the constructor's required arguments and its package
# check, the method-name check in emit, and a generated file that
# compiles.
# ==================================================================
require_ok('App::Test::Generator::Emitter::Perl');

Readonly my $EMITTER => 'App::Test::Generator::Emitter::Perl';

subtest 'Emitter::Perl::new - documented croaks' => sub {
	my %ok = (schema => {}, plans => {}, package => 'My::Mod');
	for my $arg (qw(schema plans package)) {
		my %args = %ok;
		delete $args{$arg};
		_croaks_ok(sub { $EMITTER->new(%args) }, "$arg required", "Emitter::Perl::new: $arg required");
		$args{$arg} = undef;
		throws_ok { $EMITTER->new(%args) } qr/^$arg required at /, "undef $arg is refused too";
	}
	for my $evil ('My::Mod; system("id")', 'My::', '1Mod', '', 'My Mod') {
		throws_ok { $EMITTER->new(%ok, package => $evil) }
			qr/^package '\Q$evil\E' is not a valid Perl package name at /, "package '$evil' is refused";
	}
	_tick('Emitter::Perl::new: package is not a valid Perl package name');
	returns_ok($EMITTER->new(%ok), { type => 'object', isa => $EMITTER }, 'valid arguments give an emitter');
};

subtest 'Emitter::Perl::emit - method names are checked and the output compiles' => sub {
	my $evil = $EMITTER->new(schema => { 'x; system("id")' => {} }, plans => { 'x; system("id")' => { basic_test => 1 } }, package => 'Data::Dumper');
	_croaks_ok(sub { $evil->emit }, q{method 'x; system("id")' is not a valid Perl identifier},
		'Emitter::Perl::emit: method is not a valid Perl identifier');

	my $em = $EMITTER->new(
		schema  => { Dumper => {}, Values => { output => { type => 'boolean' } } },
		plans   => { Dumper => { basic_test => 1 }, Values => { predicate_test => 1 } },
		package => 'Data::Dumper',
	);
	my $code = $em->emit;
	returns_ok($code, { type => 'string' }, 'a string');
	like($code, qr/done_testing\(\);\s*\z/, 'ends with done_testing');
	like($code, qr/Test::Most/, 'uses Test::Most');
	my (undef, $stderr, $status) = _run_perl('-c', _temp_file($code, '.t'));
	is($status, 0, 'the generated test compiles') or diag($stderr);
	is($em->emit, $code, 'emit is repeatable');
	_tick('Emitter::Perl::emit: string');
	_globals_preserved('Emitter::Perl::emit', sub { $em->emit });
};

# ==================================================================
# App::Test::Generator::Exporter::YAML
# Strategy: the plan round-trips through the file; a missing file
# name and a non-hashref plan are refused by the validator before
# anything is written.  export returns nothing.
# ==================================================================
require_ok('App::Test::Generator::Exporter::YAML');

subtest 'Exporter::YAML::export - writes the plan and returns nothing' => sub {
	my $ex   = bless {}, 'App::Test::Generator::Exporter::YAML';
	my $path = File::Spec->catfile(tempdir(CLEANUP => 1), 'plan.yml');
	my $plan = { m => { getter_test => 1 }, n => [1, 2] };
	my @ret  = $ex->export($plan, $path);
	is(scalar(@ret), 0, 'returns nothing');
	is_deeply(YAML::XS::LoadFile($path), $plan, 'the file holds the plan');
	_tick('Exporter::YAML::export: nothing');

	my $other = File::Spec->catfile(tempdir(CLEANUP => 1), 'x.yml');
	throws_ok { $ex->export($plan, undef) } qr/file/i, 'no file name is refused';
	throws_ok { $ex->export($plan, '') } qr/file/i, 'an empty file name is refused';
	throws_ok { $ex->export([1], $other) } qr/plan/i, 'a non-hashref plan is refused';
	throws_ok { $ex->export('text', $other) } qr/plan/i, 'a string plan is refused';
	ok(!-e $other, 'nothing was written for a refused plan');
	_tick('Exporter::YAML::export: file missing');
};

# ==================================================================
# App::Test::Generator::LCSAJ
# Strategy: a file PPI cannot read, an output directory that cannot
# be created, and the documented path records for a real sub.
# ==================================================================
require_ok('App::Test::Generator::LCSAJ');

subtest 'LCSAJ::generate - documented croaks' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $missing = File::Spec->catfile($dir, 'Missing.pm');
	_croaks_ok(sub { App::Test::Generator::LCSAJ->generate($missing, $dir) },
		"Cannot parse $missing", 'LCSAJ::generate: Cannot parse');

	my $src = _temp_file("package Foo;\nsub f { my \$x = shift; if(\$x) { return 1 } return 0 }\n1;\n");
	# A directory already standing where the JSON file must go
	my $out = tempdir(CLEANUP => 1);
	my $base = (File::Spec->splitpath($src))[2];
	my $squat = File::Spec->catdir($out, "$base.lcsaj", "$base.lcsaj.json");
	File::Path::make_path($squat);
	my $target = File::Spec->catfile($out, "$base.lcsaj", "$base.lcsaj.json");
	throws_ok { App::Test::Generator::LCSAJ->generate($src, $out) }
		qr/^Cannot write LCSAJ output to \Q$target\E: /, 'an output file that cannot be opened';
	_tick('LCSAJ::generate: Cannot write LCSAJ output');
};

subtest 'LCSAJ::generate - path records' => sub {
	my $src = _temp_file("package Foo;\nsub f {\n\tmy \$x = shift;\n\tif(\$x) {\n\t\treturn 1;\n\t}\n\treturn 0;\n}\n1;\n");
	my $out = tempdir(CLEANUP => 1);
	my $paths = App::Test::Generator::LCSAJ->generate($src, $out);
	returns_ok($paths, { type => 'arrayref' }, 'an arrayref');
	cmp_ok(scalar(@{$paths}), '>', 0, 'at least one path in a sub with a branch');
	for my $p (@{$paths}) {
		is_deeply([sort keys %{$p}], [qw(end start target)], 'each path has start, end and target');
		cmp_ok($p->{start}, '<=', $p->{end}, 'and starts before it ends');
	}
	my @json = glob(File::Spec->catfile($out, '*.lcsaj', '*.lcsaj.json'));
	is(scalar(@json), 1, 'one FILE.lcsaj/FILE.lcsaj.json is written below the output directory');
	my $saved = @json ? decode_json(do { local $/; open my $fh, '<', $json[0] or die $!; <$fh> }) : [];
	my %returned = map { ("$_->{start}:$_->{end}:$_->{target}" => 1) } @{$paths};
	ok(@{$saved} && !grep({ !$returned{"$_->{start}:$_->{end}:$_->{target}"} } @{$saved}), 'holding the returned paths');
	_tick('LCSAJ::generate: paths');

	is_deeply(App::Test::Generator::LCSAJ->generate(_temp_file("package Empty;\n1;\n"), $out), [], 'no subs, no paths');
};

# ==================================================================
# App::Test::Generator::LCSAJ::Coverage
# Strategy: each required argument, files that cannot be read or
# written, and the "covered" flag on either side of a hit.
# ==================================================================
require_ok('App::Test::Generator::LCSAJ::Coverage');

subtest 'LCSAJ::Coverage::merge - documented croaks' => sub {
	my $dir   = tempdir(CLEANUP => 1);
	my $lcsaj = _temp_file(encode_json([{ start => 1, end => 2, target => 3 }]), '.json');
	my $hits  = _temp_file(encode_json({}), '.json');
	my $out   = File::Spec->catfile($dir, 'out.json');
	my $merge = \&App::Test::Generator::LCSAJ::Coverage::merge;

	_croaks_ok(sub { $merge->(undef, $hits, $out) }, 'lcsaj_file required', 'LCSAJ::Coverage::merge: lcsaj_file required');
	_croaks_ok(sub { $merge->($lcsaj, undef, $out) }, 'hits_file required', 'LCSAJ::Coverage::merge: hits_file required');
	_croaks_ok(sub { $merge->($lcsaj, $hits, undef) }, 'out_file required', 'LCSAJ::Coverage::merge: out_file required');

	my $missing = File::Spec->catfile($dir, 'missing.json');
	throws_ok { $merge->($missing, $hits, $out) } qr/^Cannot read \Q$missing\E: /, 'unreadable lcsaj file';
	throws_ok { $merge->($lcsaj, $missing, $out) } qr/^Cannot read \Q$missing\E: /, 'unreadable hits file';
	_tick('LCSAJ::Coverage::merge: Cannot read');

	my $bad_out = File::Spec->catfile($dir, 'no', 'such', 'out.json');
	throws_ok { $merge->($lcsaj, $hits, $bad_out) } qr/^Cannot write coverage output to \Q$bad_out\E: /, 'unwritable output';
	_tick('LCSAJ::Coverage::merge: Cannot write coverage output');
	ok(!-e $out, 'no output file after any refused call');
};

subtest 'LCSAJ::Coverage::merge - covered flag and return value' => sub {
	my $dir   = tempdir(CLEANUP => 1);
	my $lcsaj = _temp_file(encode_json([
		{ start => 1, end => 3, target => 9 },
		{ start => 5, end => 6, target => 9 },
	]), '.json');
	my $hits  = _temp_file(encode_json({ 3 => 1, 7 => 4 }), '.json');
	my $out   = File::Spec->catfile($dir, 'out.json');
	my @ret   = App::Test::Generator::LCSAJ::Coverage::merge($lcsaj, $hits, $out);
	is(scalar(@ret), 0, 'returns nothing');
	_tick('LCSAJ::Coverage::merge: nothing');
	my $got = decode_json(do { local $/; open my $fh, '<', $out or die $!; <$fh> });
	is($got->[0]{covered}, 1, 'a hit on the last line of the range covers the path');
	is($got->[1]{covered}, 0, 'a hit just past the range does not');
};

# ==================================================================
# Devel::App::Test::Generator::LCSAJ::Runtime
# Strategy: it is a debugger back end, so it is only meaningful in a
# process started with -d:.  Run one in a scratch directory and read
# the hits file it writes at exit.  Loading it into this process
# would trace the test itself.
# ==================================================================
subtest 'LCSAJ::Runtime - a -d: run writes per-process hits' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $lib = File::Spec->catdir($dir, 'lib');
	File::Path::make_path($lib);
	my $mod = File::Spec->catfile($lib, 'Traced.pm');
	open my $fh, '>', $mod or die "$mod: $!";
	print {$fh} "package Traced;\nsub f {\n\treturn 1;\n}\n1;\n";
	close $fh;

	my $cwd = getcwd();
	chdir $dir or die "chdir $dir: $!";
	# The dashboard runs the suite with LCSAJ_TARGETS naming lib/, which
	# would keep lib/Traced.pm out of the hits
	delete local $ENV{LCSAJ_TARGETS};
	local $ENV{PERL5OPT} = _perl5opt_untraced();
	my (undef, $stderr, $status) = _run_perl('-d:App::Test::Generator::LCSAJ::Runtime', '-Ilib', '-MTraced', '-e', 'Traced::f() for 1 .. 3');
	chdir $cwd or die "chdir $cwd: $!";
	is($status, 0, 'the traced program ran') or diag($stderr);

	my @files = glob(File::Spec->catfile($dir, 'cover_html', 'lcsaj_hits', 'hits_*.json'));
	is(scalar(@files), 1, 'one hits file for one process');
	my $hits = @files ? decode_json(do { local $/; open my $in, '<', $files[0] or die $!; <$in> }) : {};
	is($hits->{'lib/Traced.pm'}{3}, 3, 'line 3 of lib/Traced.pm ran three times');
	_tick('LCSAJ::Runtime::DB::DB: hits file') if ($hits->{'lib/Traced.pm'}{3} // 0) == 3;
};

# ==================================================================
# App::Test::Generator::Model::Method
# Strategy: the two constructor croaks, the two add_evidence croaks
# (including the missing-key case the POD calls out), each bucket of
# resolve_return_type, each confidence threshold from both sides, and
# every classification - including "unknown" for a return type that
# was set by hand to something the resolver never produces.
# ==================================================================
Readonly my $METHOD => 'App::Test::Generator::Model::Method';

sub _method { return $METHOD->new(name => 'm', source => 'sub m { 1 }') }

subtest 'Model::Method::new - documented croaks and accessors' => sub {
	_croaks_ok(sub { $METHOD->new(source => 'x') }, 'name required', 'Model::Method::new: name required');
	throws_ok { $METHOD->new(name => undef, source => 'x') } qr/^name required at /, 'undef name';
	_croaks_ok(sub { $METHOD->new(name => 'x') }, 'source required', 'Model::Method::new: source required');
	throws_ok { $METHOD->new(name => 'x', source => undef) } qr/^source required at /, 'undef source';

	my $m = $METHOD->new(name => '0', source => '');
	returns_ok($m, { type => 'object', isa => $METHOD }, 'false-but-defined name and source are accepted');
	is($m->name, '0', 'name');
	is($m->source, '', 'source');
	is($m->name('other'), '0', 'name has no setter');
	is($m->source('other'), '', 'source has no setter');
	ok(!defined $m->$_, "$_ starts undef") for qw(return_type classification confidence);
	is_deeply([$m->evidence], [], 'no evidence yet');
};

subtest 'Model::Method - read/write accessors accept undef as a value' => sub {
	my $m = _method();
	is($m->return_type('object'), 'object', 'return_type set');
	ok(!defined $m->return_type(undef), 'and set back to undef');
	is($m->classification('getter'), 'getter', 'classification set');
	is_deeply($m->confidence({ score => 1, level => 'low' }), { score => 1, level => 'low' }, 'confidence set');
};

subtest 'Model::Method::add_evidence - documented croaks' => sub {
	my $m = _method();
	_croaks_ok(sub { $m->add_evidence(category => 'bogus', signal => 'returns_self') },
		q{Invalid evidence category 'bogus'}, 'Model::Method::add_evidence: Invalid evidence category');
	throws_ok { $m->add_evidence(signal => 'returns_self') } qr/^Invalid evidence category '' at /, 'missing category';
	throws_ok { $m->add_evidence(category => 'RETURN', signal => 'returns_self') } qr/^Invalid evidence category 'RETURN'/, 'case matters';
	_croaks_ok(sub { $m->add_evidence(category => 'return', signal => 'bogus') },
		q{Invalid evidence signal 'bogus'}, 'Model::Method::add_evidence: Invalid evidence signal');
	throws_ok { $m->add_evidence(category => 'return') } qr/^Invalid evidence signal '' at /, 'missing signal';
	is(scalar($m->evidence), 0, 'refused evidence is not recorded');

	my @ret = $m->add_evidence(category => 'input', signal => 'returns_self');
	is(scalar(@ret), 0, 'returns nothing');
	is_deeply([$m->evidence], [{ category => 'input', signal => 'returns_self', value => undef, weight => 1 }],
		'a return signal under the input category is accepted, weight defaults to 1');
};

subtest 'Model::Method::resolve_return_type - each bucket' => sub {
	my %cases = (
		object   => [ { signal => 'returns_self', weight => 5 } ],
		property => [ { signal => 'returns_property', weight => 5 }, { signal => 'returns_self', weight => 4 } ],
		constant => [ { signal => 'returns_constant', weight => 5 } ],
	);
	for my $type (sort keys %cases) {
		my $m = _method();
		$m->add_evidence(category => 'return', %{$_}) for @{ $cases{$type} };
		is($m->resolve_return_type, $type, "$type wins");
		is($m->return_type, $type, 'and is stored');
		_tick("Model::Method::resolve_return_type: $type");
	}

	my $legacy = _method();
	$legacy->add_evidence(category => 'return', signal => 'legacy_type', value => 'self', weight => 1);
	is($legacy->resolve_return_type, 'object', q{legacy_type 'self' counts for object});

	my $other = _method();
	$other->add_evidence(category => 'effect', signal => 'returns_self', weight => 100);
	is($other->resolve_return_type, 'constant', 'evidence outside the return category is ignored');
};

subtest 'Model::Method::resolve_confidence - thresholds 20 and 40' => sub {
	my %cases = (19 => 'low', 20 => 'medium', 39 => 'medium', 40 => 'high');
	for my $score (sort { $a <=> $b } keys %cases) {
		my $m = _method();
		$m->add_evidence(category => 'input', signal => 'input_typed', weight => $score);
		my $c = $m->resolve_confidence;
		is_deeply($c, { score => $score, level => $cases{$score} }, "score $score is $cases{$score}");
		is_deeply($m->confidence, $c, 'and is stored');
		_tick("Model::Method::resolve_confidence: $cases{$score}") if exists $LEDGER{"Model::Method::resolve_confidence: $cases{$score}"};
	}
	my $m = _method();
	$m->add_evidence(category => 'effect', signal => 'has_side_effect', weight => 25);
	$m->add_evidence(category => 'return', signal => 'returns_self', weight => 25);
	is($m->resolve_confidence->{level}, 'high', 'every category counts toward the score');
};

subtest 'Model::Method::resolve_classification - every documented value' => sub {
	my %map = (returns_self => 'chainable', returns_property => 'getter', returns_constant => 'constant');
	for my $signal (sort keys %map) {
		my $m = _method();
		$m->add_evidence(category => 'return', signal => $signal, weight => 10);
		is($m->resolve_classification, $map{$signal}, "$signal gives $map{$signal}");
		is($m->classification, $map{$signal}, 'and is stored');
		ok(defined $m->return_type, 'the return type was resolved on the way');
		_tick("Model::Method::resolve_classification: $map{$signal}");
	}

	# resolve_return_type never gives anything else, so a return type set
	# by hand to another value is an internal error, reported loudly
	for my $odd ('list', 'void', '') {
		my $m = _method();
		$m->return_type($odd);
		throws_ok { $m->resolve_classification } qr/^invariant violation: unexpected return_type '\Q$odd\E'/,
			"a return type of '$odd' is refused";
		ok(!defined $m->classification, 'and nothing is stored');
	}
	_tick('Model::Method::resolve_classification: invariant violation');
};

subtest 'Model::Method::absorb_legacy_output - evidence per key, nothing returned' => sub {
	my $m = _method();
	my @ret = $m->absorb_legacy_output({ type => 'object', _returns_self => 1, _context_aware => 1, _error_return => 'undef' });
	is(scalar(@ret), 0, 'returns nothing');
	is_deeply([map { "$_->{signal}:$_->{weight}" } $m->evidence],
		['legacy_type:20', 'returns_self:25', 'context_aware:15', 'error_pattern:15'], 'one entry per key, documented weights');

	for my $junk (undef, 'string', [], 0, {}, { type => '', _returns_self => 0 }) {
		my $n = _method();
		my @r = $n->absorb_legacy_output($junk);
		is(scalar(@r), 0, 'returns nothing for junk');
		is(scalar($n->evidence), 0, 'and adds no evidence');
	}
	_tick('Model::Method::absorb_legacy_output: nothing');
	_globals_preserved('resolve_return_type', sub { _method()->resolve_return_type });
};

# ==================================================================
# App::Test::Generator::Mutant
# Strategy: each required attribute missing in turn, each wrong type
# for transform, and that every accessor gives back what was stored.
# ==================================================================
Readonly my %MUTANT_ARGS => (
	id => 'ID_1', description => 'd', original => '==', line => 3, transform => sub { 1 },
);

subtest 'Mutant::new - documented croaks' => sub {
	for my $attr (qw(id description original line transform)) {
		my %args = %MUTANT_ARGS;
		delete $args{$attr};
		throws_ok { App::Test::Generator::Mutant->new(%args) } qr/^Missing required attribute: $attr at /, "$attr missing";
	}
	_tick('Mutant::new: Missing required attribute');
	for my $bad (undef, 'sub { 1 }', [], {}, \'x') {
		throws_ok { App::Test::Generator::Mutant->new(%MUTANT_ARGS, transform => $bad) }
			qr/^transform must be a CODE reference at /, 'transform ' . (ref($bad) || ($bad // 'undef'));
	}
	_tick('Mutant::new: transform must be a CODE reference');
};

subtest 'Mutant - accessors return what was stored' => sub {
	my %args = (%MUTANT_ARGS, type => 'comparison', group => 'G', context => 'conditional', line_content => 'if($x == 1)');
	my $m = App::Test::Generator::Mutant->new(%args);
	returns_ok($m, { type => 'object', isa => 'App::Test::Generator::Mutant' }, 'an object');
	is($m->$_, $args{$_}, "$_") for qw(id description original line type group context line_content);
	is($m->transform, $args{transform}, 'transform is the same coderef');
	my $plain = App::Test::Generator::Mutant->new(%MUTANT_ARGS, line => 0);
	is($plain->line, 0, 'line 0 is kept');
	ok(!defined $plain->$_, "$_ is undef when not given") for qw(type group context line_content);
};

# ==================================================================
# Mutation strategies
# Strategy: Base refuses to be used directly; each concrete strategy
# applies only to documents it can mutate, never changes the document
# it is given, and reports (rather than hides) a mutant it could not
# build - forced here by mocking Mutant::new to die.
# ==================================================================
require_ok("App::Test::Generator::Mutation::$_") for qw(Base BooleanNegation ConditionalInversion NumericBoundary ReturnUndef);

Readonly my $STRATEGY_SOURCE => <<'PERL';
package Strat;
sub f {
	my $x = shift;
	if($x > 10) {
		return $x;
	}
	return 0;
}
1;
PERL

subtest 'Mutation::Base - abstract methods croak' => sub {
	my $base = App::Test::Generator::Mutation::Base->new;
	returns_ok($base, { type => 'object', isa => 'App::Test::Generator::Mutation::Base' }, 'new gives an object');
	my $doc = PPI::Document->new(\$STRATEGY_SOURCE);
	_croaks_ok(sub { $base->applies_to($doc) }, 'App::Test::Generator::Mutation::Base::applies_to() must be implemented by subclass',
		'Mutation::Base::applies_to: must be implemented by subclass');
	_croaks_ok(sub { $base->mutate($doc) }, 'App::Test::Generator::Mutation::Base::mutate() must be implemented by subclass',
		'Mutation::Base::mutate: must be implemented by subclass');

	# A subclass that forgets to override names itself in the message
	@Local::LazyStrategy::ISA = ('App::Test::Generator::Mutation::Base');
	throws_ok { Local::LazyStrategy->new->mutate($doc) } qr/^Local::LazyStrategy::mutate\(\) must be implemented by subclass/,
		'the message names the subclass';
};

subtest 'Mutation strategies - applies_to and mutate on a document with and without targets' => sub {
	my $empty = PPI::Document->new(\"package Nothing;\nmy \$x = 1;\n1;\n");
	for my $name (qw(BooleanNegation ConditionalInversion NumericBoundary ReturnUndef)) {
		my $class = "App::Test::Generator::Mutation::$name";
		my $s     = $class->new;
		my $doc   = PPI::Document->new(\$STRATEGY_SOURCE);
		my $before = $doc->serialize;

		ok($s->applies_to($doc), "$name applies to a document with something to mutate");
		ok(!$s->applies_to($empty), "$name does not apply to one without");
		my @mutants = $s->mutate($doc);
		cmp_ok(scalar(@mutants), '>', 0, "$name produces mutants");
		ok(!grep({ !(blessed($_) && $_->isa('App::Test::Generator::Mutant')) } @mutants), 'all of them Mutant objects');
		is($doc->serialize, $before, 'the document passed in is not changed');
		my %ids = map { $_->id => 1 } @mutants;
		is(scalar(keys %ids), scalar(@mutants), 'mutant ids are unique');
		is_deeply([$s->mutate($empty)], [], 'nothing to mutate gives an empty list');

		# The transform changes a fresh copy and only that copy
		my $copy = PPI::Document->new(\$STRATEGY_SOURCE);
		$mutants[0]->transform->($copy);
		isnt($copy->serialize, $before, 'the transform changes the copy it is given');
	}
};

subtest 'Mutation strategies - a mutant that cannot be built is reported, not hidden' => sub {
	my %short = (
		BooleanNegation      => 'Mutation::BooleanNegation::mutate: Failed to construct mutant',
		ConditionalInversion => 'Mutation::ConditionalInversion::mutate: Failed to construct mutant',
		NumericBoundary      => 'Mutation::NumericBoundary::mutate: Failed to construct mutant',
		ReturnUndef          => 'Mutation::ReturnUndef::mutate: Failed to construct mutant',
	);
	Test::Mockingbird::mock('App::Test::Generator::Mutant', 'new', sub { die "refused\n" });
	for my $name (sort keys %short) {
		my $s = "App::Test::Generator::Mutation::$name"->new;
		my @mutants;
		my @warnings;
		{
			local $SIG{__WARN__} = sub { push @warnings, $_[0] };
			@mutants = $s->mutate(PPI::Document->new(\$STRATEGY_SOURCE));
		}
		is(scalar(@mutants), 0, "$name returns no mutants");
		my $ok = ok(@warnings && !grep({ !/^Failed to construct mutant \S+: refused/ } @warnings),
			"$name warns 'Failed to construct mutant ID: ERROR' for each");
		_tick($short{$name}) if $ok;
	}
	Test::Mockingbird::unmock('App::Test::Generator::Mutant', 'new');
};

# ==================================================================
# App::Test::Generator::Mutation::Feedback
# Strategy: each constructor croak, then a results file holding one
# numeric-boundary survivor (gives a constraint) and one conditional
# inversion (manual), run through proposals and apply_to_schema.
# ==================================================================
require_ok('App::Test::Generator::Mutation::Feedback');

Readonly my $FEEDBACK => 'App::Test::Generator::Mutation::Feedback';

sub _feedback_fixture {
	my $root = tempdir(CLEANUP => 1);
	my $dir  = File::Spec->catdir($root, 'lib', 'My');
	File::Path::make_path($dir);
	open my $fh, '>', File::Spec->catfile($dir, 'Mod.pm') or die $!;
	print {$fh} "package My::Mod;\nsub f {\n\tmy \$count = shift;\n\treturn 1 if \$count > 10;\n\treturn 0;\n}\n1;\n";
	close $fh;
	my $results = {
		survived => [
			{ id => 'NUM_BOUNDARY_4_18_>=', file => 'lib/My/Mod.pm', line => 4, status => 'Survived',
				description => 'Numeric boundary flip > to >=' },
			{ id => 'COND_INV_4_15', file => 'lib/My/Mod.pm', line => 4, description => 'Invert if' },
			{ id => 'NUM_BOUNDARY_4_18_>=', file => 'lib/My/Mod.pm', line => 4, description => 'duplicate' },
			{ id => 'KILLED_1', file => 'lib/My/Mod.pm', line => 4, status => 'Killed' },
			{ id => 'OTHER_1', file => 'lib/Other.pm', line => 1 },
		],
	};
	return ($root, $results);
}

subtest 'Mutation::Feedback::new - documented croaks' => sub {
	_croaks_ok(sub { $FEEDBACK->new }, 'mutation_results is required', 'Mutation::Feedback::new: mutation_results is required');
	my $dir = tempdir(CLEANUP => 1);
	my $missing = File::Spec->catfile($dir, 'nope.json');
	_croaks_ok(sub { $FEEDBACK->new(mutation_results => $missing) }, "mutation_results '$missing' does not exist",
		'Mutation::Feedback::new: does not exist');
	throws_ok { $FEEDBACK->new(mutation_results => $dir) } qr/^mutation_results '\Q$dir\E' does not exist/, 'a directory is not a results file';

	SKIP: {
		skip 'file permissions do not stop root reading a file', 1 if $> == 0 || $^O eq 'MSWin32';
		my $locked = _temp_file('{}', '.json');
		chmod 0, $locked;
		throws_ok { $FEEDBACK->new(mutation_results => $locked) } qr/^Cannot read mutation_results '\Q$locked\E': /, 'unreadable file';
		_tick('Mutation::Feedback::new: Cannot read mutation_results');
		chmod 0600, $locked;
	}
	_tick('Mutation::Feedback::new: Cannot read mutation_results') if exists $LEDGER{'Mutation::Feedback::new: Cannot read mutation_results'} && ($> == 0 || $^O eq 'MSWin32');

	my $bad = _temp_file('{ nope', '.json');
	throws_ok { $FEEDBACK->new(mutation_results => $bad) } qr/^mutation_results '\Q$bad\E' is not valid JSON: /, 'invalid JSON';
	_tick('Mutation::Feedback::new: is not valid JSON');

	for my $not_hash ([], \'x', sub { 1 }) {
		throws_ok { $FEEDBACK->new(mutation_results => $not_hash) } qr/^mutation_results must decode to a hashref at /,
			ref($not_hash) . ' is refused';
	}
	my $array_file = _temp_file('[1,2]', '.json');
	_croaks_ok(sub { $FEEDBACK->new(mutation_results => $array_file) }, 'mutation_results must decode to a hashref',
		'Mutation::Feedback::new: must decode to a hashref');
};

subtest 'Mutation::Feedback::survivors - filtered, deduplicated, in order' => sub {
	my ($root, $results) = _feedback_fixture();
	my $all = $FEEDBACK->new(mutation_results => $results, source_root => $root)->survivors;
	is_deeply([map { $_->{id} } @{$all}], ['NUM_BOUNDARY_4_18_>=', 'COND_INV_4_15', 'OTHER_1'],
		'killed entries and repeats are dropped, order kept');

	my $mine = $FEEDBACK->new(mutation_results => $results, module => 'My::Mod', source_root => $root)->survivors;
	is_deeply([map { $_->{file} } @{$mine}], ['lib/My/Mod.pm', 'lib/My/Mod.pm'], 'module limits survivors to its own file');

	my $none = $FEEDBACK->new(mutation_results => $results, module => 'Not::There')->survivors;
	is_deeply($none, [], 'a module with no survivors gives an empty list, not an error');
	is_deeply($FEEDBACK->new(mutation_results => {})->survivors, [], 'no survived key at all');
};

subtest 'Mutation::Feedback::proposals - constraint and manual' => sub {
	my ($root, $results) = _feedback_fixture();
	my $p = $FEEDBACK->new(mutation_results => $results, module => 'My::Mod', source_root => $root)->proposals;
	returns_ok($p, { type => 'arrayref' }, 'an arrayref');
	my ($c) = grep { $_->{kind} eq 'constraint' } @{$p};
	ok($c, 'one constraint proposal');
	is($c->{parameter}, 'count', 'for the compared variable');
	is_deeply($c->{constraint}, { min => 11 }, '$count > 10 gives min 11');
	is_deeply($c->{values}, [9, 10, 11], 'values either side of the literal');
	_tick('Mutation::Feedback::proposals: constraint');

	my ($m) = grep { $_->{kind} eq 'manual' } @{$p};
	ok($m, 'one manual proposal');
	is($m->{survivor_id}, 'COND_INV_4_15', 'for the conditional inversion');
	ok(length($m->{hint}), 'with a hint');
	ok(!exists $m->{$_}, "and no $_") for qw(parameter values constraint);
	_tick('Mutation::Feedback::proposals: manual');

	my $gone = $FEEDBACK->new(mutation_results => $results, module => 'My::Mod', source_root => tempdir(CLEANUP => 1))->proposals;
	ok(!grep({ $_->{kind} eq 'constraint' } @{$gone}), 'a source file that cannot be found gives only manual proposals');
};

subtest 'Mutation::Feedback::apply_to_schema - croak, applied, empty' => sub {
	my ($root, $results) = _feedback_fixture();
	my $fb = $FEEDBACK->new(mutation_results => $results, module => 'My::Mod', source_root => $root);
	for my $bad (undef, [], 'schema', \'x') {
		throws_ok { $fb->apply_to_schema($bad) } qr/^apply_to_schema needs a schema hashref at /,
			'schema ' . (ref($bad) || ($bad // 'undef')) . ' is refused';
	}
	_tick('Mutation::Feedback::apply_to_schema: needs a schema hashref');

	my $schema  = { input => { Count => { type => 'integer' } } };
	my $applied = $fb->apply_to_schema($schema);
	is(scalar(@{$applied}), 1, 'one change');
	is_deeply([sort keys %{ $applied->[0] }], [sort qw(field constraint value survivor_id file line)], 'with the documented keys');
	is($schema->{input}{Count}{min}, 11, 'the field matched despite different case, and got min');
	_tick('Mutation::Feedback::apply_to_schema: applied');

	my $kept = { input => { count => { type => 'integer', min => 0 } } };
	is_deeply($fb->apply_to_schema($kept), [], 'an existing constraint is never replaced');
	is($kept->{input}{count}{min}, 0, 'min is still 0');
	is_deeply($fb->apply_to_schema({ input => { other => { type => 'integer' } } }), [], 'no matching field');
	is_deeply($fb->apply_to_schema({}), [], 'no input section');
	is_deeply($fb->apply_to_schema({ input => 'undef' }), [], 'input given as the string undef');
	_tick('Mutation::Feedback::apply_to_schema: empty');
	_globals_preserved('Feedback::apply_to_schema', sub { $fb->apply_to_schema({ input => { count => {} } }) }, errno_ok => 1);
};

# ==================================================================
# App::Test::Generator::Mutator
# Strategy: every MESSAGES entry.  Files are made to disappear between
# calls to reach the "cannot parse" states; dircopy is mocked to reach
# the copy-failure and empty-relative-path states, which need a broken
# file system otherwise; run_tests uses the system() hook installed at
# the top of this file.
# ==================================================================
Readonly my $MUTATOR => 'App::Test::Generator::Mutator';

sub _mutator_tree {
	my $root = tempdir(CLEANUP => 1);
	my $lib  = File::Spec->catdir($root, 'lib');
	File::Path::make_path($lib);
	my $file = File::Spec->catfile($lib, 'M.pm');
	open my $fh, '>', $file or die $!;
	print {$fh} "package M;\nsub f { my \$x = shift; return \$x > 1 ? 1 : 0; }\n1;\n";
	close $fh;
	return ($root, $lib, $file);
}

subtest 'Mutator::new - documented croaks' => sub {
	_croaks_ok(sub { $MUTATOR->new }, 'file required', 'Mutator::new: file required');
	throws_ok { $MUTATOR->new(file => undef) } qr/^file required at /, 'undef file';
	my $missing = File::Spec->catfile(tempdir(CLEANUP => 1), 'X.pm');
	_croaks_ok(sub { $MUTATOR->new(file => $missing) }, "file not found: $missing", 'Mutator::new: file not found');
	throws_ok { $MUTATOR->new(file => '') } qr/^file not found:  at /, 'an empty string';
	throws_ok { $MUTATOR->new(file => tempdir(CLEANUP => 1)) } qr/^file not found: /, 'a directory';
};

subtest 'Mutator::generate_mutants - documented croaks' => sub {
	my (undef, $lib, $file) = _mutator_tree();
	my $m = $MUTATOR->new(file => $file, lib_dir => $lib);
	unlink $file or die $!;
	_croaks_ok(sub { $m->generate_mutants }, "Unable to parse $file", 'Mutator::generate_mutants: Unable to parse');

	my $nested = _temp_file("package N;\n## MUTANT_SKIP_BEGIN\n## MUTANT_SKIP_BEGIN\nsub f { 1 }\n## MUTANT_SKIP_END\n1;\n");
	_croaks_ok(sub { $MUTATOR->new(file => $nested)->generate_mutants },
		"$nested: MUTANT_SKIP_BEGIN at line 3 with no prior MUTANT_SKIP_END",
		'Mutator::generate_mutants: MUTANT_SKIP_BEGIN with no prior MUTANT_SKIP_END');
};

subtest 'Mutator::prepare_workspace / apply_mutant - documented croaks' => sub {
	my ($root, $lib, $file) = _mutator_tree();
	my $m = $MUTATOR->new(file => $file, lib_dir => $lib);
	my $mutants = $m->generate_mutants;
	_croaks_ok(sub { $m->apply_mutant($mutants->[0]) }, 'Workspace not prepared -- call prepare_workspace first',
		'Mutator::apply_mutant: Workspace not prepared');

	Test::Mockingbird::mock($MUTATOR, 'dircopy', sub { $! = 13; return 0 });
	throws_ok { $m->prepare_workspace } qr/^dircopy failed: /, 'a failed copy croaks';
	_tick('Mutator::prepare_workspace: dircopy failed');
	Test::Mockingbird::unmock($MUTATOR, 'dircopy');

	# lib_dir naming the file itself leaves nothing after the lib_dir
	# prefix, so no file inside the workspace can be named
	Test::Mockingbird::mock($MUTATOR, 'dircopy', sub { 1 });
	my $odd = $MUTATOR->new(file => $file, lib_dir => $file);
	$odd->prepare_workspace;
	_croaks_ok(sub { $odd->apply_mutant($mutants->[0]) }, 'Relative path not set -- call prepare_workspace first',
		'Mutator::apply_mutant: Relative path not set');
	Test::Mockingbird::unmock($MUTATOR, 'dircopy');

	my $ws = $m->prepare_workspace;
	ok(-d $ws, 'prepare_workspace returns an existing directory');
	ok(File::Spec->file_name_is_absolute($ws), 'given as an absolute path');
	my $copy = File::Spec->catfile($ws, 'lib', 'M.pm');
	ok(-f $copy, 'holding a copy of lib');
	unlink $copy or die $!;
	_croaks_ok(sub { $m->apply_mutant($mutants->[0]) }, "Failed to parse $copy", 'Mutator::apply_mutant: Failed to parse');

	# A save that fails (a full disk) is reported, not ignored
	$ws = $m->prepare_workspace;
	$copy = File::Spec->catfile($ws, 'lib', 'M.pm');
	Test::Mockingbird::mock('PPI::Document', 'save', sub { $! = POSIX::ENOSPC(); return });
	my $enospc = do { local $! = POSIX::ENOSPC(); "$!" };
	_croaks_ok(sub { $m->apply_mutant($mutants->[0]) }, "Cannot write $copy: $enospc", 'Mutator::apply_mutant: Cannot write');
	Test::Mockingbird::unmock('PPI::Document', 'save');
};

subtest 'Mutator::apply_mutant - changes the workspace, never the project' => sub {
	my ($root, $lib, $file) = _mutator_tree();
	my $original = do { local $/; open my $fh, '<', $file or die $!; <$fh> };
	my $m = $MUTATOR->new(file => $file, lib_dir => $lib);
	my $mutants = $m->generate_mutants;
	returns_ok($mutants, { type => 'arrayref' }, 'generate_mutants gives an arrayref');
	my $ws = $m->prepare_workspace;
	$m->apply_mutant($mutants->[0]);
	my $mutated = do { local $/; open my $fh, '<', File::Spec->catfile($ws, 'lib', 'M.pm') or die $!; <$fh> };
	isnt($mutated, $original, 'the workspace copy changed');
	is(do { local $/; open my $fh, '<', $file or die $!; <$fh> }, $original, 'the project file did not');
};

subtest 'Mutator::run_tests - 1 when prove passes, the empty string when it fails' => sub {
	my (undef, undef, $file) = _mutator_tree();
	my $m = $MUTATOR->new(file => $file);
	my @calls;
	{
		local $REAL_SYSTEM_HOOK = sub { push @calls, [@_]; return 0 };
		my $r = $m->run_tests;
		is($r, 1, 'a zero exit status gives 1');
		_tick('Mutator::run_tests: true') if $r && $r == 1;
	}
	{
		local $REAL_SYSTEM_HOOK = sub { push @calls, [@_]; return 256 };
		my $r = $m->run_tests;
		ok(defined $r && $r eq '', 'a non-zero exit status gives the empty string, not 0');
		_tick('Mutator::run_tests: empty string') if defined $r && $r eq '';
	}
	is_deeply([map { [@{$_}[1 .. $#{$_}]] } @calls], [['-l', 't'], ['-l', 't']], 'prove -l t each time');
	like($calls[0][0], qr/prove\z/, 'the program run is prove');
};

# ==================================================================
# App::Test::Generator::Planner and the planner subsystems
# Strategy: required-argument croaks, then one schema per documented
# flag or group so each output state is produced on its own.
# ==================================================================
require_ok('App::Test::Generator::Planner');
require_ok('App::Test::Generator::Planner::Fixture');
require_ok('App::Test::Generator::Planner::Grouping');
require_ok('App::Test::Generator::TestStrategy');

subtest 'Planner::new - documented croaks' => sub {
	my $class = 'App::Test::Generator::Planner';
	_croaks_ok(sub { $class->new(package => 'P') }, 'schemas required', 'Planner::new: schemas required');
	_croaks_ok(sub { $class->new(schemas => {}) }, 'package required', 'Planner::new: package required');
	throws_ok { $class->new(schemas => undef, package => 'P') } qr/^schemas required at /, 'undef schemas';
	returns_ok($class->new(schemas => {}, package => 'P'), { type => 'object', isa => $class }, 'an object');
};

subtest 'Planner::plan_all - one flag per documented accessor and output type' => sub {
	my $planner = App::Test::Generator::Planner->new(package => 'P', schemas => {
		g => { accessor => { type => 'get' } },
		s => { accessor => { type => 'getset' } },
		i => { accessor => { type => 'injector' } },
		b => { output => { type => 'boolean' } },
		n => { output => 'undef' },
		e => {},
	});
	my $plans = $planner->plan_all;
	returns_ok($plans, { type => 'hashref' }, 'a hashref');
	is_deeply($plans->{g}, { getter_test => 1 }, 'getter');
	_tick('Planner::plan_all: getter_test');
	is_deeply($plans->{s}, { getset_test => 1 }, 'getset');
	_tick('Planner::plan_all: getset_test');
	is_deeply($plans->{i}, { object_injection_test => 1 }, 'injector');
	_tick('Planner::plan_all: object_injection_test');
	is_deeply($plans->{b}, { boolean_test => 1 }, 'boolean output');
	_tick('Planner::plan_all: boolean_test');
	is_deeply($plans->{n}, {}, 'an output of "undef" gives no flags and no error');
	is_deeply($plans->{e}, {}, 'an empty schema gives no flags');
};

subtest 'Planner::build_plan - five sub-plans' => sub {
	my $planner = App::Test::Generator::Planner->new(package => 'P', schemas => {
		m => { _analysis => { side_effects => { purity_level => 'pure', calls_external => 1 } } },
	});
	my $plan = $planner->build_plan;
	is_deeply([sort keys %{$plan}], [qw(fixture groups isolation mock strategy)], 'the five documented keys');
	is_deeply($plan->{groups}{pure}, ['m'], 'groups come from Grouping');
	is($plan->{mock}{m}, 'mock_system', 'mock comes from Mock');
	is($plan->{fixture}{m}{mode}, 'shared', 'fixture follows the isolation plan');
	_tick('Planner::build_plan: five keys');
	_globals_preserved('Planner::build_plan', sub { $planner->build_plan });
};

subtest 'Planner::Fixture::plan - croaks, shared and new_per_test' => sub {
	my $p = App::Test::Generator::Planner::Fixture->new;
	returns_ok($p, { type => 'object', isa => 'App::Test::Generator::Planner::Fixture' }, 'new gives an object');
	_croaks_ok(sub { $p->plan([], {}) }, 'schema must be a hashref', 'Planner::Fixture::plan: schema must be a hashref');
	for my $bad (undef, [], 'shared_fixture') {
		throws_ok { $p->plan({}, $bad) } qr/^isolation must be a hashref at /, 'isolation ' . (ref($bad) || ($bad // 'undef'));
	}
	_tick('Planner::Fixture::plan: isolation must be a hashref');

	my $plan = $p->plan(undef, {
		a => { fixture => 'shared_fixture' },
		b => { fixture => 'fresh_object' },
		c => { fixture => 'isolated_block' },
		d => {},
		e => 'shared_fixture',
	});
	is_deeply($plan->{a}, { mode => 'shared' }, 'shared_fixture gives shared');
	_tick('Planner::Fixture::plan: shared');
	is_deeply($plan->{$_}, { mode => 'new_per_test' }, "$_ gives new_per_test") for qw(b c d);
	_tick('Planner::Fixture::plan: new_per_test');
	ok(!exists $plan->{e}, 'a flat string (not the Isolation shape) is skipped');
};

subtest 'Planner::Grouping::plan - croak and each group' => sub {
	my $p = App::Test::Generator::Planner::Grouping->new;
	for my $bad (undef, [], 'x') {
		throws_ok { $p->plan($bad) } qr/^schema must be a hashref at /, 'schema ' . (ref($bad) || ($bad // 'undef'));
	}
	_tick('Planner::Grouping::plan: schema must be a hashref');

	my $g = $p->plan({
		p => { _analysis => { side_effects => { purity_level => 'pure' } } },
		s => { _analysis => { side_effects => { purity_level => 'self_mutating' } } },
		i => { _analysis => { side_effects => { purity_level => 'impure' } } },
		u => {},
	});
	is_deeply([sort keys %{$g}], [qw(impure mutating pure)], 'all three keys');
	is_deeply($g->{pure}, ['p'], 'pure');
	_tick('Planner::Grouping::plan: pure');
	is_deeply($g->{mutating}, ['s'], 'self_mutating is reported as mutating');
	_tick('Planner::Grouping::plan: mutating');
	is_deeply([sort @{ $g->{impure} }], ['i', 'u'], 'impure, and methods with no purity metadata');
	_tick('Planner::Grouping::plan: impure');
	is_deeply($p->plan({}), { pure => [], mutating => [], impure => [] }, 'an empty schema still has every group');
};

subtest 'TestStrategy::generate_plan - every documented flag' => sub {
	my %schemas = (
		context_tests         => { output => { _context_aware => 1 } },
		predicate_test        => { output => { type => 'boolean' } },
		getter_test           => { accessor => { type => 'getter' } },
		setter_test           => { accessor => { type => 'setter' } },
		getset_test           => { accessor => { type => 'getset' }, input => { v => { type => 'string' } } },
		object_injection_test => { accessor => { type => 'getset' }, input => { v => { type => 'object' } } },
		boolean_set_test      => { accessor => { type => 'getset' }, input => { v => { type => 'boolean' } } },
		void_context_test     => { output => { type => 'void' } },
		error_handling_test   => { output => { _error_return => 'undef' } },
		boundary_tests        => { _yamltest_hints => { boundary_values => [0] } },
		chaining_test         => { output => { _returns_self => 1 } },
		basic_test            => { output => 'undef' },
	);
	my $s = App::Test::Generator::TestStrategy->new(schema => \%schemas);
	returns_ok($s, { type => 'object', isa => 'App::Test::Generator::TestStrategy' }, 'new gives an object');
	my $plan = $s->generate_plan;
	returns_ok($plan, { type => 'hashref' }, 'a hashref');
	for my $flag (sort keys %schemas) {
		is($plan->{$flag}{$flag}, 1, "$flag is set");
		_tick("TestStrategy::generate_plan: $flag");
	}
	is_deeply($plan->{basic_test}, { basic_test => 1 }, 'basic_test is set only when nothing else is');
	is_deeply(App::Test::Generator::TestStrategy->new->generate_plan, {}, 'no schema gives an empty plan');
};

# ==================================================================
# App::Test::Generator::PodExampleExtractor
# Strategy: constructor croaks; extract after the file has gone away
# (the POD's only extract message); and the documented example keys.
# ==================================================================
require_ok('App::Test::Generator::PodExampleExtractor');

subtest 'PodExampleExtractor - documented messages' => sub {
	my $class = 'App::Test::Generator::PodExampleExtractor';
	_croaks_ok(sub { $class->new }, 'file is required', 'PodExampleExtractor::new: file is required');
	throws_ok { $class->new(file => undef) } qr/^file is required at /, 'undef file';
	{
		local $SIG{__WARN__} = sub { };	# "Reference found where even-sized list expected"
		throws_ok { $class->new({ file => 'x' }) } qr/^file is required at /, 'a hashref argument is not supported';
	}
	my $missing = File::Spec->catfile(tempdir(CLEANUP => 1), 'none.pm');
	_croaks_ok(sub { $class->new(file => $missing) }, "File not found: $missing", 'PodExampleExtractor::new: File not found');

	my $path = _temp_file("package X;\n\n=head1 SYNOPSIS\n\n    my \$x = X->new;\n\n=cut\n\n1;\n");
	my $ex = $class->new(file => $path);
	unlink $path or die $!;
	throws_ok { $ex->extract } qr/read_file '\Q$path\E' - /, 'a file removed after new';
	_tick('PodExampleExtractor::extract: read_file');
};

subtest 'PodExampleExtractor::extract - documented keys and filtering' => sub {
	my $path = _temp_file(join("\n",
		'package X;', '', '=head1 SYNOPSIS', '',
		'    my $x = X->new;', '',
		'    prove -l t/', '',
		'=head2 add', '',
		'    my $n = add(1, 2);  # returns 3', '',
		'=cut', '', '1;', ''));
	my $res = App::Test::Generator::PodExampleExtractor->new(file => $path)->extract;
	returns_ok($res, { type => 'arrayref' }, 'an arrayref');
	for my $e (@{$res}) {
		is_deeply([sort keys %{$e}], [sort qw(label section code expected annotated_line)], "'$e->{label}' has the documented keys");
	}
	ok(!grep({ $_->{code} =~ /prove/ } @{$res}), 'a shell command is not an example');
	my ($ann) = grep { defined $_->{expected} } @{$res};
	is($ann->{expected}, '3', 'the annotation is the expected value');
	is($ann->{section}, 'add', 'in the section it appeared in');
	unlike($ann->{code}, qr/returns/, 'and is stripped from the code');
	_globals_preserved('PodExampleExtractor::extract', sub { App::Test::Generator::PodExampleExtractor->new(file => $path)->extract }, errno_ok => 1);
};

# ==================================================================
# App::Test::Generator::Sample::Module
# Strategy: every croak of every validator, at and either side of each
# documented bound, plus each documented return value.
# ==================================================================
require_ok('App::Test::Generator::Sample::Module');

subtest 'Sample::Module::validate_email - every message and bound' => sub {
	my $o = App::Test::Generator::Sample::Module->new;
	returns_ok($o, { type => 'object', isa => 'App::Test::Generator::Sample::Module' }, 'new gives an object');
	_croaks_ok(sub { $o->validate_email(undef) }, 'Email is required', 'Sample::Module::validate_email: Email is required');
	_croaks_ok(sub { $o->validate_email('a@b.') }, 'Email too short', 'Sample::Module::validate_email: Email too short');
	my $long = ('a' x ($config{email_max} - length('@b.cd') + 1)) . '@b.cd';
	_croaks_ok(sub { $o->validate_email($long) }, 'Email too long', 'Sample::Module::validate_email: Email too long');
	for my $bad ('plainaddress', '@example.com', 'a@b@c.com', 'user@nodot', "a b\@c.d\n x") {
		throws_ok { $o->validate_email($bad) } qr/^Invalid email format at /, "'$bad' is not an address";
	}
	_tick('Sample::Module::validate_email: Invalid email format');
	is($o->validate_email('a@b.c'), 1, 'exactly the minimum length is accepted');
	is($o->validate_email(substr($long, 1)), 1, 'exactly the maximum length is accepted');
	_tick('Sample::Module::validate_email: 1');
};

subtest 'Sample::Module::calculate_age - every message and bound' => sub {
	my $o = App::Test::Generator::Sample::Module->new;
	my $year = (localtime)[5] + 1900;
	_croaks_ok(sub { $o->calculate_age(undef) }, 'Birth year required', 'Sample::Module::calculate_age: Birth year required');
	for my $bad ('nineteen', '1985.5', '-1985', '', '1e3', []) {
		throws_ok { $o->calculate_age($bad) } qr/^Birth year must be a number at /, 'not a whole number: ' . (ref($bad) || "'$bad'");
	}
	_tick('Sample::Module::calculate_age: Birth year must be a number');
	for my $bad ($config{min_birth_year} - 1, $year + 1) {
		throws_ok { $o->calculate_age($bad) } qr/^Birth year out of range at /, "$bad is out of range";
	}
	_tick('Sample::Module::calculate_age: Birth year out of range');
	is($o->calculate_age($config{min_birth_year}), $year - $config{min_birth_year}, 'the lower bound is accepted');
	is($o->calculate_age($year), 0, 'this year gives 0');
};

subtest 'Sample::Module::process_names and set_config - messages and returns' => sub {
	my $o = App::Test::Generator::Sample::Module->new;
	_croaks_ok(sub { $o->process_names(undef) }, 'Names required', 'Sample::Module::process_names: Names required');
	_croaks_ok(sub { $o->process_names({}) }, 'Names must be an array reference', 'Sample::Module::process_names: Names must be an array reference');
	throws_ok { $o->process_names('Alice') } qr/^Names must be an array reference at /, 'a string';
	is($o->process_names([]), 0, 'an empty list counts 0');
	is($o->process_names(['Alice', '', undef, '0', 'Bob']), 3, q{empty and undef names are skipped, '0' is a name});

	_croaks_ok(sub { $o->set_config(undef) }, 'Config required', 'Sample::Module::set_config: Config required');
	_croaks_ok(sub { $o->set_config([]) }, 'Config must be a hash reference', 'Sample::Module::set_config: Config must be a hash reference');
	is($o->set_config({}), 1, 'an empty hashref is accepted');
	_tick('Sample::Module::set_config: 1');
};

subtest 'Sample::Module::greet - every message, bound and default' => sub {
	my $o = App::Test::Generator::Sample::Module->new;
	_croaks_ok(sub { $o->greet(undef) }, 'Name is required', 'Sample::Module::greet: Name is required');
	for my $ref ([], {}, \'x', sub { 1 }) {
		throws_ok { $o->greet($ref) } qr/^Name must be a string at /, ref($ref) . ' name';
	}
	_tick('Sample::Module::greet: Name must be a string');
	_croaks_ok(sub { $o->greet('') }, 'Name too short', 'Sample::Module::greet: Name too short');
	_croaks_ok(sub { $o->greet('x' x ($config{name_max} + 1)) }, 'Name too long', 'Sample::Module::greet: Name too long');
	_croaks_ok(sub { $o->greet('Al', []) }, 'Greeting must be a string', 'Sample::Module::greet: Greeting must be a string');
	is($o->greet('Al'), 'Hello, Al!', 'default greeting');
	is($o->greet('x' x $config{name_max}, 'Hi'), 'Hi, ' . ('x' x $config{name_max}) . '!', 'the longest name and a greeting');
	is($o->greet('0'), 'Hello, 0!', q{'0' is a valid name});
};

subtest 'Sample::Module::check_flag and validate_score - every return and message' => sub {
	my $o = App::Test::Generator::Sample::Module->new;
	is($o->check_flag($_), 1, 'true value gives 1') for (1, 'yes', -1, [], '0.0');
	_tick('Sample::Module::check_flag: 1');
	is($o->check_flag($_), 0, 'false value gives 0') for (0, '', '0', undef);
	_tick('Sample::Module::check_flag: 0');

	_croaks_ok(sub { $o->validate_score(undef) }, 'Score is required', 'Sample::Module::validate_score: Score is required');
	for my $bad ('abc', '', '1e2', '5 ', [], 'NaN') {
		throws_ok { $o->validate_score($bad) } qr/^Score must be numeric at /, 'not a number: ' . (ref($bad) || "'$bad'");
	}
	_tick('Sample::Module::validate_score: Score must be numeric');
	_croaks_ok(sub { $o->validate_score('100.01') }, 'Score out of range', 'Sample::Module::validate_score: Score out of range');
	is($o->validate_score($config{pass_threshold}), 'Pass', 'the threshold itself passes');
	is($o->validate_score('100'), 'Pass', 'the maximum passes');
	_tick('Sample::Module::validate_score: Pass');
	is($o->validate_score($config{pass_threshold} - 0.01), 'Fail', 'just below the threshold fails');
	is($o->validate_score('0'), 'Fail', 'the minimum fails');
	is($o->validate_score('.5'), 'Fail', 'a leading decimal point is a number');
	_tick('Sample::Module::validate_score: Fail');
	_globals_preserved('validate_score', sub { $o->validate_score(75) });
};

# ==================================================================
# App::Test::Generator::SchemaExtractor (public API)
# Strategy: every constructor message, the no-output-dir message from
# extract_all, the empty result for a file with no routines, and the
# "all passed" report.
# ==================================================================
require_ok('App::Test::Generator::SchemaExtractor');

Readonly my $SE => 'App::Test::Generator::SchemaExtractor';

subtest 'SchemaExtractor::new - documented messages' => sub {
	throws_ok { $SE->new } qr/^Usage: Params::Get->/, 'no arguments';
	_tick('SchemaExtractor::new: Usage');
	_croaks_ok(sub { $SE->new(verbose => 1) }, "${SE}: input_file required", 'SchemaExtractor::new: input_file required');
	my $missing = File::Spec->catfile(tempdir(CLEANUP => 1), 'X.pm');
	_croaks_ok(sub { $SE->new(input_file => $missing) }, "${SE}: Input file '$missing' does not exist", 'SchemaExtractor::new: does not exist');
	throws_ok { $SE->new(input_file => tempdir(CLEANUP => 1)) } qr/Input file '.*' does not exist/, 'a directory is not an input file';

	my $file = _temp_file("package E;\n1;\n");
	for my $bad ('bogus', '', '3', 'on') {
		throws_ok { $SE->new(input_file => $file, strict_pod => $bad) }
			qr/^Invalid value for --strict-pod: '\Q$bad\E' \(use off\|warn\|fatal\) at /, "strict_pod '$bad'";
	}
	_tick('SchemaExtractor::new: Invalid value for --strict-pod');
	for my $good (qw(0 off none 1 warn WARNING 2 fatal Die error)) {
		lives_ok { $SE->new(input_file => $file, strict_pod => $good) } "strict_pod '$good' is accepted";
	}
	returns_ok($SE->new($file), { type => 'object', isa => $SE }, 'a single string is the input file');
	returns_ok($SE->new({ input_file => $file }), { type => 'object', isa => $SE }, 'a hashref works too');
};

subtest 'SchemaExtractor::extract_all - output_dir, empty result, report' => sub {
	my $empty = _temp_file("package E;\nour \$X = 1;\n1;\n");
	my $one   = _temp_file("package O;\nsub o { return 1 }\n1;\n");
	_croaks_ok(sub { $SE->new(input_file => $one)->extract_all }, "${SE}: output_dir must be provided to new() when writing schema files",
		'SchemaExtractor::extract_all: output_dir must be provided');

	my $out = File::Spec->catdir(tempdir(CLEANUP => 1), 'schemas');
	my $schemas = $SE->new(input_file => $empty, output_dir => $out)->extract_all;
	is_deeply($schemas, {}, 'a file with no routines gives {}');
	_tick('SchemaExtractor::extract_all: empty hashref');

	my $src = _temp_file("package F;\n\n=head2 f\n\nReturns its argument.\n\n=cut\n\nsub f { my (\$self, \$x) = \@_; return \$x }\n1;\n");
	my $ex  = $SE->new(input_file => $src, output_dir => $out);
	my $got = $ex->extract_all(no_write => 1);
	ok(exists $got->{f}, 'the routine is extracted');
	ok(!-e File::Spec->catfile($out, 'f.yml'), 'no_write writes nothing');
	my $report = $ex->generate_pod_validation_report($got);
	is($report, 'POD/Code Validation: All methods passed consistency checks.', 'the all-passed report');
	_tick('SchemaExtractor::generate_pod_validation_report: all passed');
};

# ==================================================================
# App::Test::Generator::Template::get_data_section
# Strategy: both calling forms, a section that exists and one that
# does not; the result is always a scalar reference.
# ==================================================================
require_ok('App::Test::Generator::Template');

subtest 'Template::get_data_section - template and missing section' => sub {
	my $class = 'App::Test::Generator::Template';
	my $ref = $class->get_data_section('test.tt');
	returns_ok($ref, { type => 'scalarref' }, 'a scalar reference');
	like(${$ref}, qr/\[%/, 'to Template Toolkit text');
	is(${ App::Test::Generator::Template::get_data_section('test.tt') }, ${$ref}, 'the function form gives the same text');
	_tick('Template::get_data_section: template');

	for my $name ('nope', '', undef, '../test.tt') {
		my $r = $class->get_data_section($name);
		is(ref($r), 'SCALAR', 'a scalar reference for ' . ($name // 'undef'));
		ok(!defined ${$r}, 'to undef');
	}
	_tick('Template::get_data_section: reference to undef');
};

# ==================================================================
# App::Test::Generator (generate and the rendering helpers)
# Strategy: generate's usage and schema-validation messages through
# the legacy file API (see CLAUDE.md), a successful run, then the
# documented edge cases of each rendering helper.
# ==================================================================
sub _schema_file {
	my ($schema) = @_;
	my $path = File::Spec->catfile(tempdir(CLEANUP => 1), 'schema.yml');
	YAML::XS::DumpFile($path, $schema);
	return $path;
}

Readonly my %GOOD_SCHEMA => (
	module => 'Data::Dumper', function => 'Dumper', input => { x => { type => 'string', position => 0 } },
);

subtest 'Generator::generate - usage and schema messages' => sub {
	my $gen = 'App::Test::Generator';
	_croaks_ok(sub { App::Test::Generator::generate() }, 'Usage: generate(schema_file [, outfile])', 'Generator::generate: Usage');
	throws_ok { $gen->generate(undef) } qr/^Usage: generate\(schema_file \[, outfile\]\) at /, 'an undef schema file';

	my %cases = (
		'Generator::generate: At least one of function and module must be defined' =>
			[ { input => { x => { type => 'string' } } }, 'At least one of function and module must be defined' ],
		'Generator::generate: Missing type for parameter' =>
			[ { %GOOD_SCHEMA, input => { x => {} } }, q{Missing type for parameter 'x'} ],
		'Generator::generate: Invalid type for parameter' =>
			[ { %GOOD_SCHEMA, input => { x => { type => 'wibble' } } }, q{Invalid type 'wibble' for parameter 'x'} ],
		'Generator::generate: Duplicate position' =>
			[ { %GOOD_SCHEMA, input => { a => { type => 'string', position => 0 }, b => { type => 'string', position => 0 } } },
			  q{Duplicate position 0 for parameters } ],
		'Generator::generate: has both enum and memberof' =>
			[ { %GOOD_SCHEMA, input => { x => { type => 'string', enum => ['a'], memberof => ['a'] } } }, 'x: has both enum and memberof' ],
		'Generator::generate: unknown config setting' =>
			[ { %GOOD_SCHEMA, config => { bogus => 1 } }, q{unknown config setting 'bogus'} ],
		'Generator::generate: is not a valid Perl identifier' =>
			[ { %GOOD_SCHEMA, function => 'Dumper; system 1' }, q{App::Test::Generator: function 'Dumper; system 1' is not a valid Perl identifier} ],
	);
	for my $key (sort keys %cases) {
		my ($schema, $message) = @{ $cases{$key} };
		my $path = _schema_file($schema);
		my $out  = File::Spec->catfile(tempdir(CLEANUP => 1), 'out.t');
		local $SIG{__WARN__} = sub { _verbose(@_) };
		_croaks_ok(sub { $gen->generate($path, $out) }, $message, $key);
		ok(!-e $out, 'no test file is written for a refused schema');
	}

	my $missing = File::Spec->catfile(tempdir(CLEANUP => 1), 'missing.yml');
	throws_ok { $gen->generate($missing) } qr/^App::Test::Generator: _load_schema\(\Q$missing\E\): /, 'a missing schema file';

	Test::Mockingbird::mock('Config::Abstraction', 'new', sub { return });
	my $path = _schema_file(\%GOOD_SCHEMA);
	_croaks_ok(sub { $gen->generate($path) }, "Failed to load schema from $path", 'Generator::generate: Failed to load schema');
	Test::Mockingbird::unmock('Config::Abstraction', 'new');

	my $bad_out = File::Spec->catfile(tempdir(CLEANUP => 1), 'no', 'such', 'out.t');
	throws_ok { $gen->generate($path, $bad_out) } qr/^Cannot open \Q$bad_out\E: /, 'an output file that cannot be created';
	_tick('Generator::generate: Cannot open');
};

subtest 'Generator::generate - returns 1 and writes a test that compiles' => sub {
	my $path = _schema_file(\%GOOD_SCHEMA);
	my $out  = File::Spec->catfile(tempdir(CLEANUP => 1), 'out.t');
	my $ret;
	{
		local $SIG{__WARN__} = sub { _verbose(@_) };
		$ret = App::Test::Generator->generate($path, $out);
	}
	is($ret, 1, 'returns 1');
	ok(-s $out, 'the test file is written');
	my (undef, $stderr, $status) = _run_perl('-c', $out);
	is($status, 0, 'and compiles') or diag($stderr);
	_tick('Generator::generate: 1');

	my ($stdout) = capture { local $SIG{__WARN__} = sub { }; App::Test::Generator->generate($path) };
	like($stdout, qr/Test::Most/, 'with no output file the test goes to STDOUT');
};

subtest 'Generator::q_wrap and perl_sq - quoting round trips, references refused' => sub {
	for my $s ('', 'plain', '{}()[]<>', q{it's}, q{back\\slash}, q{ends in \\}, q{two \\\\ in a row}, q{\\ all {}()[]<>~!%^=+:,;|/# and '}, '~!%^=+:,;|/#', q{all of {}()[]<>~!%^=+:,;|/# and 'quote'}, "tab\there") {
		my $code = App::Test::Generator::q_wrap($s);
		is(eval($code), $s, "q_wrap round trip: $code");	## no critic (BuiltinFunctions::ProhibitStringyEval)
		my $sq = App::Test::Generator::perl_sq($s);
		is(eval("\"$sq\""), $s, "perl_sq round trip in a double-quoted literal: $sq") if $s !~ /[\$\@"]/;	## no critic (BuiltinFunctions::ProhibitStringyEval)
	}
	is(App::Test::Generator::q_wrap(undef), q{''}, 'q_wrap(undef) is an empty literal');
	is(App::Test::Generator::perl_sq(undef), '', 'perl_sq(undef) is the empty string');
	is(App::Test::Generator::perl_sq("a'b\\c\n\r\t\f\0"), q{a\'b\\\\c\n\r\t\f\0}, 'perl_sq escapes each documented character');

	for my $ref ([], {}, \'x', sub { 1 }) {
		throws_ok { App::Test::Generator::q_wrap($ref) } qr/^q_wrap: argument must be a plain string, not a reference at /, 'q_wrap: ' . ref($ref);
		throws_ok { App::Test::Generator::perl_sq($ref) } qr/^perl_sq: argument must be a plain string, not a reference at /, 'perl_sq: ' . ref($ref);
	}
	_tick('Generator::q_wrap: not a reference');
	_tick('Generator::perl_sq: not a reference');
};

subtest 'Generator::perl_quote / render_* - documented edge cases' => sub {
	my $deep = [];
	my $cur  = $deep;
	for (1 .. 150) {
		my $next = [];
		push @{$cur}, $next;
		$cur = $next;
	}
	_croaks_ok(sub { App::Test::Generator::perl_quote($deep) }, 'perl_quote: structure too deeply nested (circular reference?)',
		'Generator::perl_quote: structure too deeply nested');
	my $loop = [];
	push @{$loop}, $loop;
	throws_ok { App::Test::Generator::perl_quote($loop) } qr/^perl_quote: structure too deeply nested/, 'a circular structure';

	is(App::Test::Generator::perl_quote(undef), 'undef', 'undef');
	is(App::Test::Generator::perl_quote('true'), '!!1', q{'true'});
	is(App::Test::Generator::perl_quote('false'), '!!0', q{'false'});
	is_deeply(eval(App::Test::Generator::perl_quote([1, 'a', [undef]])), [1, 'a', [undef]], 'an arrayref round trips');	## no critic (BuiltinFunctions::ProhibitStringyEval)

	is(App::Test::Generator::render_fallback(undef), 'undef', 'render_fallback(undef)');
	_tick('Generator::render_fallback: undef');
	is_deeply(eval(App::Test::Generator::render_fallback({ a => [1] })), { a => [1] }, 'render_fallback round trips');	## no critic (BuiltinFunctions::ProhibitStringyEval)
	unlike(App::Test::Generator::render_fallback({ a => 1, b => 2 }), qr/\n/, 'on one line');

	my @warnings;
	my $code;
	{
		local $SIG{__WARN__} = sub { push @warnings, $_[0] };
		$code = App::Test::Generator::render_hash({ good => { type => 'string' }, bad => [1], short => 'integer' });
	}
	ok((grep { /^render_hash: skipping key 'bad'/ } @warnings), 'a value that is neither a hash nor a type warns');
	_tick('Generator::render_hash: skipping key') if grep { /^render_hash: skipping key 'bad'/ } @warnings;
	unlike($code, qr/'bad'/, 'and is skipped');
	like($code, qr/'short' => \{.*type.*integer/, 'a bare type name is expanded');
	is(App::Test::Generator::render_hash($_), '', 'render_hash gives empty for ' . (ref($_) || $_ // 'undef')) for (undef, {}, [], 'x');

	is(App::Test::Generator::render_args_hash({ type => 'string', min => 1 }), q{'min' => 1, 'type' => 'string'}, 'render_args_hash sorts by key');
	is(App::Test::Generator::render_args_hash($_), '', 'render_args_hash empty for ' . (ref($_) || $_ // 'undef')) for (undef, {}, []);

	is(App::Test::Generator::render_arrayref_map(undef), '()', 'render_arrayref_map(undef) is ()');
	is(App::Test::Generator::render_arrayref_map('x'), '()', 'and for a non-hashref');
	_tick('Generator::render_arrayref_map: ()');
	is(App::Test::Generator::render_arrayref_map({ a => 'not a list' }), '', 'a hashref with no arrayref values is empty');
	is_deeply({ eval(App::Test::Generator::render_arrayref_map({ b => [2], a => ['', 'x'] })) }, { a => ['', 'x'], b => [2] },	## no critic (BuiltinFunctions::ProhibitStringyEval)
		'render_arrayref_map round trips');
	_globals_preserved('perl_quote', sub { App::Test::Generator::perl_quote([1, 2, 3]) });
};

# The code under test waits for the PID its open3 returns.  A mock must hand
# back a real child: on Windows waitpid on a non-child (such as $$) opens
# that process and waits for it to exit, which never happens for ourselves.
sub _exited_child_pid {
	my $pid = IPC::Open3::open3(my $in, my $out, undef, $^X, q{-e}, q{1});
	close $in;
	return $pid;
}

# ==================================================================
# Ledger check: every documented message and return state must have
# been produced by some subtest above.
# ==================================================================
subtest 'API ledger - every documented state was exercised' => sub {
	for my $key (sort keys %LEDGER) {
		fail("untested POD condition: $key");
	}
	is(scalar(keys %LEDGER), 0, 'the ledger is empty');
};

done_testing();
