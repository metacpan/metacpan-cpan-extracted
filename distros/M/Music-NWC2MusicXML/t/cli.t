use strict;
use warnings;

use Test::Most;
use File::Copy     qw(copy);
use File::Path     qw(make_path);
use File::Spec     ();
use File::Temp     qw(tempdir);
use IPC::Open3     qw(open3);
use Readonly;
use Symbol         qw(gensym);
use Compress::Zlib ();

use lib 'lib';
use Music::NWC2MusicXML;

Readonly::Scalar my $CLI            => File::Spec->catfile('bin', 'nwc2musicxml');
Readonly::Scalar my $CLI_ABS        => File::Spec->rel2abs($CLI);
Readonly::Scalar my $PILGRIM        => File::Spec->catfile('t', 'input', 'Pilgrim.nwc');
Readonly::Scalar my $NWC_MAGIC      => '[NWZ]';
Readonly::Scalar my $EXIT_OK        => $Music::NWC2MusicXML::EXIT_OK;
Readonly::Scalar my $EXIT_WARNINGS  => $Music::NWC2MusicXML::EXIT_WARNINGS;
Readonly::Scalar my $EXIT_BAD_INPUT => $Music::NWC2MusicXML::EXIT_BAD_INPUT;
Readonly::Scalar my $EXIT_OUTPUT    => $Music::NWC2MusicXML::EXIT_OUTPUT;
Readonly::Scalar my $EXIT_INTERNAL  => $Music::NWC2MusicXML::EXIT_INTERNAL;

sub _capture {
	my (@command) = @_;
	my $err_fh = gensym;
	my $pid    = open3(my $in, my $out, $err_fh, @command);
	close $in;
	my $stdout = do { local $/; <$out> };
	my $stderr = do { local $/; <$err_fh> };
	waitpid $pid, 0;
	return (($? >> 8), ($stdout // ''), ($stderr // ''));
}

sub _run_cli {
	my (@args) = @_;
	return _capture($^X, '-Ilib', $CLI, @args);
}

# Run the script in-process so that one subroutine can be replaced: the
# warning and internal-error statuses cannot otherwise be reached from
# outside the library.
#
# The driver goes in a temporary file rather than into C<-e>: on Win32
# IPC::Open3 builds a command line for cmd.exe, which mangles the quotes in
# the driver source.
sub _run_cli_with {
	my ($setup, @args) = @_;
	my $dir    = tempdir(CLEANUP => 1);
	my $driver = File::Spec->catfile($dir, 'cli_driver.pl');
	(my $script = $CLI_ABS) =~ s/([\\'])/\\$1/g;
	open my $fh, '>', $driver or die "Cannot write $driver: $!";
	print $fh "use lib 'lib'; use Music::NWC2MusicXML;\n",
		"no warnings 'redefine';\n",
		$setup, ";\n",
		"do '$script';\n",
		"die q{script did not exit} unless \$@;\n";
	close $fh;
	return _capture($^X, $driver, @args);
}

sub _valid_input {
	my ($dir) = @_;
	my $path = File::Spec->catfile($dir, 'Pilgrim.nwc');
	copy($PILGRIM, $path) or die "Cannot copy $PILGRIM: $!";
	return $path;
}

sub _corrupt_input {
	my ($dir) = @_;
	my $path = File::Spec->catfile($dir, 'corrupt.nwc');
	open my $fh, '>:raw', $path or die "Cannot write $path: $!";
	print $fh $NWC_MAGIC, 'not a zlib stream';
	close $fh;
	return $path;
}

subtest 'exit 0: --version' => sub {
	my ($code, $stdout, $stderr) = _run_cli('--version');
	is $code, $EXIT_OK, 'version request exits 0';
	like $stdout, qr/\bnwc2musicxml \d+\.\d+\.\d+/, 'prints the version';
	is $stderr, '', 'nothing written to stderr';
};

subtest 'exit 0: --help' => sub {
	my ($code, $stdout, $stderr) = _run_cli('--help');
	is $code, $EXIT_OK, 'help request exits 0';
	like "$stdout$stderr", qr/nwc2musicxml/, 'prints usage';
};

subtest 'exit 2: unknown option' => sub {
	my ($code) = _run_cli('--no-such-option');
	is $code, $EXIT_BAD_INPUT, 'invalid option exits 2';
};

subtest 'exit 2: no arguments' => sub {
	my ($code, undef, $stderr) = _run_cli();
	is $code, $EXIT_BAD_INPUT, 'usage error exits 2';
	like $stderr, qr/No input files specified/, 'explains the problem';
};

subtest 'exit 2: missing input file' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my ($code, undef, $stderr) = _run_cli(File::Spec->catfile($dir, 'absent.nwc'));
	is $code, $EXIT_BAD_INPUT, 'missing input exits 2';
	like $stderr, qr/Input file not found/, 'reports the missing file';
};

subtest 'exit 2: corrupt NWC file' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my ($code, undef, $stderr) = _run_cli(_corrupt_input($dir));
	is $code, $EXIT_BAD_INPUT, 'undecodable input exits 2';
	like $stderr, qr/NWC decoding failed/, 'reports the decode failure';
};

subtest 'exit 0: successful conversion' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $in  = _valid_input($dir);
	my $out = File::Spec->catfile($dir, 'Pilgrim.musicxml');
	my ($code) = _run_cli($in, $out);
	is $code, $EXIT_OK, 'successful conversion exits 0';
	ok -s $out, 'output file was written';
};

subtest 'exit 1: conversion with warnings' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $in  = _valid_input($dir);
	my $out = File::Spec->catfile($dir, 'Warned.musicxml');
	my ($code) = _run_cli_with(
		q{*Music::NWC2MusicXML::Diagnostics::has_warnings = sub { 1 }},
		$in, $out);
	is $code, $EXIT_WARNINGS, 'recorded warnings exit 1';
	ok -s $out, 'conversion still wrote its output';
};

