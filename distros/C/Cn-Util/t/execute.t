#!/usr/bin/env perl
# execute(): run a shell command, returning exit code, stdout, stderr, or all.
#
# execute() takes a shell command line, so this test has to build one, which
# the rest of the suite never does.  Each command runs this perl ($^X) with a
# double-quoted -e program, which both sh and cmd.exe read the same way: no
# single quotes (cmd.exe does not treat them as quotes), no "$" inside the
# program (sh would interpolate it), and a backslash only before a letter,
# which sh leaves alone inside double quotes.
require 5.010001;
use strict;
use warnings FATAL => 'all';
use Test::More;
use Test::Exception;
use Capture::Tiny 'capture';
use File::Spec;
use File::Temp 'tempdir';
use Cn::Util ':all';

sub perl_cmd {
	my ($program) = @_;
	return qq{"$^X" -e "$program"};
}

is( execute(perl_cmd('exit 0')), 0, 'exit code of a passing command' );
is( execute(perl_cmd('print qq{hello}'), 'stdout'), 'hello', 'stdout is captured' );
is( execute(perl_cmd('print STDERR qq{oops}'), 'stderr'), 'oops', 'stderr is captured' );
SKIP: {
	# The child writes "\r\n" through a text-mode STDOUT on Windows, and chomp
	# removes only the "\n".
	skip "a newline is \"\\r\\n\" on $^O", 1 if $^O eq 'MSWin32';
	is( execute(perl_cmd('print qq{hello\n}'), 'stdout'), 'hello', 'stdout is chomped' );
}

SKIP: {
	skip "a newline is \"\\r\\n\" on $^O", 1 if $^O eq 'MSWin32';
	# chomp uses $/, and up to 0.0242 that was the caller's: under this
	# `local $/;` the newline was left on.
	local $/;
	is( execute(perl_cmd('print qq{hello\n}'), 'stdout'), 'hello',
		'stdout is chomped whatever the caller\'s $/ is' );
}

my $all = execute(perl_cmd('print qq{out}; print STDERR qq{err}'), 'all');
is( ref $all, 'HASH', 'return => all yields a hashref' );
is( $all->{stdout}, 'out', 'all: stdout field' );
is( $all->{stderr}, 'err', 'all: stderr field' );
is( $all->{exit},   0,     'all: exit field' );

# A failing command with $die disabled returns the raw wait-status ($?),
# which for exit(1) is 256 (1 << 8).
my $code;
capture { $code = execute(perl_cmd('exit 1'), 'exit', 0) };
is( $code, 256, 'non-zero command with die disabled returns raw wait status' );

# $die defaults to 1: a failing command is fatal.
throws_ok { capture { execute(perl_cmd('exit 1')) } } qr/failed/,
	'failing command dies by default';

# Invalid $return value is rejected up front.
throws_ok { execute(perl_cmd('exit 0'), 'nonsense') }
	qr/only accepts/, 'rejects an unknown return mode';
# 0.023 matched with ^...$, so "exit\n" ran the command before dying.
throws_ok { execute(perl_cmd('exit 0'), "exit\n") }
	qr/only accepts/, 'rejects a return mode with a trailing newline';

# $die is a boolean: 0.023 compared it with == 1, so 'yes' died with
# "isn't numeric" and 2 meant "do not die".
throws_ok { capture { execute(perl_cmd('exit 1'), 'exit', 'yes') } } qr/failed/,
	'a true non-numeric $die is fatal';
throws_ok { capture { execute(perl_cmd('exit 1'), 'exit', 2) } } qr/failed/,
	'$die => 2 is fatal';

