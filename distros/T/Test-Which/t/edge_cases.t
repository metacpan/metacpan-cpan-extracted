#!/usr/bin/env perl

# Boundary and robustness tests

use strict;
use warnings;

use File::Temp qw(tempdir);
use Test::Most;
use FindBin qw($Bin);
use lib "$Bin/lib";
use MockScripts qw(can_run_scripts);

use Test::Which qw(which_ok);

# A folder has the execute permission, but it is not a program
subtest 'a folder is not a program' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $result;

	# The skip that which_ok records here is the expected behaviour
	$result = which_ok($dir);

	is($result, 0, 'a full path to a folder is rejected');
};

# The export tag is only special on the use line
subtest '":all" is an ordinary name for which_ok' => sub {
	is(which_ok(':all'), 0, 'there is no program of that name');
};

# A stopped program may still be running. What it prints later must not be
# read as the output of the next program.
subtest 'output of a stopped program does not leak' => sub {
	plan(skip_all => 'This system cannot run shell script mock programs') unless can_run_scripts();

	my $dir = tempdir(CLEANUP => 1);
	my %body = (
		late => "sleep 3; echo 'version 9.9.9'",	# prints after being stopped
		next => "sleep 4; echo 'version 1.2.3'",	# running when "late" prints
	);
	for my $name (sort keys %body) {
		open(my $fh, '>', "$dir/$name") or die "Cannot create $dir/$name: $!";
		print $fh "#!/bin/sh\n$body{$name}\n";
		close $fh;
		chmod(0755, "$dir/$name") or die "Cannot chmod $dir/$name: $!";
	}

	{
		local $Test::Which::TIMEOUT = 1;
		is(Test::Which::_capture_version_output("$dir/late", '-s'), undef, 'first program is stopped');
	}
	local $Test::Which::TIMEOUT = 30;	# generous for a busy test machine
	is(
		Test::Which::_capture_version_output("$dir/next", '-s'),
		"version 1.2.3\n",
		'second program gives only its own output',
	);
};

# Each flag is tried once, so a program that prints nothing runs four times
subtest 'a silent program is not run twice per flag' => sub {
	plan(skip_all => 'This system cannot run shell script mock programs') unless can_run_scripts();
	plan(skip_all => 'IPC::Run3 is not installed') unless eval { require IPC::Run3; 1 };

	my $dir = tempdir(CLEANUP => 1);
	my $quiet = "$dir/quiet";
	open(my $fh, '>', $quiet) or die "Cannot create $quiet: $!";
	print $fh "#!/bin/sh\necho run >> '$dir/count'\n";
	close $fh;
	chmod(0755, $quiet) or die "Cannot chmod $quiet: $!";

	is(Test::Which::_capture_version_output($quiet), undef, 'no version output');

	open(my $count, '<', "$dir/count") or die "Cannot read $dir/count: $!";
	my @runs = <$count>;
	close $count;
	is(scalar @runs, 4, 'one run for each of the default flags');
};

done_testing();
