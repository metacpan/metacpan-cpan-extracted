#!/usr/bin/env perl

#
# Tests for the defects fixed in 0.16, and for the options added alongside
# them. Each block names the behaviour that was wrong before, so that a
# re-break is recognisable from the failure message alone.
#
# Blocks 1-11 are regression tests: every one of them was confirmed to FAIL
# against 0.15 before the corresponding fix went in, which is the only real
# evidence that a regression test tests anything. They therefore use no
# argument that 0.15 did not already accept, so the file can be re-run against
# an old checkout to check that they still catch what they were written for.
# Blocks 12-16 cover options that are new in 0.16 (stale, input_file, quiet,
# timeout) and cannot run against an older module at all.
#
# Block 17 is a regression test for a defect in 0.16 itself, reported by a CPAN
# tester: it was confirmed to FAIL against 0.16 before that fix went in, and it
# too uses only arguments 0.15 accepted.
#
# Block 18 is a regression test for the stdin defect fixed in 0.17: it was
# confirmed to FAIL against 0.162 before that fix went in, and uses only
# arguments 0.15 accepted. Block 19 covers the "stdin" key added with it, and
# like blocks 12-16 cannot run against an older module.
#
# Two of these tests would once have passed for the wrong reason -- an assertion
# that something is empty passes when the probe producing it never ran. Those
# now assert a positive sentinel first; the comments at each site say so.
#

use strict;
use warnings FATAL => 'all';
require 5.010;
use feature 'say';
use Test::More;
use Test::Exception;
use File::Spec;
use FindBin ();
use lib File::Spec->catdir($FindBin::Bin, 'lib'); # t/lib: CaptureStd, the tests' capture {}
use CaptureStd 'capture';
use Platform 'modes_ignored'; # t/lib: whether this user is held to file modes
use File::Temp qw(tempfile tempdir);
use SimpleFlow qw(task say2);

# Portability setup consistent with 01.t
my $PERL = qq{"$^X"};
sub perl_cmd { my $code = shift; return qq{$PERL -e "$code"} }

my $dir = tempdir(CLEANUP => 1);

#
# task() prints the result record to the terminal unless "quiet", and its
# failure paths dump the arguments with "p" and say what is wrong on STDERR
# before they warn or die. That is the module working as documented, but in a
# test file it buries the TAP: a clean, wholly successful run of this file
# printed 425 lines of record dumps and three backtraces, which reads exactly
# like a crash. quietly() captures both streams for one call and returns what
# the call returned; an exception still propagates, so throws_ok and dies_ok
# work through it.
#
# Capturing rather than passing "quiet => 1" is deliberate: blocks 1-11 have to
# stay runnable against 0.15, which has no "quiet" (see the header), and
# capturing changes nothing about the arguments task() is given. Where the
# printed text is itself the point -- blocks 11, 14 and 17 -- it is measured,
# not captured, and those blocks are left alone.
#
sub quietly (&) {
	my $code = shift;
	my (undef, undef, @result) = capture { $code->() };
	return wantarray ? @result : $result[0];
}

# Where SimpleFlow was actually loaded from. Several tests below need to run a
# *fresh* interpreter -- to prove a hard kill flushes the log, or that nothing
# leaks into main:: -- and those child processes have to load the same copy of
# the module that this test file did, not whatever is installed system-wide.
my $module_path = $INC{'SimpleFlow.pm'};
(my $lib_dir = $module_path) =~ s{[/\\]SimpleFlow\.pm$}{};

# --- 1. die => 0 must report the failure -----------------------------------
# The 'will.do' => 'FAILED' assignment used to live inside the "if (die)"
# branch, so it could only ever run on the path that immediately died. Under
# die => 0 -- the mode in which the caller is expected to read will.do -- a
# command that exited non-zero was reported as 'done', and nothing warned.
subtest 'die => 0 reports a non-zero exit as FAILED' => sub {
	my @warnings;
	my $t;
	{
		local $SIG{__WARN__} = sub { push @warnings, $_[0] };
		$t = quietly { task(cmd => perl_cmd('exit 3'), die => 0) };
	}
	is($t->{'exit'},    3,        'exit code is reported');
	is($t->{'will.do'}, 'FAILED', 'will.do says FAILED, not "done"');
	ok(scalar(grep { /exited 3/ } @warnings), 'a warning names the exit code');

	# a successful command must NOT be marked FAILED
	my $ok = quietly { task(cmd => perl_cmd('exit 0'), die => 0) };
	is($ok->{'will.do'}, 'done', 'a successful command is still "done"');

	# the other route to FAILED: the command succeeded but did not produce
	# what it declared. 01.t already checks this does not crash under
	# die => 0; what matters here is that the caller can SEE the failure.
	my $never_made = "$dir/never-made.dat";
	# capture takes the lot: the 0-size warning, which is not what is under
	# test, and the "has these output files missing" report, which goes to
	# STDERR directly rather than through warn and so used to print here
	my (undef, $missing_err, $missing) = capture { task(
		cmd            => perl_cmd('exit 0'),
		'output_files' => $never_made,
		die            => 0,
	) };
	like($missing_err, qr/should have been made but are missing/,
		'the missing output is named on stderr');
	is($missing->{'exit'},    0,        'the command itself succeeded');
	is($missing->{'will.do'}, 'FAILED', 'a missing declared output is FAILED even with die => 0');
};

