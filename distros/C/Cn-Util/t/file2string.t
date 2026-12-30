#!/usr/bin/env perl
# file2string(): slurp a whole file into one scalar.
require 5.010001;
use strict;
use warnings FATAL => 'all';
use Test::More;
use Test::Exception;
use File::Spec;
use File::Temp qw(tempfile tempdir);

# NetBSD's read(2) on a directory succeeds and returns its raw entries, where
# Linux fails it with EISDIR.  This override, which must be installed before
# Cn::Util is compiled, makes readline on a directory handle behave as NetBSD's
# does, so the last test below checks what CPAN Testers report
# 52217fbc-dd66-11f1-9541-8d78add113b8 (0.0241, perl 5.42.3,
# amd64-netbsd-thread-multi) saw, on every platform.  Any other handle reads
# through CORE::readline in the caller's context.
my $dir_reads = 0;
BEGIN {
	*CORE::GLOBAL::readline = sub {
		return CORE::readline($_[0]) unless -d $_[0];
		$dir_reads++;
		return "\0netbsd-dirent-bytes";
	};
}
use Cn::Util ':all';

my ($fh, $path) = tempfile( UNLINK => 1 );
print $fh "line1\nline2\nno-final-newline-either";
close $fh;

my $content = file2string($path);
is( $content, "line1\nline2\nno-final-newline-either",
	'slurps the entire file including embedded newlines' );

# No layer translates line endings: on Windows the default layers include
# :crlf, which up to 0.0242 turned "\r\n" into "\n".
my ($cfh, $cpath) = tempfile( UNLINK => 1 );
binmode $cfh;
print $cfh "a\r\nb\r\n\x{ff}";
close $cfh;
is( file2string($cpath), "a\r\nb\r\n\x{ff}", 'bytes come back exactly, "\r\n" included' );

# Empty file slurps to an empty string.
my ($efh, $epath) = tempfile( UNLINK => 1 );
close $efh;
is( file2string($epath), '', 'empty file yields empty string' );

# A missing file is fatal: file2string() checks its own open.
my $missing = File::Spec->catfile(tempdir(CLEANUP => 1), 'missing.txt');
throws_ok { file2string($missing) }
	qr/can't read \Q$missing\E/, 'missing file is fatal, and named';

# open() succeeds on a directory on POSIX systems; 0.024 returned undef for
# it, and 0.0241 returned the directory's bytes on NetBSD.  On Windows the open
# itself fails.  file2string must refuse it before reading.
my $adir = tempdir(CLEANUP => 1);
throws_ok { file2string($adir) }
	qr/can't read \Q$adir\E/, 'a directory is fatal, and named';
is( $dir_reads, 0, 'a directory is refused before it is read' );
SKIP: {
	skip 'open() refuses a directory on Windows, for a reason of its own', 1 if $^O eq 'MSWin32';
	require POSIX;
	my $why = do { local $! = POSIX::EISDIR(); "$!" };
	$! = 0;
	throws_ok { file2string($adir) } qr/: \Q$why\E/, '...and the message says that it is one';
}

# The two below are faults that Kimi K3.1 Pro proposed and the suite of 0.0243
# did not notice (cnutil.kimi3.1pro.check.py mutants, 2026-12-29).
{
	my $old = File::Spec->rel2abs('.');
	my $tmp = tempdir(CLEANUP => 1);
	chdir $tmp;
	for my $name (' x', 'x') {
		open my $xfh, '>', $name;
		print $xfh "[$name]";
		close $xfh;
	}
	my $got = file2string(' x');
	chdir $old;
	is( $got, '[ x]', 'a leading space is part of the file name' );
}
SKIP: {
	# An absolute path, against the rule for t/: address 0 of this process is
	# never mapped, so reading its memory from the start is a read that fails.
	skip '/proc/self/mem is Linux-only', 1 unless $^O eq 'linux' && -r '/proc/self/mem';
	throws_ok { file2string('/proc/self/mem') } qr/can't read/, 'a read that fails is fatal';
}

done_testing;
