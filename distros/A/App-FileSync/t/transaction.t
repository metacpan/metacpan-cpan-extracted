#!/usr/bin/env perl
# Transaction-flow tests.  App::FileSync has no database, but a sync is a
# transaction all the same, and this file walks it through its phases:
#
#	lock -> hello -> scan -> manifest -> plan -> apply each action -> done
#	     -> server commits index and base -> client commits its cache
#
# The commit points are the ones the code documents:
#	- each file is its own unit: a pushed file is installed by rename on the
#	  server, a pulled one by rename on the client, so no reader ever sees
#	  half a file;
#	- the session's state (the client's base on the server and the client's
#	  cache) is written only after "done".  The FORMAL SPECIFICATION of
#	  Client::sync says so: "sync raises => base' = base";
#	- a session that never reached "done" is journalled as a failure, and its
#	  partial uploads are discarded.
# So an interrupted sync is not undone file by file; it is repaired by the
# next sync, which sees the files already in place as unchanged.  The tests
# below check exactly that: the base and cache roll back, nothing half
# written is left behind, nothing is lost, and the next run converges.
#
# Mid-flight failures are injected with Test::Mockingbird on the client side.
# The server is a real child process (Transport::Local starts
# bin/filesync-server), so it sees each failure the way it would in real use:
# as the client going away mid-session.
#
# Time: the code reads CORE::time, which Test::Mockingbird::TimeTravel does
# not replace.  The frozen clock here gives the test's own edits fixed,
# ordered mtimes (which decide conflict winners), and the "pause between
# check and use" for the TOCTOU tests is a mock hook placed exactly between
# the scan (the check) and the step that acts on it (the use).
#
# Private subs are mocked by name; that works because Sub::Private allows it
# under HARNESS_ACTIVE, so run this file with prove, not perl.

use strict;
use warnings;

use Digest::SHA qw(sha256_hex);
use File::Spec;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Readonly;
use Test::Mockingbird;
use Test::Mockingbird::TimeTravel qw(now freeze_time advance_time restore_all);
use Test::Most;
use Test::Returns;

use App::FileSync::Platform;
use App::FileSync qw(json_decode);
use App::FileSync::Admin;
use App::FileSync::Config;
use App::FileSync::Constants qw($EXIT_OK $EXIT_FATAL $EXIT_LOCKED $EXIT_WARNINGS $TEMP_PREFIX);
use App::FileSync::I18N qw(message);
use App::FileSync::Store;
use TestSync;

Readonly my %CONFIG => (
	repo     => 'docs',
	client   => 'test-1',
	other    => 'test-2',
	start    => '2026-10-22T12:00:00Z',
	step     => 60,		# seconds between one edit and the next
	re_runs  => 3,		# how many times an idempotent sync is repeated
	injected => "injected failure\n",
);

Readonly my %TEXT => (
	one     => "first version\n",
	two     => "second version, longer\n",
	master  => "the master's version\n",
	local   => "edited here while the sync ran\n",
	precious => "created here while the sync ran\n",
);

Readonly my $RESULT_SCHEMA => {
	type   => 'hashref',
	schema => {
		repo    => { type => 'string' },
		ok      => { type => 'integer' },
		exit    => { type => 'integer' },
		summary  => { type => 'hashref' },
		warnings => { type => 'arrayref' },
		stats    => { type => 'hashref' },
	},
};

# Every edit in this file is stamped from the frozen clock, so mtimes are
# whole, known and strictly ordered whatever the machine's speed.
freeze_time($CONFIG{start});

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# The next mtime on the frozen clock.
sub tick {
	advance_time($CONFIG{step} => 'seconds');
	return now();
}

sub master_dir {
	my ($env) = @_;
	return File::Spec->catdir($env->{server}, 'master', $CONFIG{repo});
}

sub store_for {
	my ($env) = @_;
	return App::FileSync::Store->new(root => $env->{server}, repo => $CONFIG{repo});
}

