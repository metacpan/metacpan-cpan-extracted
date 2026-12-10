#!/usr/bin/env perl

# Black-box, end-to-end integration tests validating cross-module workflows,
# stateful interactions, concurrency isolation, optional dependency fallbacks,
# filesystem permission drops, subsystem sabotage resilience, and zero-assumption
# first-time user flows against the POD specifications.

use strict;
use warnings;

use Cwd qw(abs_path);
use Digest::SHA ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IO::Handle ();
use Log::Abstraction;
use Readonly;
use Test::Mockingbird qw(assert_call_order clear_call_log mock restore_all spy);
use Test::Most;
use Test::Permissions qw(:guard :report :revoke);
use Test::Returns;
use Test::Without::Module ();

use lib File::Spec->catdir($Bin, 'lib');

Readonly my %CONFIG => (
	t0                 => 1_700_000_000,
	delta_size         => 70 * 1024,
	delta_patch_offset => 8_192,
	grace_seconds      => 0.2,
	term_seconds       => 0.1,
	sabotage_hang_sec  => 30,
	max_hang_elapsed   => 5,
	repo_docs          => 'docs',
	repo_photos        => 'photos',
	client_alpha       => 'alpha-1',
	client_beta        => 'beta-1',
	client_replica     => 'mirror-1',
	role_client        => 'client',
	role_replica       => 'replica',
	utf8_name          => "caf\xc3\xa9.txt",
	binary_bytes       => "\x00\x01\x02\xff\xfe",
	bin_dir            => File::Spec->catdir($Bin, '..', 'bin'),
	lib_dir            => File::Spec->catdir($Bin, '..', 'lib'),
	filesync_bin       => File::Spec->catfile($Bin, '..', 'bin', 'filesync'),
	admin_bin          => File::Spec->catfile($Bin, '..', 'bin', 'filesync-admin'),
	server_bin         => File::Spec->catfile($Bin, '..', 'bin', 'filesync-server'),
);

Readonly my %SCHEMAS => (
	repo_create => {
		type   => 'hashref',
		schema => {
			name   => { type => 'string' },
			master => { type => 'string' },
			config => { type => 'string' },
		},
	},
	client_allow => {
		type   => 'hashref',
		schema => {
			client => { type => 'string' },
			role   => { type => 'string' },
		},
	},
	client_forget => {
		type   => 'hashref',
		schema => {
			removed => { type => 'integer' },
			path    => { type => 'string' },
		},
	},
	snapshot_list => {
		type   => 'hashref',
		schema => {
			repo      => { type => 'string' },
			snapshots => { type => 'arrayref' },
		},
	},
	settings_explain => {
		type   => 'hashref',
		schema => {
			settings_file => { type => 'string', optional => 1 },
			settings      => { type => 'arrayref' },
		},
	},
	arrayref => { type => 'arrayref' },
	hashref  => { type => 'hashref' },
	integer  => { type => 'integer' },
);

# Purpose: emit diagnostic state only when TEST_VERBOSE is enabled.
sub verbose {
	my (@lines) = @_;
	diag(@lines) if $ENV{TEST_VERBOSE};
	return;
}

# Purpose: build a self-contained temporary environment with isolated server,
# home, config, and settings paths, returning its layout hashref.
sub make_sandbox {
	my $base   = tempdir(CLEANUP => 1);
	my $server = File::Spec->catdir($base, 'server');
	my $home   = File::Spec->catdir($base, 'home');
	make_path($server, $home);

	my $settings = File::Spec->catfile($home, 'settings.json');
	App::FileSync::write_atomic($settings, "{}\n");

	return {
		base        => $base,
		server      => $server,
		home        => $home,
		config_path => File::Spec->catfile($home, 'config.json'),
		settings    => $settings,
	};
}

# Purpose: build a client root directory with its required .filesync-root marker.
sub make_client_root {
	my ($base, $name) = @_;
	my $dir = File::Spec->catdir($base, $name);
	make_path($dir);
	App::FileSync::write_atomic(File::Spec->catfile($dir, '.filesync-root'), "marker\n");
	return $dir;
}

# Purpose: write a binary file under a root directory with an optional mtime.
sub write_tree_file {
	my ($root, $rel, $content, $mtime) = @_;
	my $path = File::Spec->catfile($root, split m{/}, $rel);
	App::FileSync::IO::ensure_dir(File::Spec->catdir(File::Basename::dirname($path)));
	open my $fh, '>:raw', $path or die "Cannot write $path: $!";
	print {$fh} $content;
	close $fh;
	utime($mtime, $mtime, $path) if defined $mtime;
	return $path;
}

# Purpose: read raw bytes from a file under a root directory.
sub read_tree_file {
	my ($root, $rel) = @_;
	my $path = File::Spec->catfile($root, split m{/}, $rel);
	open my $fh, '<:raw', $path or die "Cannot read $path: $!";
	local $/;
	my $data = <$fh>;
	close $fh;
	return $data;
}

# Purpose: create a silent in-memory Log::Abstraction logger that captures records.
sub memory_logger {
	my ($records) = @_;
	return Log::Abstraction->new(
		level          => 'debug',
		croak_on_error => 0,
		logger         => $records,
	);
}

