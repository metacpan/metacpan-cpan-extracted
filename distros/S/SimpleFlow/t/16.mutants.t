#!/usr/bin/env perl

#
# Tests of behavior that nothing else in the suite noticed when it was broken.
#
# On 2026-12-29 the module (0.1962) was put through mutation testing: 86 small
# faults proposed by Kimi K3.1 Pro, and 2,235 made by swapping one operator or
# constant, or deleting one statement, were each put in alone and the suite run
# on it. Most tests here are those Kimi wrote for the faults of its own that
# survived, rewritten to run anywhere and to show that the thing tested took
# place; the last group covers survivors among the others. Each was confirmed
# to pass on 0.1962 and to fail on its fault, which its comment or name states.
# simpleflow.kimi3.1pro.check.py in the repository, which does not ship, makes
# and runs the mutants.
#
# The first group calls the module's private subs, since the fault is there and
# reaching it through task() would need a full disk or a signal at the right
# moment. They are not API, and a test here may change with them.
#

use strict;
use warnings FATAL => 'all';
require 5.010;
use feature 'say';
use Test::More;
use Fcntl ();
use File::Spec;
use File::Temp 'tempdir';
use FindBin ();
use lib File::Spec->catdir($FindBin::Bin, 'lib'); # t/lib: CaptureStd, the tests' capture {}
use CaptureStd 'capture';
use NoDoubleQuote 'refuse_double_quotes'; # t/lib: what MSWin32 would garble in a list cmd
use POSIX ();
use Time::HiRes ();
use SimpleFlow qw(task parallel report);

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
	return scalar(<$fh>) // ''; # an empty file reads as undef on some perls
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

