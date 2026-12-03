#!/usr/bin/env perl

# Logic tests: one proof per partition for each deductive reduction made in
# lib/Object/Configure.pm.  Each subtest names the premise it relies on and
# tests the boundary of that partition once; values inside an already-proven
# partition are deliberately not repeated.

use strict;
use warnings;
use Test::Most;
use Test::Mockingbird;
use File::Temp qw(tempdir);
use File::Spec;
use POSIX ();
use Readonly;

use Object::Configure;

Readonly my %CFG => (
	windows      => 'MSWin32',
	null_logger  => 'NULL',
	kill_timeout => 5,	# mirrors $KILL_TIMEOUT in the module
	child_sleep  => 60,	# watcher stub lifetime unless signalled
	carp_off     => 0,
	carp_on      => 1,
);

# Write a config file in binary mode (exact bytes on every platform)
sub write_config {
	my ($dir, $name, $content) = @_;
	my $path = File::Spec->catfile($dir, $name);
	open(my $fh, '>', $path) or die "Cannot write $path: $!";
	binmode($fh);
	print $fh $content;
	close($fh) or die "Cannot close $path: $!";
	return $path;
}

# Two-level hierarchy used by the load-order proofs
@Logic::Child::ISA = ('Logic::Base');

# ---------------------------------------------------------------------------
# Reductions 1 and 2: discovery builds the list base-first (no sort), and the
# primary file is never de-duplicated against itself.
#   Premise 1: the discovery loop skips any path equal to config_file.
#   Premise 2: ancestors are unshifted child-first, the primary is pushed last.
#   Conclusion: load order is base, child, primary; each file appears once.
# Partitions: primary file distinct from the class file; primary file IS the
# class file.
# ---------------------------------------------------------------------------
subtest 'Load order: base, then class file, then a distinct primary file' => sub {
	plan tests => 4;

	my $dir   = tempdir(CLEANUP => 1);
	my $base  = write_config($dir, 'logic-base.yml',  "Logic__Base:\n  a: base\n  b: base\n  c: base\n");
	my $child = write_config($dir, 'logic-child.yml', "Logic__Child:\n  b: child\n  c: child\n");
	my $app   = write_config($dir, 'app.yml',         "Logic__Child:\n  c: app\n");

	my $result = Object::Configure::configure('Logic::Child', { config_file => $app });

	is_deeply($result->{_config_files}, [ $base, $child, $app ], 'Files loaded base-first, primary last');
	is($result->{a}, 'base',  'Value only in the base file survives');
	is($result->{b}, 'child', 'Class file overrides the base file');
	is($result->{c}, 'app',   'Primary file overrides the class file');
};

subtest 'Load order: primary file that is the class file is loaded once' => sub {
	plan tests => 2;

	my $dir   = tempdir(CLEANUP => 1);
	my $base  = write_config($dir, 'logic-base.yml',  "Logic__Base:\n  a: base\n");
	my $child = write_config($dir, 'logic-child.yml', "Logic__Child:\n  a: child\n");

	my $result = Object::Configure::configure('Logic::Child', { config_file => $child });

	is_deeply($result->{_config_files}, [ $base, $child ], 'Class file listed exactly once, last');
	is($result->{_config_file}, $child, 'It is recorded as the primary file');
};

# ---------------------------------------------------------------------------
# Reduction 3: carp_on_warn is passed straight to _build_logger.
#   Premise 1: _build_logger turns undef into 0.
#   Premise 2: an absent key reads as undef.
#   Conclusion: absent, undef and 0 are one partition ("off"); 1 is the other.
# The spy records the options Log::Abstraction->new actually received.
# ---------------------------------------------------------------------------
subtest 'carp_on_warn: absent, undef and 0 mean off; 1 means on' => sub {
	my @cases = (
		[ 'absent', {},                         $CFG{carp_off} ],
		[ 'undef',  { carp_on_warn => undef },  $CFG{carp_off} ],
		[ 'zero',   { carp_on_warn => 0 },      $CFG{carp_off} ],
		[ 'one',    { carp_on_warn => 1 },      $CFG{carp_on} ],
	);
	plan tests => scalar(@cases);

	my $real_new = \&Log::Abstraction::new;
	for my $case (@cases) {
		my ($label, $params, $expect) = @{$case};
		my $seen;
		my $guard = mock_scoped('Log::Abstraction::new' => sub {
			$seen = $_[1]{carp_on_warn};
			return $real_new->(@_);
		});
		Object::Configure::configure('Logic::Carp', { %{$params} });
		is($seen, $expect, "carp_on_warn $label reaches the logger as $expect");
	}
};