# --- 2. the log filehandle is autoflushed ----------------------------------
# Without autoflush the record of the very task that killed the run stays in
# stdio's buffer. Checking the on-disk size while the handle is still open is
# the direct test: buffered output would leave 0 bytes there.
subtest 'log filehandle is autoflushed' => sub {
	my $log_name = "$dir/flush.log";
	open my $log, '>', $log_name or die "cannot write $log_name: $!";
	# say2 says to both, so its terminal half is captured and checked here
	# instead of being printed
	my ($said_out) = capture { say2('a line that must reach the disk immediately', $log) };
	like($said_out, qr/must reach the disk immediately/, 'say2 writes to the terminal too');
	cmp_ok(-s $log_name, '>', 0, 'say2 output is on disk before the handle is closed');

	my $before = -s $log_name;
	quietly { task(cmd => perl_cmd('exit 0'), 'log_fh' => $log) };
	cmp_ok(-s $log_name, '>', $before, 'the task record is on disk before the handle is closed');
	close $log;
};

# --- 3. an undefined filename is an argument error, not a crash ------------
# 0.14 added a "defined" guard to the 0-length check, but the -f -r filetest
# ran first, so an undef element still died as "Use of uninitialized value $_
# in -r at SimpleFlow.pm line 121" under warnings FATAL => 'all'.
subtest 'undefined and 0-length filenames are rejected by name' => sub {
	my ($ifh, $real) = tempfile(DIR => $dir); print {$ifh} 'x'; close $ifh;

	throws_ok {
		quietly { task(cmd => perl_cmd('exit 0'), 'input_files' => [$real, undef]) };
	} qr/undefined or 0-length filenames/,
		'undef in an input_files array is an argument error, not an uninitialized-value crash';

	# The 0-length input check used to be unreachable: '' fails -f, so
	# it was reported as "missing or unreadable" instead of as a bad name.
	throws_ok {
		quietly { task(cmd => perl_cmd('exit 0'), 'input_files' => '') };
	} qr/undefined or 0-length filenames/,
		'a 0-length input_files name is reported as a 0-length name';

	throws_ok {
		quietly { task(cmd => perl_cmd('exit 0'), 'output_files' => [$real, '']) };
	} qr/undefined or 0-length filenames/,
		'a 0-length output_files name is reported as a 0-length name';

	# the message must point at the offending position
	throws_ok {
		quietly { task(cmd => perl_cmd('exit 0'), 'input_files' => [$real, '']) };
	} qr/index 1/, 'the message names the index of the bad filename';
};

# --- 4. cmd is type-checked ------------------------------------------------
# Any reference used to be stringified straight into the shell, so
# task(cmd => ['echo','hi']) ran the literal command "ARRAY(0x...)".
subtest 'cmd is validated' => sub {
	throws_ok { quietly { task(cmd => { bad => 'hash' }) } } qr/must be a string or an array ref/,
		'a hash ref cmd is refused rather than stringified into the shell';
	throws_ok { quietly { task(cmd => '') } } qr/empty string/,
		'an empty cmd is refused';
	throws_ok { quietly { task(cmd => []) } } qr/empty array ref/,
		'an empty array ref cmd is refused';
	throws_ok { quietly { task(cmd => [$^X, undef]) } } qr/undefined elements/,
		'an array ref cmd holding undef is refused';

	# an array ref is now the shell-free form, and really does run
	my $t = quietly { task(cmd => [$^X, '-e', 'print q{no shell here}'], die => 0) };
	is($t->{stdout}, 'no shell here', 'an array ref cmd runs without a shell');
	is($t->{'exit'}, 0,               'an array ref cmd reports its exit code');
	is($t->{cmd}, "$^X -e print q{no shell here}",
		'the record shows the array ref cmd space-joined');

	# The decisive test: an argument full of shell metacharacters must arrive
	# at the command byte for byte. Handed to a shell, $HOME would expand,
	# `date` would run, * would glob and ; would end the command.
	my $metacharacters = 'a $HOME `date` * ; b';
	my $literal = quietly { task(cmd => [$^X, '-e', 'print $ARGV[0]', $metacharacters], die => 0) };
	is($literal->{stdout}, $metacharacters,
		'an array ref cmd passes shell metacharacters through untouched');
};

# --- 5. the 0-length output message has balanced parentheses ---------------
subtest 'error messages are well formed' => sub {
	my $err = '';
	eval { quietly { task(cmd => perl_cmd('exit 0'), 'output_file' => '') } };
	$err = $@;
	# without this the counts would both be 0 and the test would pass even if
	# the call had never died
	isnt($err, '', 'the 0-length filename really did die (guards against a vacuous pass)');
	my $opens  = () = $err =~ /\(/g;
	my $closes = () = $err =~ /\)/g;
	is($opens, $closes, 'the 0-length filename message has balanced parentheses');
};