# --- 1. private subs ------------------------------------------------------------
subtest 'printing: color, the report lock, autoflush' => sub {
	{
		local $ENV{ANSI_COLORS_DISABLED} = 0;
		is(SimpleFlow::colored(['red'], 'x'), "\e[31mx\e[0m", 'ANSI_COLORS_DISABLED=0 does not disable color');
		local $ENV{ANSI_COLORS_DISABLED} = 1;
		is(SimpleFlow::colored(['red'], 'x'), 'x', 'and 1 does');
	}
	my $file = fresh_path();
	open my $out, '>', $file or die "cannot write $file: $!";
	{
		local *STDOUT = $out;
		print STDOUT 'pending';
		local $SimpleFlow::REPORT_LOCK = fresh_path();
		SimpleFlow::_report({}, undef, 1, undef);
	}
	select STDOUT; # 0.1962 left $out selected; t/15.fixes.t has the test for that
	is(slurp($file), 'pending', "a worker's STDOUT is flushed before it gives up the report lock");
	close $out;
	open my $selected, '>', File::Spec->devnull or die $!;
	open my $other, '>', File::Spec->devnull or die $!;
	my $before = select $selected;
	SimpleFlow::_flush($other);
	my $now_selected = select $other;
	my $autoflush = $|;
	select $before;
	is($autoflush, 0, "_flush leaves the handle's autoflush as it was");
	is($now_selected, $selected, 'and the selected handle selected');
};
subtest 'the trace: sizes are numbers, text is UTF-8, control characters are escaped' => sub {
	is(SimpleFlow::_json({ 'input_file.size' => { a => 7 } }, 0), '{"input_file.size":{"a":7}}', 'a size is a number');
	is(SimpleFlow::_json_string("\x{263a}"), qq{"\xe2\x98\xba"}, 'a character is written as its UTF-8 bytes');
	is(SimpleFlow::_json_string("a\nb\x01"), '"a\u000ab\u0001"', 'a newline and a control character are escaped');
};
subtest 'env_secret: each name once, and a removed variable shown as removed' => sub {
	is_deeply([SimpleFlow::_secret_names({ 'env_secret' => ['B', 'A', 'B'] })], ['A', 'B'], 'each name once');
	my $shown = SimpleFlow::_shown_args({ env => { A => undef, B => 'b' }, 'env_secret' => ['A', 'B'] });
	is($shown->{env}{B}, '(secret)', 'a value is hidden');
	is($shown->{env}{A}, undef, 'undef, which removes the variable, is not made to look like one');
};
subtest 'file names: an undef singular form, and a file named 0' => sub {
	is_deeply([SimpleFlow::_normalise_files({ 'input_file' => undef, 'input_files' => ['in'] }, 'input')], ['in'],
		'an undef "input_file" does not conflict with "input_files"');
	is_deeply([SimpleFlow::_normalise_files({ 'input_files' => ['0'] }, 'input')], ['0'], '"0" is a filename');
};
subtest 'paths: a sibling is not inside, and metadata needs a directory' => sub {
	my ($d, $d2) = map { File::Spec->catdir($dir, $_) } 'd', 'd2';
	is(SimpleFlow::_is_within(File::Spec->catfile($d, 'f'), $d), 1, 'd/f is inside d');
	is(SimpleFlow::_is_within(File::Spec->catfile($d2, 'f'), $d), 0, 'd2/f is not');
	my $file = fresh_path();
	spew($file, '');
	eval { SimpleFlow::_metadata_dir($file, 'a test') };
	like($@, qr/cannot make "\Q$file\E"/, 'a file where the directory should be is refused');
};
subtest 'stale_cmd: what makes two signatures, or two files of them, the same' => sub {
	my $of_env = sub {
		return SimpleFlow::_command_signature({ env => { FOO => shift }, 'wrapped.cmd' => '', threads => 0, executor => 'local' }, 'c', 'c');
	};
	is($of_env->('a'), $of_env->('a'), 'the same command has the same signature');
	isnt($of_env->(undef), $of_env->(''), 'removing a variable is not setting it to the empty string');
	my $of_words = sub {
		my @words = (@_, '/bin/sh', '-c', 'c');
		return SimpleFlow::_command_signature({ env => {}, 'wrapped.cmd' => "@words", threads => 0, executor => 'local' }, 'c', \@words);
	};
	isnt($of_words->('w', 'a b'), $of_words->('w', 'a', 'b'), "a wrapper's words keep their boundaries for a string cmd too");
	my ($x, $y) = (fresh_path(), fresh_path());
	is(SimpleFlow::_signature_file($x, $y), SimpleFlow::_signature_file($y, $x), 'the order of the outputs does not matter');
	isnt(SimpleFlow::_signature_file($x, $y), SimpleFlow::_signature_file($x), 'but which they are does');
};
subtest 'stale_cmd: a signature is not read through a symbolic link' => sub {
	my ($target, $link) = (fresh_path(), fresh_path());
	spew($target, "abc\n");
	plan skip_all => 'needs symbolic links and O_NOFOLLOW'
		if !eval { symlink $target, $link } || !eval { Fcntl::O_NOFOLLOW() };
	is(SimpleFlow::_read_signature($target), 'abc', 'the file itself is read');
	is(SimpleFlow::_read_signature($link), undef, 'and not through the link');
};
subtest 'conda_env: a path with backslashes is a prefix' => sub {
	my $of = sub { return SimpleFlow::_wrapped_cmd({ executor => 'local', container => '', 'conda_env' => shift, wrapper => [] }, 'c')->[3] };
	is($of->('C:\\conda\\env'), '-p', 'C:\\conda\\env is a path');
	is($of->('env'), '-n', 'env is a name');
};
subtest 'captures: an encoding is applied, blank stderr lines are skipped, a hidden file is a file' => sub {
	my $fh = File::Temp->new;
	binmode $fh;
	print {$fh} "h\0i\0\n\0";
	my $text;
	SimpleFlow::_slurp_into($fh, ['encoding(UTF-16LE)'], \$text);
	is($text, "hi\n", "the caller's encoding(UTF-16LE) layer decodes the capture");
	is_deeply([SimpleFlow::_stderr_tail({ stderr => "the error\n" . (" \n" x 6), 'stderr_file' => '' })], ['the error'],
		'six lines of spaces do not push the error out of the message');
	my $made = fresh_dir();
	is(SimpleFlow::_is_empty_dir($made), 1, 'a new directory is empty');
	spew(File::Spec->catfile($made, '.keep'), '');
	is(SimpleFlow::_is_empty_dir($made), 0, 'one that holds .keep is not');
};
subtest 'STDOUT comes back when the code being captured dies' => sub {
	my ($error, $o, $e);
	my ($out) = capture {
		eval { SimpleFlow::_capture(\$o, \$e, sub { die "boom\n" }) };
		$error = $@;
		print 'after';
	};
	like($error, qr/^boom/, 'the exception came through');
	is($out, 'after', 'and what is printed next goes where it did before');
};
SKIP: {
	skip 'MSWin32 has no alarm for "timeout", and its descriptors differ', 2 if $^O eq 'MSWin32';
	subtest 'a descriptor that was closed is closed again when the captured code dies' => sub {
		open my $saved, '<&', \*STDIN or plan skip_all => "STDIN cannot be saved here: $!";
		plan skip_all => 'STDIN is not descriptor 0 here' if fileno(STDIN) != 0;
		close STDIN;
		my ($o, $e);
		eval { SimpleFlow::_capture(\$o, \$e, sub { die "boom\n" }) };
		my $error = $@;
		my $open = POSIX::dup(0);
		if (defined $open) {
			POSIX::close($_) foreach $open, 0;
		}
		open STDIN, '<&', $saved or die "cannot restore STDIN: $!";
		like($error, qr/^boom/, 'the code ran and died');
		is($open, undef, 'descriptor 0 is closed again');
	};
	subtest "the caller's alarm survives a timed command that cannot be launched" => sub {
		local $SIG{ALRM} = sub { };
		alarm 100;
		my ($status) = SimpleFlow::_run_forked([fresh_path()], 20, 0);
		my $left = alarm 0;
		is($status, -1, 'the command was not launched');
		cmp_ok($left, '>', 50, 'and the alarm is still pending');
	};
}
subtest 'report: what a failed rename leaves behind' => sub {
	my $in = fresh_dir();
	my ($html, $svg, $taken) = map { File::Spec->catfile($in, $_) } 'r.html', 'f.svg', 'taken';
	mkdir $taken or die "cannot make $taken: $!"; # a file cannot be renamed over a directory
	eval { SimpleFlow::_write_utf8([$html, 'new', 'report'], [$taken, 'x', 'diagram']) };
	like($@, qr/cannot write the diagram/, 'the second rename failed');
	is(slurp($html), 'new', 'and the first file, already in place, stays');
	eval { SimpleFlow::_write_utf8([$taken, 'x', 'report'], [$svg, 'x', 'diagram']) };
	like($@, qr/cannot write the report/, 'the first rename failed');
	opendir my $dh, $in or die "cannot read $in: $!";
	is(join(',', sort grep { !/\A\.\.?\z/ } readdir $dh), 'r.html,taken', 'and no partial file is left');
	closedir $dh;
};
subtest 'JSON: only its own whitespace, and a depth limit on objects too' => sub {
	is_deeply(SimpleFlow::_json_decode("{} \n"), {}, 'a space and a newline may follow');
	eval { SimpleFlow::_json_decode("{} \x0B") };
	like($@, qr/unexpected text after the JSON value/, 'a vertical tab may not');
	is(ref SimpleFlow::_json_decode(('{"a":' x 512) . '0' . ('}' x 512)), 'HASH', '512 objects deep is read');
	eval { SimpleFlow::_json_decode(('{"a":' x 513) . '0' . ('}' x 513)) };
	like($@, qr/nests deeper than 512/, '513 deep is not');
};

