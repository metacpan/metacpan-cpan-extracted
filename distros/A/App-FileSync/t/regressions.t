#!/usr/bin/env perl

# One subtest per bug fixed in the 0.001.1 review.  Each states the old
# behaviour, so a failure here says which regression came back.

use strict;
use warnings;

use Cwd ();
use Digest::SHA ();
use Errno ();
use File::Basename ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use Test::Most;
use Test::Permissions qw(:revoke :guard);
use Log::Abstraction;

use lib 't/lib';
use TestSync;
use SyncTrace ();
use App::FileSync::Admin;
use App::FileSync::Args;
use App::FileSync::CLI;
use App::FileSync::Client;
use App::FileSync::Config;
use App::FileSync::Delta;
use App::FileSync::I18N qw(strip_location);
use App::FileSync::IO;
use App::FileSync::Ignore;
use App::FileSync::Merge;
use App::FileSync::Process;
use App::FileSync::Protocol;
use App::FileSync::Scan;
use App::FileSync::Server;
use App::FileSync::Settings;
use App::FileSync::Snapshot;
use App::FileSync::Store;
use App::FileSync::Transport::Local;
use App::FileSync::Transport::SSH;
use App::FileSync::Trash;
use App::FileSync::Verify;

my $T0 = 1_700_000_000;

# --- helpers ----------------------------------------------------------------

