#!/usr/bin/env perl

# Checks version detection and comparison against the POD of Test::Which

use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use Test::More;
use FindBin qw($Bin);
use lib "$Bin/lib";
use MockScripts qw(can_run_scripts);

use Test::Which qw(which_ok);

subtest 'a leading "v" does not lose the first number' => sub {
	my %cases = (
		"v18.0.0\n" => '18.0.0',	# node --version
		"V2.5\n" => '2.5',
		"tool v1.2.3\n" => '1.2.3',
		"\nThis is perl 5, version 40, subversion 0 (v5.40.0) built\n" => '5.40.0',
		"name\nrelease v3.4.5\n" => '3.4.5',
		"v7\n" => '7',
		"ffmpeg version 4.2.7\n" => '4.2.7',
		"Version: v2.1.0\n" => '2.1.0',
	);

	for my $output (sort keys %cases) {
		(my $label = $output) =~ s/\n/\\n/g;
		is(Test::Which::_extract_version($output), $cases{$output}, $label);
	}
};

subtest 'versions are compared part by part' => sub {
	# found, operator, required, expected
	my @cases = (
		['1.10', '>=', '1.9', 1],
		['1.10', '>', '1.9', 1],
		['1.10', '<', '1.9', 0],
		['1.10', '<=', '1.9', 0],
		['1.9', '<', '1.10', 1],
		['1.10', '==', '1.1', 0],
		['1.10', '!=', '1.1', 1],
		['2020.10', '<', '2020.10.15', 1],
		['2020.10', '==', '2020.10.0', 1],
		['5', '==', '5.0.0', 1],
		['10', '>', '9', 1],
	);

	for my $case (@cases) {
		my ($found, $op, $required, $expected) = @{$case};
		is(Test::Which::_version_satisfies($found, $op, $required), $expected, "$found $op $required");
	}
};

subtest 'which_ok with real programs' => sub {
	plan(skip_all => 'This system cannot run shell script mock programs') unless can_run_scripts();

	my $tempdir = tempdir(CLEANUP => 1);
	local $ENV{PATH} = "$tempdir:$ENV{PATH}";

	my %programs = (vprefixed => 'v18.0.0', twopart => 'twopart version 1.10');
	for my $name (sort keys %programs) {
		my $path = File::Spec->catfile($tempdir, $name);
		open(my $fh, '>', $path) or die "Cannot create $path: $!";
		print $fh "#!/bin/sh\necho '$programs{$name}'\n";
		close $fh;
		chmod(0755, $path) or die "Cannot chmod $path: $!";
	}

	ok(which_ok('vprefixed' => '==18.0.0'), 'v-prefixed version is matched exactly');
	ok(which_ok('twopart' => '>=1.9'), '1.10 is at least 1.9');
};

done_testing();
