#!/usr/bin/env perl
use strict;
use warnings;

# ======================================================================
# t/golden_schemas.t - golden schemas for a few real distributions.
#
# Each golden in t/golden/ starts with a "# commit: SHA" line naming the
# GitHub commit its module was taken from.  The test downloads the module
# at exactly that commit, runs extract-schemas over it and compares the
# result with the golden, so the input is the same on every machine and a
# difference can only come from a change in the extractor.
#
# The goldens do not follow the other repositories by themselves.  When a
# module changes on GitHub, the test says so, and fails under
# AUTHOR_TESTING or RELEASE_TESTING.  Move every golden to the current
# commit with:
#
#     UPDATE_GOLDEN=1 prove -l t/golden_schemas.t
#
# then review the diff of t/golden/ and commit it.
#
# Needs the network: skipped under NO_NETWORK_TESTING or without SSL
# support in HTTP::Tiny.  GITHUB_TOKEN, when set, is sent to the GitHub
# API to avoid its anonymous rate limit.
# ======================================================================

use Test::Most;
use Config;
use Cwd qw(abs_path);
use File::Basename qw(basename);
use File::Path qw(make_path);
use File::Spec;
use File::Temp ();
use FindBin qw($Bin);
use HTTP::Tiny;
use IPC::Run3;
use JSON::PP ();
use YAML::XS ();

my $lib = abs_path(File::Spec->catdir($Bin, File::Spec->updir(), 'lib'));
my $script = abs_path(File::Spec->catfile($Bin, File::Spec->updir(), 'bin', 'extract-schemas'));
my $golden_dir = File::Spec->catdir($Bin, 'golden');

my @distributions = (
	{ label => 'cgi-info',             repo => 'nigelhorne/CGI-Info',             module => 'lib/CGI/Info.pm' },
	{ label => 'database-abstraction', repo => 'nigelhorne/Database-Abstraction', module => 'lib/Database/Abstraction.pm' },
	{ label => 'lingua-en-namecase',   repo => 'nigelhorne/Lingua-EN-NameCase',   module => 'lib/Lingua/EN/NameCase.pm' },
	{ label => 'geo-coder-free',       repo => 'nigelhorne/Geo-Coder-Free',       module => 'lib/Geo/Coder/Free.pm' },
	{ label => 'ham-dxcc-lookup',      repo => 'nigelhorne/Ham-DXCC-Lookup',      module => 'lib/Ham/DXCC/Lookup.pm' },
	{ label => 'genealogy-wills',      repo => 'nigelhorne/Genealogy-Wills',      module => 'lib/Genealogy/Wills.pm' },
);

my $UPDATE_COMMAND = 'UPDATE_GOLDEN=1 prove -l t/golden_schemas.t';

plan skip_all => 'NO_NETWORK_TESTING is set' if $ENV{NO_NETWORK_TESTING};

my $http = HTTP::Tiny->new(timeout => 30);
plan skip_all => 'HTTP::Tiny has no SSL support' unless $http->can_ssl();

ok(-f $script, 'extract-schemas is where the test expects it') or BAIL_OUT('cannot find extract-schemas');
ok(-d $golden_dir, 'the golden directory exists') or BAIL_OUT("cannot find $golden_dir");

# A compiled regex is a reference, not data a YAML dump can compare across
# processes; its string form is stable and is what the schema means.
sub _normalise
{
	my ($value) = @_;

	if(ref($value) eq 'HASH') {
		return { map { $_ => _normalise($value->{$_}) } keys %{$value} };
	} elsif(ref($value) eq 'ARRAY') {
		return [ map { _normalise($_) } @{$value} ];
	} elsif(ref($value) eq 'Regexp') {
		return "$value";
	}

	return $value;
}

sub _canonical
{
	my (%routines) = @_;

	no warnings 'once';	# $YAML::XS::SortKeys is set only here
	local $YAML::XS::SortKeys = 1;
	return YAML::XS::Dump(\%routines);
}

sub _first_difference
{
	my ($expected, $actual) = @_;

	my @expected = split(/\n/, $expected);
	my @actual = split(/\n/, $actual);
	my $last = @expected > @actual ? scalar(@expected) : scalar(@actual);

	for my $i (0 .. $last - 1) {
		return $i if !defined($expected[$i]) || !defined($actual[$i]) || $expected[$i] ne $actual[$i];
	}

	return undef;
}

# The newest commit on the default branch that touched the module, or undef
# with the reason when GitHub cannot say
sub _latest_commit
{
	my ($distribution) = @_;

	my %headers = (Accept => 'application/vnd.github+json');
	$headers{Authorization} = "Bearer $ENV{GITHUB_TOKEN}" if $ENV{GITHUB_TOKEN};

	my $url = "https://api.github.com/repos/$distribution->{repo}/commits?per_page=1&path=$distribution->{module}";
	my $response = $http->get($url, { headers => \%headers });
	return (undef, "$response->{status} $response->{reason}") unless $response->{success};

	my $commits = eval { JSON::PP::decode_json($response->{content}) };
	return (undef, 'unreadable reply from the GitHub API') unless ref($commits) eq 'ARRAY' && @{$commits};

	return ($commits->[0]{sha});
}

