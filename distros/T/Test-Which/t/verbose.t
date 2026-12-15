#!/usr/bin/env perl

# Verbose output must report the version of the program that was checked,
# even when another program of the same name is later in PATH

use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use Test::More;
use FindBin qw($Bin);
use lib "$Bin/lib";
use MockScripts qw(can_run_scripts);

plan(skip_all => 'This system cannot run shell script mock programs') unless can_run_scripts();

my $first = tempdir(CLEANUP => 1);
my $second = tempdir(CLEANUP => 1);
my $log = File::Spec->catfile($first, 'calls.log');

# Each copy records how it was run, and gives a wrong version if it is
# run with anything other than --version
for my $copy ([$first, 'first', '1.2.3'], [$second, 'second', '4.5.6']) {
	my ($dir, $label, $version) = @{$copy};
	my $path = File::Spec->catfile($dir, 'twice');

	open(my $fh, '>', $path) or die "Cannot create $path: $!";
	print $fh <<"SH";
#!/bin/sh
echo "$label \$*" >> '$log'
if [ "\$1" = "--version" ]; then
	echo "twice version $version"
else
	echo "twice version 9.9.9"
fi
SH
	close $fh;
	chmod(0755, $path) or die "Cannot chmod $path: $!";
}

local $ENV{PATH} = "$first:$second:$ENV{PATH}";
local $ENV{TEST_WHICH_VERBOSE} = 1;

# Run a script in a new process and return everything that it printed
sub run_script {
	my ($code) = @_;

	my $script = File::Spec->catfile($first, 'script.pl');
	open(my $fh, '>', $script) or die "Cannot create $script: $!";
	print $fh $code;
	close $fh;

	unlink $log;
	my $includes = join(' ', map { "'-I$_'" } grep { !ref } @INC);
	return scalar qx{'$^X' $includes '$script' 2>&1};
}

sub calls {
	open(my $fh, '<', $log) or return '';
	local $/;
	return scalar <$fh>;
}

my %scripts = (
	'which_ok, no constraint' => "use Test::More; use Test::Which qw(which_ok); which_ok('twice'); done_testing;\n",
	'which_ok, with constraint' => "use Test::More; use Test::Which qw(which_ok); which_ok('twice' => '>=1.0'); done_testing;\n",
	'use line' => "use Test::Which 'twice' => '>=1.0'; use Test::More; ok(1); done_testing;\n",
);

for my $name (sort keys %scripts) {
	subtest $name => sub {
		my $output = run_script($scripts{$name});

		like($output, qr/^# twice: version 1\.2\.3$/m, 'reports the version of the first program in PATH');
		is(calls(), "first --version\n", 'runs only that program, with a version flag');
	};
}

subtest 'empty version_flag is kept for verbose output' => sub {
	# Gives the right version only when it is run with no arguments
	my $path = File::Spec->catfile($first, 'noflag');
	open(my $fh, '>', $path) or die "Cannot create $path: $!";
	print $fh <<"SH";
#!/bin/sh
echo "args: \$*" >> '$log'
if [ \$# -eq 0 ]; then
	echo "noflag version 1.2.3"
else
	echo "noflag version 9.9.9"
fi
SH
	close $fh;
	chmod(0755, $path) or die "Cannot chmod $path: $!";

	my %noflag = (
		'which_ok' => "use Test::More; use Test::Which qw(which_ok); which_ok('noflag', { version => '>=1.0', version_flag => '' }); done_testing;\n",
		'use line' => "use Test::Which 'noflag', { version => '>=1.0', version_flag => '' }; use Test::More; ok(1); done_testing;\n",
	);

	for my $name (sort keys %noflag) {
		my $output = run_script($noflag{$name});

		like($output, qr/^# noflag: version 1\.2\.3$/m, "$name: reports the version that was checked");
		is(calls(), "args: \n", "$name: runs the program only without arguments");
	}
};

done_testing();