throws_ok { capture { execute(perl_cmd('exit 7'), 'all') } } qr/failed/,
	'return => all is fatal by default as well';
{
	my (undef, $said) = capture { eval { execute(perl_cmd('print qq{out}; print STDERR qq{err}; exit 7')) } };
	is( $said, "exit = 1792\nSTDOUT = out\nSTDERR = err\n", 'a fatal failure prints the status and the output' );
}
throws_ok { execute(undef) } qr/the command must be defined/, 'an undefined command dies with its own message';
SKIP: {
	skip "a newline is \"\\r\\n\" on $^O", 1 if $^O eq 'MSWin32';
	is( execute(perl_cmd('print STDERR qq{oops\n}'), 'all')->{stderr}, 'oops', 'all: stderr is chomped' );
}
{
	no warnings 'redefine';
	local *Capture::Tiny::capture = sub { die "capture failed\n" };
	throws_ok { execute(perl_cmd('exit 0'), 'exit', 0) } qr/capture failed/,
		'an error from capture propagates though $die is 0';
}
{
	eval { die "the caller's\n" };
	execute(perl_cmd('exit 0'));
	like( $@, qr/\Athe caller's/, 'execute leaves $@ alone' );
}

# --- programs of their own ---
# Runs a script that uses Cn::Util, with $file in $ARGV[0]; returns its wait
# status and what it wrote to $file.  @through is a command that runs the one
# given to it as further arguments.
sub script {
	my ($program, @through) = @_;
	my $dir    = tempdir( CLEANUP => 1 );
	my $script = File::Spec->catfile($dir, 'script.pl');
	my $file   = File::Spec->catfile($dir, 'out.txt');
	open my $fh, '>', $script;
	print $fh "use Cn::Util ':all';\nmy \$perl = qq{\"\$^X\"};\n$program";
	close $fh;
	my $status;
	capture {
		no autodie;
		$status = system @through, $^X, (map { "-I$_" } grep { !ref } @INC), $script, $file;
	};
	return ($status, -e $file ? file2string($file) : '');
}

# perl runs a command with no shell metacharacters itself.  When the program did
# not exist, the "Can't exec" warning was fatal in the child perl had forked for
# it, up to 0.0243: the child went on into this eval and ran the rest of the
# script as well, and the parent was given its exit status, 0.
{
	my ($status, $out) = script(<<'END');
my $r = eval { execute('no-such-program-cn-util --version', 'all', 0) };
open my $fh, '>>', $ARGV[0];
print $fh $r && $r->{exit} ? "failed\n" : "no status\n";
close $fh;
END
	$out =~ s/\r//g;
	is( $out, "failed\n", 'a program that does not exist is a failure, and the script goes on once' );
}
throws_ok { capture { execute('no-such-program-cn-util') } } qr/failed/, '...and is fatal by default';
SKIP: {
	skip 'cmd.exe has other builtins and statuses', 3 if $^O eq 'MSWin32';
	# ":", because some systems have a program named cd as well.
	is( eval { execute(':', 'exit', 0) }, 0, 'a shell builtin runs' );
	my $got = execute('no-such-program-cn-util', 'all', 0);
	is( $got->{exit}, 127 << 8, "a program that does not exist has the shell's status, 127" );
	like( $got->{stderr}, qr/no-such-program-cn-util/, "...and the shell's message" );
}

# A failed program that ran a command in an END block exited 0.
{
	my $local = $] < 5.014 ? 'local $?;' : '';   # see README.md
	my ($status) = script("END { $local execute(qq{\$perl -e 1}) }\nexit 3;\n");
	is( $status, 3 << 8, 'execute in an END block leaves the exit status alone' );
}