# ---------------------------------------------------------------------------
# Reduction 4a: _config_file / _config_files are set only when a file was
# loaded AND the caller did not supply them.  Three partitions: file loaded
# and key absent (set), file loaded and key supplied (caller wins), no file
# (absent).
# ---------------------------------------------------------------------------
subtest 'Bookkeeping keys: set, preserved, or absent' => sub {
	plan tests => 5;

	my $dir  = tempdir(CLEANUP => 1);
	my $path = write_config($dir, 'logic-keys.yml', "Logic__Keys:\n  k: v\n");

	my $set = Object::Configure::configure('Logic::Keys', { config_file => $path });
	is($set->{_config_file}, $path, 'Loaded file recorded when the caller gave none');
	is_deeply($set->{_config_files}, [ $path ], 'Loaded file list recorded');

	my $kept = Object::Configure::configure('Logic::Keys', {
		config_file => $path, _config_file => 'caller', _config_files => [ 'caller' ],
	});
	is($kept->{_config_file}, 'caller', 'Caller-supplied _config_file is not overwritten');
	is_deeply($kept->{_config_files}, [ 'caller' ], 'Caller-supplied _config_files is not overwritten');

	my $none = Object::Configure::configure('Logic::Keys', {});
	ok(!exists($none->{_config_file}) && !exists($none->{_config_files}), 'No file: neither key exists');
};

# ---------------------------------------------------------------------------
# Reduction 4b: the stash slice is assigned unconditionally.
#   Premise: assigning an empty slice adds no keys.
#   Conclusion: with nothing stashed the result gains no stray key; with a
#   coderef stashed it comes back as the same reference.
# ---------------------------------------------------------------------------
subtest 'Stash re-attach: empty stash adds nothing; coderef returns intact' => sub {
	plan tests => 2;

	my $plain = Object::Configure::configure('Logic::Stash', { k => 1 });
	ok(!exists($plain->{''}), 'Empty slice assignment created no key');

	my $code = sub { 1 };
	my $with = Object::Configure::configure('Logic::Stash', { cb => $code });
	is($with->{cb}, $code, 'Stashed coderef returned as the same reference');
};

# ---------------------------------------------------------------------------
# Reduction 5: _find_class_config_file dereferences $config_dirs // [].
#   Premise 1: configure() lets only undef or an arrayref through.
#   Premise 2: undef and [] both mean "no extra directories".
#   Conclusion: they are one partition, sharing a single cache entry.
# ---------------------------------------------------------------------------
subtest 'Finder: undef and [] config_dirs are one partition' => sub {
	plan tests => 3;

	my $dir  = tempdir(CLEANUP => 1);
	my $file = write_config($dir, 'logic-find.yml', "a: 1\n");
	my $base = File::Spec->catfile($dir, 'base.yml');

	local %Object::Configure::_find_cache = ();
	my $with_undef = Object::Configure::_find_class_config_file('Logic::Find', $base, undef);
	my $with_empty = Object::Configure::_find_class_config_file('Logic::Find', $base, []);

	is($with_undef, $file, 'undef: file found');
	is($with_empty, $with_undef, '[]: same result');
	is(scalar(keys %Object::Configure::_find_cache), 1, 'Both share one cache entry');
};