# --- 6. the record has the same shape on every path ------------------------
# exit / signal / stdout / stderr used to be absent after a skip or a dry run,
# so a caller running under warnings FATAL => 'all' -- as this module itself
# recommends -- died just by reading $t->{'exit'}.
subtest 'the result record has a uniform shape' => sub {
	my @always = qw(exit signal stdout stderr duration timed.out will.do done cmd dir);

	my ($ofh, $exists) = tempfile(DIR => $dir); print {$ofh} 'x'; close $ofh;
	my %path = (
		'a completed run' => quietly { task(cmd => perl_cmd('exit 0')) },
		'a skipped run'   => quietly { task(cmd => perl_cmd('exit 0'), 'output_files' => $exists) },
		'a dry run'       => quietly { task(cmd => perl_cmd('exit 0'), 'dry_run' => 1) },
	);
	for my $what (sort keys %path) {
		my $t = $path{$what};
		my @absent = grep { not defined $t->{$_} } @always;
		is_deeply(\@absent, [], "every documented field is defined after $what")
			or diag("missing: @absent");
		# the shape that used to be fatal for the caller
		lives_ok { my $unused = $t->{'exit'} + $t->{signal} + $t->{duration} }
			"arithmetic on the record's numeric fields is safe after $what";
	}
	is($path{'a skipped run'}{done}, 'before', 'the skipped run really did skip');
};

# --- 7. skip detection and the post-run check agree ------------------------
# Skipping used to test a bare -f while the post-run check tested -f -r, so an
# output that existed but could not be read counted as "already done".
SKIP: {
	skip 'file permissions do not work the same way on Windows', 2 if $^O eq 'MSWin32';
	# until 0.196 this skipped for uid 0 alone, and failed for a Windows
	# administrator under Cygwin, who can read and write it too
	my $why = modes_ignored(0000);
	skip $why, 2 if $why ne '';
	my $unreadable = "$dir/unreadable.dat";
	open my $ufh, '>', $unreadable or die; print {$ufh} 'x'; close $ufh;
	chmod 0000, $unreadable;
	my (undef, $unreadable_err, $t) = capture { task(cmd => qq{$PERL -e "print 1" > "$unreadable"},
		'output_files' => $unreadable, die => 0) };
	isnt($t->{done}, 'before', 'an unreadable output file does not count as already done');
	# the redirect cannot write the file, so the shell exits non-zero and
	# die => 0 warns: captured, and checked, because a silent failure here
	# would be the 0.16 defect over again
	like($unreadable_err, qr/exited \d+/, 'the failed redirect is reported on stderr');
	chmod 0644, $unreadable;
}

# --- 8. loading SimpleFlow does not pollute the caller's namespace ---------
# "use DDP" and "use Cwd 'getcwd'" used to sit above the package statement, so
# p / np / getcwd were imported into main:: of every program that loaded it.
subtest 'no namespace pollution' => sub {
	# The check has to run in a fresh interpreter that loads nothing but
	# SimpleFlow: this test file has DDP in scope already. The probe is
	# written to a FILE rather than passed with -e, because a shell would eat
	# the $_ in it -- and a probe that dies prints nothing, which would make an
	# "is($leaked, '')" assertion pass for the wrong reason. Hence the SENTINEL:
	# the probe has to positively report success, not merely stay silent.
	my $probe = "$dir/namespace_probe.pl";
	open my $pfh, '>', $probe or die "cannot write $probe: $!";
	print {$pfh} <<'PROBE';
use strict;
use warnings;
use SimpleFlow;
no strict 'refs'; # a symbolic lookup is the only way to ask "was this imported?"
my @leaked = grep { defined &{"main::$_"} } qw(p np getcwd);
print 'SENTINEL:', join(',', @leaked);
PROBE
	close $pfh;
	my $result = `$PERL -I"$lib_dir" "$probe"`;
	like($result, qr/^SENTINEL:/, 'the probe ran (guards against a vacuous pass)');
	is($result, 'SENTINEL:', 'p, np and getcwd are not imported into the caller')
		or diag("leaked into main:: -> $result");
};