# The base the server keeps for a client: undef when none has been saved.
sub saved_base {
	my ($env, $client) = @_;
	my $store = store_for($env);
	$client //= $CONFIG{client};
	return -e $store->base_path($client) ? $store->load_base($client) : undef;
}

# Every journal event, oldest first.
sub journal {
	my ($env) = @_;
	my $dir = $env->meta_path('journal');
	my @events;
	for my $rel (@{ $env->tree($dir) }) {
		open my $fh, '<', File::Spec->catfile($dir, $rel) or die "Cannot read $rel: $!";
		push @events, map { json_decode($_) } grep { /\S/ } <$fh>;
		close $fh;
	}
	return \@events;
}

# The events the journal gained after the first $from.
sub journal_since {
	my ($env, $from) = @_;
	my $events = journal($env);
	return [ @{$events}[$from .. $#{$events}] ];
}

sub actions_of {
	my ($events) = @_;
	return [ map { $_->{action} } @{$events} ];
}

# Temporary files left anywhere under $dir.
sub temps {
	my ($env, $dir) = @_;
	return [ grep { m{(?:\A|/)\Q$TEMP_PREFIX\E} } @{ $env->tree($dir) } ];
}

# The synced files on one side, without the root marker or temporaries.
sub files_on {
	my ($env, $dir) = @_;
	return [ grep { $_ ne '.filesync-root' && !m{(?:\A|/)\Q$TEMP_PREFIX\E} } @{ $env->tree($dir) } ];
}

# The contents of every synced file on one side, sorted.
sub contents_on {
	my ($env, $dir) = @_;
	return [ sort map {
		open my $fh, '<:raw', File::Spec->catfile($dir, split m{/}) or die "Cannot read $_: $!";
		local $/;
		my $text = <$fh>;
		close $fh;
		$text;
	} @{ files_on($env, $dir) } ];
}

# The invariant every committed session must leave: the master's index, the
# client's base on the server and the client's cache all describe the same
# files with the same hashes, and those hashes are the files' contents.
sub assert_committed {
	my ($env, $label) = @_;

	my $index = store_for($env)->load_index();
	my $base  = saved_base($env) || {};
	my $cache = $env->client->cache()->{entries};
	my %hash_of = map { $_ => sha256_hex($env->read_file(server => $_)) } @{ files_on($env, master_dir($env)) };

	is_deeply([ sort keys %{$index} ], [ sort keys %hash_of ], "$label: the index lists the master's files");
	is_deeply({ map { $_ => $index->{$_}{h} } keys %{$index} }, \%hash_of, "$label: the index hashes are the master's contents");
	is_deeply({ map { $_ => $base->{$_}{h} } keys %{$base} }, \%hash_of, "$label: the base matches the master");
	is_deeply({ map { $_ => $cache->{$_}{h} } keys %{$cache} }, \%hash_of, "$label: the cache matches the master");
	is_deeply(files_on($env, $env->{client}), [ sort keys %hash_of ], "$label: the client holds the same files");
	is_deeply(temps($env, master_dir($env)), [], "$label: no temporary file in the master");
	is_deeply(temps($env, $env->{client}), [], "$label: no temporary file in the client tree");
	return 1;
}

# A summary in which nothing moved.
sub idle {
	my ($result) = @_;
	return !grep { $result->{summary}{$_} } qw(pulled pushed deleted conflicts);
}

# A guard that makes the $nth call of $sub die with $error, after letting
# the earlier ones through.
sub fail_on_call {
	my ($sub, $nth, $error) = @_;
	my $real = \&{$sub};
	my $calls = 0;
	return mock_scoped $sub => sub { die $error if ++$calls == $nth; return $real->(@_) };
}

# A guard that dies when the client is about to send the request $cmd.
sub fail_on_request {
	my ($cmd, $error) = @_;
	my $real = \&App::FileSync::Client::_request;
	return mock_scoped 'App::FileSync::Client::_request' => sub {
		die $error if $_[2]{cmd} eq $cmd;
		return $real->(@_);
	};
}

# A second client of the same repo, with its own tree, home and config.
sub second_client {
	my ($env) = @_;

	my %other = map { $_ => File::Spec->catdir($env->{base}, "$CONFIG{other}-$_") } qw(root home);
	mkdir $_ or die "Cannot create $_: $!" for values %other;
	open my $marker, '>', File::Spec->catfile($other{root}, '.filesync-root') or die $!;
	print {$marker} "test marker\n";
	close $marker;

	App::FileSync::Admin->new(root => $env->{server})->client_allow(repo => $CONFIG{repo}, client => $CONFIG{other});

	my $config = App::FileSync::Config::default_client_config();
	$config->{client_id} = $CONFIG{other};
	$config->{repos}{ $CONFIG{repo} } = {
		root        => $other{root},
		remote_repo => $CONFIG{repo},
		transport   => 'local',
		server_root => $env->{server},
	};
	$other{config} = $config;
	$other{settings} = File::Spec->catfile($other{home}, 'settings.json');
	open my $settings, '>', $other{settings} or die $!;
	print {$settings} "{}\n";
	close $settings;

	return \%other;
}

# Run one sync as the second client.
sub sync_as {
	my ($other) = @_;
	local $ENV{FILESYNC_HOME} = $other->{home};
	local $ENV{FILESYNC_SETTINGS} = $other->{settings};
	return App::FileSync::Client->new(config => $other->{config}, name => $CONFIG{repo}, opts => {})->sync();
}

# The local root of the second client.
sub other_file {
	my ($other, $rel) = @_;
	open my $fh, '<:raw', File::Spec->catfile($other->{root}, $rel) or die "Cannot read $rel: $!";
	local $/;
	my $text = <$fh>;
	close $fh;
	return $text;
}

# ===========================================================================
# Phase 1: the whole lifecycle of one file, committed at every boundary
# ===========================================================================

subtest 'Lifecycle: create the repo, add, change, delete and restore a file' => sub {
	my $env = TestSync->new_env();

	# Created: an empty repo has an empty index, no base and no history.
	is_deeply(store_for($env)->load_index(), {}, 'created: the index is empty');
	is(saved_base($env), undef, 'created: no client has a base yet');
	is_deeply(journal($env), [], 'created: nothing is journalled');

	# Added: one push, then the three records agree.
	$env->write_file(client => 'a.txt', $TEXT{one}, tick());
	my $result = $env->sync();
	returns_ok($result, $RESULT_SCHEMA, 'added: the sync returns a result');
	is($result->{exit}, $EXIT_OK, 'added: exit 0');
	is($result->{summary}{pushed}, 1, 'added: one push');
	is($env->read_file(server => 'a.txt'), $TEXT{one}, 'added: the master holds it');
	assert_committed($env, 'added');
	is_deeply(actions_of(journal($env)), [qw(plan push session)], 'added: the journal reads plan, push, session');
	is(journal($env)->[-1]{result}, 'ok', 'added: and the session ended well');

	# Changed: the new version replaces the old in all three records.
	my $seen = scalar @{ journal($env) };
	$env->write_file(client => 'a.txt', $TEXT{two}, tick());
	$result = $env->sync();
	is($result->{summary}{pushed}, 1, 'changed: one push');
	assert_committed($env, 'changed');
	my ($push) = grep { $_->{action} eq 'push' } @{ journal_since($env, $seen) };
	is($push->{sha256}, sha256_hex($TEXT{two}), 'changed: the journal records the new hash');

	# Deleted: gone from the master and every record, kept in the trash.
	$seen = scalar @{ journal($env) };
	unlink $env->client_path('a.txt') or die $!;
	$result = $env->sync();
	is($result->{summary}{deleted}, 1, 'deleted: one deletion');
	ok(!$env->exists_in(server => 'a.txt'), 'deleted: not in the master');
	assert_committed($env, 'deleted');
	my ($delete) = grep { $_->{action} eq 'delete' } @{ journal_since($env, $seen) };
	ok($delete && -f $delete->{trash}, 'deleted: the journal names the trash copy, which exists');

	# Restored: the admin puts it back, and the next sync brings it home.
	App::FileSync::Admin->new(root => $env->{server})->restore(repo => $CONFIG{repo}, path => 'a.txt');
	is($env->read_file(server => 'a.txt'), $TEXT{two}, 'restored: the master has the last version');
	$result = $env->sync();
	is($result->{summary}{pulled}, 1, 'restored: one pull');
	is($env->read_file(client => 'a.txt'), $TEXT{two}, 'restored: the client has it again');
	assert_committed($env, 'restored');
};

# ===========================================================================
# Phase 2: mid-flight failures roll the session's state back
# ===========================================================================

subtest 'Rollback: a failure between two actions keeps the old base and cache' => sub {
	my $env = TestSync->new_env();
	$env->write_file(client => $_, "$_\n", tick()) for qw(a.txt b.txt c.txt);

	# The plan is a.txt, b.txt, c.txt; the second action never starts.
	{
		my $guard = fail_on_call('App::FileSync::Client::_apply', 2, $CONFIG{injected});
		throws_ok { $env->sync() } qr/\A\Q$CONFIG{injected}\E\z/, 'the injected failure ends the sync';
	}

	# Each file is its own unit: the one installed before the failure stays.
	is_deeply(files_on($env, master_dir($env)), ['a.txt'], 'the action that finished is kept in the master');
	is_deeply(temps($env, master_dir($env)), [], 'no partial upload is left in the master');

	# The session's state is not committed.
	is(saved_base($env), undef, 'the server saved no base for the failed session');
	is_deeply($env->client->cache()->{entries}, {}, 'the client saved no cache');

	# Both audit trails record the failed attempt.
	my $events = journal($env);
	is($events->[-1]{action}, 'session', 'the journal ends with the session');
	is($events->[-1]{result}, 'error', 'marked as an error');
	is($events->[-1]{exit}, $EXIT_FATAL, 'with exit 2');
	is($env->log()->{runs}[-1]{exit}, $EXIT_FATAL, 'the client run log says the same');

	# Repaired by the next sync: a.txt is already there, the rest go now.
	my $result = $env->sync();
	is($result->{summary}{pushed}, 2, 'the next sync pushes only what is missing');
	assert_committed($env, 'repaired');
};

subtest 'Rollback: an upload cut off before chunk_end keeps the old master version' => sub {
	my $env = TestSync->new_env();
	$env->write_file(client => 'f.txt', $TEXT{one}, tick());
	$env->sync();
	my $base_before = saved_base($env);

	$env->write_file(client => 'f.txt', $TEXT{two}, tick());
	{
		# The bytes are on the server, in a temporary file, when the client goes.
		my $guard = fail_on_request('chunk_end', $CONFIG{injected});
		throws_ok { $env->sync() } qr/\A\Q$CONFIG{injected}\E\z/, 'the upload is cut off';
	}

	is($env->read_file(server => 'f.txt'), $TEXT{one}, 'the master still has the old version');
	is_deeply(temps($env, master_dir($env)), [], 'and the partial upload was discarded');
	is_deeply(saved_base($env), $base_before, 'the base is the one from before');
	is(store_for($env)->load_index()->{'f.txt'}{h}, sha256_hex($TEXT{one}), 'so is the index');

	my $result = $env->sync();
	is($result->{summary}{pushed}, 1, 'the next sync sends it again');
	is($env->read_file(server => 'f.txt'), $TEXT{two}, 'and the new version arrives');
	assert_committed($env, 'resent');
};

subtest 'Rollback: a pull that arrives corrupted is discarded and not acknowledged' => sub {
	my $env = TestSync->new_env();
	$env->write_file(server => 'm.txt', $TEXT{master}, tick());

	my $bad = '0' x length sha256_hex('');
	{
		# Corrupt what the client computed, as a damaged transfer would.
		my $real = \&App::FileSync::Client::_receive;
		my $guard = mock_scoped 'App::FileSync::Client::_receive' => sub {
			my $receipt = $real->(@_);
			$receipt->{hash} = $bad;
			return $receipt;
		};
		my $expected = message('client.hash_mismatch', { path => 'm.txt', expected => sha256_hex($TEXT{master}), got => $bad });
		throws_ok { $env->sync() } qr/\A\Q$expected\E/, 'the mismatch is reported';
	}

	ok(!$env->exists_in(client => 'm.txt'), 'nothing was installed');
	is_deeply(temps($env, $env->{client}), [], 'and the received bytes were removed');
	is(saved_base($env), undef, 'the server recorded no base, so it does not think the client has it');

	is($env->sync()->{summary}{pulled}, 1, 'the next sync fetches it again');
	assert_committed($env, 'refetched');
};

subtest 'Rollback: a pulled file that cannot be installed leaves no temporary file' => sub {
	my $env = TestSync->new_env();
	$env->write_file(server => 'm.txt', $TEXT{master}, tick());

	{
		# The old file cannot be cleared away (a read-only directory, say).
		my $guard = mock_scoped 'App::FileSync::IO::clear_target' => sub { die $CONFIG{injected} };
		throws_ok { $env->sync() } qr/\A\Q$CONFIG{injected}\E\z/, 'the install failure ends the sync';
	}

	# Old: install_file removed its temporary only when the rename failed,
	# so this left a .filesync-tmp file in the user's tree.
	is_deeply(temps($env, $env->{client}), [], 'the temporary file was removed');
	ok(!$env->exists_in(client => 'm.txt'), 'nothing was installed');

	is($env->sync()->{summary}{pulled}, 1, 'the next sync installs it');
	assert_committed($env, 'installed');
};

subtest 'Rollback: a conflict cut off after the server moved its version aside loses nothing' => sub {
	my $env = TestSync->new_env();
	$env->write_file(client => 'c.txt', $TEXT{one}, tick());
	$env->sync();

	# Both sides change it; the client's edit is newer, so the client wins
	# and the server must first keep its own version as a conflict copy.
	$env->write_file(server => 'c.txt', $TEXT{master}, tick());
	$env->write_file(client => 'c.txt', $TEXT{local}, tick());
	{
		my $guard = fail_on_request('chunk_end', $CONFIG{injected});
		throws_ok { $env->sync() } qr/\A\Q$CONFIG{injected}\E\z/, 'the winning upload is cut off';
	}

	# The master's version was renamed, not overwritten; the client's is
	# still at home.  Both versions exist somewhere.
	is_deeply(contents_on($env, master_dir($env)), [ $TEXT{master} ], 'the master kept its version, as the conflict copy');
	is($env->read_file(client => 'c.txt'), $TEXT{local}, 'the client kept its version');

	my $result = $env->sync();
	ok($result->{ok}, 'the next sync completes');
	is_deeply(contents_on($env, master_dir($env)), [ sort @TEXT{qw(local master)} ], 'the master ends with both versions');
	is_deeply(contents_on($env, $env->{client}), [ sort @TEXT{qw(local master)} ], 'so does the client');
	is($env->read_file(server => 'c.txt'), $TEXT{local}, 'with the winner under the original name');
	assert_committed($env, 'converged');
	ok(idle($env->sync()), 'and there is nothing more to do');
};

# ===========================================================================
# Phase 3: idempotency
# ===========================================================================

subtest 'Idempotency: repeating a finished sync changes nothing' => sub {
	my $env = TestSync->new_env();
	$env->write_file(client => 'a.txt', $TEXT{one}, tick());
	$env->write_file(server => 'b.txt', $TEXT{master}, tick());
	$env->sync();

	my %before = (
		master => $env->snapshot(master_dir($env)),
		client => $env->snapshot($env->{client}),
		index  => store_for($env)->load_index(),
		base   => saved_base($env),
	);

	for my $run (1 .. $CONFIG{re_runs}) {
		my $seen = scalar @{ journal($env) };
		my $result = $env->sync();
		returns_ok($result, $RESULT_SCHEMA, "run $run: a result");
		is($result->{exit}, $EXIT_OK, "run $run: exit 0");
		ok(idle($result), "run $run: nothing moved");
		is_deeply(actions_of(journal_since($env, $seen)), [qw(plan session)], "run $run: the journal gains only plan and session");
	}

	is_deeply($env->snapshot(master_dir($env)), $before{master}, 'the master is byte for byte the same');
	is_deeply($env->snapshot($env->{client}), $before{client}, 'so is the client');
	is_deeply(store_for($env)->load_index(), $before{index}, 'so is the index');
	is_deeply(saved_base($env), $before{base}, 'so is the base');
};

subtest 'Idempotency: a resolved conflict is not resolved again' => sub {
	my $env = TestSync->new_env();
	$env->write_file(client => 'c.txt', $TEXT{one}, tick());
	$env->sync();
	$env->write_file(client => 'c.txt', $TEXT{local}, tick());
	$env->write_file(server => 'c.txt', $TEXT{master}, tick());

	my $result = $env->sync();
	is($result->{summary}{conflicts}, 1, 'the first sync resolves one conflict');
	is($result->{exit}, $EXIT_WARNINGS, 'and exits 3');
	# The side that lost keeps its version as a conflict copy, made during
	# the session after the plan was sent, so the copy reaches the other side
	# on the next sync.
	$result = $env->sync();
	is($result->{summary}{pulled} + $result->{summary}{pushed}, 1, 'the next sync carries the conflict copy across');
	is($result->{summary}{conflicts}, 0, 'without a new conflict');
	my $files = files_on($env, master_dir($env));
	is(scalar @{$files}, 2, 'leaving the winner and one conflict copy');

	for my $run (1 .. $CONFIG{re_runs}) {
		ok(idle($env->sync()), "run $run: no new conflict");
	}
	is_deeply(files_on($env, master_dir($env)), $files, 'still exactly one conflict copy');
	assert_committed($env, 'after the repeats');
};

subtest 'Idempotency: setting up a repo twice keeps the first one intact' => sub {
	my $env = TestSync->new_env();
	$env->write_file(client => 'a.txt', $TEXT{one}, tick());
	$env->sync();
	my $admin = App::FileSync::Admin->new(root => $env->{server});

	# repo_create is not repeatable: a second one is refused, not a reset.
	my $config_path = File::Spec->catfile(store_for($env)->meta_dir(), 'config.json');
	my $expected = message('admin.repo_exists', { repo => $CONFIG{repo}, path => $config_path });
	throws_ok { $admin->repo_create(name => $CONFIG{repo}) } qr/\A\Q$expected\E/, 'a second repo_create is refused';
	is($env->read_file(server => 'a.txt'), $TEXT{one}, 'the master is untouched');

	# client_allow is repeatable: the same answer, one entry.
	my @answers = map { $admin->client_allow(repo => $CONFIG{repo}, client => $CONFIG{client}) } 1 .. $CONFIG{re_runs};
	is_deeply(\@answers, [ ({ client => $CONFIG{client}, role => 'client' }) x $CONFIG{re_runs} ], 'client_allow gives the same answer each time');
	is(scalar(grep { $_->{client} eq $CONFIG{client} } @{ $admin->client_list($CONFIG{repo}) }), 1, 'and lists the client once');

	ok(idle($env->sync()), 'the client syncs on as before');
	assert_committed($env, 'after the repeats');
};

# ===========================================================================
# Phase 4: concurrency and TOCTOU
# ===========================================================================

subtest 'Concurrency: a second sync of the same repo on the same client is refused' => sub {
	my $env = TestSync->new_env();
	$env->write_file(client => 'a.txt', $TEXT{one}, tick());

	# While the first sync applies its plan, cron starts another.
	my $inner;
	{
		my $real = \&App::FileSync::Client::_apply;
		my $guard = mock_scoped 'App::FileSync::Client::_apply' => sub {
			$inner //= $env->sync();
			return $real->(@_);
		};
		my $outer = $env->sync();
		is($outer->{exit}, $EXIT_OK, 'the first sync finishes');
		is($outer->{summary}{pushed}, 1, 'and does its work');
	}

	returns_ok($inner, { type => 'hashref' }, 'the second returns a result, not an exception');
	is($inner->{exit}, $EXIT_LOCKED, 'with the locked exit code');
	ok($inner->{locked}, 'flagged as locked');
	is($inner->{error}, message('client.locked', { repo => $CONFIG{repo} }), 'with the documented reason');
	assert_committed($env, 'after the refused run');
};

subtest 'Concurrency: another client is locked out of the repo while a session runs' => sub {
	my $env = TestSync->new_env();
	my $other = second_client($env);
	$env->write_file(client => 'a.txt', $TEXT{one}, tick());

	# The second client connects while the first holds the server's lock.
	my $refused;
	{
		my $real = \&App::FileSync::Client::_apply;
		my $guard = mock_scoped 'App::FileSync::Client::_apply' => sub {
			$refused //= sync_as($other);
			return $real->(@_);
		};
		is($env->sync()->{exit}, $EXIT_OK, 'the first client finishes');
	}

	is($refused->{exit}, $EXIT_LOCKED, 'the second is told the repo is locked');
	is(saved_base($env, $CONFIG{other}), undef, 'and nothing was committed for it');
	my ($locked) = grep { ($_->{client} // '') eq $CONFIG{other} } @{ journal($env) };
	ok($locked && $locked->{locked}, 'the journal records the refused session as locked');
	is($locked->{exit}, $EXIT_LOCKED, 'with exit 2');

	# Once the lock is free, the second client catches up.
	my $result = sync_as($other);
	is($result->{summary}{pulled}, 1, 'later, the second client pulls the first one\'s file');
	is(other_file($other, 'a.txt'), $TEXT{one}, 'intact');
};

subtest 'TOCTOU: a local file edited after the scan is refused by the server' => sub {
	my $env = TestSync->new_env();
	$env->write_file(client => 'p.txt', $TEXT{one}, tick());

	# The plan carries the scanned hash; the bytes sent are the edited ones.
	{
		my $real = \&App::FileSync::Client::_push;
		my $guard = mock_scoped 'App::FileSync::Client::_push' => sub {
			$env->write_file(client => 'p.txt', $TEXT{local}, tick());
			return $real->(@_);
		};
		my $reason = message('server.hash_mismatch', { path => 'p.txt', expected => sha256_hex($TEXT{one}), got => sha256_hex($TEXT{local}) });
		my $expected = message('client.req.store', { path => 'p.txt', reason => $reason });
		throws_ok { $env->sync() } qr/\A\Q$expected\E/, 'the server refuses bytes that do not match the plan';
	}

	ok(!$env->exists_in(server => 'p.txt'), 'nothing was installed in the master');
	is_deeply(temps($env, master_dir($env)), [], 'and the upload was discarded');

	is($env->sync()->{summary}{pushed}, 1, 'the next sync sends the edited version');
	is($env->read_file(server => 'p.txt'), $TEXT{local}, 'which is what arrives');
	assert_committed($env, 'resent');
};

subtest 'TOCTOU: a file created locally after the scan is not overwritten by a pull' => sub {
	my $env = TestSync->new_env();
	$env->write_file(server => 'a.txt', $TEXT{master}, tick());

	# The scan found no a.txt, so the plan pulls it; meanwhile the user
	# saves a new a.txt of their own.
	{
		my $real = \&App::FileSync::Client::_pull;
		my $guard = mock_scoped 'App::FileSync::Client::_pull' => sub {
			$env->write_file(client => 'a.txt', $TEXT{precious}, tick());
			return $real->(@_);
		};
		# Old: install_file replaced it with the master's copy, and the
		# user's file was gone, not even in the local trash.
		my $expected = message('client.changed_during_sync', { path => 'a.txt' });
		throws_ok { $env->sync() } qr/\A\Q$expected\E/, 'the pull is refused';
	}

	is($env->read_file(client => 'a.txt'), $TEXT{precious}, 'the user\'s file is untouched');
	is_deeply(temps($env, $env->{client}), [], 'the received copy was removed');
	is(saved_base($env), undef, 'and no base was committed');

	# The next scan sees the new file, so the plan becomes a conflict.
	my $result = $env->sync();
	is($result->{summary}{conflicts}, 1, 'the next sync treats it as a conflict');
	# The user's file is newer, so it wins; the master's copy comes next time.
	is($env->sync()->{summary}{pulled}, 1, 'and the one after brings the conflict copy');
	is_deeply(contents_on($env, $env->{client}), [ sort @TEXT{qw(master precious)} ], 'and both versions are kept');
	assert_committed($env, 'resolved');
};

subtest 'TOCTOU: a file edited locally after the scan is not deleted' => sub {
	my $env = TestSync->new_env();
	$env->write_file(client => 'd.txt', $TEXT{one}, tick());
	$env->sync();

	# The master deletes it, so the plan deletes it here; meanwhile the user
	# edits it.
	unlink $env->server_path('d.txt') or die $!;
	{
		my $real = \&App::FileSync::Client::_apply;
		my $guard = mock_scoped 'App::FileSync::Client::_apply' => sub {
			$env->write_file(client => 'd.txt', $TEXT{local}, tick()) if $_[2]{a} eq 'delete_local';
			return $real->(@_);
		};
		my $expected = message('client.changed_during_sync', { path => 'd.txt' });
		throws_ok { $env->sync() } qr/\A\Q$expected\E/, 'the delete is refused';
	}
	is($env->read_file(client => 'd.txt'), $TEXT{local}, 'the edit is still in place');

	# Changed here, deleted there: the edit wins and goes back to the master.
	my $result = $env->sync();
	ok($result->{ok}, 'the next sync completes');
	is($env->read_file(server => 'd.txt'), $TEXT{local}, 'and restores the edited file to the master');
	assert_committed($env, 'restored');
};

subtest 'TOCTOU: the master changing after the plan is caught by the planned hash' => sub {
	my $env = TestSync->new_env();
	$env->write_file(server => 'm.txt', $TEXT{one}, tick());

	# Someone edits the master directly between the plan and the transfer.
	{
		my $real = \&App::FileSync::Client::_pull;
		my $guard = mock_scoped 'App::FileSync::Client::_pull' => sub {
			$env->write_file(server => 'm.txt', $TEXT{two}, tick());
			return $real->(@_);
		};
		my $expected = message('client.hash_mismatch', { path => 'm.txt', expected => sha256_hex($TEXT{one}), got => sha256_hex($TEXT{two}) });
		throws_ok { $env->sync() } qr/\A\Q$expected\E/, 'the pull is refused';
	}

	ok(!$env->exists_in(client => 'm.txt'), 'nothing was installed');
	is_deeply(temps($env, $env->{client}), [], 'and nothing was left behind');

	is($env->sync()->{summary}{pulled}, 1, 'the next sync plans against the new version');
	is($env->read_file(client => 'm.txt'), $TEXT{two}, 'and fetches it');
	assert_committed($env, 'refetched');
};

restore_all();

done_testing();
