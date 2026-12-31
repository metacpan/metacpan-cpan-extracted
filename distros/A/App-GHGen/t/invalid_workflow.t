#!/usr/bin/env perl

# "ghgen analyze" reports a bad workflow file and carries on with the others

use v5.36;

use strict;
use warnings;
use autodie;

use Capture::Tiny qw(capture);
use Cwd qw(getcwd);
use Path::Tiny;
use Test::Most;

my $bin = path(__FILE__)->parent->parent->child('bin/ghgen')->absolute->stringify;

my $good = <<'YAML';
---
name: Test
on: push
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
    - uses: actions/checkout@v6
YAML

# File contents => the reason that must be reported
my %bad = (
	"jobs: [\n"                      => qr/Failed to parse YAML/,
	''                               => qr/Not a workflow: the file is not a mapping/,
	"hello\n"                        => qr/Not a workflow: the file is not a mapping/,
	"- a\n"                          => qr/Not a workflow: the file is not a mapping/,
	"jobs: x\n"                      => qr/Not a workflow: "jobs" is not a mapping/,
	"jobs:\n  a: x\n"                => qr/Not a workflow: job "a" is not a mapping/,
	"jobs:\n  a:\n    steps: x\n"    => qr/Not a workflow: the steps of job "a"/,
	"jobs:\n  a:\n    steps: [x]\n"  => qr/Not a workflow: the steps of job "a"/,
);

# Analyze the named files in a fresh repository; return (stdout, stderr, status)
sub analyze($files, @args) {
	my $orig = getcwd();
	my $dir = Path::Tiny->tempdir;
	my $workflows = $dir->child('.github/workflows');
	$workflows->mkpath;
	$workflows->child($_)->spew_utf8($files->{$_}) for keys %$files;

	chdir $dir;
	my ($stdout, $stderr, $status) = capture { system($^X, $bin, 'analyze', @args) };
	chdir $orig;

	return ($stdout, $stderr, $status >> 8);
}

for my $content (sort keys %bad) {
	for my $mode ([], ['--estimate'], ['--fix']) {
		# "a.yml" sorts first, so "b.yml" shows that analysis carried on
		my ($out, $err, $rc) = analyze({ 'a.yml' => $content, 'b.yml' => $good }, @$mode);
		my $label = "@$mode " . ($content =~ s/\n/\\n/gr);

		like($out, $bad{$content}, "$label: the problem is reported");
		like($out, qr/Analyzing: .*b\.yml/, "$label: the next file is analyzed");
		like($out, qr/Invalid files: .*1/, "$label: counted in the summary");
		is($err, '', "$label: nothing on stderr");
		is($rc, (@$mode && $mode->[0] eq '--fix') ? 0 : 1, "$label: exit status");
	}
}

# An invalid file fails the run even when there is nothing else to report
my (undef, undef, $rc) = analyze({ 'a.yml' => "jobs: [\n" }, '--estimate');
is($rc, 1, 'only an invalid file: exit 1');

done_testing();