# ---------------------------------------------------------------------------
# Reduction 6: _reload_object_config.
#   Premise 1: _build_logger returns 'NULL' unchanged.
#   Premise 2: undef must stay undef (not become a default logger).
#   Conclusion: logger partitions are undef, 'NULL', and anything else
#   (rebuilt).  A dotted key such as 'logger.file' is a plain value.
# Also: non-hash settings return 0 at once; success returns 1; the 'NULL'
# string logger is never treated as a class (blessed guard).
# Config::Abstraction is mocked so the settings are exact, including undef.
# ---------------------------------------------------------------------------
my @null_info_calls;
{
	no strict 'refs';	## no critic (ProhibitNoStrict)
	# A package named NULL: before the blessed() guard, 'NULL'->can('info')
	# would have found and called this
	*{'NULL::info'} = sub { push @null_info_calls, [@_]; return };
}

subtest 'Reload: logger partitions, dotted keys, return values' => sub {
	plan tests => 9;

	my $dir  = tempdir(CLEANUP => 1);
	my $path = write_config($dir, 'logic-reload.yml', "unused: 1\n");

	my $settings;
	my $guard = mock_scoped(
		'Config::Abstraction::new'            => sub { return bless {}, 'Config::Abstraction' },
		'Config::Abstraction::merge_defaults' => sub { return $settings },
	);

	my $obj = bless { _config_file => $path, logger => 'old' }, 'Logic::Reload';

	$settings = { logger => undef };
	is(Object::Configure::_reload_object_config($obj), 1, 'Success returns 1');
	ok(!defined($obj->{logger}), 'undef logger stored as undef, not a default logger');

	$settings = { logger => $CFG{null_logger} };
	@null_info_calls = ();
	Object::Configure::_reload_object_config($obj);
	is($obj->{logger}, $CFG{null_logger}, q{'NULL' logger stored as 'NULL'});
	is(scalar(@null_info_calls), 0, q{'NULL' string not called as a class});

	$settings = { logger => { level => 'debug' } };
	Object::Configure::_reload_object_config($obj);
	isa_ok($obj->{logger}, 'Log::Abstraction', 'Hashref logger is rebuilt');

	$settings = { 'logger.file' => '/tmp/x.log', _secret => 'no' };
	Object::Configure::_reload_object_config($obj);
	is($obj->{'logger.file'}, '/tmp/x.log', 'Dotted key is a plain value');
	ok(!exists($obj->{_secret}), 'Private key not applied');

	$settings = '';
	$obj->{k} = 'kept';
	is(Object::Configure::_reload_object_config($obj), 0, 'Non-hash settings return 0');
	is($obj->{k}, 'kept', 'Object untouched on failure');
};

# ---------------------------------------------------------------------------
# Reduction 7: disable_hot_reload waits with one test per pass.
#   Premise: the loop ends with $kid == 0 only when the deadline passed.
#   Partition proved here: a child that honours SIGTERM is reaped on an early
#   pass, so the call returns well inside the timeout and no SIGKILL wait
#   happens.  (The SIGTERM-ignoring partition is proved in t/edge_cases.t.)
# ---------------------------------------------------------------------------
subtest 'disable_hot_reload: a cooperative watcher is reaped before the deadline' => sub {
	plan tests => 3;

	SKIP: {
		skip 'No fork-based watcher on Windows', 3 if $^O eq $CFG{windows};

		my $pid = fork();
		skip "fork failed: $!", 3 unless defined $pid;
		if($pid == 0) {
			sleep($CFG{child_sleep});
			POSIX::_exit(0);
		}

		local %Object::Configure::_config_watchers = (pid => $pid);
		my $started = time();
		Object::Configure::disable_hot_reload();
		my $elapsed = time() - $started;

		cmp_ok($elapsed, '<', $CFG{kill_timeout}, 'Returned before the SIGKILL deadline');
		is(waitpid($pid, POSIX::WNOHANG()), -1, 'Watcher already reaped');
		ok(!%Object::Configure::_config_watchers, 'Watcher state cleared');
	}
};

done_testing();
