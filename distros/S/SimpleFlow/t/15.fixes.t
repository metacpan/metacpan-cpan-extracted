#!/usr/bin/env perl

#
# Regression tests for the defects fixed in 0.1963, which a review of 0.1962 by
# Kimi K3.1 Pro (moonshotai/kimi-k3.1-pro on MindRouter, 2026-12-29), two more
# of the module as it was being fixed, and the probes that followed them found.
# simpleflow.kimi3.1pro.check.py in the repository, which does not ship, sends
# the module for review.
#
# Every block uses only arguments 0.1962 accepted, and each was confirmed to
# fail against 0.1962's lib/SimpleFlow.pm, but for two: "an object that stands
# for a string" checks that block 6 refuses no more than it should, and "Flow"
# and "flow" can fail only on a filesystem that ignores case.
#

use strict;
use warnings FATAL => 'all';
require 5.010;
use feature 'say';
use Test::More;
use Cwd ();
use File::Spec;
use File::Temp 'tempdir';
use FindBin ();
use lib File::Spec->catdir($FindBin::Bin, 'lib'); # t/lib: CaptureStd, the tests' capture {}
use CaptureStd 'capture';
use NoDoubleQuote 'refuse_double_quotes'; # t/lib: what MSWin32 would garble in a list cmd
use Platform 'modes_ignored'; # t/lib: what the platform gives the tests
use POSIX ();
use Time::HiRes ();

# Makes the nth fork() of this process fail, as at a process limit. It must be
# in place before the module is compiled. The forks of parallel()'s workers
# are in other processes, where it does nothing.
my $test_pid = $$;
our $fail_fork = 0; # 0 = none, n = the nth fork from now
# 1 = send this process ALRM just after its next fork(), before the module can
# do anything with the pid: a window that timing alone would seldom hit
our $alarm_after_fork = 0;
our $forked; # the pid that fork returned
BEGIN {
	*CORE::GLOBAL::fork = sub {
		if (($$ == $test_pid) && $fail_fork && (--$fail_fork == 0)) {
			$! = POSIX::EAGAIN();
			return undef;
		}
		my $pid = CORE::fork();
		if (($$ == $test_pid) && $alarm_after_fork && (defined $pid) && ($pid > 0)) {
			($alarm_after_fork, $forked) = (0, $pid);
			kill 'ALRM', $$;
		}
		return $pid;
	};
}
use SimpleFlow qw(task parallel report);

# The same copy of the module this file loaded, not whatever is installed.
(my $lib_dir = $INC{'SimpleFlow.pm'}) =~ s{[/\\]SimpleFlow\.pm$}{};
$lib_dir = File::Spec->rel2abs($lib_dir);

my $dir = tempdir(CLEANUP => 1);
my $n = 0;
sub fresh_path { return File::Spec->catfile($dir, 'f' . ++$n) }
sub fresh_dir {
	my $made = File::Spec->catdir($dir, 'd' . ++$n);
	mkdir $made or die "cannot make $made: $!";
	return $made;
}
sub slurp {
	my $file = shift;
	open my $fh, '<', $file or return '(unreadable)';
	local $/;
	return scalar <$fh>;
}
sub spew {
	my ($file, $text) = @_;
	open my $fh, '>', $file or die "cannot write $file: $!";
	print {$fh} $text;
	close $fh or die "cannot write $file: $!";
	return;
}
# perl code that writes $ARGV[1] to the file named in $ARGV[0]
my $WRITE = q{open my $f, '>', $ARGV[0] or die; print $f $ARGV[1]};

# Run task() with the output captured, and return (record, stdout, stderr, error).
sub run_task {
	my @args = @_;
	refuse_double_quotes(@args);
	my ($t, $error);
	my ($out, $err) = capture {
		$t = eval { task(@args) };
		$error = $@;
	};
	return ($t, $out, $err, $error);
}

# --- 1. a caller that handles or ignores SIGCHLD ------------------------------
# Either had the command reaped before task() could read its status, from 0.19,
# when task() stopped using system(), to 0.1962. Every command was then
# recorded as one that could not be launched, and its outputs were moved aside.
SKIP: {
	skip 'MSWin32 has no SIGCHLD', 2 if $^O eq 'MSWin32';
	foreach my $timeout (0, 20) {
		subtest "a caller's own SIGCHLD handler, timeout => $timeout (0.1962 failed every step)" => sub {
			my $calls = 0;
			local $SIG{CHLD} = sub { $calls++; 1 while waitpid(-1, POSIX::WNOHANG()) > 0 };
			my $made = fresh_path();
			my ($good) = run_task(cmd => [$^X, '-e', $WRITE, $made, 'good'], 'output_file' => $made,
				die => 0, quiet => 1, timeout => $timeout);
			is($good->{'exit'}, 0, 'a command that succeeds has exit 0 (0.1962: -1)');
			is($good->{'will.do'}, 'done', 'and is done (0.1962: FAILED)');
			is(slurp($made), 'good', 'and its output is where it was written (0.1962: moved to .failed)');
			my ($bad) = run_task(cmd => [$^X, '-e', 'exit 7'], die => 0, quiet => 1, timeout => $timeout);
			is($bad->{'exit'}, 7, 'a command that fails has its own exit code');
			cmp_ok($calls, '>', 0, 'the handler is still told of a child that ended');
		};
	}
	subtest 'a caller that ignores SIGCHLD (0.1962 failed every step)' => sub {
		local $SIG{CHLD} = 'IGNORE';
		# another child of the caller's, which ends while the command runs
		my $other = fork();
		die "cannot fork: $!" if not defined $other;
		if ($other == 0) {
			Time::HiRes::sleep(0.2);
			POSIX::_exit(0);
		}
		my ($t) = run_task(cmd => [$^X, '-e', 'select undef, undef, undef, 0.6; exit 7'], die => 0, quiet => 1);
		is($t->{'exit'}, 7, 'the exit code is the command\'s (0.1962: -1)');
		is($SIG{CHLD}, 'IGNORE', 'SIGCHLD is ignored again afterwards');
		is(waitpid($other, POSIX::WNOHANG()), -1, 'and a child that ended meanwhile is not left a zombie');
		my @records;
		capture { @records = eval { parallel(jobs => 2, tasks => [map { { cmd => [$^X, '-e', "print $_"], quiet => 1 } } 1, 2]) } };
		is(join(',', map { $_->{stdout} } @records), '1,2', 'parallel() returns its records (0.1962: every task failed)');
	};
}