SKIP: {
	skip 'Windows has no SIGCHLD', 8 if $^O eq 'MSWin32';
	my $handled = 0;
	for my $case ([ 'ignored' => 'IGNORE' ], [ 'handled' => sub { $handled++; 1 while waitpid(-1, 1) > 0 } ]) {
		my ($how, $handler) = @$case;   # 1 in the handler is WNOHANG everywhere
		local $SIG{CHLD} = $handler;
		is( execute(perl_cmd('exit 3'), 'exit', 0), 3 << 8, "the status is the command's with SIGCHLD $how" );
	}
	ok( $handled, 'the handler is told of what it may have missed' );
	# The kernel reaps the children of a program that ignores SIGCHLD, but not
	# one that ends while execute has the signal at its default.
	local $SIG{CHLD} = 'IGNORE';
	my $pid = fork;
	if (!$pid) { select undef, undef, undef, .2; require POSIX; POSIX::_exit(0) }
	my $second = fork;
	if (!$second) { select undef, undef, undef, .2; POSIX::_exit(0) }
	my $running = fork;   # it outlasts the command, which must not wait for it; 30 s is far more than the test takes
	if (!$running) { sleep 30; POSIX::_exit(0) }
	my $start = time;
	is( execute(perl_cmd('select undef, undef, undef, .6; exit 5'), 'exit', 0), 5 << 8, 'the status is right with children of the caller about' );
	is( $?, 5 << 8, '...and is still in $? after they have been reaped' );
	is( waitpid($pid, 1), -1, 'a child that ended during execute is reaped when SIGCHLD is ignored' );
	is( waitpid($second, 1), -1, '...and so is a second' );
	cmp_ok( time - $start, '<', 20, '...without waiting for one that is still running' );
	kill 'KILL', $running;
	waitpid $running, 0;
	$? = 0;   # or it would be this test's exit status
}

# _system() by itself: what it does with a system() that returns -1.
SKIP: {
	skip 'Windows has no SIGCHLD, and its system() tries the shell itself', 5 if $^O eq 'MSWin32';
	require POSIX;
	no autodie;
	{
		# ECHILD: the command ran, and only its status is lost.  Running it again would do its work twice.
		my $count = File::Spec->catfile(tempdir( CLEANUP => 1 ), 'count.txt');
		local $ENV{CN_UTIL_COUNT} = $count;
		local $SIG{CHLD} = 'IGNORE';
		# POSIX leaves it to the system whether ignoring SIGCHLD makes the kernel
		# reap children.  The Hurd and Cygwin do not, and system() has the status
		# there (CPAN Testers reports 3a45fb48-03d6-11f2-8c61-bcd7f3233ead and
		# 3088f3c6-03d6-11f2-8c61-bcd7f3233ead).
		my $child = fork;
		if (!$child) { POSIX::_exit(0) }
		my $reaped = waitpid($child, 0) == -1;
		my ($status, $why) = Cn::Util::_system(perl_cmd('open F, q{>>}, delete @ENV{CN_UTIL_COUNT}; print F q{x}'));
		SKIP: {
			skip 'the kernel does not reap the children of a program that ignores SIGCHLD', 2 unless $reaped;
			is( $status, -1, 'the status of a command that the kernel reaped is lost' );
			is( $why, do { local $! = POSIX::ECHILD(); "$!" }, '...for that reason' );
		}
		is( file2string($count), 'x', '...and the command is not run again' );
	}
	# As if on Windows, where the shell has been tried by the time system() gives up.
	local $^O = 'MSWin32';
	throws_ok { capture { execute('no-such-program-cn-util') } }
		qr/no-such-program-cn-util\n failed to start: \S/, 'a command that could not be started is reported as such';
	local $SIG{CHLD} = 'IGNORE';
	my ($handler) = Cn::Util::_with_own_children(sub { $SIG{CHLD} });
	is( $handler, 'IGNORE', 'SIGCHLD is left alone where there is none' );
}

