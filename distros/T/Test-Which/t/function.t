#!/usr/bin/env perl

# White-box tests of the private functions of Test::Which

use strict;
use warnings;

use File::Temp qw(tempdir);
use Test::Most;
use FindBin qw($Bin);
use lib "$Bin/lib";
use MockScripts qw(can_run_scripts);

use Test::Which ();

# VERSION COMPARISON lists "=" as a supported operator
subtest '_parse_constraint accepts "="' => sub {
	is_deeply([Test::Which::_parse_constraint('=1.2')], ['==', '1.2'], '"=" is read as "=="');
	is_deeply([Test::Which::_parse_constraint(' = 1.2 ')], ['==', '1.2'], 'spaces are allowed');
	is_deeply([Test::Which::_parse_constraint('=abc')], [], 'a bad version is still rejected');
};

# A run that was stopped says nothing about the program, so is not remembered
subtest '_capture_version_output does not cache a timeout' => sub {
	plan(skip_all => 'This system cannot run shell script mock programs') unless can_run_scripts();

	my $dir = tempdir(CLEANUP => 1);
	my $slow = "$dir/slow";
	open(my $fh, '>', $slow) or die "Cannot create $slow: $!";
	print $fh "#!/bin/sh\nsleep 4\necho 'version 1.2.3'\n";
	close $fh;
	chmod(0755, $slow) or die "Cannot chmod $slow: $!";

	{
		local $Test::Which::TIMEOUT = 1;
		is(Test::Which::_capture_version_output($slow, '-s'), undef, 'stopped');
	}
	local $Test::Which::TIMEOUT = 30;	# generous for a busy test machine
	is(Test::Which::_capture_version_output($slow, '-s'), "version 1.2.3\n", 'run again');
};

# Different lists of flags must not share a cache entry
subtest '_capture_version_output cache keys' => sub {
	plan(skip_all => 'This system cannot run shell script mock programs') unless can_run_scripts();

	my $dir = tempdir(CLEANUP => 1);
	my $echo = "$dir/echo";
	open(my $fh, '>', $echo) or die "Cannot create $echo: $!";
	print $fh "#!/bin/sh\necho \"got \$1\"\n";
	close $fh;
	chmod(0755, $echo) or die "Cannot chmod $echo: $!";

	is(Test::Which::_capture_version_output($echo, ['a,b']), "got a,b\n", 'one flag with a comma');
	is(Test::Which::_capture_version_output($echo, ['a', 'b']), "got a\n", 'two flags');
	is(Test::Which::_capture_version_output($echo, []), undef, 'no flags at all');

	{
		local $SIG{__WARN__} = sub { };
		is(Test::Which::_capture_version_output($echo, {}), undef, 'bad type');
	}
	is(Test::Which::_capture_version_output($echo), "got --version\n", 'default flags are not spoiled');
};

done_testing();
