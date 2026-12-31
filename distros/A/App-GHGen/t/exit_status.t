#!/usr/bin/env perl

# Exit status of "ghgen analyze", with and without --fix

use v5.36;

use strict;
use warnings;
use autodie;

use Capture::Tiny qw(capture);
use Cwd qw(getcwd);
use Path::Tiny;
use Test::Most;

my $bin = path(__FILE__)->parent->parent->child('bin/ghgen')->absolute->stringify;

# No permissions, concurrency or timeout, so there is always something to report
my $workflow = <<'YAML';
---
name: Test
on: push
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
    - uses: actions/checkout@v6
YAML

# Analyze a fresh copy of the workflow; return (stdout, exit status)
sub analyze(@args) {
	my $orig = getcwd();
	my $dir = Path::Tiny->tempdir;
	my $file = $dir->child('.github/workflows/test.yml');
	$file->parent->mkpath;
	$file->spew_utf8($workflow);

	chdir $dir;
	my ($stdout, undef, $status) = capture { system($^X, $bin, 'analyze', @args) };
	chdir $orig;

	return ($stdout, $status >> 8);
}

my ($out, $rc) = analyze();
like($out, qr/Total issues found: [1-9]/, 'issues are reported');
is($rc, 1, 'analyze exits 1 when it finds issues');

($out, $rc) = analyze('--fix');
like($out, qr/Fixes applied: /, 'fixes are reported');
is($rc, 0, 'analyze --fix exits 0 when it runs to completion');

done_testing();