# --- 2. task() --------------------------------------------------------------------
subtest "two spellings of one output are moved aside once, and a sibling's file as well" => sub {
	my $in = fresh_dir();
	my $code = q{mkdir $_ foreach qw(d d2); foreach (qw(out d2/f)) { open my $f, '>', $_; print $f 'partial' } exit 1};
	my ($t) = run_task(dir => $in, cmd => [$^X, '-e', $code], 'output_files' => ['out', './out', 'd2/f'],
		'output_dirs' => ['d'], die => 0, quiet => 1);
	is($t->{'will.do'}, 'FAILED', 'the step failed');
	is(slurp(File::Spec->catfile($in, 'out.failed')), 'partial', 'out.failed holds what the step wrote');
	is(slurp(File::Spec->catfile($in, 'd2', 'f.failed')), 'partial', 'd2/f, which is not inside d, was moved too');
};
SKIP: {
	skip 'MSWin32 has no write permission on a directory to remove', 1 if $^O eq 'MSWin32';
	subtest 'protect: a directory inside a directory output is protected' => sub {
		my $in = fresh_dir();
		my $made = File::Spec->catdir($in, 'out');
		my $inner = File::Spec->catdir($made, 'inner');
		my ($t) = run_task(cmd => [$^X, '-e', 'mkdir $_, 0755 foreach @ARGV', $made, $inner], 'output_dir' => $made,
			protect => 1, quiet => 1);
		is($t->{'will.do'}, 'done', 'the step ran');
		is(sprintf('%04o', (stat $inner)[2] & 0222), '0000', 'the inner directory has no write permission');
		chmod 0755, $made, $inner; # for tempdir's cleanup
	};
}
subtest "threads and %DEFAULTS leave the caller's variables alone" => sub {
	local $ENV{SIMPLEFLOW_THREADS} = 'caller';
	my ($t) = run_task(cmd => [$^X, '-e', 'print $ENV{SIMPLEFLOW_THREADS}'], threads => 2, quiet => 1);
	is($t->{stdout}, '2', 'the command was told of its threads');
	is($ENV{SIMPLEFLOW_THREADS}, 'caller', "and the caller's variable is as it was");
	local %SimpleFlow::DEFAULTS = (retries => 2);
	my $given = { cmd => 'x', 'dry_run' => 1, quiet => 1 };
	my ($dry) = run_task($given);
	is($dry->{retries}, 2, 'the default was used');
	is(join(',', sort keys %$given), 'cmd,dry_run,quiet', "and not written into the caller's hash");
};
subtest 'a dry run lists the size of a missing file as undef, and records no command' => sub {
	my $in = fresh_dir();
	my ($t) = run_task(dir => $in, cmd => 'x', 'input_file' => 'in', 'output_file' => 'out', 'dry_run' => 1, quiet => 1);
	is_deeply($t->{'input_file.size'}, { in => undef }, 'the input');
	is_deeply($t->{'output_file.size'}, { out => undef }, 'the output');
	spew(File::Spec->catfile($in, 'out'), 'x');
	my ($done) = run_task(dir => $in, cmd => 'x', 'output_file' => 'out', 'stale_cmd' => 1, 'dry_run' => 1, quiet => 1);
	is($done->{done}, 'before', 'the output is there, with no command on record');
	ok(!-e File::Spec->catdir($in, '.simpleflow'), 'and a dry run puts none there');
};
subtest 'overwrite empties stdout_file as well' => sub {
	my ($log, $made) = (fresh_path(), fresh_path());
	spew($log, 'old');
	run_task(cmd => [$^X, '-e', "print q{new}; $WRITE", $made, 'x'], 'stdout_file' => $log, 'output_file' => $made,
		overwrite => 1, quiet => 1);
	is(slurp($log), 'new', "it holds this run's output only");
};
subtest "failed.outputs holds every attempt's outputs" => sub {
	my $in = fresh_dir();
	my $code = q{my $made = -e 'state' ? 'out2' : 'out1'; foreach ('state', $made) { open my $f, '>', $_ } exit 1};
	my ($t) = run_task(dir => $in, cmd => [$^X, '-e', $code], 'output_files' => ['out1', 'out2'], retries => 1, die => 0, quiet => 1);
	is($t->{attempts}, 2, 'it ran twice');
	is_deeply($t->{'failed.outputs'}, ['out1.failed', 'out2.failed'], 'and made a different output each time');
};
subtest 'env_secret holds in the message about a missing output' => sub {
	my $log = fresh_path();
	open my $log_fh, '>', $log or die "cannot write $log: $!";
	my (undef, undef, $err) = run_task(cmd => [$^X, '-e', 'exit 0'], 'output_file' => fresh_path(), env => { TOKEN => 's3cr3t' },
		'env_secret' => ['TOKEN'], 'log_fh' => $log_fh, die => 0, quiet => 1);
	close $log_fh;
	foreach my $case (['STDERR', $err], ['the log', slurp($log)]) {
		my ($where, $text) = @$case;
		like($text, qr/this input to task:.*TOKEN.*\(secret\).*output files missing/s, "$where has the arguments, the value hidden");
		unlike($text, qr/s3cr3t/, 'and the value nowhere');
	}
};
subtest 'stale_cmd: a failed step records no command' => sub {
	my $in = fresh_dir();
	my ($bad) = run_task(dir => $in, cmd => [$^X, '-e', 'exit 3'], 'output_file' => 'out', 'stale_cmd' => 1, die => 0, quiet => 1);
	is($bad->{'will.do'}, 'FAILED', 'the step failed');
	spew(File::Spec->catfile($in, 'out'), 'by hand');
	my ($t) = run_task(dir => $in, cmd => [$^X, '-e', $WRITE, 'out', 'x'], 'output_file' => 'out', 'stale_cmd' => 1, quiet => 1);
	is($t->{done}, 'before', 'so an output made by hand since is taken as this command\'s');
};
subtest 'on_failure is called under die => 0' => sub {
	my @codes;
	run_task(cmd => [$^X, '-e', 'exit 9'], die => 0, quiet => 1, 'on_failure' => sub { push @codes, $_[0]{'exit'} });
	is_deeply(\@codes, [9], 'once, with the record');
};