# With STDOUT or STDERR closed, the command's output has to be captured all the
# same, and not reach a file of the caller's that has taken the descriptor, as
# a daemon's log does.  Up to 0.0243 it was written into this one.
SKIP: {
	skip 'not tried on Windows', 2 if $^O eq 'MSWin32';
	my (undef, $out) = script(<<'END');
close STDOUT;
open my $log, '>', $ARGV[0];
require POSIX;
my @free;
for (1 .. 2) {
	execute(qq{$perl -e 1});
	my @fds = map { POSIX::dup(0) } 1 .. 8;   # not one: a descriptor left open need not be the lowest
	POSIX::close($_) for @fds;
	push @free, $fds[-1];
}
print $log eval { defined fileno STDOUT } ? 'open' : 'closed', $free[0] == $free[1] ? '' : ', and a descriptor is left open';
END
	is( $out, 'closed', 'a closed STDOUT is closed again after execute' );
	# A STDOUT that is in memory has no descriptor either, but is not closed.
	(undef, $out) = script(<<'END');
my $text = '';
close STDOUT;
open STDOUT, '>', \$text;
print 'before ';
my $got = execute(qq{$perl -e "print qq{out}"}, 'stdout');
print 'after';
open my $log, '>', $ARGV[0];
print $log "$got: $text";
END
	is( $out, 'out: before after', 'a STDOUT that is in memory is still there after execute' );
}
SKIP: {
	skip 'not tried on Windows', 14 if $^O eq 'MSWin32';
	for my $closed ('STDOUT', 'STDERR', 'STDIN', 'STDOUT STDERR', 'STDIN STDOUT', 'STDIN STDERR', 'STDIN STDOUT STDERR') {
		for my $log ('before', 'after') {   # whether the log is opened before the handles are closed, or takes a descriptor
			my $close = join '', map { "close $_;\n" } split / /, $closed;
			my $open  = "open my \$log, '>', \$ARGV[0];\n";
			my ($status, $out) = script("no warnings;\n" . ($log eq 'before' ? $open . $close : $close . $open) . <<'END');
my $r = eval { execute(qq{$perl -e "print qq{out}; print STDERR qq{err}"}, 'all') };
print $log $r ? "$r->{stdout} $r->{stderr}" : "died: $@";
END
			$status == 0 or diag("the script exited with status $status");
			is( $out, 'out err', "output is captured with $closed closed, the log opened $log" );
		}
	}
}

# What a log on fd 1 has buffered when execute is called belongs in the log.
SKIP: {
	skip 'not tried on Windows', 1 if $^O eq 'MSWin32';
	my (undef, $out) = script(<<'END');
close STDOUT;
open my $log, '>', $ARGV[0];
print $log "before\n";
execute(qq{$perl -e "print qq{out}"});
print $log "after\n";
END
	is( $out, "before\nafter\n", 'what a log on fd 1 had buffered is not lost' );
}

# The log is on fd 2 and fd 1 is free, so there is something to put back on the
# second handle only.
SKIP: {
	skip 'not tried on Windows', 1 if $^O eq 'MSWin32';
	my (undef, $out) = script(<<'END');
no warnings;
close STDERR;
open my $log, '>', $ARGV[0];
close STDOUT;
require POSIX;
my @free;
for (1 .. 2) {
	execute(qq{$perl -e 1});
	my @fds = map { POSIX::dup(0) } 1 .. 8;   # not one: a descriptor left open need not be the lowest
	POSIX::close($_) for @fds;
	push @free, $fds[-1];
}
print $log 'fd ', fileno($log), $free[0] == $free[1] ? '' : ', and a descriptor is left open';
END
	is( $out, 'fd 2', 'a log that has taken the place of STDERR is back on it after execute' );
}