# Open a raw session as the env's client, send the client tree's manifest and
# ask for a plan.  Returns { transport, conn, plan => { path => action } }.
# The server's stderr goes to a temporary file: these sessions end abruptly
# on purpose and its "connection closed" diagnostics are expected, but when a
# call finds the server gone, call() shows what it said.
sub session {
	my ($env, %opt) = @_;

	my $log = File::Spec->catfile(tempdir(CLEANUP => 1), 'server.err');
	open my $saved, '>&', \*STDERR or die "dup stderr: $!";
	open STDERR, '>', $log or die "stderr to $log: $!";
	my $transport = App::FileSync::Transport::Local->new(root => $env->{server}, repo => 'docs', client => 'test-1');
	open STDERR, '>&', $saved or die "restore stderr: $!";

	my $conn = App::FileSync::Protocol->new(in => $transport->reader(), out => $transport->writer());
	$conn->send({
		cmd => 'hello', proto => 2, client => 'test-1', host => 'test', os => $^O,
		role => 'client', repo => 'docs', case_insensitive => 0, now => time,
	});
	my $hello = $conn->recv();
	die 'session refused' unless $hello->{ok};
	return { transport => $transport, conn => $conn, log => $log, hello => $hello } if ($opt{upto} // '') eq 'hello';

	# Scan with the server's own ignore list, as the real client does.
	my $ignore = App::FileSync::Ignore->new(patterns => $hello->{policy}{ignore});
	my $manifest = App::FileSync::Scan::scan(root => $env->{client}, ignore => $ignore)->{manifest};
	$conn->send({ cmd => 'manifest', part => 0, of => 1, entries => [ map { { p => $_, %{ $manifest->{$_} } } } sort keys %{$manifest} ] });
	die 'manifest refused' unless $conn->recv()->{ok};

	$conn->send({ cmd => 'plan' });
	my $plan = $conn->recv();
	die 'no plan' unless $plan->{ok};

	return { transport => $transport, conn => $conn, log => $log, plan => { map { $_->{p} => $_ } @{ $plan->{actions} } } };
}

# Send one message (with optional data) and return the reply.  If the
# connection fails, the server's stderr is shown before the error is rethrown.
sub call {
	my ($session, $message, $bytes) = @_;

	my $reply = eval {
		defined $bytes ? $session->{conn}->send_data($message, $bytes) : $session->{conn}->send($message);
		$session->{conn}->recv();
	};
	return $reply if $reply;

	my $error = $@;
	if (open my $fh, '<', $session->{log}) {
		local $/;
		my $said = <$fh>;
		diag("the server's stderr:\n$said") if defined $said && length $said;
	}
	die $error;
}

sub sha256_hex {
	my ($bytes) = @_;
	return Digest::SHA::sha256_hex($bytes);
}

# An env whose a.txt was synced, then changed on both sides: the client's
# copy is newer, so the plan is a conflict the client wins.
sub conflict_env {
	my $env = TestSync->new_env();
	$env->write_file('client', 'a.txt', "v0\n", $T0);
	$env->sync();
	$env->write_file('server', 'a.txt', "server\n", $T0 + 10);
	$env->write_file('client', 'a.txt', "client\n", $T0 + 20);
	return $env;
}

# --- Ignore -----------------------------------------------------------------

subtest 'Ignore: the caller\'s pattern list is not modified' => sub {
	# Old: new() stripped the "!" in place, so the next Ignore built from the
	# same list ignored keep.tmp - and a later sync deleted it remotely.
	my @patterns = ('*.tmp', '!keep.tmp');
	App::FileSync::Ignore->new(patterns => \@patterns);
	is_deeply(\@patterns, [ '*.tmp', '!keep.tmp' ], 'list unchanged');
	ok(!App::FileSync::Ignore->new(patterns => \@patterns)->match('keep.tmp'), 'a second object still re-includes');
};

subtest 'Ignore: anchors and trailing slashes' => sub {
	my $ignore = App::FileSync::Ignore->new(patterns => [ '/top', 'build/' ]);
	ok($ignore->match('top'), '/top matches at the root');
	ok(!$ignore->match('sub/top'), '/top does not match deeper (old: it matched anywhere)');
	ok($ignore->match('build'), 'build/ matches build');
	ok($ignore->match('src/build'), 'build/ matches at any depth');
	ok($ignore->match('src/build/x.o'), 'and everything inside it');
};

# --- Trash ------------------------------------------------------------------

subtest 'Trash: same-day versions sort numerically, past .99' => sub {
	my $root = tempdir(CLEANUP => 1);
	my $src = tempdir(CLEANUP => 1);
	my @made;
	for my $n (0 .. 101) {
		my $file = File::Spec->catfile($src, 'a.txt');
		open my $fh, '>', $file or die $!;
		print {$fh} "version $n\n";
		close $fh;
		push @made, App::FileSync::Trash::move_to_trash(src => $file, rel => 'a.txt', root => $root, epoch => $T0);
	}
	like($made[-1], qr/a\.txt\.101\z/, 'the 102nd copy is .101 (old: capped at .99)');

	my $versions = App::FileSync::Trash::versions(root => $root, rel => 'a.txt');
	is(scalar @{$versions}, 102, 'every version is listed');
	like($versions->[0], qr/\.101\z/, 'newest first');
	my ($nine) = grep { $versions->[$_] =~ /\.9\z/ } 0 .. $#{$versions};
	my ($ten)  = grep { $versions->[$_] =~ /\.10\z/ } 0 .. $#{$versions};
	ok($ten < $nine, '.10 is newer than .9 (old: string order)');
	unlike($versions->[-1], qr/\.\d+\z/, 'the unsuffixed original is oldest');
};

subtest 'Trash: a directory moves to a trash on another filesystem' => sub {
	# Old: a directory was only ever renamed, so a repo on one disk with its
	# trash on another failed every sync that deleted a directory with
	# "Cannot move ... Invalid cross-device link".  The rename is replaced
	# with one that fails as it does across filesystems.
	my $root = tempdir(CLEANUP => 1);
	my $tree = tempdir(CLEANUP => 1);
	my $put = sub {
		my ($rel, $content, $mtime) = @_;
		my $path = File::Spec->catfile($tree, split m{/}, $rel);
		make_path(File::Basename::dirname($path));
		open my $fh, '>', $path or die $!;
		print {$fh} $content;
		close $fh;
		utime $mtime, $mtime, $path;
	};
	$put->('White/a.txt', "a\n", $T0);
	$put->('White/sub/b.txt', "b\n", $T0 + 60);
	make_path(File::Spec->catdir($tree, 'White', 'empty'));
	my $has_links = eval { symlink 'a.txt', File::Spec->catfile($tree, 'White', 'link') };
	utime $T0 + 120, $T0 + 120, File::Spec->catdir($tree, 'White', 'sub');

	my $src = File::Spec->catdir($tree, 'White');
	no warnings 'redefine';
	local *App::FileSync::Trash::_rename_dir = sub { $! = Errno::EXDEV(); return 0 };
	my $where = App::FileSync::Trash::move_to_trash(src => $src, rel => 'Thanet/White', root => $root, epoch => $T0);

	ok(!-e $src, 'the directory has left the tree (old: Invalid cross-device link)');
	is(do { open my $fh, "<", File::Spec->catfile($where, 'sub', 'b.txt') or die $!; local $/; <$fh> }, "b\n", 'nested files are copied');
	is((stat File::Spec->catfile($where, 'sub', 'b.txt'))[9], $T0 + 60, 'with their mtimes');
	is((stat File::Spec->catdir($where, 'sub'))[9], $T0 + 120, 'directories keep their mtimes');
	ok(-d File::Spec->catdir($where, 'empty'), 'an empty subdirectory comes too');
	SKIP: {
		skip 'symlinks are not available here', 1 unless $has_links;
		is(readlink(File::Spec->catfile($where, 'link')), 'a.txt', 'a symlink is copied as a link');
	}

	# A copy that fails part-way is undone, and the original stays.
	make_path(File::Spec->catdir($tree, 'Bad', 'sub'));
	$put->('Bad/a.txt', "a\n", $T0);
	my $fifo = File::Spec->catfile($tree, 'Bad', 'sub', 'fifo');
	SKIP: {
		skip 'no FIFOs here', 3 unless eval { require POSIX; POSIX::mkfifo($fifo, oct 600) };
		my $bad = File::Spec->catdir($tree, 'Bad');
		throws_ok { App::FileSync::Trash::move_to_trash(src => $bad, rel => 'Bad', root => $root, epoch => $T0) }
			qr/\ACannot move \Q$bad\E to .*not a regular file/, 'an uncopyable entry is trash.move';
		ok(-f File::Spec->catfile($bad, 'a.txt'), 'the original is left alone');
		my $day = App::FileSync::Trash::versions(root => $root, rel => 'Bad');
		is_deeply($day, [], 'and no partial copy is left in the trash');
	}

	# Any other rename failure is still reported as it was.
	local *App::FileSync::Trash::_rename_dir = sub { $! = Errno::EACCES(); return 0 };
	make_path(File::Spec->catdir($tree, 'Denied'));
	my $denied = File::Spec->catdir($tree, 'Denied');
	throws_ok { App::FileSync::Trash::move_to_trash(src => $denied, rel => 'Denied', root => $root, epoch => $T0) }
		qr/\ACannot move \Q$denied\E to .*\Q${\ do { local $! = Errno::EACCES(); "$!" } }\E/, 'EACCES is not retried as a copy';
	ok(-d $denied, 'and the directory stays');
};

# --- Server: a hostile client talking the protocol directly ----------------

subtest 'Server: conflict copy is kept even without conflict_name' => sub {
	my $env = conflict_env();
	my $s = session($env);
	my $action = $s->{plan}{'a.txt'};
	is($action->{a}, 'conflict', 'a.txt is a conflict');
	is($action->{winner}, 'client', 'the client wins');

	# Old: the server only preserved the master's copy when the client named
	# it, so a client that left the field out silently destroyed it.
	my $content = "client\n";
	my $reply = call($s, { cmd => 'put', p => 'a.txt', s => length $content, h => sha256_hex($content), m => $T0 + 20, mode => 0644 });
	ok($reply->{ok}, 'put accepted');
	is($env->read_file('server', $action->{loser_name}), "server\n", 'the master copy is preserved under the planned name');
	$s->{transport}->close();
};

subtest 'Server: a conflict_name other than the planned one is refused' => sub {
	my $env = conflict_env();
	my $s = session($env);
	my $content = "client\n";
	my $reply = call($s, {
		cmd => 'put', p => 'a.txt', s => length $content, h => sha256_hex($content), m => $T0 + 20, mode => 0644,
		conflict_name => '../../escape.txt',
	});
	ok(!$reply->{ok}, 'refused');
	like($reply->{error}, qr/must be named '\Q$s->{plan}{'a.txt'}{loser_name}\E'/, 'and names the planned copy');
	unlike($reply->{error}, qr/ line \d+/, 'no Perl location reaches the client');
	ok(!-e File::Spec->catfile($env->{server}, 'escape.txt'), 'nothing written outside');
	$s->{transport}->close();
};

subtest 'Server: each request is refused for every planned action it does not serve' => sub {
	# One path for each kind of planned action.  Two of the four synced files
	# are deleted, so the percentage guard is switched off.
	my $env = TestSync->new_env();
	my $policy = App::FileSync::Config::load_repo($env->{server}, 'docs');
	$policy->{max_delete_percent} = 0;
	App::FileSync::Config::save_repo($env->{server}, 'docs', $policy);

	$env->write_file('client', $_, "v0\n", $T0) for qw(gone-there.txt gone-here.txt client-wins.txt master-wins.txt);
	$env->sync();
	$env->write_file('server', 'new-there.txt', "new\n", $T0 + 10);
	$env->write_file('client', 'new-here.txt', "new\n", $T0 + 10);
	unlink $env->server_path('gone-there.txt') or die $!;
	unlink $env->client_path('gone-here.txt') or die $!;
	$env->write_file('server', 'client-wins.txt', "server\n", $T0 + 10);
	$env->write_file('client', 'client-wins.txt', "client\n", $T0 + 20);
	$env->write_file('client', 'master-wins.txt', "client\n", $T0 + 10);
	$env->write_file('server', 'master-wins.txt', "server\n", $T0 + 20);

	my %path = (
		pull              => 'new-there.txt',
		push              => 'new-here.txt',
		delete_local      => 'gone-there.txt',
		delete_remote     => 'gone-here.txt',
		'conflict:client' => 'client-wins.txt',
		'conflict:remote' => 'master-wins.txt',
	);
	my $s = session($env);
	my %planned = map {
		my $action = $s->{plan}{ $path{$_} } || {};
		($_ => ($action->{a} // '') eq 'conflict' ? "conflict:$action->{winner}" : $action->{a} // '')
	} keys %path;
	is_deeply(\%planned, { map { $_ => $_ } keys %path }, 'the plan has one path for each kind of action');
	$s->{transport}->close();

	# The request each kind of _expect gate serves, and the actions it may
	# serve.  Every other pairing must be refused at the gate, before the
	# server looks at anything else in the request.
	my %request = (
		get  => [ 'read',   qw(pull conflict:remote) ],
		put  => [ 'write',  qw(push conflict:client) ],
		sig  => [ 'delta',  qw(push) ],
		dsig => [ 'pull',   qw(pull) ],
		mkdir => [ 'mkdir', qw(push) ],
		del  => [ 'delete', qw(delete_remote) ],
		ack  => [ 'ack',    qw(pull delete_local conflict:remote) ],
	);
	for my $cmd (sort keys %request) {
		my ($kind, @may) = @{ $request{$cmd} };
		my %may = map { $_ => 1 } @may;
		for my $action (sort grep { !$may{$_} } keys %path) {
			my $session = session($env);
			my $reply = call($session, { cmd => $cmd, p => $path{$action} });
			ok(!$reply->{ok}, "$cmd ($kind) of a planned $action is refused");
			like($reply->{error}, qr/\A\S.* of '\Q$path{$action}\E' is not in the plan\z/, '... at the plan gate');
			$session->{transport}->close();
		}
	}
	ok($env->exists_in('server', 'gone-here.txt'), 'and the refused requests changed nothing on the master');
	ok(!$env->exists_in('server', 'new-here.txt'), 'nothing was created there either');
};

subtest 'Server: filesync-server exits 0 after a good session and 1 after a failed one' => sub {
	# ssh hands the server's exit status back to the client, so it must say
	# whether the session worked.  Nothing checked it, and Server::run could
	# have reported success as failure unnoticed.
	my $env = TestSync->new_env();
	my $exit = sub {
		my ($repo, @messages) = @_;
		open my $saved, '>&', \*STDERR or die "dup stderr: $!";
		open STDERR, '>', File::Spec->devnull() or die "null stderr: $!";
		my $child = App::FileSync::Process::spawn(command => [
			$^X, '-Ilib', 'bin/filesync-server',
			'--root', $env->{server}, '--repo', $repo, '--client', 'test-1', '--role', 'client',
		], stderr => fileno(STDERR));
		open STDERR, '>&', $saved or die "restore stderr: $!";

		my $conn = App::FileSync::Protocol->new(in => $child->{reader}, out => $child->{writer});
		my @replies;
		for my $message (@messages) {
			$conn->send($message);
			push @replies, $conn->recv();
			last unless $replies[-1]{ok};
		}
		close $child->{writer};
		close $child->{reader};
		return (App::FileSync::Process::reap(pid => $child->{pid})->{status}, \@replies);
	};
	my %hello = (
		cmd => 'hello', proto => 2, client => 'test-1', host => 'test', os => $^O,
		role => 'client', repo => 'docs', case_insensitive => 0, now => time,
	);

	my ($status, $replies) = $exit->('docs',
		\%hello, { cmd => 'manifest', part => 0, of => 1, entries => [] }, { cmd => 'plan' }, { cmd => 'done' });
	is(scalar(grep { $_->{ok} } @{$replies}), 4, 'a whole session is served');
	is($status, 0, 'and the server exits 0');

	($status, $replies) = $exit->('no-such-repo', { %hello, repo => 'no-such-repo' });
	ok(!$replies->[0]{ok}, 'a session for a missing repo is refused');
	is($status, 1, 'and the server exits 1');
};

subtest 'Server: ack is accepted only for actions the client applies' => sub {
	my $env = TestSync->new_env();
	$env->write_file('client', 'new.txt', "push me\n", $T0);
	my $s = session($env);
	is($s->{plan}{'new.txt'}{a}, 'push', 'new.txt is a push');

	# Old: any planned path could be acked, so a push could be marked done
	# without its content ever being sent.
	my $reply = call($s, { cmd => 'ack', p => 'new.txt', h => sha256_hex("push me\n"), s => 8, m => $T0 });
	ok(!$reply->{ok}, 'ack of a push is refused');
	like($reply->{error}, qr/not in the plan/, 'with the plan error');
	$s->{transport}->close();

	$env = TestSync->new_env();
	$env->write_file('server', 'pull.txt', "pull me\n", $T0);
	$s = session($env);
	is($s->{plan}{'pull.txt'}{a}, 'pull', 'pull.txt is a pull');
	$reply = call($s, { cmd => 'ack', p => 'pull.txt', deleted => 1 });
	ok(!$reply->{ok}, 'a "deleted" ack for a pull is refused');
	like($reply->{error}, qr/does not match its planned action/, 'with server.bad_ack');
	$s->{transport}->close();
};

subtest 'Server: get validates offset and size' => sub {
	my $env = TestSync->new_env();
	$env->write_file('server', 'pull.txt', "0123456789", $T0);

	my $s = session($env);
	my $reply = call($s, { cmd => 'get', p => 'pull.txt', off => 0, max => 4 });
	ok($reply->{ok}, 'a normal get works');
	is($s->{conn}->read_data($reply), '0123', 'and honours max');
	ok(!$reply->{eof}, 'not at the end');

	$reply = call($s, { cmd => 'get', p => 'pull.txt', off => 0, max => 1e12 });
	ok($reply->{ok}, 'a huge max is clamped, not obeyed or refused');
	is($s->{conn}->read_data($reply), '0123456789', 'the whole (small) file');
	$s->{transport}->close();

	for my $bad ([ off => 11 ], [ off => -1 ], [ off => 'x' ], [ max => '1e3' ]) {
		my $session = session($env);
		$reply = call($session, { cmd => 'get', p => 'pull.txt', off => 0, @{$bad} });
		ok(!$reply->{ok}, "$bad->[0] => $bad->[1] is refused");
		like($reply->{error}, qr/Bad '$bad->[0]'/, 'naming the field');
		$session->{transport}->close();
	}
};

subtest 'Server: a pull signature is accepted up to its limits and refused past them' => sub {
	# A client's signature for a delta pull is bounded so it cannot make the
	# server hold or hash an unreasonable amount: at most 16384 blocks, each
	# 1 KiB to 1 MiB.  The limits themselves are allowed.
	my $env = TestSync->new_env();
	$env->write_file('server', 'pull.txt', "pull me\n", $T0);
	my $record = "\0" x 36;	# a 4-byte weak and a 32-byte strong checksum

	for my $case (
		[ 'the most blocks',      16_384, 1_024,         1 ],
		[ 'one block too many',   16_385, 1_024,         0 ],
		[ 'the smallest block',   1,      1_024,         1 ],
		[ 'a block too small',    1,      1_023,         0 ],
		[ 'the largest block',    1,      1_048_576,     1 ],
		[ 'a block too large',    1,      1_048_577,     0 ],
	) {
		my ($name, $count, $block, $accepted) = @{$case};
		my $s = session($env);
		is($s->{plan}{'pull.txt'}{a}, 'pull', "$name: pull.txt is a pull");
		my $reply = call($s, { cmd => 'dsig', p => 'pull.txt', n => $count, b => $block }, $record x $count);
		if ($accepted) {
			ok($reply->{ok}, "$name ($count x $block) is accepted");
			is($reply->{delta}, 0, '... and a file this small is sent whole');
		} else {
			ok(!$reply->{ok}, "$name ($count x $block) is refused");
			like($reply->{error}, qr/\ABad signature for 'pull\.txt'\z/, '... as a bad signature');
		}
		$s->{transport}->close();
	}
};

subtest 'Server: a refused request still reads its payload, so the client gets the reason' => sub {
	# Old: the server refused a dsig on its header and exited without reading
	# the signature after it.  A client still writing that payload got a
	# broken pipe instead of the refusal - always on Windows, where the
	# server usually won the race, and here once the server has had time.
	local $SIG{PIPE} = 'IGNORE';
	my $env = TestSync->new_env();
	$env->write_file('server', 'pull.txt', "pull me\n", $T0);

	my $s = session($env);
	is($s->{plan}{'pull.txt'}{a}, 'pull', 'pull.txt is a pull');
	my $payload = "\0" x 36;
	$s->{conn}->send({ cmd => 'dsig', p => 'pull.txt', n => 1, b => 1_023, len => length $payload });
	sleep 1;	# long enough for the old server to refuse and exit
	my $reply = eval { $s->{conn}->send_bytes($payload); $s->{conn}->recv() };
	ok($reply, 'the payload is written and a reply comes back') or diag($@);
	ok($reply && !$reply->{ok}, 'the reply is a refusal');
	like($reply && $reply->{error}, qr/\ABad signature for 'pull\.txt'\z/, 'which gives the reason');
	$s->{transport}->close();
};

subtest 'Server: a refused dcopy is answered at once' => sub {
	# Old: a dcopy's len (the length to copy) was taken for the length of a
	# payload, so a refused dcopy left the server waiting for bytes the client
	# never sends, while the client waited for the refusal: the session hung.
	my $env = TestSync->new_env();
	$env->write_file('client', 'push.txt', "push me\n", $T0);

	my $s = session($env);
	is($s->{plan}{'push.txt'}{a}, 'push', 'push.txt is a push');
	my $reply = eval {
		local $SIG{ALRM} = sub { die "no reply\n" };
		alarm 10;
		$s->{conn}->send({ cmd => 'dcopy', p => 'push.txt', off => 0, len => 5 });
		my $answer = $s->{conn}->recv();
		alarm 0;
		$answer;
	};
	alarm 0;
	ok($reply, 'a reply comes back') or diag($@);
	is($reply && $reply->{error}, "Delta data for 'push.txt' without a delta", 'the refusal');
	$s->{transport}->close();
};

subtest 'Server: a delta pull no smaller than the file is not sent' => sub {
	# The server estimates a delta's size as its literal bytes plus 12 bytes a
	# record plus 64, and sends the file whole unless that is smaller.  This
	# file makes the estimate exactly its size: the client's signature matches
	# only its first 1 KiB block, and the rest (one repeated byte the block
	# never matches) goes as 79 literal records of $LITERAL bytes, so the
	# estimate is 79 * $LITERAL + 12 * 80 + 64 = 1024 + 79 * $LITERAL.
	#
	# No smaller file will do: a 1 KiB block is the least the server accepts,
	# so the 80 records must cover about 20 MB, held in memory and written
	# to disk twice.  That is too much to ask of every CPAN smoker, so it
	# runs on GitHub Actions (where the mutation workflow needs it to kill the
	# boundary mutant in Server's delta check) or with EXTENDED_TESTING.
	plan skip_all => 'builds a 20 MB file: set EXTENDED_TESTING to run it'
		unless $ENV{EXTENDED_TESTING} || $ENV{GITHUB_ACTIONS};
	my $env = TestSync->new_env();
	srand 23;
	my $head = join '', map { chr int rand 256 } 1 .. 1_024;
	my $content = $head . ('a' x (79 * $App::FileSync::Delta::LITERAL));
	$env->write_file('server', 'big.bin', $content, $T0);
	my $signature = App::FileSync::Delta::signature($env->server_path('big.bin'), 1_024);
	my $first = App::FileSync::Delta::encode_signature({ blocks => [ $signature->{blocks}[0] ] });

	my $s = session($env);
	is($s->{plan}{'big.bin'}{a}, 'pull', 'big.bin is a pull');
	my $reply = call($s, { cmd => 'dsig', p => 'big.bin', n => 1, b => 1_024 }, $first);
	ok($reply->{ok}, 'the signature is accepted');
	is($reply->{delta}, 0, 'a delta estimated at exactly the file size is not sent');
	$s->{transport}->close();

	# Matching the second block too ("a" x 1024) turns the run of "a"s into
	# copies: the delta is far smaller, and is sent.
	$s = session($env);
	my $two = App::FileSync::Delta::encode_signature({ blocks => [ @{ $signature->{blocks} }[ 0, 1 ] ] });
	$reply = call($s, { cmd => 'dsig', p => 'big.bin', n => 2, b => 1_024 }, $two);
	is($reply->{delta}, 1, 'a smaller delta is sent');
	$s->{transport}->close();
};

subtest 'Server: an upload larger than announced is refused and discarded' => sub {
	my $env = TestSync->new_env();
	$env->write_file('client', 'new.txt', "abc", $T0);
	my $s = session($env);
	ok(call($s, { cmd => 'put', p => 'new.txt', s => 3, h => sha256_hex('abc'), m => $T0, mode => 0644 })->{ok}, 'put accepted');

	# Old: the server appended whatever arrived and only noticed at the end,
	# so a client could fill the disk under a small announced size.
	my $reply = call($s, { cmd => 'chunk', p => 'new.txt' }, 'abcdefgh');
	ok(!$reply->{ok}, 'the oversized chunk is refused');
	like($reply->{error}, qr/larger than announced/, 'with server.overflow');
	$s->{transport}->close();

	# tree() takes a directory: this check used to pass 'server', which
	# listed nothing, so a temporary file left behind went unnoticed.
	ok(!$env->exists_in('server', 'new.txt'), 'nothing was committed');
	my $temps = sub { [ grep { /filesync-tmp/ } @{ $env->tree($env->{server}) } ] };
	is_deeply($temps->(), [], 'and no temporary file is left');

	# A client that goes away mid-upload: the failed session discards it.
	$s = session($env);
	ok(call($s, { cmd => 'put', p => 'new.txt', s => 3, h => sha256_hex('abc'), m => $T0, mode => 0644 })->{ok}, 'another put');
	$s->{conn}->send_data({ cmd => 'chunk', p => 'new.txt' }, 'a');
	ok($s->{conn}->recv()->{ok}, 'and part of it arrives');
	is(scalar @{ $temps->() }, 1, 'into a temporary file');
	$s->{transport}->close();
	is_deeply($temps->(), [], 'which is removed when the client goes away');
};

subtest 'Server: unfinished actions are listed in order' => sub {
	my $env = TestSync->new_env();
	$env->write_file('server', $_, "$_\n", $T0) for qw(z.txt c.txt m.txt);
	my $s = session($env);
	my $reply = call($s, { cmd => 'done' });
	ok(!$reply->{ok}, 'done before the work is refused');
	like($reply->{error}, qr/c\.txt, m\.txt, z\.txt/, 'paths are sorted (old: hash order)');
	$s->{transport}->close();
};

# --- Store and Admin: names that become paths -------------------------------

subtest 'Store and Admin reject names that would escape the root' => sub {
	my $env = TestSync->new_env();
	throws_ok { App::FileSync::Store->new(root => $env->{server}, repo => '../etc') } qr/repo/i, 'Store: ../etc';

	my $admin = App::FileSync::Admin->new(root => $env->{server});
	throws_ok { $admin->client_forget(repo => 'docs', client => '../x') } qr/client/i, 'client_forget ../x';
	throws_ok { $admin->client_allow(repo => 'docs', client => 'a' x 65) } qr/client/i, 'a 65-character id';
	lives_ok { $admin->client_allow(repo => 'docs', client => 'a' x 64) } 'a 64-character id is fine';
	throws_ok { $admin->client_allow(repo => 'nope', client => 'x') } qr/nope/, 'an unknown repo';
};

subtest 'Admin: repo create says how to fix an unwritable root' => sub {
	my $parent = tempdir(CLEANUP => 1);

	# Test::Permissions finds out whether chmod can really stop new files
	# here (not as root, under fakeroot, on Windows or on a filesystem that
	# ignores modes), and with_revoked restores each mode even if a test dies.
	plan skip_all => why_not('create', $parent) unless can_revoke_create($parent);

	my $root = File::Spec->catdir($parent, 'filesync');
	make_path($root);
	my $admin = App::FileSync::Admin->new(root => $root);

	# Old: make_path reported "Cannot create directory .../master/docs:
	# Permission denied", naming a path below the root the caller passed.
	with_revoked(create => $root, sub {
		throws_ok { $admin->repo_create(name => 'docs') }
			qr/not writable by this account .*chown/s, 'the root and the remedy are named';
	});

	# The same mistake one level down: the root is ours, its master is not.
	my $master = File::Spec->catdir($root, 'master');
	make_path($master);
	with_revoked(create => $master, sub {
		throws_ok { $admin->repo_create(name => 'docs') }
			qr/not writable by this account \(\Q$master\E\)/, 'an unwritable master directory is named';
	});

	lives_ok { $admin->repo_create(name => 'docs') } 'a writable root still creates the repo';
};

subtest 'Admin: journal_read works under a root containing spaces' => sub {
	my $parent = tempdir(CLEANUP => 1);
	my $root = File::Spec->catdir($parent, 'with some spaces');
	make_path($root);
	my $admin = App::FileSync::Admin->new(root => $root);
	$admin->repo_create(name => 'docs');
	App::FileSync::Store->new(root => $root, repo => 'docs')->journal({ action => 'restore', client => 'c1', path => 'x' });

	# Old: glob split the root into words and found no journal at all.
	my $events = $admin->journal_read(repo => 'docs');
	is(scalar @{$events}, 1, 'the event is read');
	is($events->[0]{action}, 'restore', 'and parsed');
};

subtest 'Admin: restore --date picks that day, and checks the format' => sub {
	my $env = TestSync->new_env();
	my $store = App::FileSync::Store->new(root => $env->{server}, repo => 'docs');
	my $src = tempdir(CLEANUP => 1);
	my %day = (old => $T0, new => $T0 + 3 * 86_400);
	my %where;
	for my $which (sort keys %day) {
		my $file = File::Spec->catfile($src, 'a.txt');
		open my $fh, '>', $file or die $!;
		print {$fh} "$which\n";
		close $fh;
		$where{$which} = App::FileSync::Trash::move_to_trash(src => $file, rel => 'a.txt', root => $store->trash_dir(), epoch => $day{$which});
	}

	my $admin = App::FileSync::Admin->new(root => $env->{server});
	my $list = $admin->restore(repo => 'docs', path => 'a.txt', list => 1);
	is(scalar @{ $list->{versions} }, 2, 'both versions listed');

	# Without --date the newest wins; with it, that day's version.
	my $old_date = App::FileSync::Trash::date_of($where{old});
	my $done = $admin->restore(repo => 'docs', path => 'a.txt', to => tempdir(CLEANUP => 1), date => $old_date);
	is(do { open my $fh, '<', $done->{to} or die $!; local $/; <$fh> }, "old\n", 'the older version was chosen');

	throws_ok { $admin->restore(repo => 'docs', path => 'a.txt', to => tempdir(CLEANUP => 1), date => 'yesterday') }
		qr/yesterday/, 'a malformed date is refused';
	throws_ok { $admin->restore(repo => 'docs', path => 'a.txt', to => tempdir(CLEANUP => 1), date => '1999-01-01') }
		qr/1999-01-01/, 'a date with no version is refused';
};

subtest 'Store: trash_days 0 keeps the server trash forever, as on the client' => sub {
	my $root = tempdir(CLEANUP => 1);
	my $admin = App::FileSync::Admin->new(root => $root);
	$admin->repo_create(name => 'forever', trash_days => 0);
	$admin->repo_create(name => 'default');

	my $src = tempdir(CLEANUP => 1);
	for my $repo (qw(forever default)) {
		my $store = App::FileSync::Store->new(root => $root, repo => $repo);
		my $file = File::Spec->catfile($src, "$repo.txt");
		open my $fh, '>', $file or die $!;
		print {$fh} "old\n";
		close $fh;
		App::FileSync::Trash::move_to_trash(src => $file, rel => 'a.txt', root => $store->trash_dir(), epoch => $T0);
	}

	# Old: "||" turned the 0 into the 30-day default, so the server
	# pruned a bucket the policy said to keep.
	my $forever = App::FileSync::Store->new(root => $root, repo => 'forever');
	is($forever->{config}{trash_days}, 0, 'the policy records 0');
	is_deeply($forever->prune_trash(), [], 'nothing is pruned with trash_days 0');
	is(scalar @{ App::FileSync::Trash::versions(root => $forever->trash_dir(), rel => 'a.txt') }, 1, 'the old version is still there');

	my $default = App::FileSync::Store->new(root => $root, repo => 'default');
	is(scalar @{ $default->prune_trash() }, 1, 'the 30-day default still prunes the old bucket');

	# The client already read 0 this way; Trash::prune is the shared rule.
	is_deeply(App::FileSync::Trash::prune(root => $forever->trash_dir(), days => 0), [], 'Trash::prune keeps everything at 0 days');

	# Old: "repo show" printed "trash: 0 days" for a repo that keeps
	# everything.
	my $show = sub { my $repo = shift; scalar `$^X -Ilib bin/filesync-admin --root "$root" repo show $repo 2>&1` };
	like($show->('forever'), qr/^trash:\s+kept forever$/m, 'repo show says kept forever');
	like($show->('default'), qr/^trash:\s+kept 30 days$/m, 'and the default in days');

	# A policy with no trash_days prunes at the default, so it is not "forever".
	my $policy = App::FileSync::Config::load_repo($root, 'default');
	delete $policy->{trash_days};
	App::FileSync::Config::save_repo($root, 'default', $policy);
	like($show->('default'), qr/^trash:\s+kept 30 days$/m, 'a policy without trash_days shows the default');
};

subtest 'CLI: repo show says when a deletion limit is switched off' => sub {
	my $root = tempdir(CLEANUP => 1);
	my $admin = App::FileSync::Admin->new(root => $root);
	my %repos = (
		defaults => [ {}, qr{200 files / 10%} ],
		one      => [ { max_deletes => 1 }, qr{1 file / 10%} ],
		nofiles  => [ { max_deletes => 0 }, qr{no file limit / 10%} ],
		nopct    => [ { max_delete_percent => 0 }, qr{200 files / no percentage limit} ],
		none     => [ { max_deletes => 0, max_delete_percent => 0 }, qr{none \(any number of deletions\)} ],
	);

	# Old: both limits at 0 printed "limits:  0 files / 0%", which reads as
	# "nothing may be deleted" when it means "anything may".
	for my $repo (sort keys %repos) {
		my ($limits, $expected) = @{ $repos{$repo} };
		$admin->repo_create(name => $repo, %{$limits});
		my $out = `$^X -Ilib bin/filesync-admin --root "$root" repo show $repo 2>&1`;
		like($out, qr/^limits:\s+$expected$/m, "$repo: the limits line");
	}

	# A policy missing both limits is checked at the defaults, so says so.
	my $policy = App::FileSync::Config::load_repo($root, 'none');
	delete @{$policy}{qw(max_deletes max_delete_percent)};
	App::FileSync::Config::save_repo($root, 'none', $policy);
	like(scalar `$^X -Ilib bin/filesync-admin --root "$root" repo show none 2>&1`,
		qr{^limits:\s+200 files / 10%$}m, 'missing limits show the defaults');
};

subtest 'Admin: --max-delete-percent is at most 100' => sub {
	my $root = tempdir(CLEANUP => 1);
	my $admin = App::FileSync::Admin->new(root => $root);

	# Old: 150 was accepted and stored, a percentage of more than the repo.
	throws_ok { $admin->repo_create(name => 'over', max_delete_percent => 150) }
		qr/max_delete_percent.*no more than 100/, '150 is refused';
	throws_ok { $admin->repo_create(name => 'over', max_delete_percent => 101) }
		qr/no more than 100/, '101 is refused';
	ok(!-e App::FileSync::Config::repo_config_path($root, 'over'), 'and no repo is created');

	lives_ok { $admin->repo_create(name => 'full', max_delete_percent => 100) } '100 is accepted';
	is(App::FileSync::Config::load_repo($root, 'full')->{max_delete_percent}, 100, 'and stored');

	my $out = `$^X -Ilib bin/filesync-admin --root "$root" repo create cli --max-delete-percent 150 2>&1`;
	isnt($? >> 8, 0, 'the CLI exits non-zero');
	like($out, qr/no more than 100/, 'and says why');
};

subtest 'Args: validation failures are catalogued and name the option' => sub {
	my $schema = {
		count => { type => 'integer', min => 0, max => 10, optional => 1 },
		ratio => { type => 'number', optional => 1 },
		name  => { type => 'string', min => 2, max => 4, optional => 1 },
		list  => { type => 'arrayref', min => 1, optional => 1 },
		role  => { type => 'string', memberof => [ 'client', 'replica' ], optional => 1 },
		date  => { type => 'string', matches => qr/\A\d{4}\z/, optional => 1 },
		need  => { type => 'string' },
	};
	my $call = sub { App::FileSync::Args::named([ need => 'x', @_ ], $schema, 'Test::routine') };

	# Old: the validator's own English, naming the parameter, such as
	# "Parameter 'count' (11) must be no more than 10".
	my %expect = (
		'count 11'   => [ [ count => 11 ],         qr/\ATest::routine: 'count' must be no more than 10, not 11$/m ],
		'count -1'   => [ [ count => -1 ],         qr/'count' must be at least 0, not -1$/m ],
		'count 1.5'  => [ [ count => 1.5 ],        qr/'count' must be a whole number, not '1\.5'$/m ],
		'count x'    => [ [ count => 'x' ],        qr/'count' must be a whole number, not 'x'$/m ],
		'ratio x'    => [ [ ratio => 'x' ],        qr/'ratio' must be a number, not 'x'$/m ],
		'name short' => [ [ name => 'a' ],         qr/'name' must be at least 2 characters long$/m ],
		'name long'  => [ [ name => 'abcde' ],     qr/'name' must be at most 4 characters long$/m ],
		'list empty' => [ [ list => [] ],          qr/'list' must have at least 1 entry$/m ],
		'role'       => [ [ role => 'boss' ],      qr/'role' must be one of client, replica, not 'boss'$/m ],
		'date'       => [ [ date => 'May' ],       qr/'date' is not in the expected form: 'May'$/m ],
		'unknown'    => [ [ bogus => 1 ],          qr/'bogus' is not a known argument$/m ],
	);
	for my $case (sort keys %expect) {
		my ($args, $error) = @{ $expect{$case} };
		throws_ok { $call->(@{$args}) } $error, $case;
	}
	throws_ok { App::FileSync::Args::named([], $schema, 'Test::routine') }
		qr/'need' is required$/m, 'missing';

	# A failure it cannot name keeps the validator's text, without its location.
	throws_ok { $call->(list => 'x') } qr/\ATest::routine: Parameter 'list' must be an arrayref/, 'a wrong reference type falls back';

	# Inside with_options the option is named instead; outside, the parameter again.
	throws_ok { App::FileSync::Args::with_options({ count => '--count' }, sub { $call->(count => 11) }) }
		qr/\A--count must be no more than 10, not 11$/m, 'with_options names the option';
	throws_ok { $call->(count => 11) } qr/\ATest::routine: 'count'/, 'and is undone after a failure';
	is(App::FileSync::Args::with_options({ count => '--count' }, sub { $call->(count => 3)->{count} }), 3,
		'with_options returns what the code returns');

	# Through the program: the option the user typed.
	my $root = tempdir(CLEANUP => 1);
	my $out = `$^X -Ilib bin/filesync-admin --root "$root" repo create docs --trash-days -1 2>&1`;
	isnt($? >> 8, 0, 'repo create --trash-days -1 fails');
	like($out, qr/^ERROR: --trash-days must be at least 0, not -1$/m, 'naming --trash-days');
	unlike($out, qr/trash_days|Admin::repo_create/, 'not the parameter or the routine');
};

subtest 'Merge: max_delete_percent above 100 is refused' => sub {
	# Old: the policy check accepted any percentage.
	throws_ok { App::FileSync::Merge::check_delete_limit(deletions => 1, base_size => 10, max_delete_percent => 150) }
		qr/'max_delete_percent' must be no more than 100, not 150/, '150 is refused';
	lives_ok { App::FileSync::Merge::check_delete_limit(deletions => 1, base_size => 10, max_delete_percent => 100) }
		'100 is accepted';
};

subtest 'Sync: a directory holding ignored files can become a file' => sub {
	# Old: the sync deleted the directory's listed files, then install_file
	# found it still holding an ignored .DS_Store and refused with "Cannot
	# replace non-empty directory", on this and every later sync.
	# The trashed directory is a version of x (x/y went to the trash first, so
	# it is usually x.1) that holds the .DS_Store.
	my $ds_store = sub {
		my $root = shift;
		return [ grep { -f File::Spec->catfile($_, '.DS_Store') } @{ App::FileSync::Trash::versions(root => $root, rel => 'x') } ];
	};

	# Pushed: the master's x/ holds the ignored file.
	{
		my $env = TestSync->new_env();
		$env->write_file('client', 'x/y', "inside\n", $T0);
		$env->sync();
		$env->write_file('server', 'x/.DS_Store', "finder\n", $T0);
		File::Path::remove_tree($env->client_path('x'));
		$env->write_file('client', 'x', "now a file\n", $T0 + 5);

		my $result = $env->sync();
		is($result->{exit}, 0, 'push: the sync succeeds');
		is($env->read_file('server', 'x'), "now a file\n", 'push: the master has the file');
		my $store = App::FileSync::Store->new(root => $env->{server}, repo => 'docs');
		is(scalar @{ $ds_store->($store->trash_dir()) }, 1, 'push: the ignored file is in the server trash');
		my ($event) = grep { ($_->{reason} // '') eq 'replaced by a file' }
			@{ App::FileSync::Admin->new(root => $env->{server})->journal_read(repo => 'docs') };
		is($event && $event->{path}, 'x', 'push: the journal records the directory going to the trash');
		is($env->sync()->{exit}, 0, 'push: and the next sync is clean');
	}

	# Pulled: the client's x/ holds the ignored file.
	{
		my $env = TestSync->new_env();
		$env->write_file('client', 'x/y', "inside\n", $T0);
		$env->sync();
		$env->write_file('client', 'x/.DS_Store', "finder\n", $T0);
		File::Path::remove_tree($env->server_path('x'));
		$env->write_file('server', 'x', "now a file\n", $T0 + 5);
		App::FileSync::Admin->new(root => $env->{server})->reindex(repo => 'docs');

		my $result = do { local $SIG{__WARN__} = sub {}; $env->sync() };
		is($result->{exit}, 0, 'pull: the sync succeeds');
		is($env->read_file('client', 'x'), "now a file\n", 'pull: the client has the file');
		my $trash = File::Spec->catdir($env->{home}, 'trash', 'repos', 'docs');
		is(scalar @{ $ds_store->($trash) }, 1, 'pull: the ignored file is in the local trash');
		is($env->sync()->{exit}, 0, 'pull: and the next sync is clean');
	}
};

subtest 'Server: errors sent to the client name no server paths' => sub {
	# Old: the client was sent the server's absolute paths, such as "Cannot
	# replace non-empty directory /srv/filesync/master/docs/x".

	# The rewriting itself, on a server rooted at /srv/filesync.
	my $server = sub {
		App::FileSync::Server->new(root => shift, repo => 'docs', client => 'c1', role => 'client', connection => bless({}, 'Stand::In'));
	};
	my $for_client = sub { my ($root, $text) = @_; $server->($root)->_for_client($text) };
	my $master = File::Spec->catdir('/srv/filesync', 'master', 'docs');
	my $meta = File::Spec->catfile('/srv/filesync', '.filesync', 'repos', 'docs', 'master.json');
	my $elsewhere = File::Spec->catfile('/srv/filesyncdata', 'x');
	my %cases = (
		'a path in the master is relative to the repo' =>
			[ '/srv/filesync', "Cannot replace non-empty directory $master/sub/x", 'Cannot replace non-empty directory sub/x' ],
		'every one of them' =>
			[ '/srv/filesync', "Cannot move $master/.filesync-tmp-1 to $master/a.txt: denied", 'Cannot move .filesync-tmp-1 to a.txt: denied' ],
		'another server path keeps only its place under the root' =>
			[ '/srv/filesync', "Cannot write $meta: full", 'Cannot write ' . File::Spec->catfile('[server root]', '.filesync', 'repos', 'docs', 'master.json') . ': full' ],
		'the root on its own' =>
			[ '/srv/filesync', q{No such repo 'x' under /srv/filesync (run filesync-admin repo create)}, q{No such repo 'x' under [server root] (run filesync-admin repo create)} ],
		'a root given with a trailing slash' =>
			[ '/srv/filesync/', "Cannot replace non-empty directory $master/x", 'Cannot replace non-empty directory x' ],
		'a longer name that only starts with the root is left alone' =>
			[ '/srv/filesync', "Cannot read $elsewhere", "Cannot read $elsewhere" ],
		# Old: only the canonical spelling was replaced, so on Windows a
		# message quoting the configured root ("/srv/filesync", canonically
		# "\srv\filesync") reached the client unchanged.  A doubled slash
		# stands in for the difference on every platform.
		'the root as configured, not only its canonical form' =>
			[ '/srv//filesync', q{No such repo 'x' under /srv//filesync (run filesync-admin repo create)}, q{No such repo 'x' under [server root] (run filesync-admin repo create)} ],
	);
	for my $case (sort keys %cases) {
		my ($root, $text, $expected) = @{ $cases{$case} };
		is($for_client->($root, $text), $expected, $case);
	}

};

subtest 'Server: a real session names no server paths' => sub {
	# A separate subtest: its skip_all on a platform that cannot revoke
	# permissions used to hide the failures of the checks above it.
	# Through a real session: a master directory that refuses new files stops
	# the upload's temporary file, and the error names that directory.
	my $env = TestSync->new_env();
	plan skip_all => why_not('create', $env->{server}) unless can_revoke_create($env->{server});
	$env->write_file('client', 'sub/a.txt', "one\n", $T0);
	$env->sync();
	$env->write_file('client', 'sub/b.txt', "two\n", $T0 + 5);

	# The local server shares our stderr, as an ssh server's reaches the
	# client: catch it to see the server's log line.
	my $error;
	my $log = File::Spec->catfile(tempdir(CLEANUP => 1), 'server.err');
	with_revoked(create => $env->server_path('sub'), sub {
		open my $saved, '>&', \*STDERR or die "dup stderr: $!";
		open STDERR, '>', $log or die "Cannot write $log: $!";
		eval { $env->sync(); 1 } or $error = $@;
		open STDERR, '>&', $saved or die "restore stderr: $!";
	});
	like($error, qr/Cannot create a temporary file in sub: /, 'the client is told the repo path');
	unlike($error, qr/\Q$env->{server}\E/, 'and not where the server keeps it');
	my $logged = do { open my $fh, '<', $log or die "Cannot read $log: $!"; local $/; <$fh> };
	like($logged, qr/Cannot create a temporary file in sub: /, 'the server logs the same text');
	unlike($logged, qr/\Q$env->{server}\E/, 'so its stderr carries no server path either');

	my ($event) = grep { ($_->{action} // '') eq 'session' && ($_->{result} // '') eq 'error' }
		@{ App::FileSync::Admin->new(root => $env->{server})->journal_read(repo => 'docs') };
	like($event->{error}, qr/\Q$env->{server}\E/, 'the server journal keeps the absolute path');
};

# --- Client -----------------------------------------------------------------

subtest 'Client: a configuration without a client_id says so' => sub {
	# Old: the id was checked only once the session had started, after the
	# transport had refused it in its own words ("Local transport: no client
	# given"), so the documented message never appeared.
	my $env = TestSync->new_env();
	my $config = App::FileSync::Config::load_client($env->{config_path});
	delete $config->{client_id};
	my $client = App::FileSync::Client->new(config => $config, name => 'docs', logger => Log::Abstraction->new());
	my $error = eval { $client->sync(); 1 } ? undef : strip_location($@);
	is($error, 'No client_id in the client configuration', 'client.no_client_id');
};

subtest 'Client: each repo has its own local trash' => sub {
	my $env = TestSync->new_env();
	$env->write_file('client', 'a.txt', "a\n", $T0);
	$env->sync();
	unlink $env->server_path('a.txt') or die $!;
	$env->sync();
	ok(!$env->exists_in('client', 'a.txt'), 'the remote delete reached the client');

	my $own = File::Spec->catdir($env->{home}, 'trash', 'repos', 'docs');
	ok(-d $own, 'the deleted file went to this repo\'s trash');

	# Old: every repo shared home/trash, so another repo's restore found
	# (and prune expired) this repo's files.
	my $config = App::FileSync::Config::load_client($env->{config_path});
	$config->{repos}{other} = { %{ $config->{repos}{docs} }, root => tempdir(CLEANUP => 1) };
	my $other = App::FileSync::Client->new(config => $config, name => 'other');
	my $found = $other->restore(path => 'a.txt', list => 1);
	is_deeply($found->{versions}, [], 'another repo does not see it');

	my $restored = $env->restore(path => 'a.txt');
	is($env->read_file('client', 'a.txt'), "a\n", 'this repo restores it');
};

subtest 'Client: restore still finds files in the old shared trash' => sub {
	my $env = TestSync->new_env();
	my $src = tempdir(CLEANUP => 1);
	my $file = File::Spec->catfile($src, 'legacy.txt');
	# Raw: in text mode Windows writes "legacy\r\n", and restore copies bytes.
	open my $fh, '>:raw', $file or die $!;
	print {$fh} "legacy\n";
	close $fh;
	App::FileSync::Trash::move_to_trash(src => $file, rel => 'legacy.txt', root => File::Spec->catdir($env->{home}, 'trash'));

	$env->restore(path => 'legacy.txt');
	is($env->read_file('client', 'legacy.txt'), "legacy\n", 'restored from the legacy location');
};

subtest 'Client: a repo name that is not a plain id is refused' => sub {
	my $env = TestSync->new_env();
	my $config = App::FileSync::Config::load_client($env->{config_path});
	for my $name ('../x', '', 'a/b') {
		throws_ok { App::FileSync::Client->new(config => $config, name => $name) } qr/./, "name '$name'";
	}
};

# --- I18N -------------------------------------------------------------------

subtest 'strip_location removes same-line locations' => sub {
	is(strip_location("Can't open 'x': No such file or directory at lib/X.pm line 12.\n"),
		q{Can't open 'x': No such file or directory}, 'autodie style');
	is(strip_location("Cannot read 'f'\n at lib/X.pm line 3.\n"), q{Cannot read 'f'}, 'croak style');
	is(strip_location("Path 'a at b line 3' is fine\n"), q{Path 'a at b line 3' is fine}, 'a path that merely looks like a location stays');
	is(strip_location(undef), '', 'undef');
};

# --- CLI --------------------------------------------------------------------

subtest 'CLI: snapshot --keep 0 keeps every snapshot, as documented' => sub {
	# Old: "filesync snapshot --keep 0" failed with "--keep must be positive",
	# though the help, the website and Client::snapshot_create all say 0
	# keeps every snapshot.
	my $env = TestSync->new_env(role => 'replica');
	$env->write_file('server', 'a.txt', "a\n", $T0);
	$env->sync();
	my $out = `$^X -Ilib bin/filesync snapshot --keep 0 2>&1`;
	is($? >> 8, 0, 'exit 0') or diag($out);
	like($out, qr/\Adocs: snapshot \d{4}-\d\d-\d\d taken /, 'the snapshot is taken');
	$out = `$^X -Ilib bin/filesync snapshot --keep -1 2>&1`;
	is($? >> 8, 1, 'a negative --keep still fails');
	like($out, qr/snapshot: --keep must not be negative/, '... saying why');
};

subtest 'CLI: default client id is a valid id' => sub {
	no warnings 'redefine';
	my %cases = (
		'Laptop.example.com' => 'laptop',
		'--evil'             => 'evil',
		('x' x 80)           => 'x' x 64,
		'...'                => 'client',
		'My Host'            => 'my-host',
	);
	for my $host (sort keys %cases) {
		local *Sys::Hostname::hostname = sub { $host };
		is(App::FileSync::CLI::_default_client_id(), $cases{$host}, "hostname '$host'");
	}
};

subtest 'CLI: sync --quiet says nothing when nothing happened' => sub {
	# It used to print "docs: pulled 0, pushed 0, deleted 0, conflicts 0" and
	# a zero transfer line on every run, so a cron job mailed noise each time.
	my $filesync = File::Spec->catfile('bin', 'filesync');
	my $env = TestSync->new_env();
	$env->write_file('client', 'a.txt', "alpha\n", 1_700_000_000);

	my $output = `$^X -Ilib $filesync sync --repo docs --quiet 2>&1`;
	is($?, 0, 'the first sync exits 0');
	like($output, qr/docs: pulled 0, pushed 1/, '--quiet still reports a sync that did something');

	$output = `$^X -Ilib $filesync sync --repo docs --quiet 2>&1`;
	is($?, 0, 'an idle sync exits 0');
	is($output, '', '--quiet prints nothing for an idle sync');

	$output = `$^X -Ilib $filesync sync --repo docs --quiet --dry-run 2>&1`;
	is($output, '', 'nor for an idle dry run');

	$output = `$^X -Ilib $filesync sync --repo docs 2>&1`;
	like($output, qr/docs: pulled 0, pushed 0, deleted 0, conflicts 0/, 'without --quiet an idle sync is still reported');

	$env->write_file('client', 'b.txt', "beta\n", 1_700_000_100);
	$output = `$^X -Ilib $filesync sync --repo docs --quiet --dry-run 2>&1`;
	like($output, qr/would push b\.txt/, '--quiet --dry-run still lists what it would do');
};

subtest 'json_decode: non-ASCII hash keys come back as bytes' => sub {
	# json_decode downgraded values but not hash keys, and manifests are keyed
	# by path.  A key such as "h\xc3\xa9llo.txt" kept the UTF-8 flag, so a
	# file test on it looked for a differently-encoded name: verify's random
	# sample silently skipped every non-ASCII file (sampled 1 of 2 here).
	my $root = tempdir(CLEANUP => 1);
	for my $name ("h\xc3\xa9llo.txt", 'plain.txt') {
		open my $fh, '>:raw', File::Spec->catfile($root, $name) or die "Cannot write $name: $!";
		print {$fh} "x\n";
		close $fh;
	}
	my $manifest = App::FileSync::Scan::scan(root => $root)->{manifest};
	my $entries = App::FileSync::json_decode(App::FileSync::json_encode($manifest));

	my ($key) = grep { /[^\x00-\x7f]/ } keys %{$entries};
	ok(!utf8::is_utf8($key), 'the decoded key carries no UTF-8 flag');
	ok(-e File::Spec->catfile($root, $key), 'and names the file on disk');

	my $result = App::FileSync::Verify::verify(root => $root, entries => $entries, sample => 10);
	is($result->{sampled}, 2, 'verify samples the non-ASCII file too');
};

# --- Transports: closing a session part-way ---------------------------------

subtest 'Transport::Local: closing mid-session lets the server exit by itself' => sub {
	# Old: on Windows the server inherited the client's end of its own stdin
	# pipe, so closing it never gave the server end of file, and close()
	# waited for it forever.  Every Windows CI run hung here.
	local $App::FileSync::Process::GRACE_SECONDS = 10;
	my $env = conflict_env();
	my $s = session($env);
	my $content = "client\n";
	ok(call($s, { cmd => 'put', p => 'a.txt', s => length $content, h => sha256_hex($content), m => $T0 + 20, mode => 0644 })->{ok},
		'put accepted; the server now waits for the data');
	$s->{transport}->close();
	is($s->{transport}{end}{killed}, 0, 'the server saw end of file and exited without being stopped');
};

subtest 'Process: reap stops a child that will not exit' => sub {
	my $child = App::FileSync::Process::spawn(command => [ $^X, '-e', 'sleep 300' ], stderr => fileno(STDERR));
	close $child->{writer};
	close $child->{reader};
	my $started = time;
	my $end = App::FileSync::Process::reap(pid => $child->{pid}, grace => 0.2);
	is($end->{killed}, 1, 'it was stopped');
	cmp_ok(time - $started, '<', 30, 'promptly (old: waitpid with no limit)');
	SKIP: {
		# Windows waitpid() falls back to OpenProcess() for a pid that is no
		# longer its child, so asking again can return the pid.
		skip 'waitpid on a reaped pid is not -1 on Windows', 1 if $^O eq 'MSWin32';
		is(waitpid($child->{pid}, 0), -1, 'and reaped');
	}

	$child = App::FileSync::Process::spawn(command => [ $^X, '-e', 'exit 7' ], stderr => fileno(STDERR));
	$end = App::FileSync::Process::reap(pid => $child->{pid}, grace => 10);
	is_deeply($end, { status => 7, signal => 0, killed => 0 }, 'a child that exits keeps its status');
};

subtest 'Process: a program that cannot start is named' => sub {
	# Old: on Windows the name went to cmd.exe, which started fine and only
	# then said the program "is not recognized", so a missing program looked
	# like a child that ran and failed.  Process now checks the program
	# itself, and refuses it the same way on every platform.
	my $missing = File::Spec->catfile(tempdir(CLEANUP => 1), 'no-such-program');
	throws_ok { App::FileSync::Process::spawn(command => [ $missing ], stderr => fileno(STDERR)) }
		qr/Cannot start '\Q$missing\E'/, 'process.spawn';
};

subtest 'Transport::SSH: an ssh that has to be stopped is a failed close' => sub {
	plan skip_all => 'the stand-in ssh is a #! script' if $^O eq 'MSWin32';
	local $App::FileSync::Process::GRACE_SECONDS = 0.2;

	my $fake = File::Spec->catfile(tempdir(CLEANUP => 1), 'stuck-ssh');
	open my $fh, '>', $fake or die "Cannot write $fake: $!";
	print {$fh} "#!$^X\nsleep 300;\n";
	close $fh;
	chmod 0755, $fake or die "chmod: $!";

	my $ssh = App::FileSync::Transport::SSH->new(server => 'host', repo => 'docs', client => 'test-1', command => $fake);
	is($ssh->close(), 0, 'close reports the failure (old: it would have waited for ssh forever)');
	ok($ssh->{killed}, 'and records that ssh was stopped');
};

subtest 'Transport::SSH: an ssh killed by a signal is a failed close' => sub {
	# Old: close looked only at the exit status, which a signal death leaves
	# at 0, so an ssh killed mid-session was reported as a clean exit.
	plan skip_all => 'the stand-in ssh is a #! script' if $^O eq 'MSWin32';

	my $fake = File::Spec->catfile(tempdir(CLEANUP => 1), 'killed-ssh');
	open my $fh, '>', $fake or die "Cannot write $fake: $!";
	print {$fh} "#!$^X\nkill 'KILL', \$\$;\n";
	close $fh;
	chmod 0755, $fake or die "chmod: $!";

	my $ssh = App::FileSync::Transport::SSH->new(server => 'host', repo => 'docs', client => 'test-1', command => $fake);
	readline($ssh->reader());
	is($ssh->close(), 0, 'close reports the failure');
	is($ssh->exit_status(), 0, 'though the exit status is 0');
};

subtest 'Transport::SSH: no temporary file for its stderr is the documented io.write' => sub {
	# Old: File::Temp's own croak escaped, naming File/Temp.pm and its line.
	no warnings 'redefine';
	local *File::Temp::new = sub { die "Error in tempfile() using template /tmp/XXXX: Could not create temp file /tmp/x: Permission denied at /x/File/Temp.pm line 1.\n" };
	my $error = eval { App::FileSync::Transport::SSH->new(server => 'host', repo => 'docs', client => 'test-1'); 1 } ? undef : strip_location($@);
	like($error, qr/\ACannot write \S+: Error in tempfile\(\) using template \S+: Could not create temp file \S+: Permission denied\z/, 'io.write');
};

subtest 'Routines that use eval internally leave the caller\'s $@ alone' => sub {
	# Old: a routine whose internal eval succeeded cleared $@ on the way out,
	# so a caller reporting an earlier error lost it.
	my $env = TestSync->new_env();
	my $dir = tempdir(CLEANUP => 1);
	my $file = File::Spec->catfile($dir, 'f.txt');
	my $store = App::FileSync::Store->new(root => $env->{server}, repo => 'docs');
	my $admin = App::FileSync::Admin->new(root => $env->{server}, logger => Log::Abstraction->new());
	my $client = $env->client();
	$client->sync();	# so the run log and cache exist, and their readers' evals run
	my %calls = (
		'IO::write_atomic' => sub { App::FileSync::IO::write_atomic($file, 'x') },
		'IO::sha256_file'  => sub { App::FileSync::IO::sha256_file($file) },
		'Scan::scan'       => sub { App::FileSync::Scan::scan(root => $dir) },
		'Delta::signature' => sub { App::FileSync::Delta::signature($file) },
		'Store::load_index' => sub { $store->load_index() },
		'Admin::client_list' => sub { $admin->client_list('docs') },
		'Client::log' => sub { $client->log() },
		'Client::cache' => sub { $client->cache() },
		'CLI::run_client' => sub { App::FileSync::CLI::run_client('no-such-command') },	# logs to stderr only
	);
	for my $name (sort keys %calls) {
		local $@ = 'an earlier error';
		$calls{$name}->();
		is($@, 'an earlier error', $name);
	}
};

subtest 'Process: a program that does not exist on Windows is process.spawn' => sub {
	# Old: on Windows, Perl handed a path it could not start to cmd.exe,
	# which started, printed "is not recognized as an internal or external
	# command" on stderr and exited 1, so spawn returned a child instead of
	# raising process.spawn, and a mistyped ssh path looked like a refusal.
	plan skip_all => 'only Windows routes a missing program through cmd.exe' unless $^O eq 'MSWin32';
	my $missing = File::Spec->catfile(tempdir(CLEANUP => 1), 'no-such-program');
	my $enoent = do { local $! = Errno::ENOENT(); "$!" };
	my $child = eval { App::FileSync::Process::spawn(command => [$missing], stderr => fileno(STDERR)) };
	ok(!$child, 'no child is started');
	is(App::FileSync::I18N::strip_location($@), "Cannot start '$missing': $enoent", 'the documented error');
};

# --- Settings ---------------------------------------------------------------

subtest 'Settings: an environment variable is named as the environment spells it' => sub {
	# Old: _env_key asked "exists $ENV{name}" first.  On Windows that lookup
	# ignores case, so "filesync settings" named App__FileSync__ssh_identity
	# when the environment holds APP__FILESYNC__SSH_IDENTITY.  A tied %ENV
	# whose exists() ignores case stands in for Windows here.
	{
		package CaseBlindEnv;
		require Tie::Hash;
		our @ISA = ('Tie::StdHash');
		sub EXISTS { my ($self, $key) = @_; return scalar grep { lc $_ eq lc $key } keys %{$self} }
	}
	# Keep the real variables: HARNESS_ACTIVE lets the test call a :Private sub.
	my %real = map { $_ => $ENV{$_} } grep { !/\Aapp__filesync__/i } keys %ENV;
	local *ENV;
	tie %ENV, 'CaseBlindEnv';
	%ENV = (%real, APP__FILESYNC__SSH_IDENTITY => '/tmp/id');
	is(App::FileSync::Settings::_env_key('App__FileSync__ssh_identity'), 'APP__FILESYNC__SSH_IDENTITY', 'the stored spelling');
	is(App::FileSync::Settings::_env_key('APP__FILESYNC__SSH_IDENTITY'), 'APP__FILESYNC__SSH_IDENTITY', 'an exact match');
	is(App::FileSync::Settings::_env_key('App__FileSync__log_level'), undef, 'an unset variable');
};

subtest 'Sub::Private is enforced outside the test harness' => sub {
	local $Sub::Private::config{harness_bypass} = 0;
	throws_ok { App::FileSync::CLI::_default_client_id() } qr/private/i, 'a private sub called from outside its package';
};

# --- 0.003.0 white-box review ------------------------------------------------

subtest 'Args: positional refuses more arguments than names' => sub {
	# Old: the extra arguments were dropped without a word.
	throws_ok { App::FileSync::Args::positional([ 1, 2, 3 ], [qw(a b)], { a => { type => 'string' }, b => { type => 'string' } }, 'r') }
		qr/\Ar: takes at most 2 arguments, not 3\b/, 'the extra argument is reported';
};

subtest 'I18N: strip_location removes an eval location' => sub {
	# Old: "at (eval 12) line 3." was left on the message.
	is(strip_location("boom at (eval 12) line 3.\n"), 'boom', 'gone');
	# Old: the form autodie's generated code gives on Perl 5.40, naming
	# where the eval was compiled, was left on (seen in CI, not locally).
	is(strip_location("boom at (eval 284)[/perl/lib/5.40.5/Fatal.pm:1712] line 146.\n"), 'boom', 'with its compile location');
	is(strip_location("boom at (eval 284)[/a path/Fatal.pm:1712] line 146."), 'boom', 'even with a space in the path');
};

subtest 'IO: set_mtime reports a file it cannot touch' => sub {
	# Old: utime's failure was ignored, so a missing file "succeeded".
	my $missing = File::Spec->catfile(tempdir(CLEANUP => 1), 'none');
	throws_ok { App::FileSync::IO::set_mtime($missing, 5) } qr/\Q$missing\E/, 'the failure is raised';
};

subtest 'IO: open_file with an unknown mode says why' => sub {
	# Old: the reason was empty ("Cannot read PATH: ").
	# Then, on 5.42, it was whatever stale error $! held ("No such file or
	# directory"), so a stale $! is set here.
	my $path = File::Spec->catfile(tempdir(CLEANUP => 1), 'f');
	local $! = Errno::ENOENT();
	throws_ok { App::FileSync::IO::open_file($path, 'zz') } qr/Unknown open\(\) mode 'zz'/, 'the reason is kept';
};

subtest 'Scan: an unreadable directory is not recorded as an empty one' => sub {
	# Old: _walk returned 0 for a directory it could not list, so the scan
	# recorded it as an empty directory; the reason also kept a Perl location.
	plan skip_all => 'root reads everything' if $> == 0 || $^O eq 'MSWin32';
	my $root = tempdir(CLEANUP => 1);
	my $locked = File::Spec->catdir($root, 'locked');
	make_path(File::Spec->catdir($locked, 'inside'));
	chmod 0, $locked;
	my $result = App::FileSync::Scan::scan(root => $root, ignore => App::FileSync::Ignore->new(patterns => []));
	chmod 0700, $locked;
	ok(!exists $result->{manifest}{locked}, 'no empty-directory entry');
	ok(exists $result->{skipped}{locked}, 'it is reported as skipped');
	unlike($result->{skipped}{locked} // '', qr/ line \d+/, 'with no Perl location');
};

subtest 'Scan: clean_stale_temps with max_age 0 removes a temp from this second' => sub {
	# Old: the age used whole-second time() against a fractional mtime, so a
	# temp written this second looked as if it came from the future.
	my $root = tempdir(CLEANUP => 1);
	my $temp = File::Spec->catfile($root, '.filesync-tmp-new');
	open my $fh, '>', $temp or die $!;
	close $fh;
	App::FileSync::Scan::clean_stale_temps(root => $root, max_age => 0);
	ok(!-e $temp, 'removed');
};

subtest 'Delta: block sizes and offsets stay within what a peer accepts' => sub {
	# Old: files of 4 GiB and more got blocks over 1 MiB, which the server
	# refuses, so every delta pull of them failed; signatures went past the
	# 4 GiB reach of a copy record; diff used any block length it was given.
	is(App::FileSync::Delta::block_size(2**42), 1024 * 1024, 'a huge file: 1 MiB blocks');
	my $path = File::Spec->catfile(tempdir(CLEANUP => 1), 'f');
	open my $fh, '>:raw', $path or die $!;
	print {$fh} 'x' x (2 * $App::FileSync::Delta::MIN_SIZE + 8192);
	close $fh;
	{
		local $App::FileSync::Delta::MAX_OFFSET = 3 * 1024 + 1;
		is(scalar @{ App::FileSync::Delta::signature($path, 1024)->{blocks} }, 3, 'no block past the reach');
	}
	open my $spool, '+>', undef or die $!;
	throws_ok { App::FileSync::Delta::diff($path, { blocklen => '1.5', blocks => [] }, $spool) } qr/\ADelta: bad block length '1\.5'/, 'a fractional block length';
};

subtest 'Protocol: a decompression bomb is refused while inflating' => sub {
	# Old: the whole payload was inflated in one call before its size was
	# checked, so a small frame could make the reader allocate gigabytes.
	my $real = \&Compress::Raw::Zlib::inflateStream::inflate;
	my $largest = 0;
	no warnings 'redefine';
	local *Compress::Raw::Zlib::inflateStream::inflate = sub {
		my $status = $real->(@_);
		$largest = length $_[2] if length $_[2] > $largest;
		return $status;
	};
	use warnings 'redefine';
	my ($bomb) = @{ App::FileSync::Protocol::_deflate("\0" x (16 * 1024 * 1024)) };
	my $p = App::FileSync::Protocol->new(in => \*STDIN, out => \*STDOUT);
	local $App::FileSync::Protocol::MAX_INFLATED = 1024 * 1024;
	throws_ok { $p->_inflate($bomb) } qr/\AProtocol: compressed payload expands beyond the limit/, 'refused';
	cmp_ok($largest, '<=', 2 * 1024 * 1024, 'never inflating much past the limit');
};

subtest 'App::FileSync: an impossible date is a catalogued error' => sub {
	# Old: Time::Local's croak escaped, with its location.
	throws_ok { App::FileSync::parse_since('2026-02-30') } qr/\ABad --since '2026-02-30' \(use YYYY-MM-DD or an epoch\)/, 'when.bad';
};

subtest 'App::FileSync: conflict_name fits a long extension in 255 bytes' => sub {
	# Old: the extension was always kept whole, so a long one gave a name
	# no filesystem would create.
	my $name = App::FileSync::conflict_name('a.' . 'x' x 240, 'c' x 64, 0);
	cmp_ok(length $name, '<=', 255, 'short enough');
	ok((App::FileSync::validate_relpath($name))[0], 'and valid');
};

subtest 'Config: load_repo and save_repo refuse a hostile repo name' => sub {
	# Old: the name was joined to the server root as given.
	my $root = tempdir(CLEANUP => 1);
	throws_ok { App::FileSync::Config::load_repo($root, '../x') } qr/\ABad repo name: /, 'load_repo';
	throws_ok { App::FileSync::Config::save_repo($root, '../x', {}) } qr/\ABad repo name: /, 'save_repo';
};

subtest 'Trash: hostile paths and impossible buckets' => sub {
	# Old: move_to_trash and versions joined "../x" to the bucket as given;
	# a directory named like an impossible date made every prune die; a
	# bucket File::Path could not remove was reported as removed.
	my $root = tempdir(CLEANUP => 1);
	throws_ok { App::FileSync::Trash::versions(root => $root, rel => '../x') } qr/\AUnsafe path '\.\.\/x'/, 'versions';
	make_path(File::Spec->catdir($root, qw(2020 02 31)));
	lives_ok { App::FileSync::Trash::prune(root => $root, days => 1) } 'an impossible date does not stop prune';
	no warnings 'redefine';
	local *App::FileSync::Trash::remove_tree = sub { return 0 };
	use warnings 'redefine';
	my $stuck = tempdir(CLEANUP => 1);
	make_path(File::Spec->catdir($stuck, qw(2020 01 01)));
	is_deeply(App::FileSync::Trash::prune(root => $stuck, days => 1), [], 'a bucket that stays is not reported as removed');
};

subtest 'Settings: a bare settings file name finds universal beside it' => sub {
	# Old: splitpath gave an empty directory, so it looked for /universal.json.
	my $dir = tempdir(CLEANUP => 1);
	for my $name (qw(app.json universal.json)) {
		open my $fh, '>', File::Spec->catfile($dir, $name) or die $!;
		print {$fh} "{}\n";
		close $fh;
	}
	my $cwd = Cwd::getcwd();
	chdir $dir or die $!;
	my $found = App::FileSync::Settings::_universal_file('app.json');
	chdir $cwd or die $!;
	is($found, File::Spec->catfile('.', 'universal.json'), 'found');
};

subtest 'Admin: restore into the master refuses a symlinked directory' => sub {
	# Old: the destination was built with catfile, so a symlinked directory
	# in the master let the restored file land outside it.
	my $env = TestSync->new_env();
	my $outside = tempdir(CLEANUP => 1);
	my $store = App::FileSync::Store->new(root => $env->{server}, repo => 'docs');
	plan skip_all => 'no symlinks' unless eval { symlink $outside, File::Spec->catfile($store->master_dir(), 'linked') };
	my $trashed = File::Spec->catfile($store->trash_dir(), qw(2026 01 01 linked b.txt));
	make_path(File::Basename::dirname($trashed));
	open my $fh, '>', $trashed or die $!;
	close $fh;
	my $admin = App::FileSync::Admin->new(root => $env->{server});
	throws_ok { $admin->restore(repo => 'docs', path => 'linked/b.txt') } qr/\ARefusing to write through symlinked directory /, 'refused';
	ok(!-e File::Spec->catfile($outside, 'b.txt'), 'nothing outside the master');
};

subtest 'Server: put and delta check the fields that reach chmod and utime' => sub {
	# Old: only the manifest's m and mode were checked; a put could carry
	# any string to chmod, utime and the index every client pulls from.
	my $env = TestSync->new_env();
	$env->write_file(client => 'a.txt', 'a');
	my $hash = Digest::SHA::sha256_hex('a');
	# session() has sent the manifest and the plan pushes a.txt.
	my $conn = session($env);
	my $reply = call($conn, { cmd => 'put', p => 'a.txt', s => 1, h => $hash, m => 1, mode => 'rwx' });
	is($reply->{error}, "Bad 'mode' for 'a.txt'", 'a junk mode is refused');
};

subtest 'Server: a symlink in the master is never sent' => sub {
	# Old: _file_stat followed links, so a link appearing between the plan
	# and the read sent whatever it pointed at.
	my $env = TestSync->new_env();
	my $store = App::FileSync::Store->new(root => $env->{server}, repo => 'docs');
	my $server = App::FileSync::Server->new(root => $env->{server}, repo => 'docs', client => 'test-1', role => 'client',
		connection => App::FileSync::Protocol->new(in => \*STDIN, out => \*STDOUT), logger => Log::Abstraction->new(level => 'error', logger => []));
	my $link = File::Spec->catfile($store->master_dir(), 'evil');
	plan skip_all => 'no symlinks' unless eval { symlink $INC{'App/FileSync.pm'}, $link };
	throws_ok { $server->_file_stat($link, 'evil') } qr/\ACannot send 'evil': not a regular file/, 'refused';
};

subtest 'Client: a pull never goes through a symlinked directory' => sub {
	# Old: _abs only checked the path's text, so another client's file under
	# a name that is a symlink here was written wherever the link points.
	my $env = TestSync->new_env();
	my $outside = tempdir(CLEANUP => 1);
	plan skip_all => 'no symlinks' unless eval { symlink $outside, File::Spec->catfile($env->{client}, 'linked') };
	$env->write_file(server => 'linked/planted.txt', 'x');
	App::FileSync::Admin->new(root => $env->{server})->reindex(repo => 'docs');
	open my $saved, '>&', \*STDERR or die $!;
	open STDERR, '>', File::Spec->devnull() or die $!;
	my $ok = eval { $env->sync(quiet => 1); 1 };
	my $error = $@;
	open STDERR, '>&', $saved or die $!;
	ok(!$ok, 'the sync fails');
	like(strip_location($error), qr/\ARefusing to go through symlinked directory /, 'saying why');
	ok(!-e File::Spec->catfile($outside, 'planted.txt'), 'nothing outside the root');
};

subtest 'CLI: commands refuse arguments they do not take' => sub {
	# Old: sync, status, init and several admin commands ignored them, so
	# "filesync sync docs" synced every repo and "client forget pc laptop"
	# forgot only pc.
	throws_ok { App::FileSync::CLI::_client_sync('docs') } qr/\Async: unexpected arguments: docs/, 'filesync sync NAME';
	throws_ok { App::FileSync::CLI::_client_status('docs') } qr/\Astatus: unexpected arguments: docs/, 'filesync status NAME';
	my $admin = App::FileSync::Admin->new(root => tempdir(CLEANUP => 1), logger => Log::Abstraction->new(level => 'error', logger => []));
	throws_ok { App::FileSync::CLI::_admin_client_forget($admin, 'pc', 'laptop', '--repo', 'docs') } qr/\Aclient forget: unexpected arguments: laptop/, 'client forget A B';
	throws_ok { App::FileSync::CLI::_admin_repo_list($admin, 'x') } qr/\Arepo list: unexpected arguments: x/, 'repo list X';
};

# --- 0.003.0 follow-up: set-id bits, upload fields, unreadable trees, -------
# --- line length and wide characters ----------------------------------------

subtest 'Modes: setuid and setgid are never carried' => sub {
	# Old: MODE_MASK was 07777, so a client could push a set-id program that
	# every other client then installed with those bits.
	plan skip_all => 'no POSIX modes' if $^O eq 'MSWin32';
	my $dir = tempdir(CLEANUP => 1);
	my $temp = File::Spec->catfile($dir, 'temp');
	open my $fh, '>', $temp or die $!;
	close $fh;
	my $target = App::FileSync::IO::install_file($temp, File::Spec->catfile($dir, 'prog'), undef, oct(6755));
	is((stat $target)[2] & oct(7777), oct(755), 'installed without the set-id bits');
	chmod oct(4755), $target;
	my $scan = App::FileSync::Scan::scan(root => $dir);
	is($scan->{manifest}{prog}{mode}, oct(755), 'and a set-id file is described without them');
};

subtest 'Server: a put must announce its size and hash' => sub {
	# Old: s and h were optional on a put, so an upload had no size limit and
	# nothing checked what arrived.
	my $env = TestSync->new_env();
	$env->write_file(client => 'a.txt', 'a');
	my $hash = Digest::SHA::sha256_hex('a');
	for my $missing (qw(s h)) {
		my $conn = session($env);	# its plan pushes a.txt
		my %put = (cmd => 'put', p => 'a.txt', s => 1, h => $hash, m => 1, mode => 420);
		delete $put{$missing};
		is(call($conn, \%put)->{error}, "Bad '$missing' for 'a.txt'", "a put without $missing is refused");
	}
};

subtest 'Client: an unreadable directory is never taken for a deletion' => sub {
	# Old: a directory the scan could not read was left out of the manifest,
	# so the plan deleted its files from the server, and from every client.
	plan skip_all => 'root reads everything' if $> == 0 || $^O eq 'MSWin32';
	my $env = TestSync->new_env();
	$env->write_file(client => 'locked/a.txt', 'a');
	$env->write_file(client => 'locked/b.txt', 'b');
	# Enough other files that the server's delete limit (10%) lets the plan
	# through: the client must catch it itself, with --force as well.
	$env->write_file(client => "other/$_.txt", $_) for 1 .. 30;
	$env->sync(quiet => 1);
	my $locked = File::Spec->catdir($env->{client}, 'locked');
	chmod 0, $locked;
	open my $saved, '>&', \*STDERR or die $!;
	open STDERR, '>', File::Spec->devnull() or die $!;
	my $ok = eval { $env->sync(quiet => 1, force => 1); 1 };
	my $error = strip_location($@);
	open STDERR, '>&', $saved or die $!;
	chmod 0700, $locked;
	ok(!$ok, 'the sync stops');
	like($error, qr/\ARefusing to delete 2 paths, such as 'locked\/a\.txt', from the server: 'locked' could not be read here \(cannot read directory: /,
		'saying which directory and why');
	ok($env->exists_in(server => 'locked/a.txt'), 'and the server keeps the files');
};

subtest 'Protocol: a control line has a length limit' => sub {
	# Old: read_line had no cap, so a peer that never sent a newline grew the
	# buffer until memory ran out.
	my $path = File::Spec->catfile(tempdir(CLEANUP => 1), 'wire');
	open my $out, '>:raw', $path or die $!;
	print {$out} 'x' x 5000;
	close $out;
	open my $in, '<:raw', $path or die $!;
	my $p = App::FileSync::Protocol->new(in => $in, out => \*STDOUT);
	local $App::FileSync::Protocol::MAX_LINE = 1000;
	throws_ok { $p->read_line() } qr/\AProtocol: a message from the peer is longer than 1000 bytes/, 'refused';
};

subtest 'JSON: a wide character is escaped, not printed as UTF-8' => sub {
	# Old: utf8(0) text with a character above 255 warned "Wide character" when
	# printed, and the line went out as UTF-8, changing a Latin-1 byte in the
	# same message.
	my $text = App::FileSync::json_encode({ p => "caf\xe9", w => "\x{263a}" });
	unlike($text, qr/[^\x00-\x7f]/, 'all ASCII');
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	open my $null, '>', File::Spec->devnull() or die $!;
	print {$null} $text;
	close $null;
	is_deeply(\@warnings, [], 'no warning');
	is(App::FileSync::json_decode($text)->{p}, "caf\xe9", 'the Latin-1 byte survives');
	is(App::FileSync::json_encode({ p => "caf\xe9" }), qq({"p":"caf\xe9"}), 'text without wide characters is unchanged');
};

subtest 'IO: open_file refuses a pipe mode instead of running a command' => sub {
	# Old: any mode went to open(), so open_file("touch $file", '-|') ran
	# the "path" through the shell and created $file.
	my $dir = tempdir(CLEANUP => 1);
	my $marker = File::Spec->catfile($dir, 'ran');
	throws_ok { App::FileSync::IO::open_file("echo > $marker", '-|') } qr/Unknown open\(\) mode '-\|'/, 'refused';
	ok(!-e $marker, 'nothing ran');
	ok(App::FileSync::IO::open_file($0, '<:raw'), 'a mode with a layer still works');
};

subtest 'IO: read_text of a directory is io.read' => sub {
	# Old: a directory opens for reading on Unix, and read_text died with
	# autodie's "Can't close(GLOB(0x...)) filehandle", which is uncatalogued.
	plan skip_all => 'Windows cannot open a directory as a file' if $^O eq 'MSWin32';
	my $dir = tempdir(CLEANUP => 1);
	my $reason = do { local $! = Errno::EISDIR(); "$!" };
	throws_ok { App::FileSync::IO::read_text($dir) } qr/\ACannot read \Q$dir\E: \Q$reason\E/, 'catalogued';
};

subtest 'Args: NaN no longer turns off the deletion guard' => sub {
	# Old: NaN passed min => 0, max => 100, and "deletions > NaN" is false,
	# so max_delete_percent => 'nan' allowed every deletion.
	throws_ok { App::FileSync::Merge::check_delete_limit(deletions => 1000, base_size => 1000, max_delete_percent => 'nan') }
		qr/'max_delete_percent' must be a number, not 'nan'/, 'refused';
};

subtest 'Args: an odd-length argument list is a catalogued error' => sub {
	# Old: Params::Get died with "Usage: Params::Get->App::FileSync::Args::named()".
	throws_ok { App::FileSync::Lock::acquire('/tmp/x.lock') } qr/\ALock::acquire: arguments must be a hashref or name => value pairs/, 'one value';
};

subtest 'Validation: digits from other scripts are not digits' => sub {
	# Old: \d matched "\x{663}" (Arabic-Indic three), which Perl numifies as
	# 0, so it passed as an epoch, a date, a block count and a length.
	my $three = "\x{663}";
	throws_ok { App::FileSync::parse_since($three) } qr/\ABad --since/, 'parse_since';
	is(App::FileSync::Snapshot::is_date("$three$three$three$three-$three$three-$three$three"), 0, 'is_date');
	is(App::FileSync::Trash::date_of("/t/$three$three$three$three/$three$three/$three$three/x"), undef, 'date_of');
	throws_ok { App::FileSync::Delta::decode_signature('', $three) } qr/\ABad signature block count/, 'decode_signature';
	# Old: a 400-digit epoch became Inf.
	throws_ok { App::FileSync::parse_since('9' x 400) } qr/\ABad --since/, 'an epoch too long to be exact';
};

subtest 'conflict_name: a trimmed stem stays valid UTF-8' => sub {
	# Old: the stem was cut at a byte count, splitting a two-byte character;
	# macOS refuses a file name that is not valid UTF-8.
	my $name = App::FileSync::conflict_name(("\xc3\xa9" x 150) . '.txt', 'pc', 0);
	ok(utf8::decode(my $copy = $name), 'valid UTF-8');
};

subtest 'ReDoS: strip_location and Ignore patterns stay linear' => sub {
	# Old: strip_location's "(?:\t[^\n]*\n?)*" tried every split of a run of
	# tabs, and "*a*a...*c" globs retried every split of the path; both took
	# minutes on inputs of a few hundred bytes.
	local $SIG{ALRM} = sub { die "timed out\n" };
	alarm 10;
	my $text = App::FileSync::I18N::strip_location("boom\n at x line 1.\n" . ("\t\t" x 50_000) . "x\ny");
	my $ignore = App::FileSync::Ignore->new(patterns => [ ('*a' x 30) . '*c' ]);
	my $matched = $ignore->match(('a' x 29) . ('b' x 50) . 'c');
	alarm 0;
	like($text, qr/\Aboom/, 'strip_location finishes');
	is($matched, 0, 'the glob finishes, with the right answer');
	is(App::FileSync::Ignore->new(patterns => [ '*a*b' ])->match('xaxb'), 1, '... and still matches what it should');
};

subtest 'Ignore: blanks before a "!" do not stop it negating' => sub {
	# Old: the "!" was looked for before the blanks were trimmed, so
	# "  !keep.log" became a pattern for a file named "!keep.log".
	my $ignore = App::FileSync::Ignore->new(patterns => [ '*.log', '  !keep.log  ' ]);
	is($ignore->match('keep.log'), 0, 're-included');
	is($ignore->match('other.log'), 1, 'the rest still ignored');
};

subtest 'JSON: decoding undef fails without a warning' => sub {
	# Old: "Use of uninitialized value in subroutine entry" came first.
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	dies_ok { App::FileSync::json_decode(undef) } 'still an error';
	is_deeply(\@warnings, [], 'no warning');
};

subtest 'Scan: a file written while it is hashed is unknown, not mis-described' => sub {
	# Old: size and mtime from before the read went with the hash of what
	# was read, an entry no upload could satisfy.
	my $root = tempdir(CLEANUP => 1);
	my $file = File::Spec->catfile($root, 'grows.log');
	open my $fh, '>', $file or die $!;
	print {$fh} "one\n";
	close $fh;
	my $real = \&Digest::SHA::addfile;
	no warnings 'redefine';
	local *Digest::SHA::addfile = sub {
		open my $more, '>>', $file or die $!;
		print {$more} "two\n";
		close $more;
		utime($T0, $T0, $file);
		return $real->(@_);
	};
	my $scan = App::FileSync::Scan::scan(root => $root);
	ok(!exists $scan->{manifest}{'grows.log'}, 'not in the manifest');
	ok($scan->{unreadable}{'grows.log'}, 'unknown this run');
};

subtest 'Server: an upload that fails to install leaves no temporary' => sub {
	# Old: the upload was already out of {uploads}, so a failure after the
	# hash check (here, the rename) left its temporary in the master.
	my $root = tempdir(CLEANUP => 1);
	my $admin = App::FileSync::Admin->new(root => $root, logger => Log::Abstraction->new(logger => []));
	$admin->repo_create(name => 'docs');
	my $server = App::FileSync::Server->new(root => $root, repo => 'docs', client => 'pc', role => 'client',
		connection => bless({}, 'Regression::NoConnection'), logger => Log::Abstraction->new(logger => []));
	$server->{store} = App::FileSync::Store->new(root => $root, repo => 'docs');
	my $upload = $server->_open_upload('a.txt', { s => 1, h => Digest::SHA::sha256_hex('x') });
	delete $server->{uploads}{'a.txt'};
	print { $upload->{fh} } 'x';
	$upload->{sha}->add('x');
	$upload->{got} = 1;
	no warnings 'redefine';
	local *App::FileSync::Store::commit_temp = sub { die "rename refused\n" };
	throws_ok { $server->_commit_upload('a.txt', $upload) } qr/\Arename refused/, 'the failure is raised';
	ok(!-e $upload->{temp}, 'the temporary is gone');
};

subtest 'Path limits are in bytes, even for a character string' => sub {
	# Old: a character string was measured in characters, so 64 four-byte
	# emoji (256 bytes) passed the 255-byte component limit.
	my ($ok) = App::FileSync::validate_relpath("\x{1F600}" x 64);
	ok(!$ok, 'a 256-byte component of characters is too long');
	($ok) = App::FileSync::validate_relpath("\x{1F600}" x 63);
	ok($ok, 'a 252-byte one is not');
};

subtest 'conflict_name trims a character string to 200 bytes' => sub {
	# Old: it was cut to 200 characters, so 100 emoji gave a 433-byte name.
	my $name = App::FileSync::conflict_name(("\x{1F600}" x 100) . '.txt', 'pc', 0);
	my $bytes = $name;
	utf8::encode($bytes);
	cmp_ok(length $bytes, '<=', 200, 'within 200 bytes');
	ok(utf8::is_utf8($name), 'still a character string');
};

subtest 'Dates before 1970, or with a year under 1000, are refused' => sub {
	# Old: Time::Local::timegm read "0050" as 2050 and "0999" as 2899, and
	# "1969-12-31" gave a negative epoch.
	for my $date (qw(0050-01-01 0999-01-01 1969-12-31)) {
		throws_ok { App::FileSync::parse_since($date) } qr/\ABad --since '\Q$date\E'/, $date;
	}
	is(App::FileSync::parse_since('1970-01-01'), 0, '1970-01-01 is still the epoch');
};

subtest 'Protocol: a line just past MAX_LINE is refused' => sub {
	# Old: the limit was checked only between reads, so a line that ended
	# within the same 64 KiB read was accepted however long it was.
	local $App::FileSync::Protocol::MAX_LINE = 4;
	my $path = File::Spec->catfile(tempdir(CLEANUP => 1), 'wire');
	open my $fh, '>', $path or die $!;
	print {$fh} "12345\n";
	close $fh;
	open my $in, '<', $path or die $!;
	open my $out, '>', File::Spec->devnull() or die $!;
	throws_ok { App::FileSync::Protocol->new(in => $in, out => $out)->read_line() } qr/\AProtocol: a message from the peer is longer than 4 bytes/, 'refused';
};

subtest 'filesync-admin log shows a hostile client\'s escape sequences as text' => sub {
	# Old: a path a client sent, quoted in a journalled error, reached the
	# administrator's terminal with its ESC sequences intact, so a client
	# could retitle the window, clear the screen or rewrite earlier lines.
	my $root = tempdir(CLEANUP => 1);
	App::FileSync::Admin->new(root => $root, logger => Log::Abstraction->new(logger => []))->repo_create(name => 'docs');
	App::FileSync::Store->new(root => $root, repo => 'docs')->journal({ action => 'session', client => 'pc', result => 'error', exit => 1,
		error => "Read of unplanned path 'x\e[2J\xc2\x9by'" });
	local $ENV{FILESYNC_ROOT} = $root;
	my $output = `$^X -Ilib bin/filesync-admin log docs 2>&1`;
	like($output, qr/'x\\x\{1b\}\[2J\\x\{9b\}y'/, 'shown escaped');
	unlike($output, qr/\e|\xc2\x9b/, 'nothing raw');
};

subtest 'Client: a file created locally after the scan is not overwritten by a pull' => sub {
	# Old: the plan, made from the scan, pulled the master's a.txt over
	# whatever was saved there since, and the user's file was lost without
	# even a copy in the local trash.
	my $env = TestSync->new_env();
	$env->write_file(server => 'a.txt', "master\n");
	my $real = \&App::FileSync::Client::_pull;
	no warnings 'redefine';
	local *App::FileSync::Client::_pull = sub { $env->write_file(client => 'a.txt', "mine\n"); $real->(@_) };
	throws_ok { $env->sync() } qr/\A'a\.txt' changed here while the sync was running/, 'refused';
	is($env->read_file(client => 'a.txt'), "mine\n", 'the local file is kept');
};

subtest 'IO::install_file: a failure before the rename removes the temporary file' => sub {
	# Old: only a failed rename removed it; a failure clearing the target
	# (or setting the mtime) left the temporary file in the tree.
	my $dir = tempdir(CLEANUP => 1);
	my ($fh, $temp) = @{ App::FileSync::IO::temp_file($dir) };
	print {$fh} "new\n";
	close $fh;
	no warnings 'redefine';
	local *App::FileSync::IO::clear_target = sub { die "refused\n" };
	throws_ok { App::FileSync::IO::install_file($temp, File::Spec->catfile($dir, 'target')) } qr/\Arefused\n\z/, 'the error is raised unchanged';
	ok(!-e $temp, 'the temporary file is gone');
};

subtest 'Server: done before the plan is refused, and the base is kept' => sub {
	# Old: a done straight after the hello finished the session and saved an
	# empty base, so the next sync took every file for new.
	my $env = TestSync->new_env();
	$env->write_file(client => 'a.txt', "a\n");
	$env->sync();
	my $session = session($env, upto => 'hello');
	is(call($session, { cmd => 'done' })->{error}, "Command 'done' is not allowed at this point in the session", 'refused');
	ok(App::FileSync::Store->new(root => $env->{server}, repo => 'docs')->load_base('test-1')->{'a.txt'}, 'the base still lists a.txt');
};

subtest 'Server: a second plan, or a manifest after the plan, is refused' => sub {
	# Old: both were accepted, and a second plan replaced the first part way
	# through the session.
	my $env = TestSync->new_env();
	$env->write_file(client => 'a.txt', "a\n");
	for my $late ({ cmd => 'plan' }, { cmd => 'manifest', entries => [] }) {
		is(call(session($env), $late)->{error}, "Command '$late->{cmd}' is not allowed at this point in the session", "$late->{cmd} refused");
	}
};

subtest 'Server: whole-file records are refused inside a delta upload' => sub {
	# Old: _chunk and _chunk_end took any open upload, a delta's included.
	my $env = TestSync->new_env();
	$env->write_file(client => 'a.txt', 'a');
	my $hash = Digest::SHA::sha256_hex('a');
	my $session = session($env);
	call($session, { cmd => 'delta', p => 'a.txt', s => 1, h => $hash });
	is(call($session, { cmd => 'chunk_end', p => 'a.txt' })->{error}, "Data for 'a.txt' without a put", 'refused');
};

subtest 'Server: a path takes one change per session' => sub {
	# Old: a second put or ack of a planned path was served again; a second
	# ack of a conflict the master won journalled the conflict twice.
	my $env = TestSync->new_env();
	$env->write_file(client => 'a.txt', 'a');
	my $hash = Digest::SHA::sha256_hex('a');
	my $session = session($env);
	my %put = (cmd => 'put', p => 'a.txt', s => 1, h => $hash, m => 1);
	call($session, \%put);
	call($session, { cmd => 'chunk', p => 'a.txt' }, 'a');
	call($session, { cmd => 'chunk_end', p => 'a.txt' });
	is(call($session, \%put)->{error}, "'a.txt' has already been changed in this session", 'a second put is refused');
};

subtest 'Server: the first message must be a hello' => sub {
	# Old: any first message carrying the pinned fields was taken as the hello.
	my $env = TestSync->new_env();
	my $transport = App::FileSync::Transport::Local->new(root => $env->{server}, repo => 'docs', client => 'test-1');
	my $conn = App::FileSync::Protocol->new(in => $transport->reader(), out => $transport->writer());
	$conn->send({ cmd => 'manifest', proto => 2, client => 'test-1', role => 'client', repo => 'docs' });
	is($conn->recv()->{error}, "Command 'manifest' is not allowed at this point in the session", 'refused');
	$transport->close();
};

subtest 'Client: an ssh that exits before the hello is reported, not fatal' => sub {
	# Old: when ssh failed at once (here, before the client wrote its hello),
	# the write raised SIGPIPE and the client died silently with exit 141,
	# never showing ssh's own diagnostic.
	plan skip_all => 'Windows has no SIGPIPE and cannot run a #! script' if $^O eq 'MSWin32';
	my $env = TestSync->new_env();
	my $ssh = File::Spec->catfile($env->{base}, 'failing-ssh');
	open my $stub, '>', $ssh;
	print {$stub} "#!$^X\nprint STDERR qq{Permission denied (publickey).\\n};\nexit 255;\n";
	close $stub;
	chmod oct('755'), $ssh;

	my $config = App::FileSync::Config::load_client($env->{config_path});
	$config->{ssh}{command} = $ssh;
	$config->{repos}{docs} = { %{ $config->{repos}{docs} }, transport => 'ssh', server => 'filesync@example.test', remote_repo => 'docs' };
	delete $config->{repos}{docs}{server_root};
	App::FileSync::Config::save_client($config, $env->{config_path});

	# Make the race certain: the client writes only once ssh has gone.
	my $original = \&App::FileSync::Client::_transport;
	no warnings 'redefine';
	local *App::FileSync::Client::_transport = sub {
		my $transport = $original->(@_);
		waitpid($transport->{pid}, 0);
		return $transport;
	};
	local $SIG{PIPE} = 'DEFAULT';
	my $error = '';
	eval { $env->sync(); 1 } or $error = $@;
	like($error, qr/Permission denied \(publickey\)/, "ssh's diagnostic is raised");
};

subtest 'Delta: the weak sums stay exact integers on a 32-bit Perl' => sub {
	# Old: the sums were masked every 64 KiB, by when b had passed 2**32.  A
	# 32-bit Perl then held it as a floating-point number, and & on that gave
	# 0xffff..., not the low bits, so every weak sum of a block over 64 KiB
	# was wrong and no block matched (a CPAN Testers FAIL on armv6l).  The
	# worst case for one slice, all 0xff bytes after sums of 0xffff, must
	# stay below 2**31.
	require Math::BigInt;
	my $n = Math::BigInt->new($App::FileSync::Delta::SUM_SLICE);
	my $half = Math::BigInt->new(0xffff);
	my $worst = $half + $n * $half + $n * ($n + 1) / 2 * 255;
	ok($worst < Math::BigInt->new(2)**31, "a slice of $n bytes keeps b below 2**31 ($worst)");
};

subtest 'Ignore: a repo with its own ignore list still skips temporary files and the marker' => sub {
	# Old: repo create --ignore replaced the whole default list, including
	# .filesync-tmp-* and .filesync-root.  A sync killed mid-transfer (a
	# reboot) leaves a temporary file beside its target, on the client or in
	# the master; the next sync, within the hour before the stale-temp sweep,
	# pushed or pulled it as an ordinary file to every client, and the client's
	# root marker went to the master too.
	my $env = TestSync->new_env(ignore => ['*.bak']);
	$env->write_file(client => 'a.txt', "a\n");
	$env->write_file(client => 'sub/.filesync-tmp-Client1234', "half a pulled file\n");
	$env->write_file(server => '.filesync-tmp-Server1234', "half an upload\n");
	$env->write_file(server => 'deep/.filesync-tmp-Server5678', "half an upload\n");

	my $result = $env->sync();
	is($result->{exit}, 0, 'the sync succeeds');
	is($result->{summary}{pushed}, 2, 'and pushes only a.txt and the directory the client temp sits in');
	is($result->{summary}{pulled}, 1, 'and pulls only the directory the master temp sits in');
	ok($env->exists_in(server => 'a.txt'), 'a.txt reached the master');
	ok(!$env->exists_in(server => '.filesync-root'), 'the root marker did not');
	ok(!$env->exists_in(server => 'sub/.filesync-tmp-Client1234'), "the client's temporary file did not");
	ok(!$env->exists_in(client => '.filesync-tmp-Server1234'), "nor did the master's reach the client");
	ok(!$env->exists_in(client => 'deep/.filesync-tmp-Server5678'), '(nor one in a subdirectory)');

	my $hello = session($env, upto => 'hello');
	my $ignore = App::FileSync::Ignore->new(patterns => $hello->{hello}{policy}{ignore} || []);
	$hello->{transport}->close();
	ok($ignore->match('x/.filesync-tmp-abc') && $ignore->match('.filesync-root') && !$ignore->match('a.txt'),
		'the policy sent to clients names the reserved patterns, for older clients');
	is_deeply(App::FileSync::Config::load_repo($env->{server}, 'docs')->{ignore}, ['*.bak'], 'the stored list is unchanged');
	is(App::FileSync::Admin->new(root => $env->{server})->verify(repo => 'docs')->{ok}, 1, 'verify does not report the temporary files as drift');
};

subtest 'Durability: files reach the disk before the base that records them' => sub {
	# Old: nothing was flushed to the disk.  After a power cut the base (or
	# the client's cache) could survive while a file it described came back
	# empty or old, and the next sync then copied that damaged file over the
	# good copy on the other side, with no conflict and no trash copy; or an
	# empty master.json or base refused every session until repaired.
	my $env = TestSync->new_env();
	$env->write_file(client => 'a.txt', "a\n", $T0);
	$env->sync();
	$env->write_file(client => 'a.txt', "a, edited\n", $T0 + 10);
	$env->write_file(client => 'new/b.txt', "b\n", $T0 + 10);
	$env->write_file(server => 'c.txt', "c\n", $T0 + 10);

	my $log = File::Spec->catfile(tempdir(CLEANUP => 1), 'trace');
	my $t_lib = Cwd::abs_path('t/lib');
	my $result = do {
		local $ENV{PERL5OPT} = join ' ', grep { defined && length } $ENV{PERL5OPT}, "-I$t_lib", '-MSyncTrace';
		local $ENV{FILESYNC_SYNC_TRACE} = $log;
		SyncTrace::start($log);
		my $request = \&App::FileSync::Client::_request;
		no warnings 'redefine';
		local *App::FileSync::Client::_request = sub {
			SyncTrace::note("request $_[2]{cmd} " . ($_[2]{p} // ''));
			goto &{$request};
		};
		$env->sync();
	};
	is($result->{exit}, 0, 'the sync succeeds');
	is_deeply([ @{ $result->{summary} }{qw(pushed pulled)} ], [ 2, 1 ], 'pushing a.txt and new/b.txt, and pulling c.txt');

	my @events = @{ SyncTrace::events($log) };
	my @server = map { $_->[1] } grep { $_->[0] != $$ } @events;
	my @client = map { $_->[1] } grep { $_->[0] == $$ } @events;
	ok(scalar @server, 'the server was traced');

	my $master = File::Spec->catdir($env->{server}, 'master', 'docs');
	my $store = App::FileSync::Store->new(root => $env->{server}, repo => 'docs');
	my $find = sub {
		my ($list, $re, $from) = @_;
		my ($at) = grep { $list->[$_] =~ $re } ($from // 0) .. $#{$list};
		return $at // -1;
	};
	my %barrier = (
		# The server's base, and the client's "done", which lets the server
		# write it: what they record must be on the disk before them.
		server => $find->(\@server, qr/\Arename \S+ \Q${\ $store->base_path('test-1') }\E\z/),
		client => $find->(\@client, qr/\Arequest done /),
	);
	for my $side ([ server => \@server ], [ client => \@client ]) {
		my ($name, $list) = @{$side};
		cmp_ok($barrier{$name}, '>', 0, "$name: the record was written");
		my @renames = grep { $list->[$_] =~ /\Arename \S+ \S+\z/ && $_ < $barrier{$name} } 0 .. $#{$list};
		ok(scalar @renames, "$name: files were installed before it");
		my @unflushed = grep { $_ == 0 || $list->[ $_ - 1 ] ne 'file ' . ($list->[$_] =~ /\Arename (\S+)/)[0] } @renames;
		is_deeply([ @{$list}[@unflushed] ], [], "$name: each file is flushed before its rename");
		my @no_dir = grep {
			my ($to) = $list->[$_] =~ /\Arename \S+ (\S+)\z/;
			my $dir = $find->($list, qr/\Adir \Q${\ File::Basename::dirname($to) }\E\z/, $_ + 1);
			$dir < 0 || $dir > $barrier{$name};
		} @renames;
		is_deeply([ @{$list}[@no_dir] ], [], "$name: and its directory after it, before the record");
	}
	cmp_ok($find->(\@server, qr/\Arename \S+ \Q$master\E[\\\/]/), '>=', 0, 'server: pushed files were installed in the master');
	my $index = $find->(\@server, qr/\Arename \S+ \Q${\ $store->index_path() }\E\z/);
	cmp_ok($index, '>', $find->(\@server, qr/\Adir \Q$master\E[\\\/]new\z/), 'server: the index too is written after the directories are flushed');
	cmp_ok($find->(\@server, qr/\Adir \Q$master\E\z/), '<', $barrier{server}, "server: the new directory's parent is flushed before the base");
	my $pulled = $env->client_path('c.txt');
	cmp_ok($find->(\@client, qr/\Arename \S+ \Q$pulled\E\z/), '>=', 0, 'client: the pulled file was installed');
	cmp_ok($find->(\@client, qr/\Arename \S+ \Q${\ App::FileSync::Client->new(config => App::FileSync::Config::load_client($env->{config_path}), name => 'docs')->cache_path() }\E\z/),
		'>', $barrier{client}, 'client: and its cache is written after done');
};

done_testing();