# --- 3. signals -------------------------------------------------------------------
# Each handler or IGNORE is set here, never inherited, and each signal is sent
# by the command, so that it arrives while the step runs, however slow it is.
SKIP: {
	skip 'MSWin32 has no POSIX signals', 3 if $^O eq 'MSWin32';
	subtest 'a TERM goes on to the caller even when the command ignores it and succeeds' => sub {
		my $caught = 0;
		local $SIG{TERM} = sub { $caught++ };
		my ($t) = run_task(cmd => [$^X, '-e', '$SIG{TERM} = q{IGNORE}; kill TERM => getppid; print q{lived}'], quiet => 1);
		is("$t->{stdout} $t->{'will.do'}", 'lived done', 'the command succeeded');
		is($caught, 1, "and the caller's handler was called once");
	};
	subtest 'parallel: an ignored TERM does not stop later steps from starting' => sub {
		local $SIG{TERM} = 'IGNORE';
		my $code = 'kill TERM => $ARGV[0]; select undef, undef, undef, 0.2; print q{ran}';
		my @records;
		capture { @records = eval { parallel(jobs => 2, tasks => [map { { cmd => [$^X, '-e', $code, $$], quiet => 1 } } 1 .. 4]) } };
		is(join(',', map { $_->{stdout} } @records), 'ran,ran,ran,ran', 'all four ran');
	};
	subtest 'parallel: of two interrupts, the first is the one passed on' => sub {
		my @caught;
		local @SIG{'INT', 'TERM'} = (sub { push @caught, shift }) x 2;
		# 0.3 s between them; were both pending at once, perl would still call INT's handler first
		my $code = '$SIG{$_} = q{IGNORE} foreach qw(INT TERM); kill INT => $ARGV[0]; select undef, undef, undef, 0.3;'
			. ' kill TERM => $ARGV[0]; select undef, undef, undef, 0.3; print q{lived}';
		my @records;
		capture { @records = eval { parallel(jobs => 2, tasks => [{ cmd => [$^X, '-e', $code, $$], quiet => 1 }]) } };
		is($records[0]{stdout}, 'lived', 'the command sent both');
		is_deeply(\@caught, ['INT'], 'and INT alone reached the caller, once');
	};
}

# --- 4. survivors among the swapped operators and deleted statements ---------------
subtest 'the record: trimmed output and a measured duration' => sub {
	my ($t) = run_task(cmd => [$^X, '-e', 'print qq{ a b \n\t\n}; print STDERR qq{e\n\n}; select undef, undef, undef, 0.3'], quiet => 1);
	is($t->{stdout}, ' a b', 'white space is trimmed from the end of stdout, and only there');
	is($t->{stderr}, 'e', 'and of stderr');
	my ($blank) = run_task(cmd => [$^X, '-e', 'print q{ }'], quiet => 1);
	is($blank->{stdout}, '', 'and all of it when there is nothing else');
	cmp_ok($t->{duration}, '>', 0.25, 'the duration covers the 0.3 s the command slept');
};
subtest 'parallel: jobs => 1 returns the records in order' => sub {
	my @records;
	capture { @records = eval { parallel(jobs => 1, tasks => [map { { cmd => [$^X, '-e', "print $_"], quiet => 1 } } 4, 5]) } };
	is(join(',', map { $_->{stdout} } @records), '4,5', 'one record for each task');
};

done_testing();