# What execute does when the system refuses it something.  In programs of their
# own, because each is left with its standard handles in disorder.
SKIP: {
	skip 'not tried on Windows', 8 if $^O eq 'MSWin32';
	my $tail = <<'END';
my $r = eval { execute(qq{$perl -e 1}) };
my ($why) = $@ =~ /\A(.*?):/;
print $log defined $r ? "status $r" : $why;
END
	# POSIX::dup2 that fails the $nth time it is asked for descriptor $fd.
	my $dup2 = sub {
		my ($fd, $nth) = @_;
		return <<"END";
require POSIX;
no warnings 'redefine';
my \$real = \\&POSIX::dup2;
my \$n = 0;
*POSIX::dup2 = sub {
	if (\$_[1] == $fd && ++\$n == $nth) { \$! = POSIX::EBADF(); return undef }
	return \$real->(\@_);
};
END
	};
	my $open = "open my \$log, '>', \$ARGV[0];\n";
	for my $case (
		[ 'fd 0 cannot be replaced'     => $dup2->(0, 1) . $open, 'cannot point fd 0 at an empty pipe' ],
		[ 'fd 0 cannot be restored'     => $dup2->(0, 2) . $open, 'cannot restore fd 0' ],
		[ 'a log on fd 1 cannot be put back' => $dup2->(1, 1) . "open my \$log, '>', \$ARGV[0];\nclose STDOUT;\nopen my \$other, '>', \"\$ARGV[0].other\";\n", 'cannot restore fd 1' ],
		[ 'there is no null device'     => $open . "close STDOUT;\nrequire File::Spec;\nno warnings 'redefine';\n*File::Spec::devnull = sub { \"\$ARGV[0].no/such\" };\n", 'cannot open the null device' ],
	) {
		my ($what, $setup, $want) = @$case;
		my (undef, $out) = script($setup . $tail);
		is( $out, $want, "execute dies when $what" );
	}

	# A chroot need not have a null device.  0.0243 put the descriptors back.
	my (undef, $after) = script($open . <<'END');
require File::Spec;
require POSIX;
no warnings 'redefine';
*File::Spec::devnull = sub { "$ARGV[0].no/such" };
open my $in, '>', "$ARGV[0].in";
print $in "first\nsecond\n";
close $in;
open STDIN, '<', "$ARGV[0].in";
close STDOUT;
open my $other, '>', "$ARGV[0].other";   # on fd 1
my @last;
for (1 .. 2) {
	eval { execute(qq{$perl -e 1}) };
	my @fds = map { POSIX::dup(0) } 1 .. 8;
	POSIX::close($_) for @fds;
	push @last, $fds[-1];
}
print $other 'x';
close $other;
print $log scalar(<STDIN>), -s "$ARGV[0].other", $last[0] == $last[1] ? '' : ', and a descriptor is left open';
END
	is( $after, "first\n1", '...and leaves STDIN and a log on fd 1 as they were when there is no null device' );

	# With every descriptor in use.  The limit of 64 is a guess; a perl
	# that runs one command needs about 10.  A limit that lets 64 more be opened
	# is not enforced, as on the Hurd and Cygwin (CPAN Testers reports
	# 3a45fb48-03d6-11f2-8c61-bcd7f3233ead and 3088f3c6-03d6-11f2-8c61-bcd7f3233ead).
	# DragonFly 6.4.2 gives out a descriptor past the limit, and closing that one
	# makes none free (b897332e-03d4-11f2-a4cb-9a4f138f3ecf), so whether one is
	# free is asked of dup().  With only fd 0 free, its pipe() succeeds in the
	# same way, and execute dies at the next step instead, in Capture::Tiny.
	my $starved = $open . <<'END';
require POSIX;
execute(qq{$perl -e 1});   # so that every module is loaded
my @held;
while (@held < 64 && defined(my $fd = POSIX::dup(0))) { push @held, $fd }
if (@held == 64) { print $log 'no limit'; exit }
while (@held) {   # until one is free, as it has to be after each failure
	POSIX::close(pop @held);
	defined(my $fd = POSIX::dup(0)) or next;
	POSIX::close($fd);
	last;
}
my @left;
my $why;
for (1 .. 2) {
	eval { execute(qq{$perl -e 1}) };
	($why) = $@ =~ /\A(.*?):/;
	my $fd = POSIX::dup(0);
	push @left, defined $fd ? 1 : 0;
	POSIX::close($fd) if defined $fd;
}
{
	my $stdin = POSIX::dup(0);
	push @held, $stdin;
	while (defined(my $fd = POSIX::dup(0))) { push @held, $fd }   # DragonFly has one more
	my $reason = $^O eq 'dragonfly' ? qr/./ : qr/\A\Q$why:/;
	POSIX::close(0);             # so fd 0 is the one that is free
	$why .= ' twice' if !eval { execute(qq{$perl -e 1}); 1 } && $@ =~ $reason && !defined POSIX::dup(0);
	POSIX::dup2($stdin, 0);
}
POSIX::close($_) for @held;
print $log "$why, @left free, then ", execute(qq{$perl -e 1});
END
	# In a UTF-8 locale too, because perl 5.44 on FreeBSD opens a file to make
	# "$!" into text there.
	my $out;
	for my $locale (undef, 'C.UTF-8') {
		local $ENV{LC_ALL} = $locale if defined $locale;
		(undef, $out) = script($starved, 'sh', '-c', 'ulimit -n 64 && exec "$@"', 'sh');
		SKIP: {
			skip 'the number of descriptors cannot be limited here', 1 if $out eq '' || $out eq 'no limit';
			is( $out, "cannot make a pipe for the command's input twice, 1 1 free, then 0",
				'execute dies when too few descriptors are free, leaves none open, and works again once some are'
				. (defined $locale ? " (LC_ALL=$locale)" : '') );
		}
	}

	# An fd 0 that could not be saved cannot be put back.  It is closed, rather than left on the command's empty pipe.
	(undef, $out) = script($open . <<'END');
require POSIX;
my $dup = \&POSIX::dup;
{
	no warnings 'redefine';
	local *POSIX::dup = sub { undef };
	execute(qq{$perl -e 1});
}
print $log defined $dup->(0) ? 'open' : 'closed';
END
	is( $out, 'closed', 'an fd 0 that could not be saved is closed' );
}

