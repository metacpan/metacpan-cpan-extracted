#!/usr/bin/env perl
# Path-coverage tests.  The suite already reaches 99% of statements, so the
# control-flow graphs here were mapped from what it does not reach: every
# branch and condition Devel::Cover reported as one-sided (with child
# processes instrumented through PERL5OPT) was traced back to its routine,
# and each routine below gets one test per distinct path through it,
# including the paths the rest of the suite already takes, so the routine's
# whole graph is in one place.
#
# Paths that no input can take were removed from the code rather than
# tested (see Changes): the "no child" guard in both transports' close().
# IO::read_text's "undef" read is not one of them: before Perl 5.38 a read
# that fails (a directory) is not reported by close, so it is checked.  Coverage also reports the
# "both false" side of every "X || DEFAULT" and "X // time" where DEFAULT is
# a true constant; those are not paths and are not listed.  Branches on
# $^O, $IS_WINDOWS and $HAS_MODES are taken on the Windows CI job.
#
# Private subs are callable here because Sub::Private allows it under
# HARNESS_ACTIVE; run this file with prove, not perl.
use strict;
use warnings;

use Errno qw(ENOSPC);
use File::Basename ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use lib "$Bin/lib";
use POSIX ();
use Readonly;
use Test::Mockingbird;
use Test::Most;
use Test::Permissions qw(:revoke :guard);
use Test::Returns;

use App::FileSync::Platform;
use App::FileSync;
use App::FileSync::Admin;
use App::FileSync::Config;
use App::FileSync::Constants qw($TEMP_PREFIX $TRASH_DAYS);
use App::FileSync::I18N qw(message strip_location);
use App::FileSync::IO;
use App::FileSync::Scan;
use App::FileSync::Settings;
use App::FileSync::Snapshot;
use App::FileSync::Store;
use App::FileSync::Transport::Local;
use App::FileSync::Transport::SSH;
use App::FileSync::Trash;
use TestSync;

BEGIN {
	plan skip_all => 'run under prove: private subs need HARNESS_ACTIVE' unless $ENV{HARNESS_ACTIVE};
}

Readonly my %CONFIG => (
	win32        => 'MSWin32',
	repo         => 'docs',
	conflict_max => 200,	# documented cap on a conflict copy's name
	min_stem     => 16,	# documented shortest stem kept
	long_id      => 180,	# leaves less than min_stem of room
	day          => 86_400,
	epoch        => 1_792_627_200,	# 2026-10-22T00:00:00Z
	date         => '2026-10-22',
	old          => 7200,	# seconds: older than the one-hour temp limit
	stale_after  => 3600,
	trash_days   => 3,
	exit_code    => 3,
	kill_signal  => 'KILL',
	date_format  => '%Y-%m-%d',
);

my $IS_WIN32 = $^O eq $CONFIG{win32};

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

sub scratch { return tempdir(CLEANUP => 1) }
sub verbose { diag(@_) if $ENV{TEST_VERBOSE}; return }

sub put_file {
	my ($path, $content) = @_;
	make_path(File::Basename::dirname($path));
	open my $fh, '>', $path or die "Cannot write $path: $!";
	binmode $fh;
	print {$fh} $content // '';
	close $fh or die "Cannot close $path: $!";
	return $path;
}

sub error_of {
	my ($code) = @_;
	local $@;
	return eval { $code->(); 1 } ? undef : strip_location($@);
}

# Purpose: whether this system and account can make symbolic links.
sub can_symlink {
	my $dir = scratch();
	my $link = File::Spec->catfile($dir, 'probe');
	return eval { symlink(File::Spec->catfile($dir, 'nowhere'), $link) } && -l $link ? 1 : 0;
}

# Purpose: a symlink at $link pointing at something that does not exist.
sub dangling {
	my ($link) = @_;
	make_path(File::Basename::dirname($link));
	symlink(File::Spec->catfile(File::Basename::dirname($link), 'no-such-target'), $link) or die "symlink $link: $!";
	return $link;
}

