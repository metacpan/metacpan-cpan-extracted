#!/usr/bin/env perl
# A reboot part way through a sync.
#
# A reboot (or a power cut, or the OOM killer) stops the client and the
# server at once: no eval unwinds, no temporary file is removed, the server
# never sees end of file and so journals nothing.  t/transaction.t covers the
# gentler failures, where Perl dies and both sides clean up; this file covers
# the abrupt one.  The design says it is safe because:
#	- every file is installed by renaming a verified temporary file, so a
#	  path holds either its old or its new version, never half of one;
#	- the master index and the client's base are written only after "done",
#	  so the next session plans from the last agreed state, and a path the
#	  interrupted run already brought into agreement plans as "same";
#	- deletions and conflict losers are moved (to the trash or a conflict
#	  name), never unlinked;
#	- the repo locks are flock()s, which die with the process;
#	- temporary files are ignored by the scan and swept after an hour.
#
# The test forks a real sync and SIGKILLs the server and then the client just
# before the Nth protocol request, for every N the plan makes (and once more
# after "done", before the client saves its cache).  It then "reboots": runs
# the next sync, checks that nothing was lost and both trees agree, lets an
# hour pass for the temporary files, and checks that a further sync has
# nothing to do.
#
# The plan of the interrupted sync holds every kind of action: pushes and
# pulls (whole, chunked and delta), deletions both ways, directories both
# ways, and conflicts won by each side.
#
# Private subs are replaced by name; Sub::Private allows that under
# HARNESS_ACTIVE, so run this file with prove, not perl.

use strict;
use warnings;

use Digest::SHA qw(sha256 sha256_hex);
use File::Find ();
use File::Path qw(remove_tree);
use File::Spec;
use File::Temp ();
use FindBin qw($Bin);
use List::Util qw(first);
use lib "$Bin/lib";
use POSIX qw(WIFSIGNALED WTERMSIG);
use Readonly;
use Test::Most;

use App::FileSync::Platform;
use App::FileSync::Admin;
use App::FileSync::Client;
use App::FileSync::Config;
use App::FileSync::Constants qw($EXIT_OK $EXIT_WARNINGS $TEMP_PREFIX $STALE_TEMP_SECONDS $ROOT_MARKER $SNAPSHOT_DIR);
use TestSync;

plan skip_all => 'needs fork and SIGKILL' if $^O eq 'MSWin32';

Readonly my %CONFIG => (
	repo       => 'docs',
	other      => 'test-2',
	t0         => 1_790_000_000,	# the first sync's files
	edited     => 1_790_000_100,	# one side's edit
	later      => 1_790_000_200,	# the other side's, later edit
	third      => 1_790_000_300,	# an edit made after the crash
	big        => 600 * 1024,	# three chunks of $App::FileSync::Client::CHUNK
	delta      => 200 * 1024,	# big enough for a delta, under one chunk
	patch_at   => 100 * 1024,	# where a delta file is changed
	patch      => 'changed in the middle',
	forever    => 'never',	# a crash point that is never reached
	after_done => 'after done',	# the crash point after the last request
	padding    => 30,		# untouched files, so two deletions pass the delete guard
	nap        => 60,		# how long a killed child waits for its signal
	hour       => $STALE_TEMP_SECONDS + 60,	# long enough for the temp sweep
	room       => 32 * 1024 * 1024,	# free space wanted: a scenario holds about 5 MB
	room_chunk => 1024 * 1024,
);

plan skip_all => "less than $CONFIG{room} bytes free for temporary files" unless room_to_spare();

# Whether the temporary directory has room for a few scenarios at once: some
# smokers run with a nearly full disk, where this test would fail on space,
# not on the code.  Nothing portable reports free space, so write and remove a
# file of that size.
sub room_to_spare {
	my $probe = File::Temp->new(UNLINK => 1);
	binmode $probe;
	my $chunk = "\0" x $CONFIG{room_chunk};
	for (1 .. $CONFIG{room} / $CONFIG{room_chunk}) {
		print {$probe} $chunk or return 0;
	}
	return close($probe) ? 1 : 0;
}