sub _fetch_module
{
	my ($distribution, $commit, $dir) = @_;

	my $url = "https://raw.githubusercontent.com/$distribution->{repo}/$commit/$distribution->{module}";
	my $response = $http->get($url);
	return (undef, "$url: $response->{status} $response->{reason}") unless $response->{success};

	my $file = File::Spec->catfile($dir, basename($distribution->{module}));
	open(my $fh, '>:raw', $file) or die "cannot write $file: $!";
	print {$fh} $response->{content};
	close($fh) or die "cannot close $file: $!";

	return ($file);
}

sub _extract
{
	my ($distribution, $module) = @_;

	my $out = File::Spec->catdir(File::Basename::dirname($module), 'schemas');
	make_path($out);

	my ($stdout, $stderr) = ('', '');
	# Prepend, never replace: a smoker using local::lib finds the dependencies through PERL5LIB.
	local $ENV{PERL5LIB} = join($Config{path_sep}, grep { defined($_) && length($_) } ($lib, $ENV{PERL5LIB}));
	run3([$^X, "-I$lib", $script, '--output-dir', $out, $module], \undef, \$stdout, \$stderr);

	if($? >> 8) {
		fail("$distribution->{label}: extract-schemas failed") or diag("stdout:\n$stdout\nstderr:\n$stderr");
		return undef;
	}

	my %routines;
	for my $file (sort glob(File::Spec->catfile($out, '*.yml'))) {
		my $name = basename($file, '.yml');
		$routines{$name} = _normalise(YAML::XS::LoadFile($file));
	}

	if(!keys %routines) {
		fail("$distribution->{label}: extraction produced no schemas");
		return undef;
	}

	return \%routines;
}

sub _read_golden
{
	my ($golden_file) = @_;

	open(my $fh, '<', $golden_file) or die "cannot read $golden_file: $!";
	local $/;
	my $golden = <$fh>;
	close($fh) or die "cannot close $golden_file: $!";

	return unless $golden =~ s/\A# commit: ([0-9a-f]{40})\n//;
	return ($1, $golden);
}

my $tempdir = File::Temp::tempdir(CLEANUP => 1);
my @stale;

for my $distribution (@distributions) {
	SKIP: {
		my $label = $distribution->{label};
		my $golden_file = File::Spec->catfile($golden_dir, "$label.yml");
		my $dir = File::Spec->catdir($tempdir, $label);
		make_path($dir);

		if($ENV{UPDATE_GOLDEN}) {
			my ($commit, $why) = _latest_commit($distribution);
			if(!$commit) {
				fail("$label: cannot find the current commit of $distribution->{module}: $why");
				next;
			}
			my ($module, $error) = _fetch_module($distribution, $commit, $dir);
			if(!$module) {
				fail("$label: $error");
				next;
			}
			my $routines = _extract($distribution, $module) or next;

			open(my $fh, '>', $golden_file) or die "cannot write $golden_file: $!";
			print {$fh} "# commit: $commit\n", _canonical(%{$routines});
			close($fh) or die "cannot close $golden_file: $!";
			pass("$label: golden updated to $distribution->{repo} $commit");
			next;
		}

		if(!-f $golden_file) {
			fail("$label: no golden at $golden_file");
			diag("Create it with $UPDATE_COMMAND");
			next;
		}

		my ($commit, $golden) = _read_golden($golden_file);
		if(!$commit) {
			fail("$label: $golden_file does not start with a '# commit: SHA' line");
			diag("Recreate it with $UPDATE_COMMAND");
			next;
		}

		my ($module, $error) = _fetch_module($distribution, $commit, $dir);
		skip("$label: cannot download the module ($error)", 1) unless $module;

		my $routines = _extract($distribution, $module) or next;
		my $canonical = _canonical(%{$routines});

		if($canonical eq $golden) {
			pass("$label: schemas match the golden");
		} else {
			my $line = _first_difference($golden, $canonical);
			my @golden_lines = split(/\n/, $golden);
			my @canonical_lines = split(/\n/, $canonical);
			fail("$label: schemas changed");
			diag("first difference at line " . (defined($line) ? $line + 2 : 'end of file'));
			diag("golden:    " . (defined($golden_lines[$line]) ? $golden_lines[$line] : '(missing)'));
			diag("generated: " . (defined($canonical_lines[$line]) ? $canonical_lines[$line] : '(missing)'));
			diag("The module is the one the golden was made from, so the extractor's output has changed.");
			diag("If the change is intended, rerun with $UPDATE_COMMAND");
		}

		my ($latest, $why) = _latest_commit($distribution);
		if(!$latest) {
			diag("$label: could not ask GitHub whether $distribution->{module} has changed ($why)");
		} elsif($latest ne $commit) {
			push @stale, "$distribution->{repo} $distribution->{module}: golden $commit, GitHub $latest";
		}
	}
}

if(@stale) {
	my $message = join("\n",
		'=' x 72,
		'GOLDEN SCHEMAS ARE OUT OF DATE',
		'These modules have changed on GitHub since their goldens were made:',
		(map { "    $_" } @stale),
		'Update the goldens, review the diff of t/golden/ and commit it:',
		"    $UPDATE_COMMAND",
		'=' x 72,
	);
	if($ENV{AUTHOR_TESTING} || $ENV{RELEASE_TESTING}) {
		fail('every golden is made from the current version of its module');
		diag($message);
	} else {
		diag($message);
	}
}

done_testing();