subtest 'exit 3: output cannot be written' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $in  = _valid_input($dir);
	my $out = File::Spec->catdir($dir, 'blocked.musicxml');
	make_path($out);
	my ($code, undef, $stderr) = _run_cli($in, $out);
	is $code, $EXIT_OUTPUT, 'unwritable output exits 3';
	like $stderr, qr/Cannot write output/, 'reports the write failure';
};

subtest 'exit 3: warnings file cannot be opened' => sub {
	my $dir     = tempdir(CLEANUP => 1);
	my $in      = _valid_input($dir);
	my $log_dir = File::Spec->catdir($dir, 'warnings.log');
	make_path($log_dir);
	my $out = File::Spec->catfile($dir, 'Logged.musicxml');
	my ($code, undef, $stderr) = _run_cli('--warnings', $log_dir, $in, $out);
	is $code, $EXIT_OUTPUT, 'unopenable warnings file exits 3';
	like $stderr, qr/Cannot open warnings file/, 'reports the warnings file failure';
};

subtest 'exit 2: batch with no convertible input' => sub {
	my $dir = tempdir(CLEANUP => 1);
	_corrupt_input($dir);
	my $out_dir = File::Spec->catdir($dir, 'out');
	my ($code) = _run_cli('--output-dir', $out_dir, $dir);
	is $code, $EXIT_BAD_INPUT, 'batch where every input fails exits 2';
};

subtest 'exit 4: unexpected internal error' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $in  = _valid_input($dir);
	my $out = File::Spec->catfile($dir, 'Internal.musicxml');
	my ($code, undef, $stderr) = _run_cli_with(
		q{*Music::NWC2MusicXML::convert = sub { die "simulated internal failure\n" }},
		$in, $out);
	is $code, $EXIT_INTERNAL, 'unexpected exception exits 4';
	like $stderr, qr/simulated internal failure/, 'reports the failure';
};

done_testing();