{
	package Path::Logger;
	sub new { return bless {}, shift }
	for my $level (qw(trace debug info notice warn warning error)) {
		no strict 'refs';
		*{$level} = sub { return 1 };
	}
}

sub new_admin {
	my ($root) = @_;
	return App::FileSync::Admin->new(root => $root // scratch(), logger => Path::Logger->new());
}

sub new_repo {
	my $admin = new_admin();
	$admin->repo_create(name => $CONFIG{repo});
	return ($admin, App::FileSync::Store->new(root => $admin->root(), repo => $CONFIG{repo}));
}

sub today { return POSIX::strftime($CONFIG{date_format}, gmtime) }

my $SYMLINKS = can_symlink();

# ===========================================================================
# App::FileSync::conflict_name
#	split -> tail fits ? keep ext : fold ext into stem
#	      -> room < MIN_STEM ? room := MIN_STEM
#	      -> stem longer than room ? trim : keep
# ===========================================================================

subtest 'conflict_name: every path through the budget' => sub {
	my $stamp = '19700101T000000Z';
	# Path 1: short name, extension kept, no trim.
	is(App::FileSync::conflict_name('a.txt', 'pc', 0), "a.conflict-pc-$stamp.txt", 'kept whole');
	# Path 2: stem longer than the room, trimmed to the cap.
	my $trimmed = App::FileSync::conflict_name(('s' x $CONFIG{conflict_max}) . '.txt', 'pc', 0);
	is(length $trimmed, $CONFIG{conflict_max}, 'a long stem is trimmed to the cap');
	# Path 3: an extension too long to keep beside the minimum stem is
	# folded into the stem and trimmed with it.
	my $folded = App::FileSync::conflict_name('a.' . ('e' x $CONFIG{conflict_max}), 'pc', 0);
	like($folded, qr/\.conflict-pc-$stamp\z/, 'an overlong extension is not kept at the end');
	# Path 4 (never taken before): an id so long that the room left for the
	# stem is below the minimum, so the minimum is kept instead.
	my $id = 'i' x $CONFIG{long_id};
	my $name = App::FileSync::conflict_name(('s' x $CONFIG{conflict_max}) . '.txt', $id, 0);
	# The tail is now past the fold limit too, so ".txt" went into the stem.
	like($name, qr/\A(s+)\.conflict-\Q$id\E-$stamp\z/, 'stem, id and stamp, the extension folded');
	my ($stem) = $name =~ /\A(s+)\./;
	is(length $stem, $CONFIG{min_stem}, "the stem keeps its minimum of $CONFIG{min_stem} bytes");
};

# ===========================================================================
# Admin::repo_create directory creation
#	make ok -> save config
#	make fails -> root or meta unwritable ? admin.root_unwritable : rethrow
# ===========================================================================

subtest 'Admin::repo_create: creation fails for a reason other than permissions' => sub {
	# Path: ensure_dir fails, both bases are writable, so the original error
	# is passed on unchanged rather than blamed on the root.
	my $admin = new_admin();
	my $disk_full = do { local $! = ENOSPC; "$!" };
	my $guard = mock_scoped 'App::FileSync::Admin::ensure_dir' => sub { die "$disk_full\n" };
	is(error_of(sub { $admin->repo_create(name => $CONFIG{repo}) }), $disk_full, 'the underlying error, not admin.root_unwritable');
};

subtest 'Admin::repo_create: creation fails because the root is locked' => sub {
	my $root = scratch();
	SKIP: {
		skip_unless_can_revoke('create', 1, $root);
		my $admin = new_admin($root);
		with_revoked(create => $root, sub {
			like(error_of(sub { $admin->repo_create(name => $CONFIG{repo}) }), qr/\AServer root '\Q$root\E' is not writable by this account \(\Q$root\E\)/, 'the root is named');
		});
	}
};

subtest 'Admin::repo_create: creation succeeds' => sub {
	my ($admin, $store) = new_repo();
	ok(-d $store->master_dir(), 'the master exists');
};

# ===========================================================================
# Admin::journal_read file discovery
#	list_dir ok -> read each journal file
#	list_dir fails (no journal directory) -> no events
# ===========================================================================

subtest 'Admin::journal_read: with and without a journal directory' => sub {
	my ($admin, $store) = new_repo();
	$store->journal({ action => 'test', result => 'ok' });
	is(scalar @{ $admin->journal_read(repo => $CONFIG{repo}) }, 1, 'an event is read back');
	File::Path::remove_tree($admin->journal_dir($CONFIG{repo}));
	is_deeply($admin->journal_read(repo => $CONFIG{repo}), [], 'a missing journal directory is an empty journal, not an error');
};

# ===========================================================================
# Admin::client_list role
#	entry is a hash with a role -> that role
#	entry is a hash without one -> client
#	entry is not a hash (hand-edited) -> client
# ===========================================================================

subtest 'Admin::client_list: each shape of client entry' => sub {
	my ($admin, $store) = new_repo();
	my $config = App::FileSync::Config::load_repo($admin->root(), $CONFIG{repo});
	$config->{clients} = { mirror => { role => 'replica' }, plain => {}, legacy => 1 };
	App::FileSync::Config::save_repo($admin->root(), $CONFIG{repo}, $config);
	my %role = map { $_->{client} => $_->{role} } @{ $admin->client_list($CONFIG{repo}) };
	is_deeply(\%role, { mirror => 'replica', plain => 'client', legacy => 'client' }, 'role, default role, legacy entry');
};

# ===========================================================================
# Admin::restore
#	into the master or to a directory ("" means the master)
#	restored a file -> journal carries its sha256; a directory -> it does not
# ===========================================================================

subtest 'Admin::restore: a file and a directory, into the master' => sub {
	my ($admin, $store) = new_repo();
	put_file($store->abs_path('f.txt'), 'file');
	put_file($store->abs_path('d/inner.txt'), 'inner');
	$store->move_to_trash($_, $CONFIG{epoch}) for qw(f.txt d);

	for my $case ([ 'f.txt', 1 ], [ 'd', 0 ]) {
		my ($path, $has_sha) = @{$case};
		# "to" of "" is the master, the same as no "to" at all.
		$admin->restore(repo => $CONFIG{repo}, path => $path, to => '');
		ok(-e $store->abs_path($path), "$path is back in the master");
		my ($event) = grep { $_->{action} eq 'restore' && $_->{path} eq $path } @{ $admin->journal_read(repo => $CONFIG{repo}) };
		is(exists $event->{sha256} ? 1 : 0, $has_sha, "$path: journal sha256 only for a file");
	}
};

# ===========================================================================
# Scan::clean_stale_temps
#	for each entry: lstat fails -> skip | directory -> queue |
#	stale temp -> unlink (ok -> count | refused -> not counted) | else keep
# ===========================================================================

subtest 'Scan::clean_stale_temps: every path through the walk' => sub {
	my $root = scratch();
	is(App::FileSync::Scan::clean_stale_temps(root => $root, max_age => 0), 0, 'an empty tree: the loop runs zero times');

	my $stale = put_file(File::Spec->catfile($root, 'sub', "${TEMP_PREFIX}old"), 'x');
	my $fresh = put_file(File::Spec->catfile($root, "${TEMP_PREFIX}new"), 'x');
	my $other = put_file(File::Spec->catfile($root, 'keep.txt'), 'x');
	my $past = time - $CONFIG{old};
	utime($past, $past, $stale, $other);
	is(App::FileSync::Scan::clean_stale_temps(root => $root, max_age => $CONFIG{stale_after}), 1, 'one stale temporary, found in a subdirectory');
	ok(!-e $stale, '... removed');
	ok(-e $fresh, 'a fresh temporary is kept');
	ok(-e $other, 'an old file that is not a temporary is kept');

	# lstat fails: the entry went between the listing and the stat.
	my $real = \&App::FileSync::IO::list_dir;
	{
		my $guard = mock_scoped 'App::FileSync::Scan::list_dir' => sub { my $names = $real->(@_); return [ @{ $names || [] }, "${TEMP_PREFIX}vanished" ] };
		lives_ok { App::FileSync::Scan::clean_stale_temps(root => $root, max_age => 0) } 'an entry that vanished before its stat is skipped';
	}

	SKIP: {
		skip_unless_can_revoke('delete', 2, $root);
		my $locked = put_file(File::Spec->catfile($root, "${TEMP_PREFIX}locked"), 'x');
		with_revoked(delete => $root, sub {
			is(App::FileSync::Scan::clean_stale_temps(root => $root, max_age => 0), 0, 'an unlink that is refused is not counted');
		});
		ok(-e $locked, '... and the file is still there');
	}
};

# ===========================================================================
# Settings::config_file / load / logger
# ===========================================================================

subtest 'Settings::config_file: given, from the environment, from HOME, none' => sub {
	my $file = put_file(File::Spec->catfile(scratch(), 'settings.json'), '{}');
	is(App::FileSync::Settings::config_file($file), $file, 'a given path is used as given');
	local $ENV{FILESYNC_SETTINGS} = $file;
	is(App::FileSync::Settings::config_file(''), $file, 'an empty one falls back to FILESYNC_SETTINGS');
	local $ENV{FILESYNC_SETTINGS} = File::Spec->catfile(scratch(), 'missing.json');
	is(App::FileSync::Settings::config_file(), undef, 'a FILESYNC_SETTINGS that does not exist is ignored');
	delete local $ENV{FILESYNC_SETTINGS};
	delete local $ENV{HOME};
	delete local $ENV{USERPROFILE};
	# Path never taken before: no setting and no home directory at all.
	is(App::FileSync::Settings::config_file(), undef, 'no home: no default path');
};

subtest 'Settings::load and logger: config_dirs, and an empty log_format' => sub {
	my $file = put_file(File::Spec->catfile(scratch(), 'settings.json'), '{"App__FileSync":{"log_format":""}}');
	my $settings = App::FileSync::Settings::load(config_file => $file, config_dirs => [ scratch() ]);
	returns_ok($settings, { type => 'hashref' }, 'config_dirs is passed on and the settings still load');
	my $format;
	my $real = \&Log::Abstraction::new;
	my $guard = mock_scoped 'Log::Abstraction::new' => sub { my ($class, %args) = @_; $format //= $args{format}; return $real->(@_) };
	App::FileSync::Settings::logger(config_file => $file);
	is($format, App::FileSync::Settings::_defaults()->{log_format}, 'an empty log_format falls back to the default');
};

# ===========================================================================
# Snapshot::restore argument and listing paths
# ===========================================================================

subtest 'Snapshot::restore: empty arguments and an unreadable snapshot' => sub {
	my $root = scratch();
	put_file(File::Spec->catfile($root, 'a.txt'), 'a');
	App::FileSync::Snapshot::create(root => $root, date => $CONFIG{date}, mode => App::FileSync::Snapshot::default_mode());
	throws_ok { App::FileSync::Snapshot::restore(root => $root, date => '', to => scratch()) } qr/\ASnapshot: --date is required/, 'an empty date';
	throws_ok { App::FileSync::Snapshot::restore(root => $root, date => $CONFIG{date}, to => '') } qr/\ASnapshot: no destination given/, 'an empty destination';
	my $to = scratch();
	is(App::FileSync::Snapshot::restore(root => $root, date => $CONFIG{date}, to => $to)->{files}, 1, 'a readable snapshot restores its files');
	my $guard = mock_scoped 'App::FileSync::Snapshot::list_dir' => sub { return undef };
	is(App::FileSync::Snapshot::restore(root => $root, date => $CONFIG{date}, to => scratch())->{files}, 0, 'one that cannot be listed restores nothing, without an error');
};

# ===========================================================================
# Store::move_to_trash and prune_trash
# ===========================================================================

subtest 'Store::move_to_trash: missing, file, dangling symlink, default time' => sub {
	my ($admin, $store) = new_repo();
	is($store->move_to_trash('absent'), undef, 'nothing there: nothing trashed');
	put_file($store->abs_path('a.txt'), 'a');
	my $where = $store->move_to_trash('a.txt');
	my $bucket = File::Spec->catdir(split /-/, today());
	like($where, qr/\Q$bucket\E/, 'no epoch: trashed under today');
	SKIP: {
		skip 'no symlinks here', 2 unless $SYMLINKS;
		my $link = dangling($store->abs_path('link'));
		ok(defined $store->move_to_trash('link', $CONFIG{epoch}), 'a dangling symlink exists for the trash (-l, not -e)');
		ok(!-l $link, '... and is moved');
	}
};

subtest 'Store::prune_trash: days from the argument, the repo config, the default' => sub {
	my ($admin, $store) = new_repo();
	my $days;
	my $real = \&App::FileSync::Trash::prune;
	my $guard = mock_scoped 'App::FileSync::Trash::prune' => sub { my %args = @_; $days = $args{days}; return $real->(@_) };
	$store->prune_trash(days => 1);
	is($days, 1, 'the argument wins');
	delete $store->{config}{trash_days};
	$store->prune_trash();
	is($days, $TRASH_DAYS, 'no argument and no config: the default');
	$store->{config}{trash_days} = $CONFIG{trash_days};
	$store->prune_trash();
	is($days, $CONFIG{trash_days}, 'the repo config');
};

# ===========================================================================
# Trash: move, versions, restore, prune
# ===========================================================================

subtest 'Trash::versions: same day ordered by suffix, days by date' => sub {
	my $trash = scratch();
	my $dir = scratch();
	for my $round (1 .. 3) {
		my $src = put_file(File::Spec->catfile($dir, 'f.txt'), "v$round");
		App::FileSync::Trash::move_to_trash(src => $src, rel => 'f.txt', root => $trash, epoch => $CONFIG{epoch} + ($round == 3 ? $CONFIG{day} : 0));
	}
	my @found = @{ App::FileSync::Trash::versions(root => $trash, rel => 'f.txt') };
	is(scalar @found, 3, 'three versions');
	# versions() returns native paths, so Windows separates with backslashes.
	like($found[0], qr{2026[\\/]10[\\/]23[\\/]f\.txt\z}, 'the newest day first');
	like($found[1], qr{2026[\\/]10[\\/]22[\\/]f\.txt\.1\z}, 'then the same-day copy with the higher suffix');
	like($found[2], qr{2026[\\/]10[\\/]22[\\/]f\.txt\z}, 'then the first copy of that day');
};

subtest 'Trash::move_to_trash and restore: dangling symlinks on each side' => sub {
	SKIP: {
		skip 'no symlinks here', 4 unless $SYMLINKS;
		my $trash = scratch();
		my $dir = scratch();
		# A dangling symlink already holds the dated name: it counts as taken.
		my $bucket = File::Spec->catfile($trash, qw(2026 10 22));
		dangling(File::Spec->catfile($bucket, 'f.txt'));
		my $src = put_file(File::Spec->catfile($dir, 'f.txt'), 'x');
		my $where = App::FileSync::Trash::move_to_trash(src => $src, rel => 'f.txt', root => $trash, epoch => $CONFIG{epoch});
		like($where, qr/f\.txt\.1\z/, 'a dangling symlink in the way gets a suffix, not overwritten');

		# restore: a dangling symlink as the source passes the "missing"
		# check (it is there) and is refused by the "regular file" one ...
		my $link = dangling(File::Spec->catfile($bucket, 'g'));
		my $to = File::Spec->catfile($dir, 'g');
		throws_ok { App::FileSync::Trash::restore(src => $link, to => $to) } qr/\ATrash: \Q$link\E is not a regular file/, 'a dangling symlink is there, but not a file';
		ok(!-e $to && !-l $to, '... and nothing is written');
		# ... and one as the destination is not overwritten.
		my $blocker = dangling(File::Spec->catfile($dir, 'blocked'));
		throws_ok { App::FileSync::Trash::restore(src => $where, to => $blocker) } qr/\ATrash: refusing to overwrite \Q$blocker\E/, 'a dangling symlink in the way is refused';
	}
};

subtest 'Trash::prune: the early exits' => sub {
	is_deeply(App::FileSync::Trash::prune(root => ''), [], 'an empty root');
	is_deeply(App::FileSync::Trash::prune(root => File::Spec->catdir(scratch(), 'missing')), [], 'a root that is not there');
	is_deeply(App::FileSync::Trash::prune(root => scratch(), days => 0), [], 'zero days: keep everything');
};

# ===========================================================================
# IO
# ===========================================================================

subtest 'IO::read_text: empty and non-empty files, and a failed read' => sub {
	# Slurp mode gives "" for an empty file and undef only when the read
	# fails, which is raised whether or not close reports it.
	is(App::FileSync::IO::read_text(put_file(File::Spec->catfile(scratch(), 'empty'), '')), '', 'an empty file is ""');
	is(App::FileSync::IO::read_text(put_file(File::Spec->catfile(scratch(), 'full'), "a\n")), "a\n", 'a file is its contents');
	SKIP: {
		my $dir = scratch();
		skip 'a directory does not open for reading here', 1 unless open my $probe, '<', $dir;
		close $probe;
		throws_ok { App::FileSync::IO::read_text($dir) } qr/\ACannot read \Q$dir\E/, 'a directory: the failed read is io.read';
	}
};

subtest 'IO::clear_target: a dangling symlink is a target to clear' => sub {
	SKIP: {
		skip 'no symlinks here', 2 unless $SYMLINKS;
		my $link = dangling(File::Spec->catfile(scratch(), 'link'));
		is(App::FileSync::IO::clear_target($link), 1, 'cleared');
		ok(!-l $link, '... and gone');
	}
};

# ===========================================================================
# Transports: close() now always reaps; its result follows the exit
# ===========================================================================

subtest 'Transport::SSH close: clean exit, failing exit, killed' => sub {
	SKIP: {
		skip 'a fake ssh script needs a POSIX shell', 3 if $IS_WIN32;
		my %body = (
			clean  => 'exit 0;',
			failed => "exit $CONFIG{exit_code};",
			killed => "kill '$CONFIG{kill_signal}', \$\$; sleep 5;",
		);
		my %want = (clean => 1, failed => 0, killed => 0);
		for my $case (sort keys %body) {
			my $fake = put_file(File::Spec->catfile(scratch(), 'fake-ssh'), "#!$^X\n$body{$case}\n");
			chmod 0o755, $fake;
			my $ssh = App::FileSync::Transport::SSH->new(command => $fake, server => 'host', repo => $CONFIG{repo}, client => 'pc');
			is($ssh->close(), $want{$case}, "$case: close returns $want{$case}");
		}
	}
};

subtest 'Transport::Local close: reaps once, then is a no-op' => sub {
	my $env = TestSync->new_env();
	my $local = App::FileSync::Transport::Local->new(root => $env->{server}, repo => $CONFIG{repo}, client => 'pc');
	ok($local->{pid} > 0, 'a child was started');
	is($local->close(), 1, 'the first close reaps it');
	is($local->{pid}, 0, '... and forgets the pid');
	ok(defined $local->{end}, '... keeping how it ended');
	is($local->close(), 1, 'a second close does nothing');
};

done_testing();