# --- 2. a directory output named with a trailing slash ------------------------
# "out/" was renamed to "out/.failed", inside itself, which fails, so it kept
# its name and the next run took the failed step as done before.
foreach my $name ('out/', './out//', 'out/.') {
	subtest "a failed output_dir => '$name' is moved aside (0.1962 left it, and skipped the next run)" => sub {
		my $in = fresh_dir();
		my @step = (dir => $in, cmd => [$^X, '-e', 'mkdir q{out}; open my $f, q{>}, q{out/part}; exit 1'],
			'output_dir' => $name, die => 0, quiet => 1);
		my ($first) = run_task(@step);
		is($first->{'will.do'}, 'FAILED', 'the step failed');
		is(join(',', @{ $first->{'failed.outputs'} }), 'out.failed', 'its directory was moved to out.failed');
		ok(-e File::Spec->catfile($in, 'out.failed', 'part'), 'with what was in it');
		my ($second) = run_task(@step);
		is($second->{done}, 'now', 'so the next run runs it again (0.1962: done before)');
	};
}

# --- 3. outputs that collide under two spellings ------------------------------
subtest "'./././././out' and 'out.failed' are both kept (0.1962 deleted the second)" => sub {
	my $in = fresh_dir();
	my $code = q{foreach (qw(out out.failed)) { open my $f, '>', $_; print $f qq{from $_} } exit 1};
	my ($t) = run_task(dir => $in, cmd => [$^X, '-e', $code], 'output_files' => ['./././././out', 'out.failed'],
		die => 0, quiet => 1);
	is($t->{'will.do'}, 'FAILED', 'the step failed');
	is(slurp(File::Spec->catfile($in, 'out.failed')), 'from out', 'out is now out.failed');
	is(slurp(File::Spec->catfile($in, 'out.failed.failed')), 'from out.failed', 'and out.failed is out.failed.failed');
};

# --- 4. descriptor 0 taken by another handle ----------------------------------
# With STDIN closed, the next file opened gets descriptor 0. STDIN was then
# opened on the null device at some other descriptor, and the command read the
# caller's file.
subtest 'stdin: STDIN closed and descriptor 0 another file (0.1962 gave the command that file)' => sub {
	my $file = fresh_path();
	spew($file, "a line of the caller's\n");
	open my $saved, '<&', \*STDIN or plan skip_all => "STDIN cannot be saved here: $!";
	close STDIN;
	open my $zero, '<', $file or die "cannot read $file: $!";
	my $fd = fileno $zero;
	my ($t) = run_task(cmd => [$^X, '-e', 'print q{read:}, scalar(@{[<STDIN>]})'], quiet => 1);
	my $still = fileno STDIN; # undef = closed
	my $line = <$zero>;
	close $zero;
	open STDIN, '<&', $saved or die "cannot restore STDIN: $!";
	is($fd, 0, 'the file took descriptor 0');
	is($t->{stdout}, 'read:0', 'the command read nothing (0.1962: a line)');
	ok(!defined $still, 'STDIN is still closed afterwards');
	is($line, "a line of the caller's\n", "and the caller's file is on descriptor 0 again, unread");
};

# --- 5. the caller's $/, $\ and $, --------------------------------------------
subtest 'stale_cmd: an unchanged command is not re-run when $/ is undef (0.1962 re-ran it)' => sub {
	my $in = fresh_dir();
	my @step = (dir => $in, cmd => [$^X, '-e', $WRITE, 'out', 'x'], 'output_file' => 'out', 'stale_cmd' => 1, quiet => 1);
	my ($first) = run_task(@step);
	is($first->{done}, 'now', 'the first run made the output');
	local $/;
	my ($second) = run_task(@step);
	is($second->{'cmd.changed'}, 0, 'the command is the one on record');
	is($second->{done}, 'before', 'and is not run again');
};
subtest 'report: the trace is read by line whatever $/ is (0.1962 refused it)' => sub {
	my ($trace, $html) = (fresh_path(), fresh_path());
	spew($trace, qq({"cmd":"a","will.do":"done"}\n{"cmd":"b","will.do":"done"}\n));
	local $/;
	my $read = eval { report(trace => $trace, html => $html) };
	is($@, '', 'report() did not die');
	is($read, 2, 'and read both tasks');
};
subtest 'the trace is one JSON object a line whatever $, and $\ are (0.1962 wrote them into it)' => sub {
	my $trace = fresh_path();
	open my $fh, '>', $trace or die "cannot write $trace: $!";
	{
		local ($,, $\) = ('|', "!\n");
		run_task(cmd => [$^X, '-e', 'exit 0'], 'trace_fh' => $fh, quiet => 1);
	}
	close $fh;
	like(slurp($trace), qr/\A\{[^\n]*\}\n\z/, 'one line, which ends with its brace');
};