# --- fd 0 during and after the command ---
# STDIN is pointed at a pipe holding three lines, and is put back on the test's
# own standard input at the end.  Three short lines fit in any pipe buffer, so
# writing them all before reading cannot block.
open my $orig_stdin, '<&', \*STDIN or die "cannot save STDIN: $!";
pipe my $r, my $w or die "pipe: $!";
print {$w} "a\nb\nc\n";
close $w;
open STDIN, '<&', $r or die "cannot point STDIN at the pipe: $!";
close $r;

is( scalar <STDIN>, "a\n", 'first line read before execute' );
is( execute(perl_cmd('print defined(<STDIN>) ? qq{data} : qq{EOF}'), 'stdout'), 'EOF',
	'the command reads end-of-file, not the caller\'s input' );
# perl read all three lines into STDIN's buffer with the first.  0.023 put the
# null device on fd 0, and the flush before system()'s fork seeks fd 0 and
# discards the buffer when the seek succeeds, so "b" and "c" were lost.
is( scalar <STDIN>, "b\n", 'input perl had buffered survives execute' );
{
	no warnings 'redefine';
	local *Capture::Tiny::capture = sub { die "capture failed\n" };
	throws_ok { execute(perl_cmd('exit 0')) } qr/capture failed/,
		'an error from capture propagates';
}
is( scalar <STDIN>, "c\n", 'STDIN is restored when capture dies' );

{
	# Kimi's: a saved fd 0 that is never put back leaves STDIN at end-of-file.
	my $file = File::Spec->catfile(tempdir( CLEANUP => 1 ), 'in.txt');
	open my $fh, '>', $file;
	print $fh "keep\n";
	close $fh;
	open STDIN, '<', $file;
	is( execute(perl_cmd('print defined(<STDIN>) ? qq{data} : qq{EOF}'), 'stdout'), 'EOF',
		'the command does not read input that perl has not read yet either' );
	is( scalar <STDIN>, "keep\n", 'input perl had not read yet is there after execute' );
	require POSIX;
	my @free;
	for (1 .. 2) {
		my @fds = map { POSIX::dup(0) } 1 .. 8;
		POSIX::close($_) for @fds;
		push @free, $fds[-1];
		execute(perl_cmd('exit 0'));
	}
	is( $free[1], $free[0], 'execute leaves no descriptor open' );
}

SKIP: {
	require POSIX;
	close STDIN;
	# A module whose file is still held open (5.10.1 keeps a required file
	# open after __END__) can sit on fd 0 once STDIN is closed.
	skip 'fd 0 is in use with STDIN closed', 2 if defined POSIX::dup(0);
	is( execute(perl_cmd('exit 0')), 0, 'runs with STDIN closed' );
	ok( !defined POSIX::dup(0), 'fd 0 is closed again afterwards' );
}
open STDIN, '<&', $orig_stdin or die "cannot restore STDIN: $!";

done_testing;
