#!/usr/bin/env perl
# State transition tests for the server's session, against the STATE
# DIAGRAM in the POD of App::FileSync::Server.  Every documented edge is
# driven, every undocumented one is attempted, and each subtest is named
# after the edge it checks.
#
# The server runs in this process: Server->run is given a scripted
# connection (a queue of requests; every reply is kept), over a real repo
# made with App::FileSync::Admin.  That reaches each state exactly, which a
# real client never would for the illegal edges, and the store, journal and
# master are the real ones, so side effects are checked on disk.
#
# Writing the diagram down found five edges the code allowed but the design
# does not; they are fixed rather than marked, so no "FSM Discrepancy"
# TODO remains (see Changes):
#	- Open -> done -> Finished: a done before any plan saved an empty base,
#	  so the next sync took every file for new;
#	- Planned -> manifest and Planned -> plan: a second plan replaced the
#	  first part way through;
#	- Hello -> any message: the first message was not checked to be a hello;
#	- Delta -> chunk / chunk_end: whole-file records went into a delta;
#	- Applied -> put / delta / mkdir / del / ack: a path changed twice (a
#	  second ack journalled a conflict twice).
#
# Time: the server reads CORE::time, which Test::Mockingbird::TimeTravel
# does not replace.  The time-driven edges (stale temporaries, expired
# trash) are driven by rewinding the frozen clock, creating the temporary
# or trashing the file "then", and letting the session open in real time:
# the age the server sees is exactly the warp, with no sleeping.
#
# Private subs (Server internals reached through run) are fine here because
# Sub::Private allows them under HARNESS_ACTIVE; run with prove.

use strict;
use warnings;

use Digest::SHA qw(sha256_hex);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use lib "$Bin/lib";
use Log::Abstraction;
use Readonly;
use Test::Mockingbird::TimeTravel qw(now freeze_time rewind_time restore_all);
use Test::Most;
use Test::Returns;

use App::FileSync::Platform;
use App::FileSync qw(json_decode);
use App::FileSync::Admin;
use App::FileSync::Constants qw($EXIT_OK $EXIT_FATAL $EXIT_LOCKED $EXIT_WARNINGS $STALE_TEMP_SECONDS $TEMP_PREFIX $TRASH_DAYS);
use App::FileSync::Delta;
use App::FileSync::I18N qw(message);
use App::FileSync::Lock;
use App::FileSync::Merge;
use App::FileSync::Server;
use App::FileSync::Store;

Readonly my %CONFIG => (
	repo        => 'docs',
	client      => 'pc',
	stranger    => 'stranger',
	role        => 'client',
	other_role  => 'replica',
	max_deletes => 1,
	seconds_per_day => 24 * 60 * 60,
	margin      => 60,		# seconds of slack for the real clock moving on
	big         => 2 * $App::FileSync::Delta::MIN_SIZE,
	edit_at     => 100,		# where the client's copy of the big file differs
	closed      => 'connection closed',
);

Readonly my %TEXT => (
	one    => "version one\n",
	two    => "version two, longer\n",
	master => "the master's version\n",
	extra  => "appended\n",
);

Readonly my $REPLY => { type => 'hashref' };

freeze_time(time);

# ---------------------------------------------------------------------------
# A scripted connection: requests come from a queue (a request may carry
# _payload, the bytes after its header); every reply is kept.  An empty
# queue is the client closing the connection.
# ---------------------------------------------------------------------------