# --- 6. references where a name or a word belongs -----------------------------
subtest 'a reference in a list of files is refused (0.1962 used the name HASH(0x...))' => sub {
	foreach my $key ('input_files', 'input_dirs', 'output_files', 'output_dirs') {
		my (undef, undef, undef, $error) = run_task(cmd => 'x', $key => ['a', {}], 'dry_run' => 1, quiet => 1);
		like($error, qr/references are not filenames \(found in "$key" at index 1\)/, "$key, and the message says where");
	}
};
subtest 'a reference in a list cmd is refused (0.1962 passed the word HASH(0x...))' => sub {
	my (undef, undef, undef, $error) = run_task(cmd => [$^X, '-e', 'exit 0', [], {}], quiet => 1);
	like($error, qr/"cmd" array ref holds references at index\/indices 3, 4/, 'and the message says where');
};
{
	package PathLike; # an object that is a string where one is needed, as Path::Tiny's are
	use overload '""' => sub { $_[0]{path} }, fallback => 1;
}
subtest 'an object that stands for a string is still a filename and a word' => sub {
	my $made = bless { path => fresh_path() }, 'PathLike';
	my ($t, undef, undef, $error) = run_task(cmd => [$^X, '-e', $WRITE, $made, 'x'], 'output_files' => [$made], quiet => 1);
	is($error, '', 'it is accepted');
	is(slurp("$made"), 'x', 'and is the file written');
};

# --- 7. report() given one file for both of its outputs -----------------------
subtest 'report: one file for "html" and "svg" is refused (0.1962 replaced the page with the image)' => sub {
	my $in = fresh_dir();
	my ($trace, $both) = map { File::Spec->catfile($in, $_) } 'trace', 'both';
	spew($trace, qq({"cmd":"a","will.do":"done"}\n));
	spew($both, 'old');
	my $other = File::Spec->catfile($in, File::Spec->curdir, 'both');
	eval { report(trace => $trace, html => $both, svg => $other) };
	like($@, qr/"html" and "svg" are the same file/, 'it says so, however the two are spelled');
	is(slurp($both), 'old', 'and what was there is left');
};