Readonly my $TEMP_NAME => qr/\A\Q$TEMP_PREFIX\E/;
Readonly my $CONFLICT_NAME => qr/\.conflict-/;
Readonly my $SIGKILL => 9;

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# $length bytes that no block of any other file resembles.
sub noise {
	my ($seed, $length) = @_;
	my $bytes = join '', map { sha256("$seed/$_") } 1 .. int($length / 32) + 1;
	return substr($bytes, 0, $length);
}

sub master_dir {
	my ($env) = @_;
	return File::Spec->catdir($env->{server}, 'master', $CONFIG{repo});
}

# Every regular file under $dir: relative path => content.  The root marker
# and snapshots are the client's own, so they are left out.
sub files_in {
	my ($dir) = @_;
	my %files;
	File::Find::find({ no_chdir => 1, wanted => sub {
		return unless -f $_;
		(my $rel = File::Spec->abs2rel($_, $dir)) =~ s{\\}{/}g;
		return if $rel eq $ROOT_MARKER || $rel =~ m{\A\Q$SNAPSHOT_DIR\E/};
		open my $fh, '<:raw', $_ or die "Cannot read $_: $!";
		local $/;
		$files{$rel} = <$fh>;
		close $fh;
	} }, $dir) if -d $dir;
	return \%files;
}

# The files under $dir, other than temporary files: relative path => hash.
sub hashes_of {
	my ($dir) = @_;
	my $files = files_in($dir);
	return { map { $_ => sha256_hex($files->{$_}) } grep { (split m{/})[-1] !~ $TEMP_NAME } keys %{$files} };
}

# The contents found anywhere under $dir, as a set of hashes.
sub hashes_under {
	my ($dir) = @_;
	return { map { sha256_hex($_) => 1 } values %{ files_in($dir) } };
}

sub temps_in {
	my ($dir) = @_;
	return [ grep { (split m{/})[-1] =~ $TEMP_NAME } keys %{ files_in($dir) } ];
}

# Set every temporary file's mtime back, as if the machine had been off for
# an hour, so the next session's sweep removes them.
sub age_temps {
	my ($env) = @_;
	my $then = time - $CONFIG{hour};
	for my $dir ($env->{client}, master_dir($env)) {
		utime($then, $then, File::Spec->catfile($dir, split m{/})) for @{ temps_in($dir) };
	}
	return;
}