# --- 9. the log really does survive a hard kill --------------------------
# The autoflush test above checks the proxy (bytes on disk while the handle is
# open). This checks the thing that actually went wrong: a process killed
# outright, with no chance to run END blocks or flush at global destruction.
SKIP: {
	skip 'SIGKILL is not available on Windows', 1 if $^O eq 'MSWin32';
	subtest 'the log survives SIGKILL' => sub {
		my $log_name = "$dir/sigkill.log";
		my $script   = "$dir/sigkill_probe.pl";
		open my $sfh, '>', $script or die "cannot write $script: $!";
		print {$sfh} <<"PROBE";
use strict;
use warnings;
use lib '$lib_dir';
use SimpleFlow qw(task say2);
open my \$log, '>', '$log_name' or die;
task(cmd => qq{"\$^X" -e "print q{payload}"}, 'log_fh' => \$log);
say2('the line that must survive', \$log);
kill 'KILL', \$\$;   # an OOM kill or a scheduler eviction looks like this
PROBE
		close $sfh;
		my $devnull = File::Spec->devnull;
		# The task() inside the probe above is deliberately NOT wrapped in
		# quietly(): it runs in a child interpreter that never defines it, and
		# the redirect below already keeps the child's record dump off this
		# terminal. Only the log matters here.
		system(qq{$PERL "$script" > $devnull 2> $devnull}); # dies by SIGKILL; only the log matters
		ok(-e $log_name, 'the log file exists after the kill');
		my $content = do { open my $rfh, '<', $log_name or die; local $/; <$rfh> };
		like($content, qr/the line that must survive/,
			'the last line written before the kill reached the disk');
		like($content, qr/\bexit\b/,
			'the task record -- not just the command line -- reached the disk');
	};
}

