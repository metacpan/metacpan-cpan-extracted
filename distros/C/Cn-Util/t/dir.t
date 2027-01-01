#!/usr/bin/env perl
# dir(): filtered directory listing with -X file tests, regex, recursion,
# an optional streaming callback, and a forked recursive walk (cpu => N).
require 5.010001;
use strict;
use warnings FATAL => 'all';
use Test::More;
use Test::Exception;
use File::Temp qw(tempdir);
use File::Spec;
use Cn::Util ':all';

# dir() reports paths with "/" on Windows, whichever separator it was given.
sub fwd {
	my ($path) = @_;
	$path =~ tr{\\}{/} if $^O eq 'MSWin32';
	return $path;
}

# Build an isolated tree so results don't depend on the checkout's contents.
my $root = tempdir( CLEANUP => 1 );
my %made;
for my $rel (qw(a.txt b.txt c.log sub/d.txt sub/e.log)) {
	my $abs = File::Spec->catfile($root, $rel);
	my ($vol, $dirs, undef) = File::Spec->splitpath($abs);
	mkdir File::Spec->catpath($vol, $dirs, '') unless -d File::Spec->catpath($vol, $dirs, '');
	open my $fh, '>', $abs or die "$abs: $!";
	print $fh "x\n";
	close $fh;
	$made{$rel} = 1;
}
mkdir File::Spec->catdir($root, 'emptydir');

# --- non-recursive, regex filter ---
my @txt = sort { $a cmp $b } dir(dir => $root, regex => '\.txt$');
is_deeply( [map { (File::Spec->splitpath($_))[2] } @txt],
	['a.txt', 'b.txt'], 'non-recursive .txt filter (top level only)' );

# --- default tests => 'f' excludes directories ---
my @all = dir(dir => $root, regex => '.');
ok( !(grep { /emptydir$/ } @all), 'default f-test excludes subdirectories' );
ok(  (grep { /a\.txt$/ }  @all), 'default f-test includes plain files' );

# --- tests => 'd' returns only directories ---
my @dirs = dir(dir => $root, regex => '.', tests => 'd');
ok( (grep { /emptydir$/ } @dirs), 'tests => d finds the empty directory' );
ok( (grep { /sub$/ }      @dirs), 'tests => d finds the sub directory' );
ok( !(grep { /\.txt$/ }   @dirs), 'tests => d excludes files' );

# --- recursive descent ---
my @rtxt = dir(dir => $root, regex => '\.txt$', recursive => 1);
is( scalar @rtxt, 3, 'recursive .txt finds a.txt, b.txt, sub/d.txt' );
ok( (grep { /sub.d\.txt$/ } @rtxt), 'recursion descends into sub/' );

# --- empty tests string => no file-type filtering ---
my @notest = dir(dir => $root, regex => 'emptydir', tests => '');
ok( (grep { /emptydir$/ } @notest), 'empty tests string disables filtering' );

# --- several tests: each has to pass ---
open my $empty_fh, '>', File::Spec->catfile($root, 'sub', 'empty.txt');
close $empty_fh;
is_deeply( [map { (File::Spec->splitpath($_))[2] } sort(dir(dir => File::Spec->catdir($root, 'sub'), tests => 'fs'))],
	['d.txt', 'e.log'], 'tests => fs leaves out an empty file' );
is_deeply( [map { (File::Spec->splitpath($_))[2] } dir(dir => File::Spec->catdir($root, 'sub'), tests => 'fz')],
	['empty.txt'], '...and tests => fz finds only that' );
unlink File::Spec->catfile($root, 'sub', 'empty.txt');

# --- on_match callback streams results and returns empty list ---
my @collected;
my @ret = dir(
	dir      => $root,
	regex    => '\.txt$',
	on_match => sub { push @collected, $_[0] },
);
is( scalar @ret, 0, 'on_match makes dir() return an empty list' );
is( scalar @collected, 2, 'on_match received both top-level .txt files' );

