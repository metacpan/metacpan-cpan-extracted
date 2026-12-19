#!/usr/bin/env perl
use strict;
use warnings;

# ======================================================================
# t/deterministic_output.t - extraction must not depend on hash order.
#
# Two runs over the same module, with different Perl hash seeds, must
# produce byte-identical YAML.  Parameter keys and the analysis notes in
# the comment block are sorted, so CI diffs stay readable and stable,
# and a tie between inferred return types is broken by name.
# ======================================================================

use Test::Most;
use Config;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Spec;
use File::Temp ();
use FindBin qw($Bin);
use IPC::Run3;

my $lib = abs_path(File::Spec->catdir($Bin, File::Spec->updir(), 'lib'));
my $script = abs_path(File::Spec->catfile($Bin, File::Spec->updir(), 'bin', 'extract-schemas'));
ok(-f $script, 'extract-schemas is where the test expects it') or BAIL_OUT('cannot find extract-schemas');

my $dir = File::Temp::tempdir(CLEANUP => 1);
my $module_dir = File::Spec->catdir($dir, 'lib', 'Deterministic');
make_path($module_dir);

my $module_file = File::Spec->catfile($module_dir, 'Output.pm');
open(my $fh, '>', $module_file) or die "cannot write $module_file: $!";
print {$fh} <<'MODULE';
package Deterministic::Output;
use strict;
use warnings;

sub combine
{
	my ($zulu, $alpha, $mike, $bravo, $yankee, $charlie, $xray, $delta) = @_;

	return join(':', grep { defined } $zulu, $alpha, $mike, $bravo,
		$yankee, $charlie, $xray, $delta);
}

sub shape
{
	my ($want) = @_;

	return 'none' unless $want;
	return { want => $want };
}

1;
MODULE
close($fh) or die "cannot close $module_file: $!";

my $out = File::Spec->catdir($dir, 'schemas');
make_path($out);

sub extract_with_seed
{
	my ($seed) = @_;

	my ($stdout, $stderr) = ('', '');
	local $ENV{PERL5LIB} = join($Config{path_sep}, $lib, File::Spec->catdir($dir, 'lib'), $ENV{PERL5LIB} // '');
	local $ENV{PERL_HASH_SEED} = $seed;
	local $ENV{PERL_PERTURB_KEYS} = 2;
	run3([$^X, "-I$lib", $script, '--output-dir', $out, $module_file], \undef, \$stdout, \$stderr);

	is($? >> 8, 0, "extract-schemas succeeded with PERL_HASH_SEED=$seed")
		or diag("stdout:\n$stdout\nstderr:\n$stderr");

	my %yaml;
	foreach my $routine (qw(combine shape)) {
		my $file = File::Spec->catfile($out, "$routine.yml");
		open(my $schema_fh, '<', $file) or die "cannot read $file: $!";
		local $/;
		$yaml{$routine} = <$schema_fh>;
		close($schema_fh) or die "cannot close $file: $!";
	}

	return \%yaml;
}

my $first_run = extract_with_seed(1);
my $second_run = extract_with_seed(2);
my $first = $first_run->{combine};

is($second_run->{combine}, $first, 'different hash seeds produce identical YAML');

# One string return and one hashref return tie; without the tie-break by
# name, seed 2 chose string where seed 1 chose hashref.
is($second_run->{shape}, $first_run->{shape}, 'a tie between return types does not depend on hash order');
like($first_run->{shape}, qr/^output:\n  type: hashref$/m, 'the tie goes to the type that sorts first');

my @input_keys = $first =~ /^  (\w+):$/mg;
is_deeply(\@input_keys, [ sort @input_keys ], 'input parameter keys are sorted');
is(scalar(@input_keys), 8, 'all eight parameters are present');

my @notes = $first =~ /^#   - (\w+): /mg;
is(scalar(@notes), 8, 'every untyped parameter has a note');
is_deeply(\@notes, [ sort @notes ], 'analysis notes are sorted by parameter');

# The fuzzer's seed must give the same inputs whatever the hash order:
# rand() is drawn once per property, and a mutation picks a random key.
# Five keys have 120 orders, so four seeds that agree are not luck.
my @FUZZ_HASH_SEEDS = (1 .. 4);
my $FUZZ_CHILD = <<'PERL';
use App::Test::Generator::CoverageGuidedFuzzer;
use JSON::MaybeXS ();
local $SIG{__WARN__} = sub { };
my @seen;
my $fuzzer = App::Test::Generator::CoverageGuidedFuzzer->new(
	schema => { input => { type => 'hashref', properties => {
		map { $_ => { type => 'integer', min => 0, max => 999 } } qw(alpha bravo charlie delta echo)
	} } },
	target_sub => sub { push @seen, $_[0]; 1 },
	seed       => 42,
	iterations => 30,
);
$fuzzer->run() for 1 .. 2;
print JSON::MaybeXS->new->canonical->encode(\@seen);
PERL

subtest 'CoverageGuidedFuzzer: a seed gives the same hashref inputs whatever the hash order' => sub {
	my %inputs;
	for my $seed (@FUZZ_HASH_SEEDS) {
		my ($stdout, $stderr) = ('', '');
		local $ENV{PERL_HASH_SEED} = $seed;
		local $ENV{PERL_PERTURB_KEYS} = 2;
		run3([$^X, "-I$lib", '-e', $FUZZ_CHILD], \undef, \$stdout, \$stderr);
		is($? >> 8, 0, "the fuzzer ran with PERL_HASH_SEED=$seed") or diag($stderr);
		$inputs{$seed} = $stdout;
	}
	my $first = $inputs{ $FUZZ_HASH_SEEDS[0] };
	like($first, qr/"alpha":\d+/, 'the inputs are hashes with the schema\'s keys');
	is(scalar(grep { $inputs{$_} eq $first } @FUZZ_HASH_SEEDS), scalar(@FUZZ_HASH_SEEDS),
		'every hash seed gives the same inputs, in both runs');
};

done_testing();
