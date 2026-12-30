#!/usr/bin/env perl
# Each function as the first thing a program calls.
#
# Cn::Util loads a module only in the function that needs it.  In the other
# tests some earlier call, or the test itself, has loaded it already, so a
# function that forgot to would pass there and die in a script.  Each program
# here does one thing, and runs in a perl of its own that has loaded nothing but
# Cn::Util.
require 5.010001;
use strict;
use warnings FATAL => 'all';
use Test::More;
use Capture::Tiny 'capture';
use File::Spec;
use File::Temp 'tempdir';
use Cn::Util ':all';

my $dir  = tempdir( CLEANUP => 1 );
my $tree = File::Spec->catdir($dir, 'tree');
mkdir $tree;
for my $i (1 .. 9) {   # more than the 2 * 4 directories that cpu => 2 needs before it starts workers
	mkdir "$tree/d$i";
	open my $fh, '>', "$tree/d$i/f";
	close $fh;
}
my $json = File::Spec->catfile($dir, 'in.json');
open my $jfh, '>', $json;
print $jfh '{"a": [1, NaN]}';
close $jfh;

# The program is given a file to write its answer to, and the argument.
sub answer {
	my ($program, $arg) = @_;
	my $script = File::Spec->catfile($dir, 'script.pl');
	my $out    = File::Spec->catfile($dir, 'out.txt');
	open my $fh, '>', $script;
	print $fh "use Cn::Util ':all';\nmy (\$got) = do { $program };\nopen my \$fh, '>', \$ARGV[0];\nprint \$fh \$got;\nclose \$fh;\n";
	close $fh;
	unlink $out if -e $out;
	my (undef, $said) = capture {
		no autodie;
		system $^X, (map { "-I$_" } grep { !ref } @INC), $script, $out, defined $arg ? $arg : ();
	};
	return -e $out ? file2string($out) : "died: $said";
}

delete @ENV{qw(NO_COLOR CLICOLOR_FORCE)};
for my $case (
	[ 'dir'                              => 'scalar(my @x = dir(dir => $ARGV[1], tests => "d"))', $tree, '9' ],
	[ 'dir with a blessed on_match'      => 'my $n = 0; dir(dir => $ARGV[1], tests => "d", on_match => bless sub { $n++ }, "Local::Callback"); $n', $tree, '9' ],
	[ 'dir with workers'                => 'scalar(my @x = dir(dir => $ARGV[1], recursive => 1, cpu => 2))', $tree, '9' ],
	[ 'execute'                          => 'execute(qq{"$^X" -e "print 5"}, "stdout")', undef, '5' ],
	[ 'format_commas'                    => 'format_commas(1234.5)', undef, '1,234.50' ],
	[ 'file2string'                      => 'file2string($ARGV[1])', $json, '{"a": [1, NaN]}' ],
	[ 'file2string of a directory'       => 'eval { file2string($ARGV[1]) }; $@ =~ /\A(can\'t read)/', $tree, "can't read" ],
	[ 'json_file_to_ref'                 => 'json_file_to_ref($ARGV[1])->{a}[0]', $json, '1' ],
	[ 'ref_to_json_file'                 => 'ref_to_json_file([7], $ARGV[1]); file2string($ARGV[1]) =~ /(\[7\])/', File::Spec->catfile($dir, 'new.json'), '[7]' ],
	[ 'ref_to_json_file in color'        => '$ENV{CLICOLOR_FORCE} = 1; ref_to_json_file([7], $ARGV[1]); file2string($ARGV[1]) =~ /(\[7\])/', File::Spec->catfile($dir, 'new.json'), '[7]' ],
	[ 'random_key'                       => 'random_key({ k => "v" })', undef, 'k' ],
	[ 'random_value'                     => 'random_value({ k => "v" })', undef, 'v' ],
	[ 'structure'                        => 'structure([1], output => "string")', undef, "ARRAY[1]\n    [*]: number\n" ],
	[ 'structure in color'               => 'structure(1, output => "string", color => 1) =~ /(\e\[)/', undef, "\e[" ],
	[ 'st'                               => 'my @x = (1); st(@x, output => "string")', undef, "ARRAY[1]\n    [*]: number\n" ],
) {
	my ($what, $program, $arg, $want) = @$case;
	(my $got = answer($program, $arg)) =~ s/\r//g;
	is( $got, $want, "$what is the first call of a program" );
}
SKIP: {
	skip 'cmd.exe has other builtins, and no SIGCHLD', 2 if $^O eq 'MSWin32';
	is( answer('execute(":")'), '0', 'execute of a command that needs the shell is the first call of a program' );
	is( answer('$SIG{CHLD} = "IGNORE"; join ",", Cn::Util::_with_own_children(sub { 1, 2 })'), '1,2',
		'waiting for children with SIGCHLD ignored is the first call of a program' );
}

done_testing;