# --- "/" does not become "//" ---
# Android's SELinux policy denies opendir("/") to apps, and 0.024 failed here
# under Termux (CPAN Testers, perl 5.44.0 aarch64-android), so the check is
# skipped where the root cannot be listed.  dir() itself is the probe: a bare
# opendir here would throw rather than return false, because `use Cn::Util`
# gives this file autodie.
SKIP: {
	my @slash = eval { dir(dir => '/', tests => 'd') };
	skip 'cannot list "/" here', 2 if $@ =~ /\ACannot open directory \//;
	die $@ if $@;
	ok( !(grep { m{\A//} } @slash), 'dir => "/" yields "/x", not "//x"' );
	# "///" used to be left as it was, and joined as "////x".
	ok( !(grep { m{\A//} } dir(dir => '///', tests => 'd')), 'dir => "///" yields "/x", not "////x"' );
}

# --- cpu => N: forked recursive walk ---
# dir() walks breadth-first in the parent until a level holds cpu * 4
# directories, so the tree must be wider than that or nothing is ever forked.
# 12 top-level dirs > 2 * 4, each with a nested level so workers descend.
my $wide = tempdir( CLEANUP => 1 );
for my $i (1 .. 12) {
	mkdir "$wide/d$i";
	mkdir "$wide/d$i/inner";
	for my $f ("$wide/d$i/f$i.txt", "$wide/d$i/inner/g$i.txt", "$wide/d$i/inner/h$i.log") {
		open my $fh, '>', $f or die "$f: $!";
		close $fh;
	}
}
# A worker leaves without running the caller's END blocks.  Up to 0.024 it
# left through Parallel::ForkManager's finish(), whose exit ran the END block
# below in every worker of every cpu => N call in this file.  $parent is undef
# until this line runs, so a worker forked before it (none is) logs nothing.
my $parent  = $$;
my $end_log = File::Spec->catfile(tempdir( CLEANUP => 1 ), 'end.log');
END {
	if (defined $parent && $$ != $parent) {
		open my $fh, '>>', $end_log;
		print $fh "$$\n";
		close $fh;
	}
}

# symlink() dies where it is unimplemented and, on Windows, fails for a user
# without the privilege to create one, so the check that needs it is skipped
# there rather than failed.
my $have_symlink = eval { symlink "$wide/d1", "$wide/link_to_d1" };

for my $case (
	[ 'default tests'   => () ],
	[ 'tests => d'      => (tests => 'd') ],
	[ 'regex .txt'      => (regex => '\.txt$') ],
	[ 'no tests'        => (tests => '') ],
) {
	my ($name, @opt) = @$case;
	my @serial   = sort(dir(dir => $wide, recursive => 1, @opt));
	my @parallel = sort(dir(dir => $wide, recursive => 1, cpu => 2, @opt));
	is_deeply( \@parallel, \@serial, "cpu => 2 matches serial ($name)" );
}
is( scalar(dir(dir => $wide, recursive => 1, cpu => 2, regex => '\.txt$')), 24,
	'cpu => 2 finds every .txt at both depths' );

# On Windows, tempdir() joins with "\", and File::Find turns that into "/" in
# what it reports.  The serial walk then failed to recognise its own root and
# listed it, so 'tests => d' and 'no tests' above differed from the parallel
# walk -- whose top level was joined onto the "\" path -- on Strawberry Perl
# 5.42.  Elsewhere these pass either way.
{
	my @d = (dir(dir => $wide, recursive => 1, tests => 'd'),
	         dir(dir => $wide, recursive => 1, tests => 'd', cpu => 2));
	ok( !(grep { $_ eq fwd($wide) || $_ eq $wide } @d), 'a recursive walk does not report its root' );
	ok( !(grep { m{\\} } @d), 'a recursive walk reports no "\\" separator' )
		if $^O eq 'MSWin32';
}
SKIP: {
	skip 'drive roots are a Windows matter', 2 unless $^O eq 'MSWin32';
	my ($vol) = File::Spec->splitpath($wide);
	my @top = dir(dir => "$vol\\", tests => 'd');
	ok( scalar(@top) && !(grep { index($_, "$vol/") != 0 || m{\A\Q$vol\E//} } @top),
		qq{dir => "$vol\\" lists the root of $vol as "$vol/x"} );
	is_deeply( [sort @top], [sort(dir(dir => "$vol/", tests => 'd'))],
		qq{dir => "$vol\\" and dir => "$vol/" agree} );
}
SKIP: {
	skip 'symlink() is not available here', 1 unless $have_symlink;
	ok( !(grep { m{link_to_d1/} } dir(dir => $wide, recursive => 1, cpu => 2, tests => '')),
		'cpu => 2 does not descend through a symlinked directory' );
}

# A dir that is itself a symlink to a directory is listed through the link in
# every mode.  The serial recursive walk used to find nothing, because
# File::Find took the link for a file, while the other two followed it.  In
# 0.022 it still found nothing on Windows (Strawberry Perl 5.42), where the
# trailing slash that fixed it elsewhere does not make lstat follow a link.
{
	my $links = tempdir( CLEANUP => 1 );
	my $link  = File::Spec->catdir($links, 'wide');
	SKIP: {
		skip 'symlink() is not available here', 5 unless eval { symlink $wide, $link };
		is( scalar(dir(dir => $link, regex => '^d\d+\z', tests => 'd')), 12,
			'non-recursive dir lists through a symlinked root' );
		my @serial   = sort(dir(dir => $link, recursive => 1));
		my @parallel = sort(dir(dir => $link, recursive => 1, cpu => 2));
		is( scalar @serial, 36, 'serial recursive dir walks a symlinked root' );
		is_deeply( \@parallel, \@serial, 'cpu => 2 matches serial under a symlinked root' );
		ok( !(grep { index($_, fwd($link) . '/') != 0 } @serial), 'paths are reported under the link, not its target' );
		is( scalar(dir(dir => "$link/", recursive => 1)), 36, 'a trailing slash on the link makes no difference' );
	}
}

SKIP: {
	# On Windows a worker is a thread of this process and still leaves
	# through finish(); see _dir_parallel.
	skip 'a worker on Windows runs END blocks', 1 if $^O eq 'MSWin32';
	ok( !-e $end_log, 'no worker of a cpu => N walk ran the caller\'s END block' );
}

# A subdirectory that cannot be read is fatal in every mode, with the same
# message.  The serial walk used to die only because File::Find's warning was
# made fatal by the module's FATAL warnings, as "Can't opendir(...)".  13
# top-level directories are more than cpu => 2 needs before it forks, so the
# locked one is read in a worker.
{
	my $lroot = tempdir( CLEANUP => 1 );
	mkdir File::Spec->catdir($lroot, "open$_") for 1 .. 12;
	my $locked = File::Spec->catdir($lroot, 'locked');
	mkdir $locked;
	chmod 0, $locked;
	# In an eval: this file has autodie, from `use Cn::Util`.
	my $denied = !eval { opendir(my $probe, $locked); closedir $probe; 1 };
	SKIP: {
		skip 'chmod 0 does not stop this user reading a directory', 2 unless $denied;
		for my $cpu (1, 2) {
			throws_ok { dir(dir => $lroot, recursive => 1, cpu => $cpu) }
				qr/\ACannot open directory \Q$locked\E: /, "an unreadable subdirectory is fatal (cpu => $cpu)";
		}
	}
	chmod 0755, $locked;   # or File::Temp cannot remove it
}

# on_match runs in the parent, so a closure over a lexical still works.
my %seen;
my @none = dir(dir => $wide, recursive => 1, cpu => 3, on_match => sub { $seen{$_[0]}++ });
is( scalar @none, 0, 'cpu => 3 with on_match returns an empty list' );
is( scalar(keys %seen), 36, 'cpu => 3 on_match saw every file in the parent' );
ok( !(grep { $_ != 1 } values %seen), 'cpu => 3 on_match saw each file once' );

{
	# Relative root: "." is stripped from results exactly as in the serial walk.
	my $old = File::Spec->rel2abs('.');
	chdir $wide or die "chdir $wide: $!";
	my @s = sort(dir(recursive => 1));
	my @p = sort(dir(recursive => 1, cpu => 2));
	chdir $old or die "chdir $old: $!";
	is_deeply( \@p, \@s, 'cpu => 2 with dir => "." matches serial' );
	ok( !(grep { m{\A\./} } @p), 'cpu => 2 with dir => "." has no leading ./' );
}

throws_ok { dir(dir => $root, recursive => 1, cpu => 0) }
	qr/cpu must be a positive integer/, 'rejects cpu => 0';
throws_ok { dir(dir => $root, recursive => 1, cpu => 'two') }
	qr/cpu must be a positive integer/, 'rejects non-numeric cpu';

# --- error handling ---
throws_ok { dir(dir => $root, bogus => 1) }
	qr/Unrecognized arguments/, 'rejects unknown named args';
throws_ok { dir(dir => $root, tests => 'Z') }
	qr/Unrecognized characters in tests/, 'rejects invalid test chars';
throws_ok { dir(dir => $root, regex => '(') }
	qr/Invalid regex/, 'rejects an uncompilable regex';
throws_ok { dir(dir => $root, tests => undef) }
	qr/tests must be defined/, 'rejects tests => undef with its own message';
{
	my $n = 0;
	dir(dir => $root, regex => 'txt', on_match => bless(sub { $n++ }, 'Local::Callback'));
	is( $n, 2, 'an on_match that is a blessed code reference is called' );
}
throws_ok { dir(dir => $root, on_match => 1) }
	qr/on_match must be a code reference/, 'rejects an on_match that is not code';
# The alternation is historical: Util.pm, which this module was before it was
# Cn::Util, used to `use autodie`, which intercepted opendir and threw "Can't
# opendir(...)" before the module's own `or die "Cannot open directory"` could
# run. autodie is gone now (it cost ~15 ms of startup and is a compile-time
# pragma, so it could not be made lazy), so this always takes the second
# branch -- but matching either keeps the test honest about what it actually
# cares about: that dir() dies.
throws_ok { dir(dir => File::Spec->catdir($root, 'no', 'such', 'dir'), regex => '.') }
	qr/(opendir|Cannot open directory)/, 'dies on a missing directory';
# A dir that is a file dies recursively too.  0.024's serial walk, through
# File::Find, returned the file itself.
for my $cpu (1, 2) {
	throws_ok { dir(dir => File::Spec->catfile($root, 'a.txt'), recursive => 1, cpu => $cpu) }
		qr/\ACannot open directory /, "a dir that is a file is fatal recursively (cpu => $cpu)";
}

# --- 0.0244 ---
# on_match is given a copy.  Up to 0.0243 it was given the walk's own variable,
# so a callback that shortened its argument in place kept the walk out of the
# directories so renamed.
for my $cpu (1, 2) {
	my @got;
	my @want = map { substr $_, 1 + length $wide } dir(dir => $wide, recursive => 1, tests => '', cpu => $cpu);
	dir(dir => $wide, recursive => 1, tests => '', cpu => $cpu,
		on_match => sub { $_[0] = substr $_[0], 1 + length $wide; push @got, $_[0] });
	is_deeply( [sort @got], [sort @want], "an on_match that changes its argument does not disturb the walk (cpu => $cpu)" );
}

# -l needs lstat and the other tests need stat, whatever order they are given in.
SKIP: {
	my $links = tempdir( CLEANUP => 1 );
	open my $fh, '>', "$links/file";
	close $fh;
	mkdir "$links/sub";
	skip 'symlink() is not available here', 3 unless eval { symlink "$links/file", "$links/to_file" };
	symlink "$links/sub", "$links/to_sub";
	is_deeply( [dir(dir => $links, tests => $_)], [fwd("$links/to_file")], "tests => $_ finds a link to a file" ) for 'lf', 'fl';
	is_deeply( [dir(dir => $links, tests => 'ld')], [fwd("$links/to_sub")], 'tests => ld finds a link to a directory' );
}

{
	my $old = File::Spec->rel2abs('.');
	chdir $root;
	my @got = sort(dir(dir => './', regex => 'txt'));
	chdir $old;
	is_deeply( \@got, ['a.txt', 'b.txt'], 'dir => "./" is the same as "."' );
}

# An empty pattern matches everything.  Perl 5.10.1 takes it to mean the last
# pattern that matched, so there it listed nothing.
is_deeply( [sort(dir(dir => $wide, recursive => 1, regex => ''))], [sort(dir(dir => $wide, recursive => 1))],
	q{regex => '' matches every name} );
is_deeply( [sort(dir(dir => $wide, recursive => 1, regex => qr//))], [sort(dir(dir => $wide, recursive => 1))],
	'...and so does qr//' );

is_deeply( [dir(dir => $wide, cpu => 2)], [], 'cpu does not make a listing recursive' );

# The caller's $@ and $? are left alone.
{
	eval { die "the caller's\n" };
	$? = 7 << 8;
	my @found = dir(dir => $wide, recursive => 1, cpu => 2);
	like( $@, qr/\Athe caller's/, 'dir leaves $@ alone' );
	is( $?, 7 << 8, '...and $?' );
	$? = 0;   # or it would be this test's exit status
}

SKIP: {
	skip 'a newline is not allowed in a Windows file name', 3 if $^O eq 'MSWin32';
	my $odd = tempdir( CLEANUP => 1 );
	open my $fh, '>', "$odd/.\n" or die "$odd: $!";
	close $fh;
	is_deeply( [dir(dir => $odd, regex => '(?s:.)')], ["$odd/.\n"], 'a file named "." and a newline is not taken for "."' );
	skip 'symlink() is not available here', 2 unless eval { symlink 'nowhere', "$odd/gone\n" };
	# perl warns when stat fails on such a name, and the warning was fatal.
	is_deeply( [eval { dir(dir => $odd, regex => 'gone') }], [], 'a dangling link whose name ends in a newline is passed over' );
	is( $@, '', '...without dying' );
}

# "C:" is the current directory of drive C, so its a.txt is C:a.txt.  Up to
# 0.0243 it was reported as C:/a.txt, a file in the root.  This makes dir()
# believe it is on Windows, with a directory of that name to read.
SKIP: {
	skip 'needs a directory that can be named "C:"', 2 if $^O =~ /\A(?:MSWin32|cygwin|msys|dos|os2)\z/;
	my $old = File::Spec->rel2abs('.');
	my $tmp = tempdir( CLEANUP => 1 );
	chdir $tmp;
	mkdir 'C:';
	open my $fh, '>', 'C:/a.txt';
	close $fh;
	my ($bare, $root_of) = do { local $^O = 'MSWin32'; map { dir(dir => $_, tests => '') } 'C:', 'C:\\' };
	chdir $old;
	is( $bare, 'C:a.txt', 'the entries of "C:" are drive-relative on Windows' );
	is( $root_of, 'C:/a.txt', '...and those of "C:\\" are in the root' );
}

# What follows forks, signals or waits for workers, which are threads on
# Windows.
SKIP: {
	skip 'a worker on Windows is a thread', 19 if $^O eq 'MSWin32';
	my $all = 36;   # files under $wide

	# Up to 0.0243 the first two hung.  The alarm turns a hang into a failure;
	# 60 s is a guess, against the 0.1 s they take.
	local $SIG{ALRM} = sub { die "hung\n" };
	for my $case ([ 'ignored' => 'IGNORE' ], [ 'handled by a reaper' => sub { 1 while waitpid(-1, 1) > 0 } ]) {
		my ($how, $handler) = @$case;   # 1 in the reaper is WNOHANG everywhere
		local $SIG{CHLD} = $handler;
		alarm 60;
		is( eval { scalar(my @x = dir(dir => $wide, recursive => 1, cpu => 2)) }, $all, "cpu => 2 works with SIGCHLD $how" );
		alarm 0;
		is( $SIG{CHLD}, $handler, '...and puts the handler back' );
	}

	# It also reaped every child the caller had.
	{
		my $pid = fork;
		if (!$pid) { require POSIX; POSIX::_exit(7) }
		select undef, undef, undef, .1;   # long enough to have ended, though the test holds either way
		my @x = dir(dir => $wide, recursive => 1, cpu => 2);
		is( waitpid($pid, 0), $pid, 'a child of the caller\'s own is left for the caller to wait for' );
		is( $? >> 8, 7, '...with its exit status' );
		$? = 0;
	}

	# An on_match that dies left the workers running.
	ok( !eval { dir(dir => $wide, recursive => 1, cpu => 2, on_match => sub { die "stop\n" }); 1 }, 'an on_match that dies ends the listing' );
	like( $@, qr/\Astop/, '...with its own error' );
	is( waitpid(-1, 1), -1, '...and leaves no worker behind' );

	# A failed program that listed files in an END block exited 0.
	{
		my $script = File::Spec->catfile(tempdir( CLEANUP => 1 ), 'end.pl');
		open my $fh, '>', $script;
		print $fh "use Cn::Util ':all';\nEND { my \@x = dir(dir => \$ARGV[0], recursive => 1, cpu => 2) }\nexit 3;\n";
		close $fh;
		my $status = do { no autodie; system $^X, (map { "-I$_" } grep { !ref } @INC), $script, $wide };
		is( $status, 3 << 8, 'dir in an END block leaves the exit status alone' );
	}

	# As if on Windows, where a worker leaves through finish(), and so runs END
	# blocks, and is left to end by itself when on_match dies.  The workers are
	# processes all the same, so this shows only that the listing comes out right.
	{
		my $tmp    = tempdir( CLEANUP => 1 );
		my $script = File::Spec->catfile($tmp, 'win.pl');
		open my $fh, '>', $script;
		print $fh <<'END';
use Cn::Util ':all';
use Capture::Tiny; use File::Temp; use Parallel::ForkManager; use POSIX; use Storable;
my ($wide, $file) = @ARGV;
my $parent = $$;
END { if ($$ != $parent) { open my $fh, '>>', "$file.end"; print $fh "$$\n" } }
$^O = 'MSWin32';
my @x = dir(dir => $wide, recursive => 1, cpu => 2);
my $died = !eval { dir(dir => $wide, recursive => 1, cpu => 2, on_match => sub { die "stop\n" }); 1 };
open my $fh, '>', $file;
print $fh scalar(@x), ' ', $died ? $@ =~ /\A(\w+)/ : 'lived', ' ', waitpid(-1, 1);
END
		close $fh;
		{ no autodie; system $^X, (map { "-I$_" } grep { !ref } @INC), $script, $wide, "$tmp/out" }
		is( file2string("$tmp/out"), "$all stop -1", 'a listing whose workers leave through finish() is complete, and leaves none behind' );
		ok( -s "$tmp/out.end", '...and those workers run END blocks' );
	}

	# A tree with no level wide enough to share out is walked without workers.
	{
		no warnings qw(once redefine);
		local *Parallel::ForkManager::start = sub { die "forked\n" };
		is_deeply( [sort(eval { dir(dir => $root, recursive => 1, cpu => 2) })], [sort(dir(dir => $root, recursive => 1))],
			'cpu => 2 walks a small tree without forking' );
	}

	# The faults below are Kimi K3.1 Pro's (cnutil.kimi3.1pro.check.py mutants,
	# 2026-12-29); the suite of 0.0243 did not notice them.
	require Storable;
	no warnings 'redefine';
	# Called once before a reference to it is taken: an old Storable loads it by
	# AUTOLOAD, which looks it up by name, and would find the replacements below.
	Storable::store([], File::Spec->catfile($root, 'stored'));
	unlink File::Spec->catfile($root, 'stored');
	my $store = \&Storable::store;
	{
		local *Storable::store = sub { die "disk full\n" };
		ok( !eval { dir(dir => $wide, recursive => 1, cpu => 2); 1 }, 'a worker that cannot store its results is fatal' );
		like( $@, qr/worker \d+ died \(exit 1, signal 0\)/, '...and says so with its exit status' );
	}
	{
		# The first worker to finish hands in its results, and on_match dies of
		# them.  The other would sleep for 30 s, a guess that is long against
		# the 0.1 s the listing takes, and must be stopped rather than awaited.
		my $first = File::Spec->catdir(tempdir( CLEANUP => 1 ), 'first');
		local *Storable::store = sub {
			sleep 30 unless eval { mkdir $first };   # autodie's, which throws; only one process can make it
			$store->(@_);
		};
		my $start = time;
		alarm 60;   # as above
		ok( !eval { dir(dir => $wide, recursive => 1, cpu => 2, on_match => sub { die "stop\n" }); 1 }, 'on_match dies while a worker is busy' );
		alarm 0;
		cmp_ok( time - $start, '<', 20, '...and the worker is not waited for' );
	}
	{
		local *Storable::store = sub { 1 };
		ok( !eval { dir(dir => $wide, recursive => 1, cpu => 2); 1 }, 'a worker that leaves no results is fatal' );
	}
	{
		local *Storable::store = sub { my $r = $store->(@_); kill 'KILL', $$; $r };
		ok( !eval { dir(dir => $wide, recursive => 1, cpu => 2); 1 }, 'a worker that is killed is fatal, though it left results' );
	}
}
# waitpid can say -1 of a worker that is still running: see _dir_parallel for
# the Windows perls that do.  Parallel::ForkManager then forgets the worker, and
# up to 0.0245 its files were missing from the listing (CPAN Testers report
# cfaf7ea8-049d-11f2-9682-ef9945280ec0, 22 files of 24).  Here waitpid says it of
# every worker, falsely the first time and then truly, as if something else had
# waited for the worker.  In a program of its own, because waitpid has to be
# replaced before Parallel::ForkManager is compiled.
for my $case ([ 'running' => qr/\A36 lived\z/, 'the files of a worker that waitpid loses sight of are listed' ],
	[ 'gone' => qr/\A0 dir: worker -?\d+ vanished/, 'a worker whose exit status is lost is fatal' ]) {
	my ($how, $want, $name) = @$case;
	my $tmp    = tempdir( CLEANUP => 1 );
	my $script = File::Spec->catfile($tmp, 'lost.pl');
	my $out    = File::Spec->catfile($tmp, 'out');
	open my $fh, '>', $script;
	print $fh <<'END';
my ($how, %asked);
BEGIN {
	$how = $ARGV[0];
	*CORE::GLOBAL::waitpid = sub ($$) {
		my ($pid, $flags) = @_;
		if ($flags && !$asked{$pid}++) {   # $flags is WNOHANG or 0
			CORE::waitpid($pid, 0) if $how eq 'gone';
			return -1;
		}
		return CORE::waitpid($pid, $flags);
	};
}
use Cn::Util ':all';
$SIG{__WARN__} = sub { };   # Parallel::ForkManager's "child process '...' disappeared"
my @x = eval { dir(dir => $ARGV[1], recursive => 1, cpu => 2) };
my $error = $@ || 'lived';
open my $fh, '>', $ARGV[2];
print $fh scalar(@x), " $error";
close $fh;
END
	close $fh;
	{ no autodie; system $^X, (map { "-I$_" } grep { !ref } @INC), $script, $how, $wide, $out }
	like( -e $out ? file2string($out) : 'no output', $want, $name );
}

{
	# Last in the file, because newdir stays replaced.  With `local` on the glob,
	# the workers, which on Windows are clones of this interpreter, died of "Free
	# to wrong pool" as they exited (CPAN Testers reports
	# 244b2fb6-03d6-11f2-8c61-bcd7f3233ead and 27396b16-03d6-11f2-8c61-bcd7f3233ead).
	# That `local` is the cause is inferred: the other listings with cpu => 2 that
	# Windows runs here have no localized glob around them, and passed.
	my ($newdir, $tmp) = \&File::Temp::newdir;
	no warnings 'redefine';
	*File::Temp::newdir = sub { my $d = $newdir->(@_); $tmp = "$d"; $d };
	my @x = dir(dir => $wide, recursive => 1, cpu => 2);
	ok( defined $tmp && !-d $tmp, 'the directory the workers wrote to is removed' );
}

done_testing;