# Purpose: capture stdout and stderr around a coderef using real filehandles
# (so fileno(STDERR) remains valid for spawned child server processes).
sub capture_std {
	my ($code) = @_;
	my $out_fh = File::Temp->new(UNLINK => 1);
	my $err_fh = File::Temp->new(UNLINK => 1);

	open my $saved_out, '>&', \*STDOUT or die "dup stdout: $!";
	open my $saved_err, '>&', \*STDERR or die "dup stderr: $!";
	open STDOUT, '>&', $out_fh or die "redirect stdout: $!";
	open STDERR, '>&', $err_fh or die "redirect stderr: $!";

	my $ret = eval { $code->() };
	my $err = $@;

	STDOUT->flush();
	STDERR->flush();
	open STDOUT, '>&', $saved_out or die "restore stdout: $!";
	open STDERR, '>&', $saved_err or die "restore stderr: $!";
	die $err if $err;

	seek($out_fh, 0, 0);
	seek($err_fh, 0, 0);
	local $/;
	my $out_text = <$out_fh>;
	my $err_text = <$err_fh>;
	return ($ret, $out_text // '', $err_text // '');
}

# ---------------------------------------------------------------------------
# 1. Module Loading & Constructor Verification
# ---------------------------------------------------------------------------
subtest 'module loading and constructor contracts' => sub {
	for my $mod (qw(
		App::FileSync
		App::FileSync::Admin
		App::FileSync::CLI
		App::FileSync::Client
		App::FileSync::Config
		App::FileSync::Delta
		App::FileSync::I18N
		App::FileSync::I18N::en
		App::FileSync::Ignore
		App::FileSync::IO
		App::FileSync::Lock
		App::FileSync::Merge
		App::FileSync::Process
		App::FileSync::Protocol
		App::FileSync::Scan
		App::FileSync::Server
		App::FileSync::Settings
		App::FileSync::Snapshot
		App::FileSync::Store
		App::FileSync::Transport::Local
		App::FileSync::Transport::SSH
		App::FileSync::Trash
		App::FileSync::Verify
	)) {
		use_ok($mod);
	}

	my $sb = make_sandbox();
	local $ENV{FILESYNC_HOME}     = $sb->{home};
	local $ENV{FILESYNC_CONFIG}   = $sb->{config_path};
	local $ENV{FILESYNC_SETTINGS} = $sb->{settings};

	my $admin = new_ok('App::FileSync::Admin' => [ root => $sb->{server} ], 'Admin->new');
	returns_ok($admin->repo_create(name => $CONFIG{repo_docs}), $SCHEMAS{repo_create}, 'repo_create matches POD output schema');

	my $store = new_ok('App::FileSync::Store' => [ root => $sb->{server}, repo => $CONFIG{repo_docs} ], 'Store->new');
	is($store->repo(), $CONFIG{repo_docs}, 'Store->repo matches POD');

	my $cfg = App::FileSync::Config::default_client_config();
	$cfg->{client_id} = $CONFIG{client_alpha};
	my $client = new_ok('App::FileSync::Client' => [ config => $cfg, name => $CONFIG{repo_docs} ], 'Client->new');
	returns_ok($client->cache(), $SCHEMAS{hashref}, 'Client->cache returns a hashref');

	App::FileSync::I18N::register('fr' => {
		'word.file' => { _by => 'count', one => '%{count}d fichier', other => '%{count}d fichiers' },
	});
};

# ---------------------------------------------------------------------------
# 2. End-to-End Multi-Client & Replica Workflow with Spies
# ---------------------------------------------------------------------------
subtest 'end-to-end multi-client, delta, trash, verify, snapshot, and journal pipeline' => sub {
	my $sb = make_sandbox();
	my $alpha_root   = make_client_root($sb->{base}, 'alpha');
	my $beta_root    = make_client_root($sb->{base}, 'beta');
	my $replica_root = make_client_root($sb->{base}, 'replica');

	my $alpha_home   = File::Spec->catdir($sb->{base}, 'home-alpha');
	my $beta_home    = File::Spec->catdir($sb->{base}, 'home-beta');
	my $replica_home = File::Spec->catdir($sb->{base}, 'home-replica');
	make_path($alpha_home, $beta_home, $replica_home);

	local $ENV{FILESYNC_SETTINGS} = $sb->{settings};

	my @admin_logs;
	my $admin = App::FileSync::Admin->new(
		root   => $sb->{server},
		logger => memory_logger(\@admin_logs),
	);
	returns_ok(
		$admin->repo_create(name => $CONFIG{repo_docs}, max_deletes => 20, max_delete_percent => 0),
		$SCHEMAS{repo_create},
		'Admin->repo_create output validated',
	);
	returns_ok($admin->repo_list(), $SCHEMAS{arrayref}, 'Admin->repo_list output validated');
	is_deeply($admin->repo_list(), [ $CONFIG{repo_docs} ], 'created repo is listed');
	returns_ok($admin->repo_show($CONFIG{repo_docs}), $SCHEMAS{hashref}, 'Admin->repo_show output validated');

	for my $pair (
		[ $CONFIG{client_alpha},   $CONFIG{role_client} ],
		[ $CONFIG{client_beta},    $CONFIG{role_client} ],
		[ $CONFIG{client_replica}, $CONFIG{role_replica} ],
	) {
		returns_ok(
			$admin->client_allow(repo => $CONFIG{repo_docs}, client => $pair->[0], role => $pair->[1]),
			$SCHEMAS{client_allow},
			"client_allow for $pair->[0] matches schema",
		);
	}
	returns_ok($admin->client_list($CONFIG{repo_docs}), $SCHEMAS{arrayref}, 'Admin->client_list output validated');
	is(scalar @{ $admin->client_list($CONFIG{repo_docs}) }, 3, 'all three clients registered');

	my $make_client = sub {
		my ($id, $role, $root, $home, $logs, %opts) = @_;
		my $cfg = App::FileSync::Config::default_client_config();
		$cfg->{client_id} = $id;
		$cfg->{repos}{ $CONFIG{repo_docs} } = {
			root             => $root,
			remote_repo      => $CONFIG{repo_docs},
			role             => $role,
			transport        => 'local',
			server_root      => $sb->{server},
			local_trash_days => 30,
			($role eq $CONFIG{role_replica} ? (snapshot_mode => 'copy') : ()),
		};
		local $ENV{FILESYNC_HOME} = $home;
		return App::FileSync::Client->new(
			config => $cfg,
			name   => $CONFIG{repo_docs},
			opts   => \%opts,
			logger => memory_logger($logs),
		);
	};

	# Install spies to observe cross-module invocations without altering behavior.
	clear_call_log();
	my $spawn_spy   = spy('App::FileSync::Process::spawn');
	my $reap_spy    = spy('App::FileSync::Process::reap');
	my $scan_spy    = spy('App::FileSync::Scan::scan');
	my $sig_spy     = spy('App::FileSync::Delta::signature');
	my $diff_spy    = spy('App::FileSync::Delta::diff');
	my $enc_sig_spy = spy('App::FileSync::Delta::encode_signature');
	my $dec_sig_spy = spy('App::FileSync::Delta::decode_signature');
	my $trash_spy   = spy('App::FileSync::Trash::move_to_trash');
	my $verify_spy  = spy('App::FileSync::Verify::verify');
	my $snap_spy    = spy('App::FileSync::Snapshot::create');

	# Phase A: alpha populates initial tree (ASCII, UTF-8 bytes, binary, large delta-eligible file, empty dir).
	my $large_v1 = ('ABCD1234' x ($CONFIG{delta_size} / 8));
	write_tree_file($alpha_root, 'notes.txt', "initial note\n", $CONFIG{t0});
	write_tree_file($alpha_root, $CONFIG{utf8_name}, "utf8 bytes\n", $CONFIG{t0} + 1);
	write_tree_file($alpha_root, 'sub/blob.bin', $CONFIG{binary_bytes}, $CONFIG{t0} + 2);
	write_tree_file($alpha_root, 'large.dat', $large_v1, $CONFIG{t0} + 3);
	make_path(File::Spec->catdir($alpha_root, 'empty_dir'));

	my @alpha_logs;
	my $push_res = do {
		local $ENV{FILESYNC_HOME} = $alpha_home;
		$make_client->($CONFIG{client_alpha}, $CONFIG{role_client}, $alpha_root, $alpha_home, \@alpha_logs)->sync();
	};
	returns_ok($push_res, $SCHEMAS{hashref}, 'alpha push result is a hashref');
	is($push_res->{exit}, 0, 'alpha initial push exited 0');
	is($push_res->{summary}{pushed}, 5, 'alpha pushed 4 files and 1 empty dir');
	verbose("alpha push bytes_sent=$push_res->{summary}{bytes_sent}");

	assert_call_order(
		'App::FileSync::Process::spawn',
		'App::FileSync::Scan::scan',
		'App::FileSync::Process::reap',
	);
	my @spawn_calls = $spawn_spy->();
	is(scalar @spawn_calls, 1, 'Process::spawn called once during alpha sync');
	my %spawn_args = @{ $spawn_calls[0] }[ 1 .. $#{ $spawn_calls[0] } ];
	is(ref($spawn_args{command}), 'ARRAY', 'Process::spawn received command arrayref');
	like(join(' ', @{ $spawn_args{command} }), qr/--repo\s+docs.*--client\s+alpha-1/, 'Process::spawn command targets docs and alpha-1');

	# Phase B: beta pulls the initial tree, then edits large.dat so delta transfer runs.
	my @beta_logs;
	my $beta_pull = do {
		local $ENV{FILESYNC_HOME} = $beta_home;
		$make_client->($CONFIG{client_beta}, $CONFIG{role_client}, $beta_root, $beta_home, \@beta_logs)->sync();
	};
	is($beta_pull->{exit}, 0, 'beta initial pull exited 0');
	is($beta_pull->{summary}{pulled}, 5, 'beta pulled all 5 entries');
	is(read_tree_file($beta_root, $CONFIG{utf8_name}), "utf8 bytes\n", 'non-ASCII byte path survived full round-trip');
	is(read_tree_file($beta_root, 'sub/blob.bin'), $CONFIG{binary_bytes}, 'binary content survived full round-trip');

	# Modify a small slice inside large.dat on beta and push (client-side delta diff).
	my $large_v2 = $large_v1;
	substr($large_v2, $CONFIG{delta_patch_offset}, 16, 'PATCHED-BLOCK-16');
	write_tree_file($beta_root, 'large.dat', $large_v2, $CONFIG{t0} + 50);

	my $beta_delta_push = do {
		local $ENV{FILESYNC_HOME} = $beta_home;
		$make_client->($CONFIG{client_beta}, $CONFIG{role_client}, $beta_root, $beta_home, \@beta_logs)->sync();
	};
	is($beta_delta_push->{exit}, 0, 'beta delta push exited 0');
	is($beta_delta_push->{summary}{delta_pushed}, 1, 'beta pushed large.dat as a delta');
	ok(scalar($diff_spy->()) >= 1, 'Delta::diff was invoked during delta push');
	ok(scalar($dec_sig_spy->()) >= 1, 'Delta::decode_signature was invoked during delta push');

	# Alpha pulls beta's edit (pull-side delta via Delta::signature).
	my $alpha_delta_pull = do {
		local $ENV{FILESYNC_HOME} = $alpha_home;
		$make_client->($CONFIG{client_alpha}, $CONFIG{role_client}, $alpha_root, $alpha_home, \@alpha_logs)->sync();
	};
	is($alpha_delta_pull->{exit}, 0, 'alpha delta pull exited 0');
	is($alpha_delta_pull->{summary}{delta_pulled}, 1, 'alpha pulled large.dat as a delta');
	is(read_tree_file($alpha_root, 'large.dat'), $large_v2, 'alpha received delta-patched large.dat identically');
	ok(scalar($sig_spy->()) >= 1, 'Delta::signature was invoked during delta pull');
	ok(scalar($enc_sig_spy->()) >= 1, 'Delta::encode_signature was invoked during delta pull');

	# Phase C: two-client conflict (both edit notes.txt; beta is newer and wins).
	write_tree_file($alpha_root, 'notes.txt', "alpha losing edit\n", $CONFIG{t0} + 100);
	write_tree_file($beta_root,  'notes.txt', "beta winning edit\n", $CONFIG{t0} + 200);
	do {
		local $ENV{FILESYNC_HOME} = $beta_home;
		$make_client->($CONFIG{client_beta}, $CONFIG{role_client}, $beta_root, $beta_home, \@beta_logs)->sync();
	};
	my $conflict_res = do {
		local $ENV{FILESYNC_HOME} = $alpha_home;
		$make_client->($CONFIG{client_alpha}, $CONFIG{role_client}, $alpha_root, $alpha_home, \@alpha_logs)->sync();
	};
	is($conflict_res->{exit}, 3, 'conflict sync exits 3 with warnings');
	is($conflict_res->{summary}{conflicts}, 1, 'one conflict recorded');
	is(read_tree_file($alpha_root, 'notes.txt'), "beta winning edit\n", 'newer beta edit won');
	my @conflicts = grep { /\Anotes\.conflict-/ } glob(File::Spec->catfile($alpha_root, '*'));
	# glob returns full paths; normalize to basename for matching.
	my @conflict_names = map { File::Basename::basename($_) } glob(File::Spec->catfile($alpha_root, 'notes.conflict-*'));
	is(scalar @conflict_names, 1, 'losing edit preserved in a conflict file');
	is(read_tree_file($alpha_root, $conflict_names[0]), "alpha losing edit\n", 'conflict file keeps losing content');

	# Phase D: delete on alpha -> server trash; Admin->restore recovers; client verify & log.
	unlink File::Spec->catfile($alpha_root, 'sub', 'blob.bin') or die $!;
	my $del_res = do {
		local $ENV{FILESYNC_HOME} = $alpha_home;
		$make_client->($CONFIG{client_alpha}, $CONFIG{role_client}, $alpha_root, $alpha_home, \@alpha_logs)->sync();
	};
	is($del_res->{summary}{deleted}, 1, 'deletion propagated from alpha');

	my $admin_verify = $admin->verify(repo => $CONFIG{repo_docs}, deep => 1);
	returns_ok($admin_verify, $SCHEMAS{hashref}, 'Admin->verify output validated');
	ok($admin_verify->{ok}, 'master tree matches index after multi-client sync');
	ok(scalar($verify_spy->()) >= 1, 'Verify::verify was called');

	my $restored = $admin->restore(repo => $CONFIG{repo_docs}, path => 'sub/blob.bin');
	returns_ok($restored, $SCHEMAS{hashref}, 'Admin->restore output validated');
	is(read_tree_file(File::Spec->catdir($sb->{server}, 'master', $CONFIG{repo_docs}), 'sub/blob.bin'),
		$CONFIG{binary_bytes}, 'Admin->restore recovered deleted file into master');

	# Sync beta after server restore + verify offline cache.
	do {
		local $ENV{FILESYNC_HOME} = $beta_home;
		my $c = $make_client->($CONFIG{client_beta}, $CONFIG{role_client}, $beta_root, $beta_home, \@beta_logs);
		my $pull_back = $c->sync();
		is($pull_back->{summary}{pulled}, 1, 'beta pulled restored sub/blob.bin');
		my $v = $c->verify(deep => 1);
		returns_ok($v, $SCHEMAS{hashref}, 'Client->verify output validated');
		ok($v->{ok}, 'beta local tree verified clean against cache');

		my $clog = $c->log(limit => 10);
		returns_ok($clog, $SCHEMAS{hashref}, 'Client->log output validated');
		ok(@{ $clog->{runs} } >= 3, 'beta run log recorded multiple sessions');
	};

	# Phase E: replica sync, snapshot create/list/restore, client_forget, and journal_read.
	my @rep_logs;
	do {
		local $ENV{FILESYNC_HOME} = $replica_home;
		my $rep = $make_client->($CONFIG{client_replica}, $CONFIG{role_replica}, $replica_root, $replica_home, \@rep_logs);
		my $rep_sync = $rep->sync();
		is($rep_sync->{exit}, 0, 'replica sync exited 0');
		ok($rep_sync->{summary}{pulled} >= 4, 'replica mirrored master files');

		my $snap = $rep->snapshot_create(keep => 5);
		returns_ok($snap, $SCHEMAS{hashref}, 'Client->snapshot_create output validated');
		ok($snap->{ok} && $snap->{created}, 'replica snapshot created');
		ok(scalar($snap_spy->()) >= 1, 'Snapshot::create was called');

		my $slist = $rep->snapshot_list();
		returns_ok($slist, $SCHEMAS{snapshot_list}, 'Client->snapshot_list output matches POD schema');
		is(scalar @{ $slist->{snapshots} }, 1, 'one snapshot listed');

		write_tree_file($replica_root, 'notes.txt', "corrupted replica copy\n");
		my $srest = $rep->snapshot_restore(date => $snap->{date}, path => 'notes.txt');
		returns_ok($srest, $SCHEMAS{hashref}, 'Client->snapshot_restore output validated');
		is(read_tree_file($replica_root, 'notes.txt'), "beta winning edit\n", 'snapshot_restore rolled back modified file');
	};

	# Local delete -> Trash::move_to_trash -> Client->restore.
	unlink File::Spec->catfile($sb->{server}, 'master', $CONFIG{repo_docs}, 'notes.txt') or die $!;
	do {
		local $ENV{FILESYNC_HOME} = $beta_home;
		my $c = $make_client->($CONFIG{client_beta}, $CONFIG{role_client}, $beta_root, $beta_home, \@beta_logs);
		my $r = $c->sync();
		is($r->{summary}{deleted}, 1, 'beta received master deletion');
		ok(scalar($trash_spy->()) >= 1, 'Trash::move_to_trash was invoked');
		my $vers = $c->restore(path => 'notes.txt', list => 1);
		returns_ok($vers, $SCHEMAS{hashref}, 'Client->restore(list => 1) output validated');
		ok(@{ $vers->{versions} } >= 1, 'deleted file found in client trash');
		my $export_dir = File::Spec->catdir($sb->{base}, 'restored-out');
		my $out = $c->restore(path => 'notes.txt', to => $export_dir);
		returns_ok($out, $SCHEMAS{hashref}, 'Client->restore output validated');
		is(read_tree_file($export_dir, 'notes.txt'), "beta winning edit\n", 'Client->restore recovered file from local trash');
	};

	# Journal & admin client_forget + reindex.
	my $journal = $admin->journal_read(repo => $CONFIG{repo_docs}, client => $CONFIG{client_alpha});
	returns_ok($journal, $SCHEMAS{arrayref}, 'Admin->journal_read output validated');
	ok(@{$journal} >= 2, 'journal recorded alpha events');

	my $forgot = $admin->client_forget(repo => $CONFIG{repo_docs}, client => $CONFIG{client_beta});
	returns_ok($forgot, $SCHEMAS{client_forget}, 'Admin->client_forget matches POD schema');
	is($forgot->{removed}, 1, 'beta base file removed');

	write_tree_file(File::Spec->catdir($sb->{server}, 'master', $CONFIG{repo_docs}), 'manual.txt', "out of band\n", $CONFIG{t0} + 300);
	my $reindexed = $admin->reindex(repo => $CONFIG{repo_docs});
	returns_ok($reindexed, $SCHEMAS{hashref}, 'Admin->reindex output validated');
	ok($reindexed->{written}, 'reindex wrote updated master index');

	verbose('reap calls=' . scalar($reap_spy->()) . ', decode_signature calls=' . scalar($dec_sig_spy->()));
	restore_all();
};

# ---------------------------------------------------------------------------
# 3. Concurrency & Multi-Instance Isolation + Lock Contention
# ---------------------------------------------------------------------------
subtest 'concurrent independent objects do not interfere and locks prevent races' => sub {
	my $sb1 = make_sandbox();
	my $sb2 = make_sandbox();
	local $ENV{FILESYNC_SETTINGS} = $sb1->{settings};

	# Two independent Admin objects with different roots and languages.
	my @log1;
	my @log2;
	my $admin_en = App::FileSync::Admin->new(root => $sb1->{server}, language => 'en', logger => memory_logger(\@log1));
	my $admin_fr = App::FileSync::Admin->new(root => $sb2->{server}, language => 'fr', logger => memory_logger(\@log2));

	$admin_en->repo_create(name => $CONFIG{repo_docs});
	$admin_fr->repo_create(name => $CONFIG{repo_photos});
	$admin_en->client_allow(repo => $CONFIG{repo_docs},   client => $CONFIG{client_alpha});
	$admin_fr->client_allow(repo => $CONFIG{repo_photos}, client => $CONFIG{client_beta});

	is_deeply($admin_en->repo_list(), [ $CONFIG{repo_docs} ],   'admin_en sees only its own root');
	is_deeply($admin_fr->repo_list(), [ $CONFIG{repo_photos} ], 'admin_fr sees only its own root');
	is($admin_en->i18n('word.file', { count => 2 }), '2 files',    'admin_en keeps English locale');
	is($admin_fr->i18n('word.file', { count => 2 }), '2 fichiers', 'admin_fr keeps French locale');

	# Two independent Client objects instantiated via new() in the same block.
	my $root_docs   = make_client_root($sb1->{base}, 'client-docs');
	my $root_photos = make_client_root($sb2->{base}, 'client-photos');
	write_tree_file($root_docs,   'doc.txt',   "doc body\n",   $CONFIG{t0});
	write_tree_file($root_photos, 'photo.jpg', "photo body\n", $CONFIG{t0});

	my $cfg = App::FileSync::Config::default_client_config();
	$cfg->{client_id} = $CONFIG{client_alpha};
	$cfg->{repos}{ $CONFIG{repo_docs} } = {
		root        => $root_docs,
		remote_repo => $CONFIG{repo_docs},
		role        => $CONFIG{role_client},
		transport   => 'local',
		server_root => $sb1->{server},
	};
	$cfg->{repos}{ $CONFIG{repo_photos} } = {
		root        => $root_photos,
		remote_repo => $CONFIG{repo_photos},
		role        => $CONFIG{role_client},
		transport   => 'local',
		server_root => $sb2->{server},
	};
	# Allow alpha-1 on sb2 photos as well so both share one client config.
	$admin_fr->client_allow(repo => $CONFIG{repo_photos}, client => $CONFIG{client_alpha});

	local $ENV{FILESYNC_HOME} = $sb1->{home};
	my @clog_a;
	my @clog_b;
	my $c_docs_dry = App::FileSync::Client->new(
		config => $cfg, name => $CONFIG{repo_docs}, opts => { dry_run => 1 }, logger => memory_logger(\@clog_a),
	);
	my $c_photos_live = App::FileSync::Client->new(
		config => $cfg, name => $CONFIG{repo_photos}, opts => { dry_run => 0 }, logger => memory_logger(\@clog_b),
	);

	my $dry_res  = $c_docs_dry->sync();
	my $live_res = $c_photos_live->sync();
	is($dry_res->{dry_run}, 1, 'first client preserved dry_run => 1');
	is($dry_res->{summary}{pushed}, 1, 'dry_run planned 1 push');
	ok(!-e File::Spec->catfile($sb1->{server}, 'master', $CONFIG{repo_docs}, 'doc.txt'), 'dry_run did not modify docs master');
	ok(!$live_res->{dry_run}, 'second client remained live');
	is($live_res->{summary}{pushed}, 1, 'live client pushed photo.jpg');
	ok(-e File::Spec->catfile($sb2->{server}, 'master', $CONFIG{repo_photos}, 'photo.jpg'), 'live client wrote photos master');

	# Lock contention: holding the server repo lock causes a client sync to exit 2 cleanly.
	my $store = App::FileSync::Store->new(root => $sb1->{server}, repo => $CONFIG{repo_docs});
	my $held_lock = $store->acquire_lock();
	ok($held_lock, 'acquired server lock for contention test');

	my $c_docs_live = App::FileSync::Client->new(
		config => $cfg, name => $CONFIG{repo_docs}, logger => memory_logger(\@clog_a),
	);
	my $locked_res = $c_docs_live->sync();
	is($locked_res->{ok},     0, 'locked sync reports ok => 0');
	is($locked_res->{exit},   2, 'locked sync exits 2');
	is($locked_res->{locked}, 1, 'locked sync flags locked => 1');
	undef $held_lock;
};

# ---------------------------------------------------------------------------
# 4. Optional Dependencies Fallback Matrix (Test::Without::Module)
# ---------------------------------------------------------------------------
subtest 'optional JSON backend combinations via Test::Without::Module' => sub {
	my $sb = make_sandbox();
	my $client_root = make_client_root($sb->{base}, 'client');

	local $ENV{FILESYNC_HOME}     = $sb->{home};
	local $ENV{FILESYNC_CONFIG}   = $sb->{config_path};
	local $ENV{FILESYNC_SETTINGS} = $sb->{settings};

	my $admin = App::FileSync::Admin->new(root => $sb->{server});
	$admin->repo_create(name => $CONFIG{repo_docs});
	$admin->client_allow(repo => $CONFIG{repo_docs}, client => $CONFIG{client_alpha});

	my $cfg = App::FileSync::Config::default_client_config();
	$cfg->{client_id} = $CONFIG{client_alpha};
	$cfg->{repos}{ $CONFIG{repo_docs} } = {
		root        => $client_root,
		remote_repo => $CONFIG{repo_docs},
		role        => $CONFIG{role_client},
		transport   => 'local',
		server_root => $sb->{server},
	};
	App::FileSync::Config::save_client($cfg, $sb->{config_path});

	# Verify Test::Without::Module hides modules in-process as documented.
	Test::Without::Module->import('Win32API::File');
	ok(!eval { require Win32API::File; 1 }, 'Test::Without::Module hides optional Win32API::File');
	Test::Without::Module->unimport('Win32API::File');

	# Combinations of optional JSON::MaybeXS speedups (Cpanel::JSON::XS, JSON::XS).
	# JSON::MaybeXS installs only Cpanel::JSON::XS, so without it the choice
	# is JSON::XS where that happens to be installed, else JSON::PP.
	my $has_json_xs = eval { require JSON::XS; 1 } ? 1 : 0;
	my @combos = (
		{ label => 'default (all available)', hide => [] },
		{ label => 'without Cpanel::JSON::XS', hide => [ 'Cpanel::JSON::XS' ], expect => $has_json_xs ? 'JSON::XS' : 'JSON::PP' },
		{ label => 'without JSON::XS',         hide => [ 'JSON::XS' ] },
		{ label => 'without Cpanel::JSON::XS and JSON::XS (JSON::PP)', hide => [ 'Cpanel::JSON::XS', 'JSON::XS' ], expect => 'JSON::PP' },
	);

	my $step = 0;
	for my $combo (@combos) {
		$step++;
		my $fname = "combo-$step-" . $CONFIG{utf8_name};
		write_tree_file($client_root, $fname, "payload-$step\n", $CONFIG{t0} + $step);

		my @switches = ("-I$CONFIG{lib_dir}");
		push @switches, '-MTest::Without::Module=' . join(',', @{ $combo->{hide} })
			if @{ $combo->{hide} };

		my $probe = `$^X @switches -MApp::FileSync -e "print JSON::MaybeXS::JSON()" 2>&1`;
		is($?, 0, "$combo->{label}: App::FileSync loads cleanly");
		is($probe, $combo->{expect}, "$combo->{label}: selected fallback backend $combo->{expect}")
			if defined $combo->{expect};
		verbose("$combo->{label}: backend=$probe");

		# Run full CLI sync and status under this module availability combination.
		my $sync_out = `$^X @switches $CONFIG{filesync_bin} sync --repo $CONFIG{repo_docs} 2>&1`;
		is($?, 0, "$combo->{label}: filesync sync exits 0");
		like($sync_out, qr/pushed 1/, "$combo->{label}: synced file across wire");

		my $status_out = `$^X @switches $CONFIG{filesync_bin} status --repo $CONFIG{repo_docs} --json 2>&1`;
		is($?, 0, "$combo->{label}: filesync status --json exits 0");
		my $decoded = App::FileSync::json_decode($status_out);
		is($decoded->{repos}[0]{files}, $step, "$combo->{label}: JSON output parses cleanly under default backend");
	}
};

# ---------------------------------------------------------------------------
# 5. Environmental Permission Drops (Test::Permissions)
# ---------------------------------------------------------------------------
subtest 'environmental permission drops degrade gracefully without crashing' => sub {
	my $sb = make_sandbox();
	verbose(permissions_report($sb->{base}));

	# 5a. Unwritable client logs directory: sync completes and logs a warning instead of crashing.
	SKIP: {
		skip why_not('create', $sb->{base}), 4 unless can_revoke_create($sb->{base});

		my $client_root = make_client_root($sb->{base}, 'client-perm-log');
		write_tree_file($client_root, 'ok.txt', "survives log drop\n", $CONFIG{t0});

		my $admin = App::FileSync::Admin->new(root => $sb->{server});
		$admin->repo_create(name => $CONFIG{repo_docs});
		$admin->client_allow(repo => $CONFIG{repo_docs}, client => $CONFIG{client_alpha});

		my $logs_dir = File::Spec->catdir($sb->{home}, 'logs');
		make_path($logs_dir);

		my $cfg = App::FileSync::Config::default_client_config();
		$cfg->{client_id} = $CONFIG{client_alpha};
		$cfg->{repos}{ $CONFIG{repo_docs} } = {
			root        => $client_root,
			remote_repo => $CONFIG{repo_docs},
			role        => $CONFIG{role_client},
			transport   => 'local',
			server_root => $sb->{server},
		};

		local $ENV{FILESYNC_HOME}     = $sb->{home};
		local $ENV{FILESYNC_SETTINGS} = $sb->{settings};
		my @records;
		my $client = App::FileSync::Client->new(
			config => $cfg, name => $CONFIG{repo_docs}, logger => memory_logger(\@records),
		);

		my $res;
		with_revoked(create => $logs_dir, sub {
			$res = eval { $client->sync() };
		});
		ok($res && $res->{ok}, 'sync succeeded even when logs directory was unwritable');
		is($res->{summary}{pushed}, 1, 'file still pushed to master');
		ok(-e File::Spec->catfile($sb->{server}, 'master', $CONFIG{repo_docs}, 'ok.txt'), 'master received ok.txt');
		ok((grep { ($_->{message} // '') =~ /cannot record this run/i } @records),
			'logged warning when run log could not be written');
	}

	# 5b. Unsearchable directory in client tree: skips unreadable subtree cleanly (exit 3) and protects remote copies.
	SKIP: {
		skip why_not('search', $sb->{base}), 5 unless can_revoke_search($sb->{base});

		my $sb_s = make_sandbox();
		my $croot = make_client_root($sb_s->{base}, 'client-perm-search');
		write_tree_file($croot, 'healthy.txt', "healthy\n", $CONFIG{t0});
		write_tree_file($croot, 'secret/data.txt', "protected\n", $CONFIG{t0});

		my $admin = App::FileSync::Admin->new(root => $sb_s->{server});
		$admin->repo_create(name => $CONFIG{repo_docs});
		$admin->client_allow(repo => $CONFIG{repo_docs}, client => $CONFIG{client_alpha});

		my $cfg = App::FileSync::Config::default_client_config();
		$cfg->{client_id} = $CONFIG{client_alpha};
		$cfg->{repos}{ $CONFIG{repo_docs} } = {
			root        => $croot,
			remote_repo => $CONFIG{repo_docs},
			role        => $CONFIG{role_client},
			transport   => 'local',
			server_root => $sb_s->{server},
		};

		local $ENV{FILESYNC_HOME}     = $sb_s->{home};
		local $ENV{FILESYNC_SETTINGS} = $sb_s->{settings};
		my @records;
		my $client = App::FileSync::Client->new(
			config => $cfg, name => $CONFIG{repo_docs}, logger => memory_logger(\@records),
		);

		# Sync first while readable, then drop search permission on a new dir and also test refusal on synced dir.
		is($client->sync()->{exit}, 0, 'baseline sync with secret/ readable succeeded');
		write_tree_file($croot, 'fresh.txt', "fresh\n", $CONFIG{t0} + 5);
		my $dark_new = File::Spec->catdir($croot, 'dark_new');
		make_path($dark_new);

		my $res_new;
		with_revoked(search => $dark_new, sub {
			$res_new = $client->sync();
		});
		is($res_new->{exit}, 3, 'unsearchable new directory produces exit 3 warning without crashing');
		is($res_new->{summary}{pushed}, 1, 'healthy sibling fresh.txt still pushed');
		ok(scalar @{ $res_new->{warnings} } >= 1, 'warning returned for skipped directory');

		# Now drop search permission on previously-synced secret/ -> refuses to delete secret/data.txt remotely.
		my $secret_dir = File::Spec->catdir($croot, 'secret');
		with_revoked(search => $secret_dir, sub {
			throws_ok { $client->sync() } qr/refusing to delete/i,
				'unsearchable previously-synced directory refuses remote deletion instead of wiping master';
		});
		ok(-e File::Spec->catfile($sb_s->{server}, 'master', $CONFIG{repo_docs}, 'secret', 'data.txt'),
			'master copy of secret/data.txt preserved');
	}

	# 5c. Unwritable server root during Admin->repo_create fails cleanly with admin.root_unwritable.
	SKIP: {
		skip why_not('create', $sb->{base}), 2 unless can_revoke_create($sb->{base});

		my $locked_root = File::Spec->catdir($sb->{base}, 'unwritable-srv');
		make_path($locked_root);
		my $admin = App::FileSync::Admin->new(root => $locked_root);
		with_revoked(create => $locked_root, sub {
			throws_ok { $admin->repo_create(name => $CONFIG{repo_docs}) } qr/cannot be written|unwritable|Permission/i,
				'Admin->repo_create fails explicitly when root is unwritable';
		});
		ok(!-e File::Spec->catdir($locked_root, 'master'), 'no partial directory tree left behind');
	}
};

# ---------------------------------------------------------------------------
# 6. Subsystem Sabotage (Latency, Timeout, Malformed JSON, Hash Mismatch, Corrupt State)
# ---------------------------------------------------------------------------
subtest 'subsystem sabotage: timeouts, malformed JSON, hash mismatch, corrupt cache and logs' => sub {
	local $SIG{PIPE} = 'IGNORE';
	my $sb = make_sandbox();
	my $croot = make_client_root($sb->{base}, 'client');
	write_tree_file($croot, 'a.txt', "original\n", $CONFIG{t0});

	local $ENV{FILESYNC_HOME}     = $sb->{home};
	local $ENV{FILESYNC_CONFIG}   = $sb->{config_path};
	local $ENV{FILESYNC_SETTINGS} = $sb->{settings};

	my $admin = App::FileSync::Admin->new(root => $sb->{server});
	$admin->repo_create(name => $CONFIG{repo_docs});
	$admin->client_allow(repo => $CONFIG{repo_docs}, client => $CONFIG{client_alpha});

	my $cfg = App::FileSync::Config::default_client_config();
	$cfg->{client_id} = $CONFIG{client_alpha};
	$cfg->{repos}{ $CONFIG{repo_docs} } = {
		root        => $croot,
		remote_repo => $CONFIG{repo_docs},
		role        => $CONFIG{role_client},
		transport   => 'local',
		server_root => $sb->{server},
	};

	# Baseline healthy sync.
	my @logs;
	my $client = App::FileSync::Client->new(config => $cfg, name => $CONFIG{repo_docs}, logger => memory_logger(\@logs));
	is($client->sync()->{exit}, 0, 'baseline healthy sync succeeded');

	# 6a. Process timeout / latency sabotage: child process ignores EOF and sleeps; reap terminates fast.
	{
		no warnings 'once';
		local $App::FileSync::Process::TERM_SECONDS = $CONFIG{term_seconds};
		my $t_start = time;
		my $child = App::FileSync::Process::spawn(
			command => [ $^X, '-e', "\$SIG{TERM}=sub{}; sleep $CONFIG{sabotage_hang_sec}" ],
			stderr  => fileno(STDERR),
		);
		close $child->{writer};
		close $child->{reader};
		my $end = App::FileSync::Process::reap(pid => $child->{pid}, grace => $CONFIG{grace_seconds});
		my $elapsed = time - $t_start;
		is($end->{killed}, 1, 'hanging child flagged as killed');
		cmp_ok($elapsed, '<', $CONFIG{max_hang_elapsed}, 'reap failed fast without hanging');
		verbose("hanging child reaped in ${elapsed}s (killed=$end->{killed}, status=$end->{status}, signal=$end->{signal})");
	}

	# 6b. Malformed JSON response from sabotaged server binary.
	{
		my $bad_server = File::Spec->catfile($sb->{base}, 'bad-server.pl');
		App::FileSync::write_atomic($bad_server, "my \$in = <STDIN>;\nprint STDOUT \"\\{not valid json\\n\";\n");
		my $bad_cfg = App::FileSync::Config::default_client_config();
		$bad_cfg->{client_id} = $CONFIG{client_alpha};
		$bad_cfg->{repos}{ $CONFIG{repo_docs} } = {
			%{ $cfg->{repos}{ $CONFIG{repo_docs} } },
			server_bin => $bad_server,
		};
		my $bad_client = App::FileSync::Client->new(config => $bad_cfg, name => $CONFIG{repo_docs}, logger => memory_logger(\@logs));
		throws_ok { $bad_client->sync() } qr/\S/, 'malformed JSON from server fails fast with error';
		my $recent = $client->log(limit => 1)->{runs}[0];
		is($recent->{exit}, 1, 'failed session audited in run log with exit 1');
		is(read_tree_file($croot, 'a.txt'), "original\n", 'local file untouched after malformed server response');
	}

	# 6c. Corrupted transfer payload (hash mismatch via sabotaged Protocol::read_data).
	{
		write_tree_file(File::Spec->catdir($sb->{server}, 'master', $CONFIG{repo_docs}), 'a.txt', "updated on master\n", $CONFIG{t0} + 100);
		$admin->reindex(repo => $CONFIG{repo_docs});

		mock('App::FileSync::Protocol::read_data' => sub { return "CORRUPTED\n" });
		throws_ok { $client->sync() } qr/hash|mismatch/i, 'corrupted payload triggers hash mismatch error';
		restore_all();
		is(read_tree_file($croot, 'a.txt'), "original\n", 'corrupted pull did not overwrite local file');

		# Recovery sync after outage clears.
		my $recovered = $client->sync();
		is($recovered->{exit}, 0, 'subsequent sync recovers cleanly');
		is(read_tree_file($croot, 'a.txt'), "updated on master\n", 'master update pulled cleanly after outage');
	}

	# 6d. Damaged cache file and torn trailing JSONL line in run log & server journal.
	{
		App::FileSync::write_atomic($client->cache_path(), "{corrupt cache\n");
		my $cache = $client->cache();
		is_deeply($cache->{entries}, {}, 'damaged cache treated gracefully as empty');

		open my $log_fh, '>>:raw', $client->log_path() or die $!;
		print {$log_fh} '{"ts":1700000000,"exit":';
		close $log_fh;
		my $runs = $client->log()->{runs};
		ok(@{$runs} >= 1, 'Client->log skips torn trailing line cleanly');

		my $jfiles = [ glob(File::Spec->catfile($admin->journal_dir($CONFIG{repo_docs}), '*.jsonl')) ];
		if (@{$jfiles}) {
			open my $jfh, '>>:raw', $jfiles->[0] or die $!;
			print {$jfh} '{"action":"push","ts":';
			close $jfh;
			my $events = $admin->journal_read(repo => $CONFIG{repo_docs});
			ok(@{$events} >= 1, 'Admin->journal_read skips torn trailing line cleanly');
		}

		# Sync rebuilds damaged cache cleanly.
		my $rebuilt = $client->sync();
		is($rebuilt->{exit}, 0, 'sync after damaged cache succeeded');
		ok(exists $client->cache()->{entries}{'a.txt'}, 'cache rebuilt from sync');
	}

	# 6e. SSH transport failure surfaces remote stderr cleanly.
	{
		my $fake_ssh = File::Spec->catfile($sb->{base}, 'fail-ssh.pl');
		App::FileSync::write_atomic($fake_ssh, "#!$^X\nprint STDERR \"Permission denied (publickey).\\n\";\nexit 255;\n");
		chmod 0755, $fake_ssh;

		my $ssh_cfg = App::FileSync::Config::default_client_config();
		$ssh_cfg->{client_id} = $CONFIG{client_alpha};
		$ssh_cfg->{ssh}{command} = $fake_ssh;
		$ssh_cfg->{repos}{ $CONFIG{repo_docs} } = {
			root        => $croot,
			remote_repo => $CONFIG{repo_docs},
			role        => $CONFIG{role_client},
			transport   => 'ssh',
			server      => 'filesync@example.invalid',
		};
		my $ssh_client = App::FileSync::Client->new(config => $ssh_cfg, name => $CONFIG{repo_docs}, logger => memory_logger(\@logs));
		throws_ok { $ssh_client->sync() } qr/Permission denied/i, 'SSH transport failure reports remote error text';
	}
};

# ---------------------------------------------------------------------------
# 7. Zero-Assumption First-Time User Flows
# ---------------------------------------------------------------------------
subtest 'zero-assumption first-time user flows and warning-free defaults' => sub {
	my $sb = make_sandbox();
	my $fresh_home   = File::Spec->catdir($sb->{base}, 'brand-new-home');
	my $fresh_cfg    = File::Spec->catfile($fresh_home, 'config.json');
	my $fresh_set    = File::Spec->catfile($fresh_home, 'settings.json');
	my $fresh_client = File::Spec->catdir($sb->{base}, 'brand-new-client');
	my $fresh_server = File::Spec->catdir($sb->{base}, 'brand-new-server');
	make_path($fresh_home);

	local $ENV{FILESYNC_HOME}     = $fresh_home;
	local $ENV{FILESYNC_CONFIG}   = $fresh_cfg;
	local $ENV{FILESYNC_SETTINGS} = $fresh_set;

	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, $_[0] };

	# Calling entry points before any init or settings file exists.
	my ($help_exit, $help_out) = capture_std(sub { App::FileSync::CLI::run_client() });
	is($help_exit, 0, 'filesync with no args prints help and exits 0');
	like($help_out, qr/filesync/i, 'help text mentions filesync');

	my ($status_empty_exit, $status_empty_out) = capture_std(sub { App::FileSync::CLI::run_client('status', '--json') });
	is($status_empty_exit, 0, 'filesync status before init exits 0 safely');
	is_deeply(App::FileSync::json_decode($status_empty_out), { repos => [] }, 'status --json reports empty repos list before init');

	my ($sync_empty_exit, undef, $sync_empty_err) = capture_std(sub { App::FileSync::CLI::run_client('sync') });
	isnt($sync_empty_exit, 0, 'filesync sync before init exits nonzero');
	like($sync_empty_err, qr/no repos|init/i, 'sync gives helpful guidance when unconfigured');

	# Settings::load / explain / logger with no settings file yet.
	my $settings = App::FileSync::Settings::load();
	returns_ok($settings, $SCHEMAS{hashref}, 'Settings::load works with no config file');
	my $explained = App::FileSync::Settings::explain();
	returns_ok($explained, $SCHEMAS{settings_explain}, 'Settings::explain matches POD schema before any file exists');

	# Admin & Transport close idempotency + trailing slash normalization.
	my $admin = App::FileSync::Admin->new(root => "$fresh_server/");
	my $made  = $admin->repo_create(name => $CONFIG{repo_docs});
	ok(-d $made->{master}, 'Admin->repo_create creates server tree on first run');

	# First-time CLI onboarding end-to-end: init -> sync --dry-run -> sync -> verify -> log -> status.
	my ($init_exit, $init_out) = capture_std(sub {
		App::FileSync::CLI::run_client(
			'init',
			'--repo',        $CONFIG{repo_docs},
			'--root',        $fresh_client,
			'--transport',   'local',
			'--server-root', "$fresh_server/",
		);
	});
	is($init_exit, 0, 'first-time filesync init exits 0');
	like($init_out, qr/docs/, 'init output confirms repo setup');

	write_tree_file($fresh_client, 'hello.txt', "first sync\n", $CONFIG{t0});

	my ($dry_exit, $dry_out) = capture_std(sub { App::FileSync::CLI::run_client('sync', '--dry-run') });
	is($dry_exit, 0, 'first-time dry-run exits 0 with omitted --repo (single repo)');
	like($dry_out, qr/dry run/i, 'dry-run output clearly labeled');

	my ($sync_exit, $sync_out) = capture_std(sub { App::FileSync::CLI::run_client('sync') });
	is($sync_exit, 0, 'first-time sync exits 0');
	like($sync_out, qr/pushed 1/, 'first-time sync pushed hello.txt');

	my ($verify_exit, $verify_out) = capture_std(sub { App::FileSync::CLI::run_client('verify', '--deep') });
	is($verify_exit, 0, 'first-time verify exits 0');
	like($verify_out, qr/ok|clean/i, 'verify reports clean tree');

	my ($log_exit, $log_out) = capture_std(sub { App::FileSync::CLI::run_client('log') });
	is($log_exit, 0, 'first-time log exits 0');
	like($log_out, qr/docs/i, 'log output shows repo history');

	# Repeated transport close is safe (POD: "Repeated calls do nothing").
	my $t = App::FileSync::Transport::Local->new(
		root => $fresh_server, repo => $CONFIG{repo_docs}, client => 'probe-1',
	);
	is($t->close(), 1, 'first Transport::Local->close returns 1');
	is($t->close(), 1, 'repeated Transport::Local->close returns 1 safely');

	my @uninit = grep { /uninitialized/i } @warnings;
	is_deeply(\@uninit, [], 'no uninitialized-value warnings emitted across zero-assumption flows');
	verbose('total warnings captured in zero-assumption flow: ' . scalar(@warnings));
};

done_testing();