# A repo synced once, then changed on both sides so that the next plan holds
# every kind of action.  Returns the env and what each path must end up as.
sub scenario {
	my $env = TestSync->new_env();
	my %first = (
		'keep.txt'           => "untouched\n",
		'edit_client.txt'    => "client will edit\n",
		'edit_server.txt'    => "server will edit\n",
		'gone_client.txt'    => "client will delete\n",
		'gone_server.txt'    => "server will delete\n",
		'both_client.txt'    => "both edit, client later\n",
		'both_master.txt'    => "both edit, master later\n",
		'delta/up.bin'       => noise('up', $CONFIG{delta}),
		'delta/down.bin'     => noise('down', $CONFIG{delta}),
		map { ("pad/$_.txt" => "padding $_\n") } 1 .. $CONFIG{padding},
	);
	$env->write_file(client => $_, $first{$_}, $CONFIG{t0}) for keys %first;
	my $synced = $env->sync();
	die "the first sync failed: exit $synced->{exit}" unless $synced->{exit} == $EXIT_OK;

	my %edit = (
		client => {
			'edit_client.txt' => "client edited\n",
			'new/up.bin'      => noise('new up', $CONFIG{big}),
			'both_client.txt' => [ "client's winning edit\n", $CONFIG{later} ],
			'both_master.txt' => "client's losing edit\n",
			'delta/up.bin'    => patched($first{'delta/up.bin'}),
		},
		server => {
			'edit_server.txt' => "server edited\n",
			'new/down.bin'    => noise('new down', $CONFIG{big}),
			'both_client.txt' => "master's losing edit\n",
			'both_master.txt' => [ "master's winning edit\n", $CONFIG{later} ],
			'delta/down.bin'  => patched($first{'delta/down.bin'}),
		},
	);
	for my $side (keys %edit) {
		for my $path (keys %{ $edit{$side} }) {
			my ($content, $mtime) = ref $edit{$side}{$path} ? @{ $edit{$side}{$path} } : ($edit{$side}{$path}, $CONFIG{edited});
			$env->write_file($side => $path, $content, $mtime);
		}
	}
	unlink $env->client_path('gone_client.txt') or die $!;
	unlink $env->server_path('gone_server.txt') or die $!;
	mkdir $env->client_path('empty_up') or die $!;
	mkdir $env->server_path('empty_down') or die $!;

	my %want = (
		%first,
		'edit_client.txt' => $edit{client}{'edit_client.txt'},
		'edit_server.txt' => $edit{server}{'edit_server.txt'},
		'new/up.bin'      => $edit{client}{'new/up.bin'},
		'new/down.bin'    => $edit{server}{'new/down.bin'},
		'both_client.txt' => $edit{client}{'both_client.txt'}[0],
		'both_master.txt' => $edit{server}{'both_master.txt'}[0],
		'delta/up.bin'    => $edit{client}{'delta/up.bin'},
		'delta/down.bin'  => $edit{server}{'delta/down.bin'},
	);
	delete @want{qw(gone_client.txt gone_server.txt)};

	return ($env, {
		files   => \%want,
		dirs    => [qw(empty_up empty_down)],
		losers  => [ $edit{server}{'both_client.txt'}, $edit{client}{'both_master.txt'} ],
		trashed => { server => $first{'gone_client.txt'}, client => $first{'gone_server.txt'} },
	});
}

sub patched {
	my ($bytes) = @_;
	substr($bytes, $CONFIG{patch_at}, length $CONFIG{patch}) = $CONFIG{patch};
	return $bytes;
}

# Run a sync in a child, and SIGKILL the server and then the child just before
# its $at'th request (counted from 1), before its first request of a command
# when $at is "cmd:NAME", or after "done" when $at is $CONFIG{after_done}.
# Returns the child's wait status and, when the sync ran to the end, the
# command of each request it made, in order.
sub sync_until_reboot {
	my ($env, $at) = @_;

	my $tally = File::Spec->catfile($env->{base}, 'requests');
	unlink $tally;
	my $pid = fork() // die "fork: $!";
	if ($pid) {
		waitpid($pid, 0) == $pid or die "waitpid: $!";
		my $status = $?;
		my @made;
		if (open my $fh, '<', $tally) {
			chomp(@made = <$fh>);
			close $fh;
		}
		return ($status, \@made);
	}

	# The child.  Nothing here returns.
	my ($server, $count, @made) = (0, 0);
	my $reboot = sub {
		if ($server) {
			kill KILL => $server;
			waitpid($server, 0);
		}
		kill KILL => $$;
		sleep $CONFIG{nap} while 1;
	};
	my %original = map { $_ => \&{"App::FileSync::Client::$_"} } qw(_transport _request _save_cache);
	{
		no strict 'refs';	## no critic (TestingAndDebugging::ProhibitNoStrict)
		no warnings 'redefine';
		*{'App::FileSync::Client::_transport'} = sub {
			my $transport = $original{_transport}->(@_);
			$server = $transport->{pid};
			return $transport;
		};
		*{'App::FileSync::Client::_request'} = sub {
			my $command = $_[2]{cmd} // '';
			$reboot->() if ++$count eq $at || $at eq "cmd:$command";
			push @made, $command;
			goto &{ $original{_request} };
		};
		*{'App::FileSync::Client::_save_cache'} = sub {
			$reboot->() if $at eq $CONFIG{after_done};
			goto &{ $original{_save_cache} };
		};
	}
	my $result = eval { $env->sync() };
	if ($result && ($result->{exit} == $EXIT_OK || $result->{exit} == $EXIT_WARNINGS) && open my $fh, '>', $tally) {
		print {$fh} map { "$_\n" } @made;
		close $fh;
	}
	POSIX::_exit(0);
}