{
	package Transition::Connection;

	sub new { my ($class, @requests) = @_; return bless { queue => [ @requests ], sent => [], received => 0 }, $class }
	sub recv {
		my ($self) = @_;
		my $next = shift @{ $self->{queue} } or die "$CONFIG{closed}\n";
		my %copy = %{$next};
		$self->{pending} = delete $copy{_payload};
		return \%copy;
	}
	sub read_data { my ($self) = @_; my $bytes = delete $self->{pending} // ''; $self->{received} += length $bytes; return $bytes }
	sub read_bytes { my ($self, $length) = @_; $self->{received} += $length; delete $self->{pending}; return "\0" x $length }
	sub send { my ($self, $message) = @_; push @{ $self->{sent} }, $message; return 1 }
	sub send_data { my ($self, $message, $bytes) = @_; push @{ $self->{sent} }, { %{$message}, _bytes => $bytes }; return 1 }
	sub bytes_received { return $_[0]{received} }
	sub transport_failed { return 0 }
}

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# A new server root holding repo docs, with pc allowed.
sub fresh {
	my (%repo) = @_;
	my $root = tempdir(CLEANUP => 1);
	my $admin = App::FileSync::Admin->new(root => $root, logger => Log::Abstraction->new(logger => []));
	$admin->repo_create(name => $CONFIG{repo}, %repo);
	$admin->client_allow(repo => $CONFIG{repo}, client => $CONFIG{client});
	return $root;
}

sub store_of {
	my ($root) = @_;
	return App::FileSync::Store->new(root => $root, repo => $CONFIG{repo});
}

# Run one whole session; returns { ok, replies, last, phase }.
sub serve {
	my ($root, @requests) = @_;
	my %pin = (client => $CONFIG{client}, role => $CONFIG{role});
	%pin = (%pin, %{ shift @requests }) if ref $requests[0] eq 'HASH' && $requests[0]{_pin};
	delete $pin{_pin};
	my $conn = Transition::Connection->new(@requests);
	my $server = App::FileSync::Server->new(root => $root, repo => $CONFIG{repo}, %pin, connection => $conn,
		logger => Log::Abstraction->new(logger => []));
	my $ok = $server->run();
	# Only the phase is kept: the server object holds the repo lock.
	return { ok => $ok, replies => $conn->{sent}, last => $conn->{sent}[-1], phase => $server->{phase} };
}

sub hello {
	my (%override) = @_;
	return { cmd => 'hello', proto => $App::FileSync::Server::PROTO, repo => $CONFIG{repo},
		client => $CONFIG{client}, role => $CONFIG{role}, %override };
}

# A manifest entry for a file with these bytes.
sub entry {
	my ($rel, $bytes, $mtime) = @_;
	return { p => $rel, t => 'f', s => length $bytes, h => sha256_hex($bytes), m => $mtime // now(), mode => oct(644) };
}

sub manifest {
	my (@entries) = @_;
	return { cmd => 'manifest', entries => [ @entries ] };
}

# hello, the manifest and the plan: a session in Planned.
sub planned {
	my (@entries) = @_;
	return (hello(), manifest(@entries), { cmd => 'plan' });
}

# The requests of a whole-file upload of $bytes.
sub put_file {
	my ($rel, $bytes, %extra) = @_;
	my $e = entry($rel, $bytes);
	return (
		{ cmd => 'put', p => $rel, s => $e->{s}, h => $e->{h}, m => $e->{m}, mode => $e->{mode}, %extra },
		{ cmd => 'chunk', p => $rel, len => length $bytes, _payload => $bytes },
		{ cmd => 'chunk_end', p => $rel },
	);
}

sub master_path {
	my ($root, $rel) = @_;
	return File::Spec->catfile(store_of($root)->master_dir(), split m{/}, $rel);
}

sub write_master {
	my ($root, $rel, $bytes, $mtime) = @_;
	my $path = master_path($root, $rel);
	make_path(File::Basename::dirname($path));
	open my $fh, '>:raw', $path or die "Cannot write $path: $!";
	print {$fh} $bytes;
	close $fh;
	utime($mtime, $mtime, $path) if defined $mtime;
	return $path;
}

sub read_master {
	my ($root, $rel) = @_;
	open my $fh, '<:raw', master_path($root, $rel) or return undef;	## no critic (Subroutines::ProhibitExplicitReturnUndef)
	local $/;
	my $bytes = <$fh>;
	close $fh;
	return $bytes;
}

# The base the server keeps for pc; undef when none was saved.
sub base_of {
	my ($root) = @_;
	my $store = store_of($root);
	return -e $store->base_path($CONFIG{client}) ? $store->load_base($CONFIG{client}) : undef;
}

# Seed the server's base for pc, as if an earlier session had saved it.
sub seed_base {
	my ($root, @entries) = @_;
	store_of($root)->save_base($CONFIG{client}, { map { my %e = %{$_}; (delete $e{p}) => \%e } @entries });
	return 1;
}

sub journal {
	my ($root) = @_;
	my $dir = File::Spec->catdir(store_of($root)->meta_dir(), 'journal');
	return [] unless -d $dir;
	opendir my $dh, $dir or die $!;
	my @events;
	for my $name (sort grep { /\.jsonl\z/ } readdir $dh) {
		open my $fh, '<', File::Spec->catfile($dir, $name) or die $!;
		push @events, map { json_decode($_) } grep { /\S/ } <$fh>;
		close $fh;
	}
	closedir $dh;
	return \@events;
}

sub temps_in {
	my ($root) = @_;
	my @found;
	my @queue = (store_of($root)->master_dir());
	while (my $dir = shift @queue) {
		opendir my $dh, $dir or next;
		for my $name (grep { $_ ne '.' && $_ ne '..' } readdir $dh) {
			my $path = File::Spec->catfile($dir, $name);
			push @queue, $path if -d $path;
			push @found, $name if index($name, $TEMP_PREFIX) == 0;
		}
		closedir $dh;
	}
	return \@found;
}

# A failed session: run returned 0 and the last reply is the fatal error.
sub failed_with {
	my ($result, $expected, $label) = @_;
	is($result->{ok}, 0, "$label: run returns 0");
	is($result->{last}{fatal}, 1, "$label: the last reply is fatal");
	is($result->{last}{error}, $expected, "$label: $expected");
	return 1;
}

# The illegal edge from a state is trapped, and the state's persistent
# data (base, index, master) is unchanged.
sub trapped {
	my ($root, $requests, $expected, $label) = @_;
	my %before = (base => base_of($root), index => store_of($root)->load_index());
	my $result = serve($root, @{$requests});
	failed_with($result, $expected, $label);
	is_deeply(base_of($root), $before{base}, "$label: the base is unchanged");
	is_deeply(store_of($root)->load_index(), $before{index}, "$label: the index is unchanged");
	is_deeply(temps_in($root), [], "$label: no temporary file is left");
	return $result;
}

# ===========================================================================
# The session
# ===========================================================================

subtest 'State: Hello -> Trigger: hello -> State: Open' => sub {
	my $root = fresh();
	my $result = serve($root, hello());
	my $open = $result->{replies}[0];
	returns_ok($open, $REPLY, 'a reply');
	is($open->{ok}, 1, 'the hello is accepted');
	is($open->{proto}, $App::FileSync::Server::PROTO, 'with the protocol');
	is_deeply([ sort keys %{ $open->{policy} } ], [ sort qw(ignore trash_days max_deletes max_delete_percent) ], 'and the policy');
};

subtest 'State: Hello -> Trigger: a first message that is not a hello -> State: Failed' => sub {
	my $root = fresh();
	for my $first (manifest(), { cmd => 'done' }, { %{ hello() }, cmd => undef }) {
		my $command = $first->{cmd} // '';
		my $result = serve($root, $first);
		failed_with($result, message('server.out_of_order', { command => $command }), "first message '$command'");
	}
	is_deeply(journal($root), [], 'the repo was never opened, so nothing is journalled');
};

subtest 'State: Hello -> Trigger: a hello failing a check -> State: Failed' => sub {
	my $root = fresh();
	failed_with(serve($root, hello(proto => 1)), message('server.proto'), 'an old protocol');
	failed_with(serve($root, hello(client => $CONFIG{stranger})),
		message('server.pinned', { field => 'client', expected => $CONFIG{client}, given => $CONFIG{stranger} }), 'a hello for another client');
	failed_with(serve($root, { _pin => 1, client => $CONFIG{stranger} }, hello(client => $CONFIG{stranger})),
		message('server.not_allowed', { client => $CONFIG{stranger}, repo => $CONFIG{repo} }), 'a client not on the list');
	failed_with(serve($root, { _pin => 1, role => $CONFIG{other_role} }, hello(role => $CONFIG{other_role})),
		message('server.wrong_role', { client => $CONFIG{client}, registered => $CONFIG{role}, asked => $CONFIG{other_role} }), 'the wrong role');

	# Another session holds the repo lock.
	my $lock = App::FileSync::Lock::acquire(path => store_of($root)->lock_path(), nonblock => 1);
	my $result = serve($root, hello());
	failed_with($result, message('server.locked', { repo => $CONFIG{repo} }), 'locked');
	is($result->{last}{code}, 'locked', 'locked: with the code the client retries on');
	is(journal($root)->[-1]{exit}, $EXIT_LOCKED, 'locked: journalled with exit 2');
	close $lock;
};

subtest 'State: Open -> Trigger: manifest -> State: Open' => sub {
	my $root = fresh();
	# Two parts; the plan sees both, so the session stayed in Open.
	my $result = serve($root, hello(), manifest(entry('a.txt', $TEXT{one})), manifest(entry('b.txt', $TEXT{two})), { cmd => 'plan' });
	is_deeply([ map { $_->{ok} } @{ $result->{replies} }[1, 2] ], [ 1, 1 ], 'each part is accepted');
	is_deeply([ sort map { "$_->{a} $_->{p}" } @{ $result->{replies}[3]{actions} } ], [ 'push a.txt', 'push b.txt' ], 'and the plan covers both');
};

subtest 'State: Open -> Trigger: plan -> State: Planned' => sub {
	my $root = fresh();
	write_master($root, 'm.txt', $TEXT{master});
	my $result = serve($root, planned(entry('a.txt', $TEXT{one})));
	my $plan = $result->{replies}[2];
	is($plan->{ok}, 1, 'the plan is sent');
	is_deeply([ sort map { "$_->{a} $_->{p}" } @{ $plan->{actions} } ], [ 'pull m.txt', 'push a.txt' ], 'with its actions');
	is($result->{phase}, 'planned', 'the session is in Planned');
	ok((grep { $_->{action} eq 'plan' } @{ journal($root) }), 'the plan is journalled');
};

subtest 'State: Open -> Trigger: a plan the delete guard refuses -> State: Failed' => sub {
	my $root = fresh(max_deletes => $CONFIG{max_deletes});
	my @files = map { entry("$_.txt", $_) } qw(a b c);
	write_master($root, $_->{p}, $_->{p} =~ s/\.txt\z//r, $_->{m}) for @files;
	seed_base($root, @files);
	my $config = store_of($root)->config();
	my $reason = App::FileSync::Merge::check_delete_limit(
		deletions => scalar @files, base_size => scalar @files, max_deletes => $CONFIG{max_deletes},
		max_delete_percent => $config->{max_delete_percent}, force => 0,
	);
	# The client sends an empty manifest: every file looks deleted there.
	trapped($root, [ hello(), manifest(), { cmd => 'plan' } ], message('server.refused', { reason => $reason }), 'the guard');
	is(read_master($root, 'a.txt'), 'a', 'nothing was deleted from the master');
};

subtest 'State: Open -> Trigger: done -> State: Failed' => sub {
	my $root = fresh();
	my $kept = entry('a.txt', $TEXT{one});
	write_master($root, 'a.txt', $TEXT{one}, $kept->{m});
	seed_base($root, $kept);
	# Old: this finished the session and saved an empty base for the client.
	trapped($root, [ hello(), { cmd => 'done' } ], message('server.out_of_order', { command => 'done' }), 'done before the plan');
	ok(base_of($root)->{'a.txt'}, 'the client\'s base still lists its file');
};

subtest 'State: Open -> Trigger: a transfer -> State: Failed' => sub {
	my $root = fresh();
	my %edge = (
		get       => [ { cmd => 'get', p => 'a.txt' }, message('server.unplanned', { what => message('server.op.read'), path => 'a.txt' }) ],
		put       => [ (put_file('a.txt', $TEXT{one}))[0], message('server.unplanned', { what => message('server.op.write'), path => 'a.txt' }) ],
		chunk     => [ { cmd => 'chunk', p => 'a.txt', len => 1, _payload => 'x' }, message('server.no_put', { path => 'a.txt' }) ],
		dlit      => [ { cmd => 'dlit', p => 'a.txt', len => 1, _payload => 'x' }, message('server.no_delta', { path => 'a.txt' }) ],
		dop       => [ { cmd => 'dop', p => 'a.txt' }, message('server.no_signature', { path => 'a.txt' }) ],
		del       => [ { cmd => 'del', p => 'a.txt' }, message('server.unplanned', { what => message('server.op.delete'), path => 'a.txt' }) ],
	);
	for my $command (sort keys %edge) {
		my ($request, $expected) = @{ $edge{$command} };
		trapped($root, [ hello(), manifest(), $request ], $expected, "$command before the plan");
	}
};

subtest 'State: Planned -> Trigger: manifest or plan -> State: Failed' => sub {
	my $root = fresh();
	for my $late (manifest(entry('b.txt', $TEXT{two})), { cmd => 'plan' }) {
		trapped($root, [ planned(entry('a.txt', $TEXT{one})), $late ],
			message('server.out_of_order', { command => $late->{cmd} }), "$late->{cmd} after the plan");
	}
	is(scalar(grep { $_->{action} eq 'plan' } @{ journal($root) }), 2, 'each session journalled one plan, not two');
};

subtest 'State: Planned -> Trigger: done, every path applied -> State: Finished' => sub {
	my $root = fresh();
	# Record the directory flushes and renames, to check the side effect
	# "changed directories flushed, then index and base saved".
	my (@events, $result);
	{
		my %original = map { $_ => \&{"App::FileSync::IO::$_"} } qw(_sync_dir _rename_or_discard);
		no strict 'refs';	## no critic (TestingAndDebugging::ProhibitNoStrict)
		no warnings 'redefine';
		local *{'App::FileSync::IO::_sync_dir'} = sub { push @events, "dir $_[0]"; goto &{ $original{_sync_dir} } };
		local *{'App::FileSync::IO::_rename_or_discard'} = sub { push @events, "rename $_[1]"; goto &{ $original{_rename_or_discard} } };
		$result = serve($root, planned(entry('a.txt', $TEXT{one})), put_file('a.txt', $TEXT{one}), { cmd => 'done' });
	}
	my $store = store_of($root);
	my ($installed, $flushed, $index, $base) = map {
		my $want = $_;
		my ($at) = grep { $events[$_] eq $want } 0 .. $#events;
		$at // -1;
	} 'rename ' . $store->abs_path('a.txt'), 'dir ' . $store->master_dir(), 'rename ' . $store->index_path(), 'rename ' . $store->base_path($CONFIG{client});
	ok($installed >= 0 && $flushed > $installed, "the master's directory is flushed after a.txt is installed")
		or diag(explain(\@events));
	ok($flushed < $index && $flushed < $base, 'and before the index and base are written');
	is($result->{ok}, 1, 'run returns 1');
	is_deeply($result->{last}, { ok => 1, summary => { pulled => 0, pushed => 1, deleted => 0, conflicts => 0 } }, 'the summary is sent');
	is(base_of($root)->{'a.txt'}{h}, sha256_hex($TEXT{one}), 'the base is saved');
	is(store_of($root)->load_index()->{'a.txt'}{h}, sha256_hex($TEXT{one}), 'so is the index');
	my $session = journal($root)->[-1];
	is_deeply([ @{$session}{qw(action result exit)} ], [ 'session', 'ok', $EXIT_OK ], 'journalled as a good session');

	# A session with nothing to do finishes too.
	my $empty_root = fresh();
	my $empty = serve($empty_root, planned(), { cmd => 'done' });
	is($empty->{ok}, 1, 'an empty plan finishes');
	is_deeply(base_of($empty_root), {}, 'and saves an empty base');
};

subtest 'State: Planned -> Trigger: done after a conflict -> State: Finished (exit 3)' => sub {
	my $root = fresh();
	my $old = entry('c.txt', $TEXT{one}, now() - 2 * $CONFIG{margin});
	seed_base($root, $old);
	write_master($root, 'c.txt', $TEXT{master}, now());
	# The client changed it earlier than the master did: the master wins.
	my $result = serve($root, planned(entry('c.txt', $TEXT{two}, now() - $CONFIG{margin})),
		{ cmd => 'get', p => 'c.txt' }, { %{ entry('c.txt', $TEXT{master}) }, cmd => 'ack' }, { cmd => 'done' });
	is($result->{ok}, 1, 'the session finishes');
	is($result->{last}{summary}{conflicts}, 1, 'with one conflict');
	is(journal($root)->[-1]{exit}, $EXIT_WARNINGS, 'journalled with exit 3');
};

subtest 'State: Planned -> Trigger: done, a path not applied -> State: Failed' => sub {
	my $root = fresh();
	trapped($root, [ planned(entry('a.txt', $TEXT{one}), entry('b.txt', $TEXT{two})), put_file('a.txt', $TEXT{one}), { cmd => 'done' } ],
		message('server.unfinished', { paths => 'b.txt' }), 'b.txt never sent');
	is(base_of($root), undef, 'no base was saved');
	is(journal($root)->[-1]{exit}, $EXIT_FATAL, 'the failure is journalled with exit 1');
};

subtest 'State: Planned (dry run) -> Trigger: done -> State: Finished, nothing saved' => sub {
	my $root = fresh();
	my $result = serve($root, hello(dry_run => 1), manifest(entry('a.txt', $TEXT{one})), { cmd => 'plan' }, { cmd => 'done' });
	is($result->{ok}, 1, 'a dry run finishes without applying its plan');
	is(base_of($root), undef, 'no base is saved');
	is_deeply(journal($root), [], 'and nothing is journalled');
};

subtest 'State: any -> Trigger: an unknown command, or EOF -> State: Failed' => sub {
	my $root = fresh();
	trapped($root, [ hello(), { cmd => 'format_disk' } ], message('server.unknown', { command => 'format_disk' }), 'unknown in Open');
	trapped($root, [ planned(), { cmd => 'format_disk' } ], message('server.unknown', { command => 'format_disk' }), 'unknown in Planned');

	# The client goes away in the middle of an upload.
	my $e = entry('a.txt', $TEXT{one});
	my $result = trapped($root, [ planned($e), (put_file('a.txt', $TEXT{one}))[0] ], $CONFIG{closed}, 'EOF while Receiving');
	is(journal($root)->[-1]{result}, 'error', 'the failed session is journalled');
};

# ===========================================================================
# Each planned path
# ===========================================================================

subtest 'State: Planned -> Trigger: put, chunk, chunk_end -> State: Applied' => sub {
	my $root = fresh();
	my $bytes = $TEXT{two};
	my $half = int(length($bytes) / 2);
	my $e = entry('a.txt', $bytes);
	my $result = serve($root, planned($e),
		{ cmd => 'put', p => 'a.txt', s => $e->{s}, h => $e->{h}, m => $e->{m} },
		{ cmd => 'chunk', p => 'a.txt', len => $half, _payload => substr($bytes, 0, $half) },
		{ cmd => 'chunk', p => 'a.txt', len => length($bytes) - $half, _payload => substr($bytes, $half) },
		{ cmd => 'chunk_end', p => 'a.txt' },
		{ cmd => 'done' });
	is_deeply([ map { $_->{off} } @{ $result->{replies} }[3 .. 5] ], [ 0, $half, length $bytes ], 'put opens at 0, each chunk moves the offset (Receiving)');
	is_deeply($result->{replies}[6], { ok => 1 }, 'chunk_end installs it (Applied)');
	is(read_master($root, 'a.txt'), $bytes, 'the master has it');
	ok((grep { $_->{action} eq 'push' && $_->{path} eq 'a.txt' } @{ journal($root) }), 'journalled as a push');
	is($result->{ok}, 1, 'and done finds the path applied');
};

subtest 'State: Planned -> Trigger: delta, dcopy, dlit, delta_end -> State: Applied' => sub {
	my $root = fresh();
	my $old = 'x' x $CONFIG{big};
	my $new = $old . $TEXT{extra};
	my $before = entry('big', $old, now() - $CONFIG{margin});
	write_master($root, 'big', $old, $before->{m});
	seed_base($root, $before);
	my $e = entry('big', $new);
	my $result = serve($root, planned($e),
		{ cmd => 'sig', p => 'big' },
		{ cmd => 'delta', p => 'big', s => $e->{s}, h => $e->{h}, m => $e->{m} },
		{ cmd => 'dcopy', p => 'big', off => 0, len => length $old },
		{ cmd => 'dlit', p => 'big', len => length $TEXT{extra}, _payload => $TEXT{extra} },
		{ cmd => 'delta_end', p => 'big' },
		{ cmd => 'done' });
	is($result->{replies}[3]{delta}, 1, 'sig offers a delta, changing nothing');
	is_deeply([ map { $_->{off} } @{ $result->{replies} }[5, 6] ], [ length $old, length $new ], 'dcopy and dlit move the offset (Delta)');
	is_deeply($result->{replies}[7], { ok => 1, delta => 1 }, 'delta_end installs it (Applied)');
	is(read_master($root, 'big'), $new, 'the master has the new version');
	ok((grep { $_->{action} eq 'push' && $_->{delta} } @{ journal($root) }), 'journalled as a delta push');
	is($result->{ok}, 1, 'and the session finishes');
};

subtest 'State: Planned -> Trigger: mkdir, del or ack -> State: Applied' => sub {
	my $root = fresh();
	my $gone = entry('gone.txt', $TEXT{one}, now() - $CONFIG{margin});
	my $dropped = entry('dropped.txt', $TEXT{two}, now() - $CONFIG{margin});
	seed_base($root, $gone, $dropped);
	write_master($root, 'gone.txt', $TEXT{one}, $gone->{m});	# the client deleted it: delete_remote
	write_master($root, 'new.txt', $TEXT{master});			# only the master has it: pull
	# dropped.txt: in the base and on the client, not in the master: delete_local.
	# Both deletions are every file the base knows: past the delete guard's
	# percentage, so the client passes --force.
	my $result = serve($root, hello(force => 1), manifest({ p => 'dir', t => 'd' }, $dropped), { cmd => 'plan' },
		{ cmd => 'mkdir', p => 'dir' },
		{ cmd => 'del', p => 'gone.txt' },
		{ cmd => 'get', p => 'new.txt' },
		{ %{ entry('new.txt', $TEXT{master}) }, cmd => 'ack' },
		{ cmd => 'ack', p => 'dropped.txt', deleted => 1 },
		{ cmd => 'done' });
	is($result->{ok}, 1, 'the session finishes, so every path was applied') or diag(explain($result->{replies}));
	ok(-d master_path($root, 'dir'), 'mkdir made the directory');
	ok(!defined read_master($root, 'gone.txt'), 'del moved the file out of the master');
	ok(-f $result->{replies}[4]{trash}, 'into the trash');
	my $base = base_of($root);
	is($base->{'new.txt'}{h}, sha256_hex($TEXT{master}), 'the ack recorded the pulled file');
	ok(!exists $base->{'dropped.txt'}, 'and the delete_local ack removed its entry');
};

subtest 'State: Planned -> Trigger: dsig, dop... -> State: Spooled -> Planned' => sub {
	my $root = fresh();
	my $master = 'y' x $CONFIG{big};
	my $local = $master;
	substr($local, $CONFIG{edit_at}, 1) = 'z';
	write_master($root, 'big', $master);
	my $before = entry('big', $local, now() - $CONFIG{margin});
	seed_base($root, $before);

	# The client signs its own old version, as Client::_pull_delta does.
	my $file = File::Spec->catfile(tempdir(CLEANUP => 1), 'big');
	open my $fh, '>:raw', $file or die $!;
	print {$fh} $local;
	close $fh;
	my $block = App::FileSync::Delta::block_size(length $local);
	my $signature = App::FileSync::Delta::signature($file, $block);
	my $encoded = App::FileSync::Delta::encode_signature($signature);

	my @ops = map { { cmd => 'dop', p => 'big' } } 1 .. scalar(@{ $signature->{blocks} }) + 2;
	my $result = serve($root, planned($before),
		{ cmd => 'dsig', p => 'big', s => length $local, b => $block, n => scalar @{ $signature->{blocks} }, len => length $encoded, _payload => $encoded },
		@ops);
	my @replies = @{ $result->{replies} }[3 .. $#{ $result->{replies} }];
	is($replies[0]{delta}, 1, 'dsig spools a delta (Spooled)');
	my ($end) = grep { $replies[$_]{done} } 1 .. $#replies;
	ok($end, 'dop runs to a done record');
	ok((grep { ($_->{op} // '') eq 'copy' } @replies[1 .. $end - 1]), 'serving copy records on the way');
	my $after = $replies[$end + 1];
	is($after->{error}, message('server.no_signature', { path => 'big' }), 'after done the spool is gone: back to Planned');
};

subtest 'State: Applied -> Trigger: a second change -> State: Failed' => sub {
	# Each change has its own session, so each starts from a clean Applied.
	my $e = entry('a.txt', $TEXT{one});
	# A file is its own unit, so a failed session still leaves it installed:
	# each case needs a new repo for a.txt to be planned again.
	my @applied_push = (planned($e), put_file('a.txt', $TEXT{one}));
	trapped(fresh(), [ @applied_push, put_file('a.txt', $TEXT{two}) ],
		message('server.applied', { path => 'a.txt' }), 'a second put');
	trapped(fresh(), [ @applied_push, { cmd => 'delta', p => 'a.txt', s => $e->{s}, h => $e->{h} } ],
		message('server.applied', { path => 'a.txt' }), 'a delta after the put');

	my $root = fresh();
	trapped($root, [ planned({ p => 'dir', t => 'd' }), { cmd => 'mkdir', p => 'dir' }, { cmd => 'mkdir', p => 'dir' } ],
		message('server.applied', { path => 'dir' }), 'a second mkdir');

	$root = fresh();
	my $gone = entry('gone.txt', $TEXT{one}, now() - $CONFIG{margin});
	seed_base($root, $gone);
	write_master($root, 'gone.txt', $TEXT{one}, $gone->{m});
	trapped($root, [ planned(), { cmd => 'del', p => 'gone.txt' }, { cmd => 'del', p => 'gone.txt' } ],
		message('server.applied', { path => 'gone.txt' }), 'a second del');

	# Old: a second ack of a conflict the master won journalled it twice.
	$root = fresh();
	my $old = entry('c.txt', $TEXT{one}, now() - 2 * $CONFIG{margin});
	seed_base($root, $old);
	write_master($root, 'c.txt', $TEXT{master}, now());
	my $ack = { %{ entry('c.txt', $TEXT{master}) }, cmd => 'ack' };
	trapped($root, [ planned(entry('c.txt', $TEXT{two}, now() - $CONFIG{margin})), { cmd => 'get', p => 'c.txt' }, $ack, $ack ],
		message('server.applied', { path => 'c.txt' }), 'a second ack');
	is(scalar(grep { $_->{action} eq 'conflict' } @{ journal($root) }), 1, 'the conflict is journalled once');
};

subtest 'State: Applied -> Trigger: a second put of a conflict the client won -> State: Failed, winner kept' => sub {
	my $root = fresh();
	my $old = entry('c.txt', $TEXT{one}, now() - 2 * $CONFIG{margin});
	seed_base($root, $old);
	write_master($root, 'c.txt', $TEXT{master}, now() - $CONFIG{margin});
	# The client's edit is newer: it wins, and the master's version moves aside.
	my $win = entry('c.txt', $TEXT{two}, now());
	my $result = serve($root, planned($win));
	my ($conflict) = @{ $result->{replies}[2]{actions} };
	my $loser = $conflict->{loser_name};

	trapped($root, [ planned($win), put_file('c.txt', $TEXT{two}), put_file('c.txt', $TEXT{two}) ],
		message('server.applied', { path => 'c.txt' }), 'the second put');
	is(read_master($root, 'c.txt'), $TEXT{two}, 'the winning version stays under the name');
	is(read_master($root, $loser), $TEXT{master}, 'and the master\'s version stays as the conflict copy');
};

subtest 'State: Applied -> Trigger: get or sig -> State: Applied (reads change nothing)' => sub {
	my $root = fresh();
	write_master($root, 'new.txt', $TEXT{master});
	my $e = entry('a.txt', $TEXT{one});
	my $result = serve($root, planned($e), put_file('a.txt', $TEXT{one}),
		{ cmd => 'sig', p => 'a.txt' },
		{ cmd => 'get', p => 'new.txt' }, { %{ entry('new.txt', $TEXT{master}) }, cmd => 'ack' },
		{ cmd => 'get', p => 'new.txt' },
		{ cmd => 'done' });
	is($result->{ok}, 1, 'the session still finishes');
	is_deeply($result->{replies}[6], { ok => 1, delta => 0 }, 'sig after the push is answered');
	is($result->{replies}[9]{_bytes}, $TEXT{master}, 'get after the ack is answered');
};

subtest 'State: Receiving or Delta -> Trigger: a record of the other kind -> State: Failed' => sub {
	my $root = fresh();
	my $e = entry('a.txt', $TEXT{one});
	my ($put) = put_file('a.txt', $TEXT{one});
	my $delta = { cmd => 'delta', p => 'a.txt', s => $e->{s}, h => $e->{h} };
	my %edge = (
		'Receiving -> put'       => [ $put, $put, message('server.busy', { path => 'a.txt' }) ],
		'Receiving -> delta'     => [ $put, $delta, message('server.busy', { path => 'a.txt' }) ],
		'Receiving -> dcopy'     => [ $put, { cmd => 'dcopy', p => 'a.txt', off => 0, len => 1 }, message('server.no_delta', { path => 'a.txt' }) ],
		'Receiving -> dlit'      => [ $put, { cmd => 'dlit', p => 'a.txt', len => 1, _payload => 'x' }, message('server.no_delta', { path => 'a.txt' }) ],
		'Receiving -> delta_end' => [ $put, { cmd => 'delta_end', p => 'a.txt' }, message('server.no_delta', { path => 'a.txt' }) ],
		'Delta -> put'           => [ $delta, $put, message('server.busy', { path => 'a.txt' }) ],
		# Old: whole-file records were accepted into a delta upload.
		'Delta -> chunk'         => [ $delta, { cmd => 'chunk', p => 'a.txt', len => 1, _payload => 'x' }, message('server.no_put', { path => 'a.txt' }) ],
		'Delta -> chunk_end'     => [ $delta, { cmd => 'chunk_end', p => 'a.txt' }, message('server.no_put', { path => 'a.txt' }) ],
	);
	for my $name (sort keys %edge) {
		my ($open, $next, $expected) = @{ $edge{$name} };
		trapped($root, [ planned($e), $open, $next ], $expected, $name);
		ok(!defined read_master($root, 'a.txt'), "$name: nothing installed");
	}
};

subtest 'State: Receiving -> Trigger: bytes that break the announcement -> State: Failed' => sub {
	my $root = fresh();
	my $e = entry('a.txt', $TEXT{one});
	my ($put) = put_file('a.txt', $TEXT{one});
	my $short = substr($TEXT{one}, 1);
	my $wrong = 'X' . $short;
	my %edge = (
		'too many bytes' => [ [ { cmd => 'chunk', p => 'a.txt', len => length($TEXT{one}) + 1, _payload => "$TEXT{one}!" } ],
			message('server.overflow', { path => 'a.txt' }) ],
		'too few bytes'  => [ [ { cmd => 'chunk', p => 'a.txt', len => length $short, _payload => $short }, { cmd => 'chunk_end', p => 'a.txt' } ],
			message('server.hash_mismatch', { path => 'a.txt', expected => $e->{h}, got => sha256_hex($short) }) ],
		'other bytes'    => [ [ { cmd => 'chunk', p => 'a.txt', len => length $wrong, _payload => $wrong }, { cmd => 'chunk_end', p => 'a.txt' } ],
			message('server.hash_mismatch', { path => 'a.txt', expected => $e->{h}, got => sha256_hex($wrong) }) ],
	);
	for my $name (sort keys %edge) {
		my ($records, $expected) = @{ $edge{$name} };
		trapped($root, [ planned($e), $put, @{$records} ], $expected, $name);
		ok(!defined read_master($root, 'a.txt'), "$name: nothing installed");
	}
};

# ===========================================================================
# Time-driven edges, taken when a session opens (Hello -> Open)
# ===========================================================================

subtest 'State: partial temporary -> Trigger: older than STALE_TEMP_SECONDS at open -> State: removed' => sub {
	my $root = fresh();
	my %temp;
	for my $age (qw(stale fresh)) {
		my $warp = $age eq 'stale' ? $STALE_TEMP_SECONDS : $STALE_TEMP_SECONDS - $CONFIG{margin};
		rewind_time($warp => 'seconds');
		$temp{$age} = write_master($root, "${TEMP_PREFIX}$age", 'partial', now());
		freeze_time(time);
	}
	serve($root, hello());
	ok(!-e $temp{stale}, 'a temporary STALE_TEMP_SECONDS old is removed');
	ok(-e $temp{fresh}, 'a younger one is left for the session that may still be writing it');
};

subtest 'State: trashed -> Trigger: trash_days old at open -> State: pruned (not on a dry run)' => sub {
	my $root = fresh();
	my $store = store_of($root);
	my $keep = $store->config()->{trash_days} // $TRASH_DAYS;
	my %trashed;
	for my $age (qw(expired kept)) {
		my $days = $age eq 'expired' ? $keep : $keep - 1;
		write_master($root, "$age.txt", $TEXT{one});
		rewind_time($days => 'days');
		$trashed{$age} = $store->move_to_trash("$age.txt", now());
		freeze_time(time);
	}

	serve($root, hello(dry_run => 1));
	ok(-e $trashed{expired}, 'a dry run prunes nothing');

	serve($root, hello());
	ok(!-e $trashed{expired}, "a version trashed trash_days ($keep) days ago is pruned");
	ok(-e $trashed{kept}, 'one trashed a day later is kept');
};

restore_all();

done_testing();
