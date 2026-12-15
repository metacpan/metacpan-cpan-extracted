#!/usr/bin/env perl

# End-to-end tests: "use Test::Which ..." with real programs in PATH

use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use Test::Most;
use FindBin qw($Bin);
use lib "$Bin/lib";
use MockScripts qw(can_run_scripts);

plan(skip_all => 'This system cannot run shell script mock programs') unless can_run_scripts();

my $dir = tempdir(CLEANUP => 1);
my $program = File::Spec->catfile($dir, 'equals');

open(my $fh, '>', $program) or die "Cannot create $program: $!";
print $fh "#!/bin/sh\necho 'equals version 1.2.3'\n";
close $fh;
chmod(0755, $program) or die "Cannot chmod $program: $!";

local $ENV{PATH} = "$dir:$ENV{PATH}";

# Run a test script in a new process and return what it printed
sub run_script {
	my ($code) = @_;

	my $script = File::Spec->catfile($dir, 'script.pl');
	open(my $out, '>', $script) or die "Cannot create $script: $!";
	print $out $code;
	close $out;

	my $includes = join(' ', map { "'-I$_'" } grep { !ref } @INC);
	return scalar qx{'$^X' $includes '$script' 2>&1};
}

subtest '"=" on the use line' => sub {
	my $output = run_script("use Test::Which 'equals' => '=1.2.3'; use Test::More; ok(1, 'ran'); done_testing;\n");

	like($output, qr/^ok 1 - ran$/m, 'the file runs');
};

subtest '":all" on the use line' => sub {
	my $output = run_script("use Test::Which ':all'; use Test::More; ok(which_ok('equals'), 'ran'); done_testing;\n");

	like($output, qr/^ok \d+ - ran$/m, 'which_ok is exported and the file runs');
	unlike($output, qr/SKIP|# skip/, 'nothing is skipped');
};

done_testing();