# What the next syncs after a reboot must find: everything in place, both
# trees the same, nothing lost, and then nothing left to do.
sub check_recovery {
	my ($env, $want, $label) = @_;

	my $result = eval { $env->sync() };
	ok($result, "$label: the sync after the reboot runs") or return diag($@);
	ok($result->{exit} == $EXIT_OK || $result->{exit} == $EXIT_WARNINGS, "$label: and succeeds")
		or diag(explain($result));

	my %client = %{ hashes_of($env->{client}) };
	my %master = %{ hashes_of(master_dir($env)) };
	my @wrong = grep { ($client{$_} // '') ne sha256_hex($want->{files}{$_}) || ($master{$_} // '') ne $client{$_} }
		sort keys %{ $want->{files} };
	is_deeply(\@wrong, [], "$label: every path holds its expected version on both sides");
	# A conflict copy is made during the session, on the side that lost, and
	# crosses to the other side in the next session, as in any sync.
	my %copies = map { $_ => 1 } values %client, values %master;
	ok((!grep { !$copies{ sha256_hex($_) } } @{ $want->{losers} }), "$label: each conflict's losing version is kept");
	ok(!grep({ exists $client{$_} || exists $master{$_} } qw(gone_client.txt gone_server.txt)), "$label: the deleted files stay deleted");
	ok(hashes_under($env->meta_path('trash'))->{ sha256_hex($want->{trashed}{server}) },
		"$label: the file deleted on the client is in the server's trash");
	ok(hashes_under(File::Spec->catdir($env->{home}, 'trash'))->{ sha256_hex($want->{trashed}{client}) },
		"$label: the file deleted on the server is in the client's trash");
	ok(-d $env->client_path($_) && -d $env->server_path($_), "$label: directory $_ is on both sides") for @{ $want->{dirs} };

	# An hour later the temporary files are swept and the conflict copies
	# cross; then the trees are the same, and nothing is left to do.
	age_temps($env);
	my $next = $env->sync();
	is($next->{exit}, $EXIT_OK, "$label: the sync after that succeeds without warnings") or diag(explain($next));
	%client = %{ hashes_of($env->{client}) };
	is_deeply(\%client, hashes_of(master_dir($env)), "$label: and leaves the client and the master holding the same files");
	is(scalar(grep { $_ =~ $CONFLICT_NAME } keys %client), scalar @{ $want->{losers} }, "$label: with one copy per conflict");
	my $idle = $env->sync();
	my @did = grep { $idle->{summary}{$_} } qw(pulled pushed deleted conflicts);
	is_deeply(\@did, [], "$label: the next sync has nothing to do") or diag(explain($idle));
	is_deeply([ @{ temps_in($env->{client}) }, @{ temps_in(master_dir($env)) } ], [], "$label: and no temporary file is left");
	return 1;
}

# ===========================================================================
# Every crash point
# ===========================================================================

# The requests the uninterrupted sync makes.
my @requests = do {
	my ($env) = scenario();
	my ($status, $made) = sync_until_reboot($env, $CONFIG{forever});
	ok(!WIFSIGNALED($status), 'without a reboot the sync runs to the end');
	@{$made};
};
cmp_ok(scalar @requests, '>', 0, 'and makes ' . scalar(@requests) . ' requests');

# Each point takes about two seconds, so by default only the first request of
# each command, and the second of a chunked upload and download (when half a
# file has crossed), are tried.  Extended testing, as on CI, tries them all.
my @points = (1 .. @requests);
unless ($ENV{EXTENDED_TESTING} || $ENV{GITHUB_ACTIONS}) {
	my %first;
	for my $n (reverse @points) {
		$first{ $requests[ $n - 1 ] } = $n;
	}
	# The first chunk (or get) that follows another: part of the file is in a
	# temporary file on the receiving side.
	my @half = grep { defined } map {
		my $kind = $_;
		first { $_ > 1 && $requests[ $_ - 1 ] eq $kind && $requests[ $_ - 2 ] eq $kind } @points;
	} qw(chunk get);
	@points = sort { $a <=> $b } values %first, @half;
	note('extended testing tries all ' . scalar(@requests) . ' crash points');
}

my %left;	# which crash points left a temporary file, and where
for my $at (@points, $CONFIG{after_done}) {
	my $label = $at eq $CONFIG{after_done} ? 'reboot after done' : "reboot before request $at ($requests[$at - 1])";
	subtest $label => sub {
		my ($env, $want) = scenario();
		my ($status) = sync_until_reboot($env, $at);
		ok(WIFSIGNALED($status) && WTERMSIG($status) == $SIGKILL, 'the sync was killed') or return;
		$left{client}++ if @{ temps_in($env->{client}) };
		$left{master}++ if @{ temps_in(master_dir($env)) };
		check_recovery($env, $want, $label);
		# The env's directory would otherwise stay until the test exits,
		# and sixty of them add up.
		remove_tree($env->{base});
	};
}

# Without these the loop above could pass without testing a half transfer.
ok($left{client}, 'some reboots left half a pull on the client');
ok($left{master}, 'and some left half an upload in the master');

# ===========================================================================
# Another client syncs before the rebooted one comes back
# ===========================================================================

subtest 'another client syncs and edits before the rebooted client returns' => sub {
	my $env = TestSync->new_env();
	$env->write_file(client => 'shared.txt', "first\n", $CONFIG{t0});
	$env->sync();

	# The first client pushes its edit, and is rebooted before "done".
	$env->write_file(client => 'shared.txt', "first client's edit\n", $CONFIG{edited});
	my ($status) = sync_until_reboot($env, 'cmd:done');
	ok(WIFSIGNALED($status), 'the first client was killed before done');
	is($env->read_file(server => 'shared.txt'), "first client's edit\n", 'after its push reached the master');

	# The second client pulls that, edits it, and pushes.
	my $other = second_client($env);
	sync_as($other);
	write_other($other, 'shared.txt', "second client's edit\n", $CONFIG{third});
	sync_as($other);

	# The first client comes back.  Its base predates its own push, so its
	# copy looks edited too: a conflict the later edit wins.  Nothing is lost.
	my $result = $env->sync();
	is($env->read_file(client => 'shared.txt'), "second client's edit\n", "the second client's later edit wins");
	is($env->read_file(server => 'shared.txt'), "second client's edit\n", 'on both sides');
	my %hashes = %{ hashes_under($env->{client}) };
	ok($hashes{ sha256_hex("first client's edit\n") }, "the first client's edit is still there (as a conflict copy)");

	TODO: {
		local $TODO = 'the base is saved only at done, so a path a killed session already agreed on is replanned from the older base';
		is($result->{summary}{conflicts}, 0, 'no conflict: the first client never changed the file again');
	}
};

# A power cut, rather than a clean reboot, is covered by the durability
# subtest in t/regressions.t: every installed file and its directory are
# flushed to the disk before the base or cache that records them is written.

# ---------------------------------------------------------------------------
# The second client (as in t/transaction.t)
# ---------------------------------------------------------------------------

sub second_client {
	my ($env) = @_;

	my %other = map { $_ => File::Spec->catdir($env->{base}, "$CONFIG{other}-$_") } qw(root home);
	mkdir $_ or die "Cannot create $_: $!" for values %other;
	open my $marker, '>', File::Spec->catfile($other{root}, $ROOT_MARKER) or die $!;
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

sub sync_as {
	my ($other) = @_;
	local $ENV{FILESYNC_HOME} = $other->{home};
	local $ENV{FILESYNC_SETTINGS} = $other->{settings};
	return App::FileSync::Client->new(config => $other->{config}, name => $CONFIG{repo}, opts => {})->sync();
}

sub write_other {
	my ($other, $rel, $content, $mtime) = @_;
	my $path = File::Spec->catfile($other->{root}, $rel);
	open my $fh, '>:raw', $path or die "Cannot write $path: $!";
	print {$fh} $content;
	close $fh;
	utime($mtime, $mtime, $path);
	return $path;
}

done_testing();