# --- 10. $VERSION is a quoted string --------------------------------------
# As a bare number it is stringified through %g, so a future 0.20 would become
# "0.2" and compare as OLDER than "0.15" on CPAN.
#
# Two decimal places or more, not exactly two: this asked for exactly two until
# 0.161, which is a point release on 0.16 and keeps three on purpose. What %g
# would destroy is a trailing zero, so the invariant is that every decimal the
# source wrote is still there -- 0.161 has three digits and prints three.
subtest '$VERSION is a quoted string' => sub {
	my $source = do { open my $fh, '<', $module_path or die; local $/; <$fh> };
	like($source, qr/our \s* \$VERSION \s* = \s* ['"]/x,
		'the $VERSION literal is quoted in the source');
	my ($literal) = $source =~ /our \s* \$VERSION \s* = \s* ['"]([^'"]+)['"]/x;
	like($SimpleFlow::VERSION, qr/^\d+\.\d\d+$/,
		'the version keeps at least two decimal places (a bare 0.20 would stringify to "0.2")');
	# The literal and what the module ends up with have to be the same string.
	# The pattern above cannot stand in for this: with the quotes taken off
	# 0.161 the module still reports "0.161" and the pattern passes, and only
	# this comparison fails (checked both ways, 2026-09-10). It is the digits
	# that decide whether %g destroys anything, so the shorter the version the
	# more the pattern misses.
	is($SimpleFlow::VERSION, $literal,
		'$VERSION is the string the source wrote, digit for digit');
};

# --- 11. string_max is capped ----------------------------------------------
# string_max used to be raised to the length of the captured output, so a
# chatty command had its entire stdout echoed to the terminal and the log.
subtest 'a large capture is not echoed in full' => sub {
	# This has to run in a subprocess with REAL file descriptors. Redirecting
	# this process's STDOUT to an in-memory scalar defeated Capture::Tiny,
	# which task() used up to 0.17 -- it cannot dup a handle that has no fd --
	# so the child's output never got captured, the record came out small,
	# and the test would pass on any module at all. A subprocess writing to an
	# actual file reproduces the original flood exactly.
	my $bytes        = 200_000;
	my $log_name     = "$dir/big.log";
	my $terminal_out = "$dir/big.terminal";
	my $capture_len  = "$dir/big.capturelen";
	my $script       = "$dir/big_probe.pl";

	open my $sfh, '>', $script or die "cannot write $script: $!";
	print {$sfh} <<"PROBE";
use strict;
use warnings;
use lib '$lib_dir';
use SimpleFlow qw(task);
open my \$log, '>', '$log_name' or die;
my \$t = task(cmd => qq{"\$^X" -e "print q{x} x $bytes"}, 'log_fh' => \$log, die => 0);
close \$log;
open my \$c, '>', '$capture_len' or die;
print {\$c} length \$t->{stdout};
close \$c;
PROBE
	close $sfh;
	system(qq{$PERL "$script" > "$terminal_out"}) == 0
		or die "the big-capture probe failed to run";

	# the probe must have got as far as recording the capture length, or the
	# size assertions below would be measuring nothing
	my $recorded = do { open my $rfh, '<', $capture_len or die; local $/; <$rfh> };
	is($recorded, $bytes, 'the full capture is still available on the result (and the probe ran)');

	cmp_ok(-s $terminal_out, '>', 0,      'the record is printed to the terminal at all');
	cmp_ok(-s $terminal_out, '<', $bytes, 'but the terminal does not receive the whole capture');
	cmp_ok(-s $log_name,     '>', 0,      'the record is written to the log at all');
	cmp_ok(-s $log_name,     '<', $bytes, 'but the log does not receive the whole capture either');
};

# --- 12. staleness (stale => 1) --------------------------------------------
subtest 'stale => 1 re-runs when an input is newer than an output' => sub {
	my ($in, $out) = ("$dir/stale.in", "$dir/stale.out");
	open my $o, '>', $out; print {$o} 'old result'; close $o;
	open my $i, '>', $in;  print {$i} 'new input';  close $i;
	# The times are set rather than waited for, as in t/05.features.t: a
	# "sleep 2" between the writes assumed the wall clock kept pace with the
	# sleep, which a VM smoker's clock did not (see "overwrite" in t/01.t).
	# The rebuild below stamps the output with the current time, 100 s past
	# the input's.
	my $now = time;
	utime $now - 200, $now - 200, $out or die "cannot set the time of $out: $!";
	utime $now - 100, $now - 100, $in  or die "cannot set the time of $in: $!";

	my $without = task(
		cmd            => qq{$PERL -e "print q{regenerated}" > "$out"},
		'input_files'  => $in,
		'output_files' => $out,
		quiet          => 1,
	);
	is($without->{done}, 'before', 'without stale => 1 the existing output is accepted (unchanged default)');

	my $with = task(
		cmd            => qq{$PERL -e "print q{regenerated}" > "$out"},
		'input_files'  => $in,
		'output_files' => $out,
		stale          => 1,
		quiet          => 1,
	);
	is($with->{done},          'now', 'with stale => 1 the out-of-date output is rebuilt');
	is($with->{'out.of.date'}, 1,     'the record says why it re-ran');

	# now that the output is newer than the input, stale => 1 must skip again
	my $fresh = task(
		cmd            => qq{$PERL -e "print q{regenerated}" > "$out"},
		'input_files'  => $in,
		'output_files' => $out,
		stale          => 1,
		quiet          => 1,
	);
	is($fresh->{done},          'before', 'an up-to-date output is skipped even with stale => 1');
	is($fresh->{'out.of.date'}, 0,        'and is not marked out of date');
};

# --- 13. input_file, the single-file convenience form ----------------------
subtest 'input_file (single file)' => sub {
	my ($ifh, $i1) = tempfile(DIR => $dir); print {$ifh} 'abc'; close $ifh; # 3 bytes
	my $t = quietly { task(cmd => perl_cmd('exit 0'), 'input_file' => $i1) };
	is_deeply($t->{'input_files'}, [$i1], 'input_file is folded into the input_files arrayref');
	is($t->{'input_file.size'}{$i1}, 3,   'input_file.size reports the byte count');

	throws_ok { quietly { task(cmd => perl_cmd('exit 0'), 'input_file' => $i1, 'input_files' => $i1) } }
		qr/cannot both be given/, 'input_file and input_files are mutually exclusive';
	throws_ok { quietly { task(cmd => perl_cmd('exit 0'), 'input_file' => [$i1]) } }
		qr/isn't allowed for "input_file"/, 'input_file refuses a reference';
	throws_ok { quietly { task(cmd => perl_cmd('exit 0'), 'input_file' => "$dir/definitely-not-here") } }
		qr/missing or are not readable/, 'a missing input_file is still caught';
};

# --- 14. quiet => 1 silences the terminal but not the log ------------------
subtest 'quiet => 1' => sub {
	# Both directions, so that the test cannot pass vacuously: if the STDOUT
	# redirection below ever stopped working, the quiet => 0 case would come
	# back empty too and give the game away.
	my %captured;
	my %log_size;
	my %log_shape; # the log with every number replaced by '#', and quiet's own value by 'Q'
	my %command_stdout;
	# The command's own output does not land in %captured and never did: file
	# descriptor 1 is not the in-memory STDOUT. Up to 0.17 it did not land in
	# the record either -- Capture::Tiny inside task() had no fd to dup and the
	# child wrote straight past it, onto the real fd 1 -- and this block
	# counted the command's output among what escaped to prove it ran. Since
	# 0.18 task() redirects fd 1 itself, so the command's output is in the
	# record, and that is what is asserted on instead.
	#
	# The record can escape past the in-memory STDOUT, on Data::Printer before
	# 1.x. The module says use DDP {output => 'STDOUT'}, and 0.38 binds that
	# property to the STDOUT glob as it parses it -- at import, long before the
	# local *STDOUT below -- while 1.002001 resolves the handle at print time.
	# On 0.38 the record is therefore written to the real file descriptor 1,
	# where the outer capture catches it. A CPAN tester on perl 5.20.0 with
	# Data::Printer 0.38 reported exactly that against 0.161 on 2026-09-12,
	# where this block asserted $escaped eq 'hushhush'; both versions were run
	# here to confirm the cause. The outer capture is what keeps an escaped
	# record off the terminal; nothing is asserted about what escaped.
	#
	# The command prints uc q{hush} rather than q{HUSH} so that the sentinel
	# cannot be mistaken for the command line, which the record also quotes.
	for my $quiet (0, 1) {
		my $log_name = "$dir/quiet-$quiet.log";
		open my $log, '>', $log_name or die;
		$captured{$quiet} = '';
		{
			capture {
				local *STDOUT;
				open STDOUT, '>', \$captured{$quiet} or die;
				my $t = task(cmd => perl_cmd('print uc q{hush}'), 'log_fh' => $log, quiet => $quiet);
				$command_stdout{$quiet} = $t->{stdout};
			};
		}
		close $log;
		$log_size{$quiet} = -s $log_name;
		open my $in, '<', $log_name or die "cannot read $log_name: $!";
		$log_shape{$quiet} = do { local $/; <$in> };
		close $in;
		$log_shape{$quiet} =~ s/^(\s*quiet\s+)[01]\b/${1}Q/m;
		$log_shape{$quiet} =~ s/[0-9]+(?:\.[0-9]+)?(?:[eE][-+]?[0-9]+)?/#/g;
	}
	# positive sentinel: the command ran, both times, and was captured
	is($command_stdout{0}, 'HUSH', "the command ran and its output is in the record, without quiet");
	is($command_stdout{1}, 'HUSH', "the command ran and its output is in the record, with quiet => 1");
	cmp_ok(length $captured{0}, '>', 0, 'without quiet the chatter reaches STDOUT');
	is($captured{1}, '',                'with quiet => 1 nothing reaches STDOUT');
	cmp_ok($log_size{1}, '>', 0,        'the log is still written when quiet => 1');
	# Up to 0.1961 this compared the sizes of the two logs, allowing the quiet
	# one to be 8 bytes shorter. The record's duration, start.time and CPU
	# times are printed in as many digits as the NV needs, and an NV that is
	# a __float128 needs up to 34: on perl 5.44.0-quadmath here, the quiet log
	# was from 8 bytes shorter to 10 longer in 300 runs, and a CPAN smoker
	# (5.32.1, i686-linux-64int-quadmath, report
	# 7f00db26-e465-11f1-920c-d67aa3ae5932) found it 9 shorter. The module
	# was right; the test's slack was a guess. The logs are now compared with
	# the numbers masked, which also catches a line lost, not only bytes.
	is($log_shape{1}, $log_shape{0}, 'and the log holds what it holds without quiet, numbers aside');
};

# --- 15. timeout -----------------------------------------------------------
SKIP: {
	skip 'timeout needs fork() and POSIX process groups', 4 if $^O eq 'MSWin32';
	subtest 'timeout kills a command that runs too long' => sub {
		my @warnings;
		my $t;
		my $t0 = time;
		{
			local $SIG{__WARN__} = sub { push @warnings, $_[0] };
			$t = task(cmd => qq{$PERL -e "sleep 30"}, timeout => 2, die => 0, quiet => 1);
		}
		my $elapsed = time - $t0;
		cmp_ok($elapsed, '<', 20, 'the command was killed rather than left to finish');
		is($t->{'timed.out'}, 1,        'timed.out is set');
		is($t->{'will.do'},   'FAILED', 'a timed-out command is FAILED');
		ok(scalar(grep { /timeout/ } @warnings), 'a warning explains the timeout');
	};

	subtest 'timeout does not disturb a command that finishes in time' => sub {
		# quiet => 1 silences the record, not the warning a failure earns
		my (undef, $err, $t) = capture { task(cmd => perl_cmd('exit 5'), timeout => 30,
			die => 0, quiet => 1) };
		like($err, qr/exited 5\b/, 'the exit is still warned about under quiet => 1');
		is($t->{'exit'},      5, 'the exit code is decoded normally under a timeout');
		is($t->{'timed.out'}, 0, 'timed.out is 0 when the limit was not reached');
	};

	dies_ok { quietly { task(cmd => perl_cmd('exit 0'), timeout => 'soon') } }
		'a non-numeric timeout is refused';

	subtest 'a timed-out command dies by default' => sub {
		throws_ok { task(cmd => qq{$PERL -e "sleep 30"}, timeout => 2, quiet => 1) }
			qr/timeout/, 'the default die => 1 stops the pipeline on a timeout';
	};
}

# --- 16. a timed-out command leaves no orphan doing work ------------------
# Killing only the shell would leave its children running: the point of the
# process group. The command writes a marker file AFTER its sleep, so the
# marker appearing at all proves something outlived the timeout.
SKIP: {
	skip 'timeout needs fork() and POSIX process groups', 1 if $^O eq 'MSWin32';
	subtest 'a timed-out command leaves no orphan behind' => sub {
		my $marker = "$dir/orphan.marker";
		my $slow   = "$dir/orphan.pl";
		open my $ofh, '>', $slow or die;
		print {$ofh} "sleep 4; open my \$f, '>', '$marker' or die; print {\$f} 1; close \$f;\n";
		close $ofh;
		# "&& true" guarantees a shell is involved, so the perl process is a
		# GRANDchild: exactly the case where killing the direct child is not
		# enough.
		my (undef, $err, $t) = capture { task(cmd => qq{$PERL "$slow" && true}, timeout => 1,
			die => 0, quiet => 1) };
		is($t->{'timed.out'}, 1, 'the task reports the timeout');
		like($err, qr/timeout/, 'and says on stderr that it killed the command');
		sleep 6; # comfortably past the 4s the orphan would have needed
		ok(! -e $marker, 'the killed command did not go on to do its work as an orphan');
	};
}

# --- 17. the cap must not depend on Data::Printer's version ---------------
# "string_max" is a Data::Printer property that arrived in 0.99_001
# (2018-04-21, per that distribution's Changes); every earlier release
# silently ignores a property it does not know. 0.16 capped the record by
# handing string_max to Data::Printer and leaving the clipping to it, so on a
# CPAN tester running Data::Printer 0.38 nothing was capped at all: a
# 200,000-character capture wrote 200,927 bytes to the terminal and 200,914
# bytes to the log (report from perl 5.20.0, 2026-09-05). SimpleFlow clips the
# strings itself now, before they are printed.
#
# The probe loads a stub DDP that ignores every property it is given -- which
# is precisely what those releases did -- because that is the only way to
# reproduce the flood on a machine whose Data::Printer is current, and it
# needs no network and nothing installed.
subtest 'the record is clipped whatever Data::Printer does with string_max' => sub {
	my $bytes        = 200_000;
	my $stub_dir     = File::Spec->catdir($dir, 'old_ddp');
	my $log_name     = "$dir/version.log";
	my $terminal_out = "$dir/version.terminal";
	my $capture_len  = "$dir/version.capturelen";
	my $script       = "$dir/version_probe.pl";

	mkdir $stub_dir or die "cannot create $stub_dir: $!";
	open my $stub, '>', File::Spec->catfile($stub_dir, 'DDP.pm')
		or die "cannot write the stub DDP: $!";
	print {$stub} <<'STUB';
# A stand-in for Data::Printer as it was before 0.99_001: it exports "p" with
# the same prototype, and it drops every property it is handed -- string_max
# included -- on the floor. "stub-DDP" heads each dump so that the test can
# tell this printer really was the one that ran.
package DDP;
use strict;
use warnings;
sub import {
	my $caller = caller; # the properties, if any, are ignored
	no strict 'refs';
	*{$caller . '::p'}  = \&p;
	*{$caller . '::np'} = \&np;
	return;
}
sub _dump {
	my $thing = shift;
	return 'undef' unless defined $thing;
	return join('',  map {_dump($thing->{$_}) . "\n"} sort keys %$thing) if ref $thing eq 'HASH';
	return join('',  map {_dump($_) . "\n"} @$thing)                     if ref $thing eq 'ARRAY';
	return _dump($$thing) if (ref $thing eq 'REF') || (ref $thing eq 'SCALAR');
	return "$thing";
}
sub p (\[@$%&];%) {
	my ($ref, %property) = @_;
	my $text = "stub-DDP\n" . _dump($ref);
	if (ref $property{output}) {
		print {$property{output}} $text;
	} else {
		print STDOUT $text;
	}
	return $text;
}
sub np { return _dump($_[0]) }
1;
STUB
	close $stub;

	open my $sfh, '>', $script or die "cannot write $script: $!";
	print {$sfh} <<"PROBE";
use strict;
use warnings;
use lib '$lib_dir';
use lib '$stub_dir'; # ahead of the real Data::Printer in \@INC
use SimpleFlow qw(task);
open my \$log, '>', '$log_name' or die;
my \$t = task(cmd => qq{"\$^X" -e "print q{x} x $bytes"}, 'log_fh' => \$log, die => 0);
close \$log;
open my \$c, '>', '$capture_len' or die;
print {\$c} length \$t->{stdout};
close \$c;
PROBE
	close $sfh;
	system(qq{$PERL "$script" > "$terminal_out"}) == 0
		or die "the old-Data::Printer probe failed to run";

	# the probe must have got as far as recording the capture length, or the
	# size assertions below would be measuring nothing
	my $recorded = do { open my $rfh, '<', $capture_len or die; local $/; <$rfh> };
	is($recorded, $bytes, 'the full capture is still available on the result (and the probe ran)');

	my $printed = do { open my $tfh, '<', $terminal_out or die; local $/; <$tfh> };
	# without this the test would pass on the unfixed module wherever the
	# installed Data::Printer happens to honour string_max itself
	like($printed, qr/stub-DDP/, 'the printer that ignores string_max is the one that ran');
	like($printed, qr/\Q(...skipping\E \d+ \Qchars...)\E/,
		'the clipped field says how much was dropped');
	cmp_ok(length $printed, '>', 0,      'the record is printed to the terminal at all');
	cmp_ok(length $printed, '<', $bytes, 'but the terminal does not receive the whole capture');
	cmp_ok(-s $log_name,    '>', 0,      'the record is written to the log at all');
	cmp_ok(-s $log_name,    '<', $bytes, 'but the log does not receive the whole capture either');
};

# --- 18 and 19 share a probe and a file of known text ----------------------
# A prompting command needs a tty, which a test file cannot assume, so what
# is measured is the inheritance itself rather than the hang it caused: the
# caller's STDIN is pointed at a file of known text and the command is asked
# what it can read from fd 0.
#
# A script rather than a -e one-liner, because it takes a filename and the
# $code handed to perl_cmd may not contain a double quote (see 01.t's header).
my $stdin_sentinel = 'SENTINEL-ON-STDIN'; # no newline: text mode would make it \r\n on Windows
my $stdin_data     = File::Spec->catfile($dir, 'stdin-data.txt');
my $stdin_probe    = File::Spec->catfile($dir, 'stdin-probe.pl');
{
	open my $dfh, '>', $stdin_data or die "cannot write $stdin_data: $!";
	print {$dfh} $stdin_sentinel;
	close $dfh;
	open my $pfh, '>', $stdin_probe or die "cannot write $stdin_probe: $!";
	# The marker is printed whatever was read, so that "read nothing" can be
	# told apart from "never ran": an assertion that the command read nothing
	# would otherwise pass whenever the probe failed to start.
	print {$pfh} <<'PROBE';
my $got = do { local $/; <STDIN> };
$got = '' if not defined $got;
open my $out, '>', $ARGV[0] or die "cannot write $ARGV[0]: $!";
print {$out} "PROBE-RAN:[$got]";
close $out;
PROBE
	close $pfh;
}

# Run $code with the caller's STDIN pointed at $stdin_data, then restore it.
# Returns what $code returned, followed by whatever text was left unread on
# the caller's stdin afterwards.
sub with_stdin_on_file (&) {
	my $code = shift;
	my $saved;
	open $saved, '<&', \*STDIN or die "cannot save STDIN: $!"
		if defined fileno STDIN; # a smoker may run us with STDIN closed
	open STDIN, '<', $stdin_data or die "cannot point STDIN at $stdin_data: $!";
	my @result = $code->();
	my $left = do { local $/; <STDIN> };
	if (defined $saved) {
		open STDIN, '<&', $saved or die "cannot restore STDIN: $!";
		close $saved;
	} else {
		close STDIN;
	}
	return (@result, defined $left ? $left : '');
}

sub probe_read {
	my $file = shift;
	open my $fh, '<', $file or die "the probe wrote no file at all: $!";
	local $/;
	return <$fh>;
}

# --- 18. the command does not inherit the caller's stdin -------------------
# Capture::Tiny redirected fd 1 and fd 2 and nothing else, so until 0.17 the
# command ran with the caller's fd 0. A command that prompts -- "rm" over a
# write-protected file, "cp -i", git asking for a password -- wrote its
# question into the captured stderr, where nobody could see it, and then
# blocked on the terminal for an answer that was never coming: an unbounded
# hang with no "timeout", and with one a record that blamed the clock
# (timed.out => 1, signal => 9) for what was really a question.
subtest 'the command gets the null device on stdin' => sub {
	my $seen = File::Spec->catfile($dir, 'stdin-seen-default.txt');
	my ($t, $left) = with_stdin_on_file {
		quietly { task(cmd => qq{$PERL "$stdin_probe" "$seen"}, die => 0) }
	};
	is($t->{'exit'}, 0, 'the probe ran to completion');
	my $got = probe_read($seen);
	like($got, qr/^\QPROBE-RAN:\E/,
		'the probe reported what it could read (so the reading below is real)');
	is($got, 'PROBE-RAN:[]',
		"the command read nothing: fd 0 is the null device, not the caller's stdin");
	# before 0.17 the command consumed this text
	is($left, $stdin_sentinel, "the caller's own stdin is unread and restored");
	is($t->{stdin}, 'devnull', 'the record says where fd 0 pointed');
};

# --- 19. stdin => 'inherit' opts out of that -------------------------------
# New in 0.17, so this block cannot run against an older module at all: it
# rejects the key outright.
subtest "stdin => 'inherit' hands the command the caller's stdin" => sub {
	my $seen = File::Spec->catfile($dir, 'stdin-seen-inherit.txt');
	my ($t, $left) = with_stdin_on_file {
		quietly { task(
			cmd   => qq{$PERL "$stdin_probe" "$seen"},
			die   => 0,
			stdin => 'inherit',
		) }
	};
	is($t->{'exit'}, 0, 'the probe ran to completion');
	is(probe_read($seen), "PROBE-RAN:[$stdin_sentinel]",
		"the command reads the caller's stdin when told to inherit it");
	is($left, '', "and consumes it, exactly as every release before 0.17 did");
	is($t->{stdin}, 'inherit', 'the record says where fd 0 pointed');

	throws_ok { quietly { task(cmd => perl_cmd('exit 0'), stdin => 'tty') } }
		qr/"stdin" must be "devnull"/,
		'an unknown stdin value is refused rather than silently ignored';
	throws_ok { quietly { task(cmd => perl_cmd('exit 0'), stdin => '') } }
		qr/"stdin" must be "devnull"/,
		'an empty stdin value is refused too';
};


done_testing();