# --- 8. a NUL in a traced name ------------------------------------------------
subtest 'report: a NUL in a name or a dir names the line (0.1962 died inside a filetest)' => sub {
	my ($trace, $html) = (fresh_path(), fresh_path());
	my $root = File::Spec->rootdir;
	$root =~ s/\\/\\\\/g; # for JSON
	foreach my $case (['input_files', qq("dir":"$root","input_files":["a\\u0000b"])], ['dir', qq("dir":"${root}a\\u0000b")]) {
		my ($field, $json) = @$case;
		spew($trace, qq({"cmd":"a","will.do":"done"}\n{"cmd":"b",$json}\n));
		eval { report(trace => $trace, html => $html) };
		like($@, qr/^line 2 of the trace .* is not a task's record: its "$field" holds a NUL/, $field);
	}
};

# --- 9. parallel() leaves no step running behind it ---------------------------
SKIP: {
	skip 'needs a real fork() and POSIX signals', 2 if $^O eq 'MSWin32';
	subtest 'parallel: a fork() that fails, with a step running (0.1962 returned while it ran on)' => sub {
		my $made = fresh_path();
		my $error;
		capture {
			local $fail_fork = 2;
			eval { parallel(jobs => 2, tasks => [
				{ cmd => [$^X, '-e', "select undef, undef, undef, 0.5; $WRITE", $made, 'finished'], quiet => 1 },
				{ cmd => [$^X, '-e', 'exit 0'], quiet => 1 },
			]) };
			$error = $@;
		};
		like($error, qr/fork\(\) failed, so parallel\(\) cannot start task 1: /, 'it dies saying which task it could not start');
		is(slurp($made), 'finished', 'after the running step has finished');
	};
	subtest "parallel: a caller's handler that dies ends the running steps (0.1962 left them running)" => sub {
		my $pid_file = fresh_path();
		my $error;
		my $began = Time::HiRes::time();
		capture {
			local $SIG{ALRM} = sub { die "the caller's alarm\n" };
			local $SIG{TERM} = 'DEFAULT'; # which ends the step, and may have been inherited ignored
			# the command sleeps 20 s, and writes its pid well within the 2 s
			alarm 2;
			eval { parallel(jobs => 2, tasks => [{ cmd => [$^X, '-e', $WRITE . q{; close $f; sleep 20}, $pid_file, 'started'], quiet => 1 },
				{ cmd => [$^X, '-e', q{open my $f, '>', $ARGV[0]; print $f $$; close $f; sleep 20}, "$pid_file.pid"], quiet => 1 }]) };
			$error = $@;
			alarm 0;
		};
		my $took = Time::HiRes::time() - $began;
		like($error, qr/^the caller's alarm/, 'the exception reaches the caller');
		my $pid = slurp("$pid_file.pid");
		like($pid, qr/\A[1-9][0-9]*\z/, 'the command had started');
		my $alive = ($pid =~ /\A[1-9][0-9]*\z/) ? kill(0, $pid) : 'unknown';
		is($alive, 0, 'and is gone when parallel() returns');
		kill 'KILL', $pid if $alive eq '1';
		cmp_ok($took, '<', 12, 'and was ended, not waited out'); # 2.1 s here, against the command's 20
	};
}

# --- 10. secrets in the messages of argument errors ----------------------------
subtest 'env_secret holds in every argument error (0.1962 printed the value)' => sub {
	my @cases = (
		['a bad key in %DEFAULTS, the secret named by the task', { nonsense => 1, env => { TOKEN => 's3cr3t' } },
			['env_secret' => ['TOKEN']], qr/DEFAULTS holds "nonsense"/],
		['env_secret given as a string, not a list', {}, [env => { TOKEN => 's3cr3t' }, 'env_secret' => 'TOKEN'],
			qr/"env_secret" must be an array ref/],
		['env_secret given as a hash', {}, [env => { TOKEN => 's3cr3t' }, 'env_secret' => { TOKEN => 1 }],
			qr/"env_secret" must be an array ref/],
		['a bad env_secret, the secret named in %DEFAULTS', { env => { TOKEN => 's3cr3t' }, 'env_secret' => ['TOKEN'] },
			['env_secret' => 'OTHER'], qr/"env_secret" must be an array ref/],
		['env given as an object', {}, [env => bless({ TOKEN => 's3cr3t' }, 'Env'), 'env_secret' => ['TOKEN']],
			qr/"env" must be a hash ref/],
	);
	foreach my $case (@cases) {
		my ($what, $defaults, $args, $message) = @$case;
		local %SimpleFlow::DEFAULTS = %$defaults;
		my (undef, undef, $err, $error) = run_task(cmd => 'x', @$args);
		like($error, $message, "$what: the error is the one expected");
		like($err, qr/TOKEN.*\(secret\)/s, '... the arguments were printed, with the value hidden');
		unlike($err . $error, qr/s3cr3t/, '... and the value is nowhere');
	}
};

# --- 11. a localized STDOUT ---------------------------------------------------
# Found by a test of t/16.mutants.t, which printed to a closed file.
subtest 'after a call under "local *STDOUT = $fh", print goes to STDOUT again (0.1962: still to $fh)' => sub {
	foreach my $with_log (0, 1) { # 1 = with a log_fh as well, which is selected to autoflush it
		my ($file, $log) = (fresh_path(), fresh_path());
		open my $fh, '>', $file or die "cannot write $file: $!";
		open my $log_fh, '>', $log or die "cannot write $log: $!";
		my ($out) = capture {
			{
				local *STDOUT = $fh;
				task(cmd => [$^X, '-e', 'exit 0'], ($with_log ? ('log_fh' => $log_fh) : ()));
			}
			print 'after';
		};
		select STDOUT; # so that a failure here is not one of every test after it
		close $fh;
		like(slurp($file), qr/The command is/, "log_fh $with_log: the call reported to the file");
		is($out, 'after', '... and what was printed after it did not go there');
	}
};

# --- 12. the saved copies of the caller's descriptors ---------------------------
# Their inheritance is a leak and not just untidy: under "perl pipeline.pl |
# tee log", a process that a step left in the background held the pipe open,
# and tee went on for as long as it lived.
SKIP: {
	skip 'MSWin32 runs the command with system(), and its descriptors differ', 1 if $^O eq 'MSWin32';
	subtest "a command inherits no copy of the caller's descriptors (0.1962: the saved STDOUT and STDERR)" => sub {
		# prints each descriptor open in it; 63 is far above the 10 or so in use here
		my $code = 'require POSIX; print join q{,}, grep { my $d = POSIX::dup($_); (defined $d) && POSIX::close($d) } 0 .. 63';
		# system() passes on exactly what the harness itself left open for its children
		my ($expected) = capture { system $^X, '-e', $code };
		like($expected, qr/\A0,1,2\b/, 'the probe sees the standard descriptors');
		foreach my $timeout (0, 20) {
			my ($t) = run_task(cmd => [$^X, '-e', $code], quiet => 1, timeout => $timeout);
			is($t->{stdout}, $expected, "timeout => $timeout: the command has those system() gives it, and no more");
		}
		open my $saved, '<&', \*STDIN or die "cannot save STDIN: $!";
		close STDIN;
		open my $zero, '<', File::Spec->devnull or die $!; # takes descriptor 0, which task() then saves as well
		my $text = '';
		open STDIN, '<', \$text or die "cannot open STDIN in memory: $!";
		my ($t) = run_task(cmd => [$^X, '-e', $code], quiet => 1);
		close STDIN;
		close $zero;
		open STDIN, '<&', $saved or die "cannot restore STDIN: $!";
		is($t->{stdout}, $expected, 'nor of descriptor 0, when STDIN is in memory');
	};
}

# --- 13. the caller's $@ ----------------------------------------------------------
# "eval { step() }; task(cmd => 'clean up'); die $@ if $@;" lost step()'s error.
subtest "a call that returns leaves the caller's \$\@ as it was (0.1962 cleared it)" => sub {
	my ($made, $trace, $html) = map { fresh_path() } 1 .. 3;
	spew($_, qq({"cmd":"a","will.do":"done"}\n)) foreach $made, $trace;
	my @ok = (cmd => [$^X, '-e', 'exit 0'], quiet => 1);
	my @calls = (
		['task(), done',         sub { task(@ok)->{'will.do'} eq 'done' }],
		['task(), skipped',      sub { task(@ok, 'output_file' => $made, lock => 1)->{done} eq 'before' }],
		['task(), a dry run',    sub { task(@ok, 'dry_run' => 1)->{'will.do'} eq 'no: dry run' }],
		['task(), die => 0',     sub { task(cmd => [$^X, '-e', 'exit 1'], quiet => 1, die => 0)->{'will.do'} eq 'FAILED' }],
		['parallel(), jobs => 1', sub { 1 == scalar(my @r = parallel(jobs => 1, tasks => [{ @ok }])) }],
		['report()',             sub { 1 == report(trace => $trace, html => $html) }],
	);
	push @calls, ['parallel(), jobs => 2', sub { 1 == scalar(my @r = parallel(jobs => 2, tasks => [{ @ok }])) }]
		if $^O ne 'MSWin32';
	foreach my $case (@calls) {
		my ($what, $call) = @$case;
		my ($worked, $error);
		capture {
			$@ = "an earlier error\n";
			$worked = $call->();
			$error = $@;
		};
		ok($worked, "$what: it returned what it should");
		is($error, "an earlier error\n", "... and \$\@ is as it was");
	}
	my (undef, undef, undef, $error) = run_task(cmd => [$^X, '-e', 'exit 3'], quiet => 1);
	like($error, qr/exited 3/, 'an error of its own still arrives in $@');
};

# --- 14. what the caller has yet to read of its STDIN -------------------------------
# "while (my $line = <STDIN>) { task(...) }" ended after one line when STDIN was
# a pipe. perl had read all of the lines into its buffer, and STDIN was
# reopened for each command, which threw the buffer away. From 0.17.
SKIP: {
	skip 'the test runs perl with a list open, which older MSWin32 perls lack', 1 if $^O eq 'MSWin32';
	subtest "stdin: a script that reads STDIN a line at a time reads all of it (0.1962: the first line of a pipe)" => sub {
		my ($script, $lines) = (fresh_path(), fresh_path());
		spew($lines, join '', map { "line $_\n" } 1 .. 5);
		spew($script, 'use SimpleFlow q{task}; my ($out, @opt) = @ARGV; my @got; if (@opt == 1) { $^O = q{MSWin32}; @opt = () } while (my $line = <STDIN>) { chomp $line;'
			. ' my $t = task(cmd => [$^X, q{-e}, q{print scalar(@{[<STDIN>]})}], quiet => 1, @opt); push @got, qq{$line:$t->{stdout}} }'
			. ' open my $fh, q{>}, $out or die; print {$fh} join q{,}, @got; close $fh;');
		my $all = join ',', map { "line $_:0" } 1 .. 5; # 0 = the lines each command could read
		# "windows": with $^O set to MSWin32 once the module is loaded, so that it runs
		# the command as it does there, with system(). That shows the logic to be
		# right and not that MSWin32 does as it should, which only it can show.
		foreach my $opt ([], [timeout => 20], ['windows']) {
			my @run = ($^X, "-I$lib_dir", $script);
			my $from_pipe = fresh_path();
			open my $pipe, '|-', @run, $from_pipe, @$opt or die "cannot run $^X: $!";
			print {$pipe} slurp($lines);
			close $pipe;
			is(slurp($from_pipe), $all, "@$opt from a pipe, and no command read any");
			my $from_file = fresh_path();
			open my $saved, '<&', \*STDIN or die "cannot save STDIN: $!";
			open STDIN, '<', $lines or die "cannot read $lines: $!";
			system @run, $from_file, @$opt;
			open STDIN, '<&', $saved or die "cannot restore STDIN: $!";
			is(slurp($from_file), $all, "@$opt from a file");
		}
	};
}

# --- 15. one output under two names, through a symbolic link ------------------------
subtest 'an output declared twice through a linked directory is kept as .failed (0.1962 deleted it)' => sub {
	my $in = fresh_dir();
	my $real = File::Spec->catdir($in, 'real');
	mkdir $real or die "cannot make $real: $!";
	plan skip_all => 'needs symbolic links' if !eval { symlink 'real', File::Spec->catdir($in, 'link') };
	foreach my $case (['link/out', 'real/out'], ['real/out', 'link/out'], ['./link/out.failed', 'real/out']) {
		my @outputs = @$case;
		my $code = 'foreach (@ARGV) { open my $f, q{>}, $_; print $f q{partial} } exit 1';
		my ($t) = run_task(dir => $in, cmd => [$^X, '-e', $code, @outputs], 'output_files' => [@outputs], die => 0, quiet => 1,
			overwrite => 1);
		is($t->{'will.do'}, 'FAILED', "@outputs: the step failed");
		is(slurp(File::Spec->catfile($real, 'out.failed')), 'partial', '... and its output is out.failed');
		is(scalar(grep { !-e File::Spec->catfile($in, $_) } @{ $t->{'failed.outputs'} }), 0, '... and every name in failed.outputs exists');
		is(scalar @{ $t->{'failed.outputs'} }, ("@outputs" =~ /failed/) ? 2 : 1, '... one for each file');
	}
};

# Where case is ignored, "out" and "OUT" are one file that no comparison of the
# names shows to be one. Stood in for here by a link whose directory is not
# resolved, so that it can be tested where case matters.
subtest 'one output under two names that are not seen to be one is still kept (0.1962 deleted it)' => sub {
	my $in = fresh_dir();
	my $real = File::Spec->catdir($in, 'real');
	mkdir $real or die "cannot make $real: $!";
	plan skip_all => 'needs symbolic links' if !eval { symlink 'real', File::Spec->catdir($in, 'link') };
	spew(File::Spec->catfile($real, 'out'), 'partial');
	no warnings 'redefine';
	local *SimpleFlow::_lock_names = sub { return $_[0] };
	my @moved;
	my (undef, $err) = capture { @moved = SimpleFlow::_move_aside(map { File::Spec->catfile($in, $_, 'out') } 'link', 'real') };
	is(slurp(File::Spec->catfile($real, 'out.failed')), 'partial', 'the file is out.failed');
	is(scalar @moved, 1, 'and was moved once');
	is($err, '', 'without a warning');
};

# --- 16. a caller that raised $^F ----------------------------------------------------
SKIP: {
	skip 'MSWin32 descriptors differ', 2 if $^O eq 'MSWin32';
	subtest 'a command inherits no lock or capture file when $^F is raised (0.1962: all of them)' => sub {
		my $code = 'require POSIX; print join q{,}, grep { my $d = POSIX::dup($_); (defined $d) && POSIX::close($d) } 0 .. 63';
		my ($expected) = capture { system $^X, '-e', $code };
		like($expected, qr/\A0,1,2\b/, 'the probe sees the standard descriptors');
		my $t;
		capture {
			local $^F = 100;
			$t = task(dir => fresh_dir(), cmd => [$^X, '-e', $code], 'output_file' => 'never', lock => 1, die => 0, quiet => 1);
		};
		is($t->{stdout}, $expected, 'the command has the descriptors system() gives it, and no more');
		capture {
			local $^F = 100;
			($t) = eval { parallel(jobs => 2, tasks => [{ cmd => [$^X, '-e', $code], quiet => 1 }]) };
		};
		is($t->{stdout}, $expected, 'and so has one that parallel() runs');
	};
	subtest 'a script that has closed a standard handle can use lock, stale_cmd, a trace and report() (0.1962 died)' => sub {
		# in a process of its own, for the harness needs its handles
		my $script = fresh_path();
		spew($script, 'use SimpleFlow qw(task report parallel); my ($name, $in, $made) = @ARGV; no strict q{refs}; close *{$name};'
			. ' chdir $in; my @opt = (output_file => q{out}, lock => 1, stale_cmd => 1, quiet => 1);'
			. ' open my $trace, q{>>}, qq{$in/trace} if $name ne q{STDIN};'
			. ' my $ok = eval { task(@opt, cmd => [$^X, q{-e}, q{open my $f, q{>}, q{out}; print $f q{x}}], ($trace ? (trace_fh => $trace) : ()));'
			. ' if ($trace) { close $trace; report(trace => q{trace}, html => q{page}, svg => q{flow}) } 1 };'
			. ' my $error = $@; require POSIX; my $fd = {STDIN => 0, STDOUT => 1, STDERR => 2}->{$name};'
			. ' my $left = defined POSIX::dup($fd) ? q{open} : q{closed};'
			. ' open my $hole, q{+<}, File::Spec->devnull; open my $f, q{>}, $made; print {$f} $ok ? qq{fine, and $left} : $error; close $f;');
		foreach my $name ('STDIN', 'STDOUT', 'STDERR') {
			my ($in, $made) = (fresh_dir(), fresh_path());
			capture { system $^X, "-I$lib_dir", $script, $name, $in, $made };
			is(slurp($made), 'fine, and closed', "$name: nothing died, and it is still closed");
			is(slurp(File::Spec->catfile($in, 'out')), 'x', '... and the step ran');
		}
	};
}

# --- 17. a selected and localized STDERR ----------------------------------------------
subtest 'after a call under "local *STDERR = $fh" with STDERR selected, print goes to STDERR again (0.1962: still to $fh)' => sub {
	my $file = fresh_path();
	open my $fh, '>', $file or die "cannot write $file: $!";
	my (undef, $err) = capture {
		my $before = select STDERR;
		{
			local *STDERR = $fh;
			print {*STDERR} 'inside';
			task(cmd => [$^X, '-e', 'exit 0'], quiet => 1);
		}
		print 'after';
		select STDOUT;
	};
	close $fh;
	is(slurp($file), 'inside', 'the file has what was printed inside');
	is($err, 'after', 'and STDERR what was printed after');
};

# --- 18. a file that goes while its time is read --------------------------------------
subtest 'stale: a file that disappears between two looks at it is left out (0.1962 died)' => sub {
	my ($old, $new, $gone) = map { fresh_path() } 1 .. 3;
	spew($_, '') foreach $old, $new, $gone;
	utime 1000, 1000, $old;
	utime 2000, 2000, $new;
	my $mtime = \&SimpleFlow::_mtime;
	no warnings 'redefine';
	local *SimpleFlow::_mtime = sub { return ($_[0] eq $gone) ? undef : $mtime->(@_) };
	is(eval { SimpleFlow::_newest_mtime($gone, $old, $new) }, 2000, 'the newest of the others');
	is(eval { SimpleFlow::_oldest_mtime($gone, $old, $new) }, 1000, 'the oldest of the others');
	is(eval { SimpleFlow::_newest_mtime($gone) }, undef, 'and none when there are no others');
	is($@, '', 'without an error');
};

# --- 19. a command record that cannot be read ------------------------------------------
subtest 'stale_cmd: a record that cannot be read does not pass for an unchanged command (0.1962 skipped the step)' => sub {
	my $why = modes_ignored(0000);
	plan skip_all => $why if $why;
	my $in = fresh_dir();
	my @step = (dir => $in, 'output_file' => 'out', 'stale_cmd' => 1, quiet => 1);
	run_task(@step, cmd => [$^X, '-e', $WRITE, 'out', 'one']);
	my @records = glob(File::Spec->catfile($in, '.simpleflow', 'cmd', '*'));
	is(scalar @records, 1, 'the first command is on record');
	chmod 0000, @records;
	my ($t) = run_task(@step, cmd => [$^X, '-e', $WRITE, 'out', 'two']);
	is($t->{done}, 'now', 'the second runs');
	is(slurp(File::Spec->catfile($in, 'out')), 'two', 'and makes its output');
};
subtest 'stale_cmd: an empty record does not pass for an unchanged command (0.1962 skipped the step)' => sub {
	my $in = fresh_dir();
	my @step = (dir => $in, 'output_file' => 'out', 'stale_cmd' => 1, quiet => 1);
	run_task(@step, cmd => [$^X, '-e', $WRITE, 'out', 'one']);
	my @records = glob(File::Spec->catfile($in, '.simpleflow', 'cmd', '*'));
	is(scalar @records, 1, 'the first command is on record');
	spew($_, '') foreach @records; # as a full disk or a crash can leave it
	run_task(@step, cmd => [$^X, '-e', $WRITE, 'out', 'two']);
	is(slurp(File::Spec->catfile($in, 'out')), 'two', 'the second made its output');
};

# --- 20. the caller's alarm -------------------------------------------------------------
SKIP: {
	skip 'MSWin32 has no POSIX signals', 3 if $^O eq 'MSWin32';
	subtest "the caller's alarm survives a timed command that cannot be forked for want of its signals held (0.1962 cancelled it)" => sub {
		local $SIG{ALRM} = sub { };
		alarm 100;
		my $calls = 0;
		no warnings 'redefine';
		local *POSIX::sigprocmask = sub { $calls++; return undef };
		my $lived = eval { SimpleFlow::_run_forked([$^X, '-e', '0'], 20, 0); 1 };
		my $left = alarm 0;
		is($calls, 1, 'holding the signals back was tried, and failed');
		is($lived, undef, 'so the call died');
		cmp_ok($left, '>', 50, 'and the alarm is still pending');
	};
	foreach my $case (['task()', sub { task(@_) }], ['parallel()', sub { parallel(jobs => 2, tasks => [{ @_ }]) }]) {
		my ($what, $call) = @$case;
		subtest "$what: a caller's alarm that dies just after the fork ends the command (0.1962 left it running)" => sub {
			local $SIG{ALRM} = sub { die "the caller's alarm\n" };
			local $SIG{TERM} = 'DEFAULT'; # which ends a worker's step, and may have been inherited ignored
			my $error;
			local $alarm_after_fork = 1;
			local $forked;
			capture {
				eval { $call->(cmd => [$^X, '-e', 'sleep 20'], quiet => 1) };
				$error = $@;
			};
			like($error, qr/^the caller's alarm/, 'the exception reaches the caller');
			ok($forked, 'from inside the window');
			is(kill(0, $forked), 0, 'and the process that was forked is gone');
			kill 'KILL', $forked if kill 0, $forked;
		};
	}
}

# --- 21. a variable that a docker image sets ----------------------------------------------
# Docker's client passes a name that is not in its own environment on without a
# value, which its daemon takes as "remove": ValidateEnv in opts/env.go of
# https://github.com/docker/cli and ReplaceOrAppendEnvValues in
# daemon/container/env.go of https://github.com/moby/moby, read 2026-12-29.
subtest 'container: env => { NAME => undef } removes a variable the image sets, under docker (0.1962 left it set)' => sub {
	my ($t) = run_task(cmd => 'x', container => 'image', 'container_engine' => 'docker', env => { GONE => undef, KEPT => 1 },
		'dry_run' => 1, quiet => 1);
	like($t->{'wrapped.cmd'}, qr/ -e KEPT /, 'a variable with a value is passed by name');
	like($t->{'wrapped.cmd'}, qr/ -e GONE /, 'and so is one to remove, which docker then finds unset');
};
# --unsetenv is from podman 4.0.0, by RELEASE_NOTES.md of
# https://github.com/containers/podman, read 2026-12-29.
subtest 'container: the same under podman, which has an option for it (0.1962 left it set)' => sub {
	my ($t) = run_task(cmd => 'x', container => 'image', 'container_engine' => 'podman', env => { GONE => undef, KEPT => 1 },
		'dry_run' => 1, quiet => 1);
	like($t->{'wrapped.cmd'}, qr/ -e KEPT /, 'a variable with a value is passed by name');
	like($t->{'wrapped.cmd'}, qr/ --unsetenv GONE /, 'and one to remove is unset');
};
# docker's -v splits its argument at each colon, and singularity's --bind at
# each colon and comma. --mount of each takes a CSV record, where a field that
# holds a comma is quoted.
subtest 'container: a dir with a colon or a comma in its name is mounted (0.1962: a -v that docker refuses)' => sub {
	my $in = fresh_dir();
	my $colon = File::Spec->catdir($in, 'a:b');
	my $comma = File::Spec->catdir($in, 'a,b:c');
	plan skip_all => 'needs a directory with a colon in its name' if ($^O eq 'MSWin32') || !(mkdir $colon) || !(mkdir $comma);
	foreach my $case ([$colon, "type=bind,source=$colon,destination=$colon"],
			[$comma, qq{type=bind,"source=$comma","destination=$comma"}]) {
		my ($made, $mount) = @$case;
		foreach my $engine ('docker', 'podman', 'apptainer') {
			my ($t) = run_task(cmd => 'x', dir => $made, container => 'image', 'container_engine' => $engine, 'dry_run' => 1, quiet => 1);
			# the directory in the record is the resolved one, as on macOS
			my $real = $t->{dir};
			(my $expected = $mount) =~ s/\Q$made\E/$real/g;
			like($t->{'wrapped.cmd'}, qr/ --mount \Q$expected\E /, "$engine: with --mount");
			unlike($t->{'wrapped.cmd'}, qr/ (?:-v|--bind) /, '... and nothing else');
		}
	}
};

# --- 22. an input directory named through a symbolic link ---------------------------------
subtest 'stale: a new file in an input_dir that is a link is seen (0.1962 skipped the step)' => sub {
	my $in = fresh_dir();
	my ($real, $link, $out) = map { File::Spec->catfile($in, $_) } 'real', 'link', 'out';
	mkdir $real or die "cannot make $real: $!";
	plan skip_all => 'needs symbolic links' if !eval { symlink 'real', $link };
	my $inside = File::Spec->catfile($real, 'in');
	spew($_, 'old') foreach $inside, $out;
	utime 3000, 3000, $inside;
	utime 2000, 2000, $out;
	utime 1000, 1000, $real;
	my ($t) = run_task(cmd => [$^X, '-e', $WRITE, $out, 'new'], 'input_dir' => $link, 'output_file' => $out, stale => 1, quiet => 1);
	is($t->{'out.of.date'}, 1, 'the output is out of date');
	is(slurp($out), 'new', 'and was made again');
};

# --- 23. what is left when a command cannot start -------------------------------------------
subtest 'stderr_file: the reason that a command could not be launched is in it (0.1962: nowhere in the record or the file)' => sub {
	my $file = fresh_path();
	my ($t) = run_task(cmd => [fresh_path()], 'stderr_file' => $file, die => 0, quiet => 1);
	is($t->{'exit'}, -1, 'the command was not launched');
	like(slurp($file), qr/\Acannot run "/, 'and the file says why');
};
SKIP: {
	skip 'MSWin32 descriptors differ', 1 if $^O eq 'MSWin32';
	subtest 'a closed descriptor stays closed when the output file cannot be opened (0.1962 left it on the null device)' => sub {
		open my $saved, '<&', \*STDIN or plan skip_all => "STDIN cannot be saved here: $!";
		plan skip_all => 'STDIN is not descriptor 0 here' if fileno(STDIN) != 0;
		close STDIN;
		my ($o, $e);
		eval { SimpleFlow::_capture(\$o, \$e, sub { }, { 1 => File::Spec->catfile($dir, 'none', 'out') }) };
		my $error = $@;
		my $open = POSIX::dup(0);
		if (defined $open) {
			POSIX::close($_) foreach $open, 0;
		}
		open STDIN, '<&', $saved or die "cannot restore STDIN: $!";
		like($error, qr/^cannot open ".*" for the command's stdout/, 'it died, saying why');
		is($open, undef, 'and descriptor 0 is closed again');
	};
}

# --- 24. a task in an END block ----------------------------------------------------------
# $? there is what the script is about to exit with. system() overwrites it as
# well, and perldoc perlfunc tells its callers to say "local $?"; a pipeline
# that has failed and then cleans up should not need to know.
subtest 'a script that dies still exits non-zero after a task() or parallel() in its END block (0.1962: exit 0)' => sub {
	plan skip_all => 'perl has ${^GLOBAL_PHASE}, which tells an END block, from 5.14' if $] < 5.014;
	my $script = fresh_path();
	spew($script, 'use SimpleFlow qw(task parallel); my ($made, $how, @cmd) = @ARGV;'
		. ' END { eval { ($how eq q{task}) ? task(cmd => [@cmd, $made], quiet => 1) : parallel(jobs => 1, tasks => [{cmd => [@cmd, $made], quiet => 1}]) } }'
		. ' exit 9;');
	foreach my $how ('task', 'parallel') {
		foreach my $exit (0, 3) { # what the command in the END block exits with
			my $made = fresh_path();
			capture { system $^X, "-I$lib_dir", $script, $made, $how, $^X, '-e', "open my \$f, '>', \$ARGV[0]; exit $exit" };
			my $status = $?;
			ok(-e $made, "$how: a command that exits $exit ran in the END block");
			is($status >> 8, 9, "... and the script's exit code is still its own");
		}
	}
};

# --- 25. what is printed and drawn ----------------------------------------------------------
subtest 'the log cuts a long value inside "env" or a list short, as the README says (0.1962 printed all of it)' => sub {
	my $log = fresh_path();
	open my $log_fh, '>', $log or die "cannot write $log: $!";
	my ($t) = run_task(cmd => 'x', env => { PADDING => 'p' x 5000, SHORT => 'kept' }, 'output_file' => 'q' x 5000, 'dry_run' => 1, quiet => 1,
		'log_fh' => $log_fh);
	close $log_fh;
	my $text = slurp($log);
	like($text, qr/kept/, 'a short value is there');
	like($text, qr/p{4096}\Q(...skipping 904 chars...)\E/, 'a long one is cut, and says so');
	unlike($text, qr/p{4097}/, 'and is nowhere in full');
	is(length $t->{env}{PADDING}, 5000, 'the record returned has all of it');
	like($text, qr/q{4096}\Q(...skipping 904 chars...)\E/, 'the same for a file name in a list');
};
subtest 'report: a duration near the largest number still has a bar (0.1962 wrote "Inf%")' => sub {
	my ($trace, $html) = (fresh_path(), fresh_path());
	spew($trace, qq({"cmd":"a","will.do":"done","start.time":1,"duration":1e307}\n));
	is(report(trace => $trace, html => $html), 1, 'the trace is read');
	like(slurp($html), qr/margin-left:0\.00%;width:100\.00%/, 'and the bar is the whole width');
};
subtest 'report: "Flow" and "flow" are one file where case is ignored, and is refused there' => sub {
	my $in = fresh_dir();
	my ($trace, $upper, $lower) = map { File::Spec->catfile($in, $_) } 'trace', 'Flow', 'flow';
	spew($trace, qq({"cmd":"a","will.do":"done"}\n));
	my $ignores_case = (-e File::Spec->catfile($in, 'TRACE')) ? 1 : 0;
	foreach my $already ('new', 'there already') {
		eval { report(trace => $trace, html => $upper, svg => $lower) };
		if ($ignores_case) {
			like($@, qr/"html" and "svg" are the same file/, "$already: refused");
			spew($upper, '');
		} else {
			is($@, '', "$already: accepted, for the two are different files here");
			like(slurp($upper), qr/<html/, '... the page is one');
			like(slurp($lower), qr/<svg/, '... and the diagram the other');
		}
	}
};

done_testing();
