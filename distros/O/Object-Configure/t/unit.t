#!/usr/bin/env perl

use strict;
use warnings;
use Test::Most;
use Test::Mockingbird 0.14;	# mock_core() of fork(): 0.13 croaks "cannot build CORE::fork delegator"
use File::Temp qw(tempdir);
use File::Spec;
use Readonly;
use Scalar::Util qw(blessed);
use Test::Returns;
use Errno qw(EACCES EAGAIN EINVAL ENOENT);

# Fork is a builtin, so it can only be intercepted for code compiled after
# the override exists: install it BEFORE the module is loaded.  It calls
# straight through to the real fork() unless a test sets $FAIL_FORK, which is
# the only way to reach the documented "Failed to fork" croak.
our $FAIL_FORK = 0;
BEGIN {
	mock_core('fork' => sub {
		my $real_fork = shift;
		if($main::FAIL_FORK) {
			$! = EAGAIN;
			return undef;
		}
		return $real_fork->();
	});
}

# Load the module under test
BEGIN { use_ok('Object::Configure') }

# ============================================================================
# API LEDGER
# Every message (error or warning) and every return state documented in the
# POD, one entry each.  An entry is deleted only by covered(), and only when
# the assertion that proves it has passed.  The last subtest fails for every
# entry left, so an untested documented behaviour cannot go unnoticed.
# Nothing is pre-deleted: coverage has to be demonstrated, not claimed.
# ============================================================================
my %ledger = (
	# configure() messages
	msg_configure_no_class      => 'Object::Configure: configure: what class do you want to configure?',
	msg_configure_bad_class     => 'Object::Configure: configure: invalid class name (...): CLASS',
	msg_configure_not_hash      => 'Object::Configure: configure: params must be a hash reference',
	msg_configure_dirs_array    => 'Object::Configure: configure: config_dirs must be an array reference',
	msg_configure_traversal     => 'CLASS: config_file contains path traversal sequences: FILE',
	msg_configure_unreadable    => 'CLASS: FILE: OS-ERROR',
	msg_configure_cant_load     => q{Warning: Can't load configuration from FILE: DETAIL},
	msg_configure_env_traversal => 'Object::Configure: config_path contains path traversal sequences: PATH',
	msg_configure_bad_cache     => 'Object::Configure: configure: cache must be an object with get() and set() methods',
	msg_cache_get_failed        => 'Object::Configure: cache get failed: ERROR',
	msg_cache_set_failed        => 'Object::Configure: cache set failed: ERROR',

	# instantiate() messages
	msg_instantiate_usage       => 'Usage: Params::Get->Object::Configure::instantiate(class => $val)',
	msg_instantiate_new_dies    => 'exception from $class->new propagates unchanged',

	# enable_hot_reload() messages
	msg_enable_fork_failed      => 'Failed to fork config watcher: OS-ERROR',
	msg_enable_cb_not_code      => 'Object::Configure::enable_hot_reload: callback must be a code reference',

	# reload_config() warnings
	msg_reload_failed           => 'Failed to reload config for object: ERROR',
	msg_reload_traversal        => 'Object::Configure: _reload_object_config: refusing path with traversal sequences: PATH',
	msg_reload_cant_load        => q{Warning: Can't load configuration from FILE: DETAIL (on reload)},

	# register_object() messages, including its SIGUSR1 handler's warnings
	msg_register_usage          => 'Object::Configure::register_object: Usage ($class, $obj)',
	msg_register_not_blessed    => 'Object::Configure::register_object: $obj must be a blessed reference',
	msg_handler_cb_failed       => 'Object::Configure: hot reload callback failed: ERROR',
	msg_handler_no_chain        => 'Object::Configure: Cannot chain to non-code USR1 handler: HANDLER',
	msg_handler_reload_failed   => 'Object::Configure: hot reload failed: ERROR',

	# Return states
	ret_configure_hashref       => 'configure() returns a hashref',
	ret_configure_logger_object => 'logger is a Log::Abstraction instance',
	ret_configure_logger_null   => q{logger is the string 'NULL'},
	ret_configure_file_keys     => '_config_file and _config_files set when a file is loaded',
	ret_configure_no_file_keys  => '_config_file and _config_files absent when none is loaded',
	ret_configure_cache_hit     => 'with a cache, an unchanged file is not parsed again',
	ret_configure_cache_invalidated => 'with a cache, an edited file is parsed again',
	ret_configure_cache_passthrough => 'the cache object is left in the returned hash',
	ret_instantiate_object      => 'instantiate() returns a $class object with a class key',
	ret_instantiate_registered  => 'instantiate() registers the object when _config_file is set',
	ret_instantiate_unregistered => 'instantiate() does not register without _config_file',
	ret_enable_pid              => 'enable_hot_reload() returns the watcher PID (> 0)',
	ret_enable_already_active   => 'enable_hot_reload() returns empty when already active',
	ret_enable_windows          => 'enable_hot_reload() is a no-op returning empty on Windows',
	ret_enable_installs_handler => 'enable_hot_reload() installs the SIGUSR1 handler before forking',
	ret_restore_stops_watcher   => 'restore_signal_handlers() stops a running watcher',
	ret_disable_void            => 'disable_hot_reload() returns nothing and clears watcher state',
	ret_reload_count            => 'reload_config() returns the count of reloaded objects',
	ret_reload_zero             => 'reload_config() returns 0 when nothing was reloaded',
	ret_reload_ancestors        => 'reload re-merges ancestor files, not just the most specific one',
	ret_reload_shared_parse     => 'a file shared by several objects is parsed once per reload',
	ret_reload_fallback         => 'reload works without Config::Abstraction::reload() (pre-0.44)',
	ret_register_void           => 'register_object() returns nothing',
	ret_register_chain          => 'SIGUSR1 handler runs reload, callback, then the previous handler',
	ret_register_named_chain    => 'a previous handler given as a sub name is called',
	ret_teardown_restore        => 'teardown (guard DESTROY) restores the previous handler while ours is live',
	ret_teardown_on_top         => 'teardown leaves a handler installed on top of ours',
	ret_restore_void            => 'restore_signal_handlers() returns nothing and clears the record',
	ret_info_hashref            => 'get_signal_handler_info() returns a hashref with the four documented keys',

	# Global state: no public routine may touch $@, $!, $_ or a pending alarm()
	global_configure            => 'configure() leaves $@ $! $_ alarm alone',
	global_instantiate          => 'instantiate() leaves $@ $! $_ alarm alone',
	global_enable_hot_reload    => 'enable_hot_reload() leaves $@ $! $_ alarm alone',
	global_disable_hot_reload   => 'disable_hot_reload() leaves $@ $! $_ alarm alone',
	global_reload_config        => 'reload_config() leaves $@ $! $_ alarm alone',
	global_register_object      => 'register_object() leaves $@ $! $_ alarm alone',
	global_restore_signal_handlers => 'restore_signal_handlers() leaves $@ $! $_ alarm alone',
	global_get_signal_handler_info => 'get_signal_handler_info() leaves $@ $! $_ alarm alone',
);
my %ledger_keys = map { $_ => 1 } keys %ledger;	# for catching typos in covered()

# Strike a ledger entry, but only if the proving assertion passed.  An
# unknown key is a test bug and fails loudly rather than being ignored.
sub covered {
	my ($key, $passed) = @_;
	if(!$ledger_keys{$key}) {
		fail("covered(): unknown ledger key '$key'");
	} elsif($passed) {
		delete $ledger{$key};
	}
	return $passed;
}

# Strike ledger entries that cannot be demonstrated on this platform (hot
# reload and SIGUSR1 do not exist on Windows), so the completion check at
# the end does not report them as untested.  Call it just before skipping.
sub not_applicable {
	my ($reason, @keys) = @_;
	for my $key (@keys) {
		fail("not_applicable(): unknown ledger key '$key'") unless $ledger_keys{$key};
		delete $ledger{$key};
	}
	verbose_diag("not applicable ($reason): @keys");
	return;
}

# Mock helper: create temp config file
sub create_test_config {
	my ($dir, $filename, $content) = @_;
	my $path = File::Spec->catfile($dir, $filename);
	open my $fh, '>', $path or die "Cannot write $path: $!";
	print $fh $content;
	close $fh;
	return $path;
}

subtest 'configure() - API: requires class parameter' => sub {
	plan tests => 1;

	throws_ok {
		Object::Configure::configure(undef, {});
	} qr/configure: what class do you want to configure/,
		'Croaks when class is undef';
};

subtest 'configure() - API: accepts optional params hashref' => sub {
	plan tests => 3;

	my $result1 = Object::Configure::configure('Test::Class::One');
	ok(defined($result1), 'Works with no params');

	my $result2 = Object::Configure::configure('Test::Class::Two', {});
	ok(defined($result2), 'Works with empty hashref');

	my $result3 = Object::Configure::configure('Test::Class::Three', { foo => 'bar' });
	ok(defined($result3), 'Works with params');
};

subtest 'configure() - API: returns hashref' => sub {
	plan tests => 1;

	my $result = Object::Configure::configure('Test::Class', { timeout => 30 });

	is(ref($result), 'HASH', 'Returns hashref');
};

subtest 'configure() - API: preserves input parameters' => sub {
	plan tests => 3;

	my $result = Object::Configure::configure('Test::Class', {
		timeout => 30,
		retries => 3,
		custom_param => 'value'
	});

	is($result->{timeout}, 30, 'Timeout preserved');
	is($result->{retries}, 3, 'Retries preserved');
	is($result->{custom_param}, 'value', 'Custom param preserved');
};

subtest 'configure() - API: initializes logger' => sub {
	plan tests => 2;

	my $result = Object::Configure::configure('Test::Class', {});

	ok(exists($result->{logger}), 'Logger key exists');
	ok(blessed($result->{logger}), 'Logger is an object');
};

subtest 'configure() - API: accepts logger as hashref' => sub {
	plan tests => 2;

	my $result = Object::Configure::configure('Test::Class', {
		logger => { level => 'debug' }
	});

	ok(blessed($result->{logger}), 'Logger created from hashref');
	isa_ok($result->{logger}, 'Log::Abstraction');
};

subtest 'configure() - API: accepts logger as coderef' => sub {
	plan tests => 2;

	my $log_sub = sub { warn "log: @_" };
	my $result = Object::Configure::configure('Test::Class', {
		logger => $log_sub
	});

	ok(blessed($result->{logger}), 'Logger created from coderef');
	isa_ok($result->{logger}, 'Log::Abstraction');
};

subtest 'configure() - API: preserves coderefs in params' => sub {
	plan tests => 3;

	my $callback = sub { return 'test' };
	my $result = Object::Configure::configure('Test::Class', {
		on_error => $callback
	});

	ok(exists($result->{on_error}), 'Coderef param exists');
	is(ref($result->{on_error}), 'CODE', 'Is still a coderef');
	is($result->{on_error}, $callback, 'Same coderef returned');
};

subtest 'configure() - API: preserves blessed objects in params' => sub {
	plan tests => 3;

	my $obj = bless { data => 'test' }, 'Custom::Class';
	my $result = Object::Configure::configure('Test::Class', {
		custom_obj => $obj
	});

	ok(exists($result->{custom_obj}), 'Object param exists');
	ok(blessed($result->{custom_obj}), 'Is still blessed');
	is($result->{custom_obj}, $obj, 'Same object returned');
};

subtest 'configure() - API: loads config file when provided' => sub {
	plan tests => 4;

	my $temp_dir = tempdir(CLEANUP => 1);
	my $config_content = <<'EOF';
---
Test__Config__Class:
  from_config: "yes"
  config_timeout: 60
EOF
	create_test_config($temp_dir, 'test.yml', $config_content);

	my $result = Object::Configure::configure('Test::Config::Class', {
		config_file => 'test.yml',
		config_dirs => [$temp_dir],
		param_timeout => 30
	});

	is($result->{from_config}, 'yes', 'Loaded value from config');
	is($result->{config_timeout}, 60, 'Config timeout loaded');
	is($result->{param_timeout}, 30, 'Param preserved alongside config');
	ok(defined($result->{_config_file}), '_config_file metadata set');
};

subtest 'configure() - API: throws on unreadable config file' => sub {
	plan tests => 1;

	throws_ok {
		Object::Configure::configure('Test::Class', {
			config_file => '/nonexistent/path/config.yml'
		});
	} qr/Test::Class:.*\/nonexistent\/path\/config\.yml/,
		'Throws with file path in message';
};

subtest 'configure() - API: handles carp_on_warn parameter' => sub {
	plan tests => 1;

	my $result = Object::Configure::configure('Test::Class', {
		carp_on_warn => 1
	});

	ok(blessed($result->{logger}), 'Logger created with carp_on_warn');
};

subtest 'configure() - API: handles croak_on_error parameter' => sub {
	plan tests => 1;

	my $result = Object::Configure::configure('Test::Class', {
		croak_on_error => 0
	});

	ok(blessed($result->{logger}), 'Logger created with croak_on_error');
};

subtest 'configure() - API: handles logger=NULL' => sub {
	plan tests => 1;

	my $temp_dir = tempdir(CLEANUP => 1);
	my $config_content = "---\nTest__Null__Logger:\n  timeout: 30\n";
	create_test_config($temp_dir, 'null.yml', $config_content);

	my $result = Object::Configure::configure('Test::Null::Logger', {
		logger => 'NULL',
		config_file => 'null.yml',
		config_dirs => [$temp_dir]
	});

	is($result->{logger}, 'NULL', 'Logger remains NULL');
};

subtest 'instantiate() - API: requires class parameter' => sub {
	plan tests => 2;

	{
		package Test::Instantiable::One;
		sub new { my ($class, $params) = @_; bless $params, $class }
	}

	my $obj = Object::Configure::instantiate(
		class => 'Test::Instantiable::One',
		timeout => 30
	);

	ok(defined($obj), 'Object created');
	ok(blessed($obj), 'Object is blessed');
};

subtest 'instantiate() - API: returns blessed object of specified class' => sub {
	plan tests => 2;

	{
		package Test::Instantiable::Two;
		sub new { my ($class, $params) = @_; bless $params, $class }
	}

	my $obj = Object::Configure::instantiate(
		class => 'Test::Instantiable::Two'
	);

	isa_ok($obj, 'Test::Instantiable::Two');
	is(ref($obj), 'Test::Instantiable::Two', 'Correct class');
};

subtest 'instantiate() - API: passes params to constructor' => sub {
	plan tests => 2;

	{
		package Test::Instantiable::Three;
		sub new { my ($class, $params) = @_; bless $params, $class }
	}

	my $obj = Object::Configure::instantiate(
		class => 'Test::Instantiable::Three',
		timeout => 30,
		custom => 'value'
	);

	is($obj->{timeout}, 30, 'Timeout passed');
	is($obj->{custom}, 'value', 'Custom param passed');
};

subtest 'instantiate() - API: configures object before creation' => sub {
	plan tests => 1;

	{
		package Test::Instantiable::Four;
		sub new { my ($class, $params) = @_; bless $params, $class }
	}

	my $obj = Object::Configure::instantiate(
		class => 'Test::Instantiable::Four'
	);

	ok(blessed($obj->{logger}), 'Logger configured');
};

subtest 'register_object() - API: requires class parameter' => sub {
	plan tests => 1;

	my $obj = bless {}, 'Test::Class';

	throws_ok {
		Object::Configure::register_object(undef, $obj);
	} qr/register_object: Usage/, 'Throws without class';
};

subtest 'register_object() - API: requires object parameter' => sub {
	plan tests => 1;

	throws_ok {
		Object::Configure::register_object('Test::Class', undef);
	} qr/register_object: Usage/, 'Throws without object';
};

subtest 'register_object() - API: accepts blessed object' => sub {
	plan tests => 1;

	my $obj = bless { foo => 'bar' }, 'Test::Registerable';

	lives_ok {
		Object::Configure::register_object('Test::Registerable', $obj);
	} 'Accepts blessed object';

	# Cleanup
	delete $Object::Configure::_object_registry{'Test::Registerable'};
};

subtest 'register_object() - API: returns nothing' => sub {
	plan tests => 1;

	my $obj = bless {}, 'Test::Class';
	my $result = Object::Configure::register_object('Test::Class', $obj);

	ok(!defined($result), 'Returns undef/nothing');

	# Cleanup
	delete $Object::Configure::_object_registry{'Test::Class'};
};

subtest 'reload_config() - API: takes no parameters' => sub {
	plan tests => 1;

	lives_ok {
		Object::Configure::reload_config();
	} 'Can be called with no args';
};

subtest 'reload_config() - API: returns integer count' => sub {
	plan tests => 2;

	my $count = Object::Configure::reload_config();

	ok(defined($count), 'Returns defined value');
	like($count, qr/^\d+$/, 'Returns integer');
};

subtest 'reload_config() - API: returns zero when no objects registered' => sub {
	plan tests => 1;

	my $count = Object::Configure::reload_config();

	is($count, 0, 'Returns 0 when registry empty');
};

subtest 'disable_hot_reload() - API: takes no parameters' => sub {
	plan tests => 1;

	lives_ok {
		Object::Configure::disable_hot_reload();
	} 'Can be called with no args';
};

subtest 'disable_hot_reload() - API: returns nothing' => sub {
	plan tests => 1;

	my $result = Object::Configure::disable_hot_reload();

	ok(!defined($result), 'Returns undef/nothing');
};

subtest 'disable_hot_reload() - API: safe to call when not enabled' => sub {
	plan tests => 1;

	lives_ok {
		Object::Configure::disable_hot_reload();
		Object::Configure::disable_hot_reload();
	} 'Safe to call multiple times';
};

subtest 'restore_signal_handlers() - API: takes no parameters' => sub {
	plan tests => 1;

	lives_ok {
		Object::Configure::restore_signal_handlers();
	} 'Can be called with no args';
};

subtest 'restore_signal_handlers() - API: returns nothing' => sub {
	plan tests => 1;

	my $result = Object::Configure::restore_signal_handlers();

	ok(!defined($result), 'Returns undef/nothing');
};

subtest 'restore_signal_handlers() - API: safe to call when not set' => sub {
	plan tests => 1;

	lives_ok {
		Object::Configure::restore_signal_handlers();
		Object::Configure::restore_signal_handlers();
	} 'Safe to call multiple times';
};

subtest 'get_signal_handler_info() - API: takes no parameters' => sub {
	plan tests => 1;

	lives_ok {
		Object::Configure::get_signal_handler_info();
	} 'Can be called with no args';
};

subtest 'get_signal_handler_info() - API: returns hashref' => sub {
	plan tests => 1;

	my $info = Object::Configure::get_signal_handler_info();

	is(ref($info), 'HASH', 'Returns hashref');
};

subtest 'get_signal_handler_info() - API: hashref contains required keys' => sub {
	plan tests => 4;

	my $info = Object::Configure::get_signal_handler_info();

	ok(exists($info->{original_usr1}), 'Has original_usr1 key');
	ok(exists($info->{current_usr1}), 'Has current_usr1 key');
	ok(exists($info->{hot_reload_active}), 'Has hot_reload_active key');
	ok(exists($info->{watcher_pid}), 'Has watcher_pid key');
};

subtest 'get_signal_handler_info() - API: hot_reload_active is boolean' => sub {
	plan tests => 1;

	my $info = Object::Configure::get_signal_handler_info();

	ok($info->{hot_reload_active} == 0 || $info->{hot_reload_active} == 1,
		'hot_reload_active is boolean');
};

# =============================================================================
# NEW SUBTESTS — covers POD messages and invariants not addressed above
# =============================================================================

# --- Global state: $@ must not be clobbered ---
# configure() uses `local $@` so that internal eval blocks (in Config::Abstraction,
# Log::Abstraction, Return::Set) cannot permanently corrupt the caller's $@.
subtest 'configure() - API: does not clobber caller $@' => sub {
	plan tests => 1;

	$@ = 'caller_error_sentinel';
	Object::Configure::configure('Test::DollarAt', {});

	is($@, 'caller_error_sentinel', '$@ preserved across configure() call');
};

# --- Global state: alarm() must not be reset ---
# None of the configure() paths call sleep() or set alarm(); the timer must survive.
subtest 'configure() - API: does not clobber alarm()' => sub {
	plan tests => 2;

	SKIP: {
		# Win32's alarm() emulation always returns 0 instead of the time remaining
		skip 'alarm() does not report remaining time on Windows', 2 if $^O eq 'MSWin32';

		alarm(120);
		lives_ok { Object::Configure::configure('Test::AlarmCheck', {}) }
			'configure() runs successfully while alarm is active';
		my $remaining = alarm(0);    # cancel and capture remaining time

		ok($remaining > 0, 'alarm() countdown not reset by configure()');
	}
};

# --- _config_files arrayref metadata ---
# The POD documents _config_files as an arrayref of all loaded config file paths.
subtest 'configure() - API: _config_files is arrayref of loaded paths' => sub {
	plan tests => 2;

	my $temp_dir = tempdir(CLEANUP => 1);
	create_test_config($temp_dir, 'cfg.yml', "---\nTest__CfgFiles:\n  k: v\n");

	my $result = Object::Configure::configure('Test::CfgFiles', {
		config_file => 'cfg.yml',
		config_dirs => [$temp_dir],
	});

	ok(ref($result->{_config_files}) eq 'ARRAY', '_config_files is an arrayref');
	ok(scalar(@{ $result->{_config_files} }) > 0,  '_config_files contains at least one path');
};

# --- Arrayref logger priority ---
# The POD states: "A caller-supplied logger value (arrayref, ...) always overrides
# any logger: key in the config file."
subtest 'configure() - API: caller arrayref logger wins over config-file logger spec' => sub {
	plan tests => 1;

	my $temp_dir = tempdir(CLEANUP => 1);
	create_test_config($temp_dir, 'lgr.yml',
		"---\nTest__LogPriority:\n  logger:\n    level: debug\n");

	my @capture;
	my $result = Object::Configure::configure('Test::LogPriority', {
		config_file => 'lgr.yml',
		config_dirs => [$temp_dir],
		logger      => \@capture,
	});

	is($result->{logger}{array}, \@capture,
		'Caller arrayref logger wired into Log::Abstraction (not replaced by config-file spec)');
};

# --- instantiate() registers object when config_file is present ---
# The POD side-effects say register_object is called when _config_file is set.
subtest 'instantiate() - API: registers object for hot reload when config_file given' => sub {
	plan tests => 2;

	{
		package Test::Instantiable::Reg;
		sub new { my ($class, $params) = @_; bless $params, $class }
	}

	my $temp_dir = tempdir(CLEANUP => 1);
	create_test_config($temp_dir, 'ireg.yml',
		"---\nTest__Instantiable__Reg:\n  value: from_config\n");

	my $obj = Object::Configure::instantiate(
		class       => 'Test::Instantiable::Reg',
		config_file => 'ireg.yml',
		config_dirs => [$temp_dir],
	);

	ok(blessed($obj), 'Object is blessed');
	ok(exists($Object::Configure::_object_registry{'Test::Instantiable::Reg'}),
		'Object registered in _object_registry (hot reload side-effect documented in POD)');

	# Cleanup so the registry does not leak into reload_config() tests.
	delete $Object::Configure::_object_registry{'Test::Instantiable::Reg'};
};

# ############################################################################
# DOCUMENTED API: EVERY MESSAGE, EVERY RETURN STATE, GLOBAL-STATE INTEGRITY
#
# Each subtest drives the public interface only, forcing collaborators to
# fail with Test::Mockingbird where a documented state cannot be reached
# otherwise, and strikes ledger entries as their proofs pass.
# ############################################################################

Readonly my %CFG => (
	sentinel       => 'caller-owned sentinel',
	alarm_seconds  => 100,	# pending alarm the API must not disturb
	alarm_slack    => 10,	# generous: the calls themselves take well under a second
	idle_interval  => 3600,	# watcher interval long enough that it never fires by itself
	signal_name    => 'USR1',
	windows        => 'MSWin32',
	sig_default    => 'DEFAULT',	# Perl's default SIGUSR1 action (end the program)
	null_logger    => 'NULL',
	info_keys      => [ qw(current_usr1 hot_reload_active original_usr1 watcher_pid) ],
	shared_objects => 3,	# objects sharing the same config files in the reload tests
);

# The exact text of every message, as the POD documents it
Readonly my %MSG => (
	no_class       => 'Object::Configure: configure: what class do you want to configure?',
	bad_class      => 'Object::Configure: configure: invalid class name (must be a valid Perl package name): ',
	not_hash       => 'Object::Configure: configure: params must be a hash reference',
	dirs_array     => 'Object::Configure: configure: config_dirs must be an array reference',
	traversal      => ': config_file contains path traversal sequences: ',
	cant_load      => q{Warning: Can't load configuration from },
	env_traversal  => 'Object::Configure: config_path contains path traversal sequences: ',
	inst_usage     => 'Usage: Params::Get->Object::Configure::instantiate(class => $val)',
	fork_failed    => 'Failed to fork config watcher: ',
	cb_not_code    => 'Object::Configure::enable_hot_reload: callback must be a code reference',
	reload_failed  => 'Failed to reload config for object: ',
	reload_trav    => 'Object::Configure: _reload_object_config: refusing path with traversal sequences: ',
	reg_usage      => 'Object::Configure::register_object: Usage ($class, $obj)',
	reg_blessed    => 'Object::Configure::register_object: $obj must be a blessed reference',
	cb_failed      => 'Object::Configure: hot reload callback failed: ',
	no_chain       => 'Object::Configure: Cannot chain to non-code USR1 handler: ',
	hot_failed     => 'Object::Configure: hot reload failed: ',
	bad_cache      => 'Object::Configure: configure: cache must be an object with get() and set() methods',
	cache_get      => 'Object::Configure: cache get failed: ',
	cache_set      => 'Object::Configure: cache set failed: ',
);

# A croak is the full message followed by Carp's " at FILE line N."
sub croak_re { my $msg = shift; return qr/\A\Q$msg\E at /; }

# A warning or third-party message whose tail varies
sub prefix_re { my $msg = shift; return qr/\A\Q$msg\E/; }

# State dumps only under prove -v
sub verbose_diag { diag(@_) if $ENV{TEST_VERBOSE}; return; }

# Third-party classes for instantiate(): one well-behaved, one whose
# constructor fails mid-flight
{
	package Unit::Widget;
	sub new { my ($class, $args) = @_; return bless { %{$args} }, $class; }

	package Unit::Explodes;
	sub new { die "widget factory on fire\n" }
}

# ---------------------------------------------------------------------------
# configure()
# ---------------------------------------------------------------------------

# Strategy: one call per documented croak, each asserting the whole message.
# The OS text for the unreadable file comes from $! (locale-safe).
subtest 'configure() - every documented croak, exact text' => sub {
	my $ok;

	$ok = throws_ok { Object::Configure::configure(undef, {}) }
		croak_re($MSG{no_class}), 'undef class';
	covered('msg_configure_no_class', $ok);

	$ok = throws_ok { Object::Configure::configure('1Bad::Class', {}) }
		croak_re("$MSG{bad_class}1Bad::Class"), 'invalid class name';
	covered('msg_configure_bad_class', $ok);

	$ok = throws_ok { Object::Configure::configure('Unit::NotHash', []) }
		croak_re($MSG{not_hash}), 'params not a hashref';
	covered('msg_configure_not_hash', $ok);

	$ok = throws_ok { Object::Configure::configure('Unit::Dirs', { config_dirs => '/etc' }) }
		croak_re($MSG{dirs_array}), 'config_dirs not an arrayref';
	covered('msg_configure_dirs_array', $ok);

	$ok = throws_ok { Object::Configure::configure('Unit::Trav', { config_file => '../../etc/passwd' }) }
		croak_re("Unit::Trav$MSG{traversal}../../etc/passwd"), 'path traversal';
	covered('msg_configure_traversal', $ok);

	my $missing = '/nonexistent/unit-missing.yml';
	my $enoent  = do { local $! = ENOENT; "$!" };
	$ok = throws_ok { Object::Configure::configure('Unit::Missing', { config_file => $missing }) }
		croak_re("Unit::Missing: ${missing}: $enoent"), 'unreadable config_file';
	covered('msg_configure_unreadable', $ok);

	# An existing but unreadable file must report EACCES.  -r sets no errno
	# for it, so before 0.27 the message carried whatever stale $! was about.
	SKIP: {
		my $dir    = tempdir(CLEANUP => 1);
		my $locked = create_test_config($dir, 'unit-locked.yml', "a: 1\n");
		chmod(0, $locked);
		skip 'chmod 0 does not make files unreadable here (root or ACLs)', 1 if -r $locked;

		my $eacces = do { local $! = EACCES; "$!" };
		local $! = 0;	# no stale errno for the module to lean on
		throws_ok { Object::Configure::configure('Unit::Locked', { config_file => $locked }) }
			croak_re("Unit::Locked: ${locked}: $eacces"), 'existing unreadable file: EACCES';
		chmod(0644, $locked);
	}

	{
		local $ENV{Unit__EnvTrav__config_path} = '../../etc/shadow';
		$ok = throws_ok { Object::Configure::configure('Unit::EnvTrav', {}) }
			croak_re("$MSG{env_traversal}../../etc/shadow"), 'config_path traversal from %ENV';
		covered('msg_configure_env_traversal', $ok);
	}

	done_testing();
};

# Strategy: a readable file reaches Config::Abstraction, which is mocked to
# fail (false + $@).  The POD calls this a warning, not fatal, so configure()
# must warn with file and detail and still return the caller's values.
subtest 'configure() - Config::Abstraction failure is a warning, not fatal' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $cfg = create_test_config($dir, 'unit-cant-load.yml', "---\nUnit__CantLoad:\n  k: v\n");
	my $guard = mock_scoped('Config::Abstraction', 'new', sub { $@ = "mock parse error\n"; return; });

	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	my $result = Object::Configure::configure('Unit::CantLoad', { config_file => $cfg, mine => 1 });
	verbose_diag("warnings: @warnings");

	my $ok = like($warnings[0] // '', prefix_re("$MSG{cant_load}${cfg}: mock parse error"), 'documented warning');
	$ok = is($result->{mine}, 1, 'caller value still returned') && $ok;
	covered('msg_configure_cant_load', $ok);

	done_testing();
};

# Strategy: walk the documented shapes of the result: a hashref; a
# Log::Abstraction logger by default; the literal 'NULL' on request; and the
# two bookkeeping keys, present exactly when a file was loaded.
subtest 'configure() - every documented return state' => sub {
	my $plain = Object::Configure::configure('Unit::Plain', { k => 'v' });
	covered('ret_configure_hashref', returns_ok($plain, { type => 'hashref' }, 'returns a hashref'));
	covered('ret_configure_logger_object', isa_ok($plain->{logger}, 'Log::Abstraction', 'default logger'));

	my $null = Object::Configure::configure('Unit::Null', { logger => $CFG{null_logger} });
	covered('ret_configure_logger_null', is($null->{logger}, $CFG{null_logger}, q{logger 'NULL' kept}));

	my $dir  = tempdir(CLEANUP => 1);
	my $path = create_test_config($dir, 'unit-loaded.yml', "---\nUnit__Loaded:\n  k: v\n");
	my $loaded = Object::Configure::configure('Unit::Loaded', { config_file => $path });
	my $ok = is($loaded->{_config_file}, $path, '_config_file is the file read');
	$ok = is_deeply($loaded->{_config_files}, [ $path ], '_config_files lists it') && $ok;
	covered('ret_configure_file_keys', $ok);

	my $empty  = tempdir(CLEANUP => 1);
	my $missed = Object::Configure::configure('Unit::Missed', {
		config_file => 'unit-missed.yml', config_dirs => [$empty],
	});
	$ok = ok(!exists($plain->{_config_file}) && !exists($plain->{_config_files}), 'absent with no config_file');
	$ok = ok(!exists($missed->{_config_file}) && !exists($missed->{_config_files}), 'absent when not found') && $ok;
	covered('ret_configure_no_file_keys', $ok);

	done_testing();
};

# ---------------------------------------------------------------------------
# instantiate()
# ---------------------------------------------------------------------------

# Strategy: the two documented failures - no arguments (Params::Get's usage
# message) and a constructor that dies - each with its exact text.
subtest 'instantiate() - documented failures, exact text' => sub {
	my $ok = throws_ok { Object::Configure::instantiate() }
		prefix_re($MSG{inst_usage}), 'no arguments';
	covered('msg_instantiate_usage', $ok);

	$ok = throws_ok { Object::Configure::instantiate(class => 'Unit::Explodes') }
		qr/\Awidget factory on fire\n\z/, 'exception from new() propagates unchanged';
	covered('msg_instantiate_new_dies', $ok);

	done_testing();
};

# Strategy: with a loaded file the object comes back with its class key and
# registered for hot reload (proved by editing the file and reloading);
# without one it must not be registered.
subtest 'instantiate() - returns the object; registers only with a loaded file' => sub {
	local %Object::Configure::_object_registry = ();
	my $dir = tempdir(CLEANUP => 1);
	my $cfg = create_test_config($dir, 'unit-widget.yml', "---\nUnit__Widget:\n  speed: 1\n");

	my $obj = Object::Configure::instantiate(class => 'Unit::Widget', config_file => $cfg);
	my $ok = isa_ok($obj, 'Unit::Widget');
	$ok = is($obj->{class}, 'Unit::Widget', 'class key present as documented') && $ok;
	$ok = is($obj->{speed}, 1, 'configured value passed to new()') && $ok;
	covered('ret_instantiate_object', $ok);

	create_test_config($dir, 'unit-widget.yml', "---\nUnit__Widget:\n  speed: 2\n");
	Object::Configure::reload_config();
	covered('ret_instantiate_registered', is($obj->{speed}, 2, 'registered: reload reached the object'));

	my $empty = tempdir(CLEANUP => 1);
	%Object::Configure::_object_registry = ();
	Object::Configure::instantiate(class => 'Unit::Widget', config_file => 'nope.yml', config_dirs => [$empty]);
	covered('ret_instantiate_unregistered',
		ok(!%Object::Configure::_object_registry, 'not registered without a loaded file'));

	done_testing();
};

# ---------------------------------------------------------------------------
# enable_hot_reload() / disable_hot_reload()
# ---------------------------------------------------------------------------

# Strategy: a non-code callback is refused before forking; a failing fork()
# (forced through the CORE::GLOBAL hook) yields the documented croak with
# the OS error and leaves no watcher recorded.
subtest 'enable_hot_reload() - documented croaks, exact text' => sub {
	# The callback is validated before the Windows no-op return, so this
	# croak is documented, and tested, on every platform
	my $ok = throws_ok { Object::Configure::enable_hot_reload(callback => 'not code') }
		croak_re($MSG{cb_not_code}), 'non-code callback';
	covered('msg_enable_cb_not_code', $ok);

	if($^O eq $CFG{windows}) {
		not_applicable('no fork-based watcher on Windows', 'msg_enable_fork_failed');
		done_testing();
		return;
	}

	my $eagain = do { local $! = EAGAIN; "$!" };
	{
		local $FAIL_FORK = 1;
		$ok = throws_ok { Object::Configure::enable_hot_reload() }
			croak_re("$MSG{fork_failed}$eagain"), 'fork() failure';
	}
	$ok = ok(!defined(Object::Configure::get_signal_handler_info()->{watcher_pid}), 'no watcher recorded') && $ok;
	covered('msg_enable_fork_failed', $ok);

	done_testing();
};

# Strategy: the real lifecycle.  The first call forks and returns the PID,
# a second call returns empty without forking, and disable returns nothing,
# reaps the watcher and clears the recorded state.
subtest 'enable_hot_reload() / disable_hot_reload() - every documented return state' => sub {
	if($^O eq $CFG{windows}) {
		not_applicable('hot reload is a no-op on Windows',
			qw(ret_enable_pid ret_enable_already_active ret_disable_void));
		plan skip_all => 'Hot reload is a no-op on Windows';
	}

	my $pid = Object::Configure::enable_hot_reload(interval => $CFG{idle_interval});
	my $ok = returns_ok($pid, { type => 'integer', min => 1 }, 'PID returned');
	$ok = is(Object::Configure::get_signal_handler_info()->{watcher_pid}, $pid, 'PID recorded') && $ok;
	covered('ret_enable_pid', $ok);

	my @again = Object::Configure::enable_hot_reload();
	covered('ret_enable_already_active', is(scalar(@again), 0, 'second call returns empty'));

	my @ret = Object::Configure::disable_hot_reload();
	$ok = is(scalar(@ret), 0, 'disable returns nothing');
	$ok = ok(!kill(0, $pid), 'watcher reaped') && $ok;
	$ok = ok(!defined(Object::Configure::get_signal_handler_info()->{watcher_pid}), 'state cleared') && $ok;
	covered('ret_disable_void', $ok);
	verbose_diag("watcher pid was $pid");

	done_testing();
};

# Strategy: the two orders that used to leave a running watcher with no
# handler, so that its SIGUSR1 ended the program.  With nothing registered,
# enable_hot_reload() must install the handler itself (saving the old one);
# restore_signal_handlers() while watching must stop the watcher.  State is
# localised so the rest of this file sees a fresh install.
subtest 'enable_hot_reload() / restore_signal_handlers() - never a watcher without a handler' => sub {
	if($^O eq $CFG{windows}) {
		not_applicable('hot reload is a no-op on Windows', qw(ret_enable_installs_handler ret_restore_stops_watcher));
		plan skip_all => 'Hot reload is a no-op on Windows';
	}

	local $SIG{USR1} = $CFG{sig_default};
	local $Object::Configure::_original_usr1_handler;
	local $Object::Configure::_usr1_guard;
	local %Object::Configure::_config_watchers = ();

	my $pid  = Object::Configure::enable_hot_reload(interval => $CFG{idle_interval});
	my $info = Object::Configure::get_signal_handler_info();
	my $ok = is(ref($info->{current_usr1}), 'CODE', 'handler installed with nothing registered');
	$ok = is($info->{original_usr1}, $CFG{sig_default}, 'previous handler saved') && $ok;
	covered('ret_enable_installs_handler', $ok);

	Object::Configure::restore_signal_handlers();
	$ok = is($SIG{USR1}, $CFG{sig_default}, 'previous handler back');
	$ok = ok(!kill(0, $pid), 'watcher stopped and reaped') && $ok;
	$ok = ok(!defined(Object::Configure::get_signal_handler_info()->{watcher_pid}), 'no watcher recorded') && $ok;
	covered('ret_restore_stops_watcher', $ok);
	verbose_diag("watcher pid was $pid");

	done_testing();
};

# Strategy: the POD promises a silent no-op on Windows; simulate it via $^O.
subtest 'enable_hot_reload() - no-op returning empty on Windows' => sub {
	local $^O = $CFG{windows};

	my @ret = Object::Configure::enable_hot_reload();
	my $ok = is(scalar(@ret), 0, 'returns empty');
	$ok = ok(!defined(Object::Configure::get_signal_handler_info()->{watcher_pid}), 'nothing forked') && $ok;
	covered('ret_enable_windows', $ok);

	done_testing();
};

# ---------------------------------------------------------------------------
# reload_config()
# ---------------------------------------------------------------------------

# Strategy: an empty registry gives 0; one registered object with a file
# gives 1 and is updated in place.
subtest 'reload_config() - returns the count, 0 when nothing reloaded' => sub {
	local %Object::Configure::_object_registry = ();
	covered('ret_reload_zero', is(Object::Configure::reload_config(), 0, 'empty registry: 0'));

	my $dir = tempdir(CLEANUP => 1);
	my $cfg = create_test_config($dir, 'unit-count.yml', "---\nUnit__Count:\n  k: new\n");
	my $obj = bless { _config_file => $cfg, k => 'old' }, 'Unit::Count';
	Object::Configure::register_object('Unit::Count', $obj);

	my $count = Object::Configure::reload_config();
	my $ok = returns_ok($count, { type => 'integer', min => 0 }, 'integer >= 0');
	$ok = is($count, 1, 'one object reloaded') && $ok;
	$ok = is($obj->{k}, 'new', 'updated in place') && $ok;
	covered('ret_reload_count', $ok);

	done_testing();
};

# Strategy: force the two documented reload warnings - a parser that dies
# mid-reload (mocked), and a tampered _config_file with a traversal path.
# Neither may be fatal, and neither object may be counted.
subtest 'reload_config() - documented warnings, exact text' => sub {
	local %Object::Configure::_object_registry = ();
	my $dir = tempdir(CLEANUP => 1);
	my $cfg = create_test_config($dir, 'unit-crash.yml', "---\nUnit__Crash:\n  k: v\n");

	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };

	my $crash = bless { _config_file => $cfg }, 'Unit::Crash';
	Object::Configure::register_object('Unit::Crash', $crash);
	my $count;
	{
		my $guard = mock_scoped('Config::Abstraction', 'new', sub { die "parser crashed\n" });
		$count = Object::Configure::reload_config();
	}
	my $ok = like($warnings[0] // '', prefix_re("$MSG{reload_failed}parser crashed"), 'reload failure warning');
	$ok = is($count, 0, 'failed object not counted') && $ok;
	covered('msg_reload_failed', $ok);

	%Object::Configure::_object_registry = ();
	@warnings = ();
	my $tampered = bless { _config_file => '../../etc/passwd' }, 'Unit::Tampered';
	Object::Configure::register_object('Unit::Tampered', $tampered);
	$count = Object::Configure::reload_config();
	$ok = like($warnings[0] // '', prefix_re("$MSG{reload_trav}../../etc/passwd"), 'traversal warning');
	$ok = is($count, 0, 'refused object not counted') && $ok;
	covered('msg_reload_traversal', $ok);

	done_testing();
};

# ---------------------------------------------------------------------------
# register_object() and its SIGUSR1 handler
# ---------------------------------------------------------------------------

# Strategy: both documented croaks with exact text, then a valid call that
# must return nothing.
subtest 'register_object() - documented croaks and return value' => sub {
	local %Object::Configure::_object_registry = ();
	my $obj = bless {}, 'Unit::Reg';

	my $ok = throws_ok { Object::Configure::register_object(undef, $obj) }
		croak_re($MSG{reg_usage}), 'undef class';
	my $ok2 = throws_ok { Object::Configure::register_object('Unit::Reg', undef) }
		croak_re($MSG{reg_usage}), 'undef object';
	covered('msg_register_usage', $ok && $ok2);

	$ok = throws_ok { Object::Configure::register_object('Unit::Reg', {}) }
		croak_re($MSG{reg_blessed}), 'unblessed object';
	covered('msg_register_not_blessed', $ok);

	my @ret = Object::Configure::register_object('Unit::Reg', $obj);
	covered('ret_register_void', is(scalar(@ret), 0, 'returns nothing'));

	done_testing();
};

# Strategy: deliver real SIGUSR1 signals to ourselves.  A previous handler
# given as a sub *name* produces the no-chain warning; a callback (set via
# a real, idle watcher) that dies produces the callback warning.  Neither
# may kill the program.
subtest 'register_object() - SIGUSR1 handler warnings, exact text' => sub {
	if($^O eq $CFG{windows}) {
		not_applicable('no SIGUSR1 handler is installed on Windows',
			qw(msg_handler_no_chain msg_handler_cb_failed));
		plan skip_all => 'SIGUSR1 not available on Windows';
	}

	local %Object::Configure::_object_registry = ();
	Object::Configure::restore_signal_handlers();	# forget any handler from earlier tests
	local $SIG{USR1} = 'main::unit_not_a_code_handler';
	Object::Configure::register_object('Unit::Sig', my $obj = bless {}, 'Unit::Sig');

	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };

	kill($CFG{signal_name}, $$);
	covered('msg_handler_no_chain',
		like($warnings[0] // '', prefix_re("$MSG{no_chain}main::unit_not_a_code_handler"), 'no-chain warning'));

	@warnings = ();
	Object::Configure::enable_hot_reload(
		interval => $CFG{idle_interval},
		callback => sub { die "callback on fire\n" },
	);
	kill($CFG{signal_name}, $$);
	Object::Configure::disable_hot_reload();
	verbose_diag("handler warnings: @warnings");
	covered('msg_handler_cb_failed',
		ok((grep { /\A\Q$MSG{cb_failed}\Ecallback on fire/ } @warnings), 'callback warning'));

	Object::Configure::restore_signal_handlers();

	done_testing();
};

# ---------------------------------------------------------------------------
# restore_signal_handlers() / get_signal_handler_info()
# ---------------------------------------------------------------------------

# Strategy: after a registration has recorded a handler, restore returns
# nothing and the info snapshot shows the record gone.  The snapshot itself
# must carry exactly the four documented keys.
subtest 'restore_signal_handlers() / get_signal_handler_info() - documented returns' => sub {
	local %Object::Configure::_object_registry = ();
	# Win32 has no SIGUSR1; assigning to it warns "No such signal"
	local $SIG{USR1} = 'DEFAULT' unless $^O eq $CFG{windows};
	Object::Configure::register_object('Unit::Restore', my $obj = bless {}, 'Unit::Restore');

	my $info = Object::Configure::get_signal_handler_info();
	my $ok = returns_ok($info, { type => 'hashref' }, 'info is a hashref');
	$ok = is_deeply([ sort keys %{$info} ], $CFG{info_keys}, 'exactly the documented keys') && $ok;
	# Windows has no SIGUSR1: the handler is saved but never active there
	$ok = is($info->{hot_reload_active} ? 1 : 0, $^O eq $CFG{windows} ? 0 : 1, 'handler recorded') && $ok;
	covered('ret_info_hashref', $ok);

	my @ret = Object::Configure::restore_signal_handlers();
	$ok = is(scalar(@ret), 0, 'restore returns nothing');
	my $after = Object::Configure::get_signal_handler_info();
	$ok = ok(!$after->{hot_reload_active} && !defined($after->{original_usr1}), 'record cleared') && $ok;
	covered('ret_restore_void', $ok);

	done_testing();
};

# ---------------------------------------------------------------------------
# Global state integrity
# ---------------------------------------------------------------------------

# Strategy: call every public routine with $@, $!, $_ holding known values
# and an alarm() pending, then capture all four before anything else can
# change them (Test::Builder output can set $!).  The order runs a real
# watcher through enable and disable so their fork/kill/waitpid paths count.
subtest 'Global state: no public routine touches $@, $!, $_ or alarm()' => sub {
	local %Object::Configure::_object_registry = ();
	my $dir = tempdir(CLEANUP => 1);
	my $cfg = create_test_config($dir, 'unit-widget.yml', "---\nUnit__Widget:\n  k: v\n");
	my $obj = bless { _config_file => $cfg }, 'Unit::Widget';
	my $no_alarm = ($^O eq $CFG{windows});	# Win32 alarm() cannot report time left

	my @calls = (
		configure               => sub { Object::Configure::configure('Unit::Widget', { config_file => $cfg }) },
		instantiate             => sub { Object::Configure::instantiate(class => 'Unit::Widget', config_file => $cfg) },
		register_object         => sub { Object::Configure::register_object('Unit::Widget', $obj) },
		reload_config           => sub { Object::Configure::reload_config() },
		enable_hot_reload       => sub { Object::Configure::enable_hot_reload(interval => $CFG{idle_interval}) },
		get_signal_handler_info => sub { Object::Configure::get_signal_handler_info() },
		disable_hot_reload      => sub { Object::Configure::disable_hot_reload() },
		restore_signal_handlers => sub { Object::Configure::restore_signal_handlers() },
	);

	while(my ($name, $call) = splice(@calls, 0, 2)) {
		my ($got_eval, $got_topic, $got_errno, $remaining);
		{
			local $@ = $CFG{sentinel};
			local $_ = $CFG{sentinel};
			local $! = EINVAL;
			alarm($CFG{alarm_seconds}) unless $no_alarm;
			$call->();
			($got_eval, $got_topic, $got_errno) = ($@, $_, $! + 0);
			$remaining = $no_alarm ? $CFG{alarm_seconds} : alarm(0);
		}
		verbose_diag("$name: errno=$got_errno alarm_left=$remaining");

		my @results = (
			is($got_eval,  $CFG{sentinel}, "$name: \$\@ untouched"),
			is($got_topic, $CFG{sentinel}, "$name: \$_ untouched"),
			is($got_errno, EINVAL,         "$name: \$! untouched"),
			cmp_ok($remaining, '>', $CFG{alarm_seconds} - $CFG{alarm_slack}, "$name: alarm still pending"),
		);
		covered("global_$name", !grep { !$_ } @results);
	}

	done_testing();
};

# Strategy: a SIGCHLD handler makes the watcher's exit interrupt
# disable_hot_reload()'s select(), which sets $! to EINTR.  Haiku does this
# without a handler (CPAN Testers report 711f220e); a handler reproduces it
# on Linux.
subtest 'disable_hot_reload() - $! survives an interrupted poll' => sub {
	SKIP: {
		skip 'No hot reload on Windows', 1 if $^O eq $CFG{windows};
		local %Object::Configure::_config_watchers = ();
		local $SIG{CHLD} = sub { };
		Object::Configure::enable_hot_reload(interval => $CFG{idle_interval});
		local $! = EINVAL;
		Object::Configure::disable_hot_reload();
		my $errno = $! + 0;
		is($errno, EINVAL, '$! still EINVAL after a SIGCHLD');
	}
	done_testing();
};

# ---------------------------------------------------------------------------
# register_object() - SIGUSR1 daisy chaining and teardown
# ---------------------------------------------------------------------------

# Strategy: reload_config() and the callback are replaced with recorders, so
# one signal shows the documented order: reload, callback, then the handler
# that was installed before us (with the signal name).  A failing reload is
# reported and the chain still completes.  A previous handler given as a sub
# name is called as well.
subtest 'register_object() - daisy chains to the previous handler' => sub {
	if($^O eq $CFG{windows}) {
		not_applicable('no SIGUSR1 handler is installed on Windows',
			qw(ret_register_chain ret_register_named_chain msg_handler_reload_failed));
		plan skip_all => 'SIGUSR1 not available on Windows';
	}

	my @order;
	local $SIG{USR1} = sub { push @order, [ 'previous', @_ ] };
	local $Object::Configure::_original_usr1_handler;
	local $Object::Configure::_usr1_guard;
	local %Object::Configure::_object_registry = ();
	local %Object::Configure::_config_watchers = (callback => sub { push @order, ['callback'] });

	my $reload = sub { push @order, ['reload']; return 0 };
	my $guard  = mock_scoped('Object::Configure::reload_config' => sub { $reload->(@_) });

	Object::Configure::register_object('Unit::Chain', my $obj = bless {}, 'Unit::Chain');
	my $installed = $SIG{USR1};

	$installed->($CFG{signal_name});
	covered('ret_register_chain', is_deeply(\@order,
		[ ['reload'], ['callback'], [ 'previous', $CFG{signal_name} ] ],
		'reload, then callback, then the previous handler with the signal name'));

	@order = ();
	$reload = sub { die "reload exploded\n" };
	my @warnings;
	{
		local $SIG{__WARN__} = sub { push @warnings, @_ };
		$installed->($CFG{signal_name});
	}
	my $ok = like($warnings[0] // '', prefix_re("$MSG{hot_failed}reload exploded"), 'reload failure reported');
	$ok = is_deeply(\@order, [ ['callback'], [ 'previous', $CFG{signal_name} ] ],
		'callback and previous handler still run') && $ok;
	covered('msg_handler_reload_failed', $ok);

	# Named previous handler: a fresh installation over a sub name
	@order = ();
	$reload = sub { return 0 };
	local $Object::Configure::_original_usr1_handler;
	local $SIG{USR1} = 'Unit::Chain::named_previous';
	no warnings 'once';
	local *Unit::Chain::named_previous = sub { push @order, [ 'named', @_ ] };
	Object::Configure::register_object('Unit::Chain', $obj);
	$SIG{USR1}->($CFG{signal_name});
	covered('ret_register_named_chain', is_deeply($order[-1], [ 'named', $CFG{signal_name} ],
		'previous handler given by name is called'));

	done_testing();
};

# Strategy: teardown is the guard's DESTROY.  Releasing the guard while our
# handler is live puts the previous handler back; releasing it after other
# code has installed a handler on top of ours leaves that handler alone.
subtest 'register_object() - teardown restores the previous handler politely' => sub {
	if($^O eq $CFG{windows}) {
		not_applicable('no SIGUSR1 handler is installed on Windows',
			qw(ret_teardown_restore ret_teardown_on_top));
		plan skip_all => 'SIGUSR1 not available on Windows';
	}

	local %Object::Configure::_object_registry = ();
	my $previous = sub { 'previous' };

	{
		local $SIG{USR1} = $previous;
		local $Object::Configure::_original_usr1_handler;
		local $Object::Configure::_usr1_guard;
		Object::Configure::register_object('Unit::Teardown', my $obj = bless {}, 'Unit::Teardown');
		isnt($SIG{USR1}, $previous, 'our handler installed');
		undef $Object::Configure::_usr1_guard;
		covered('ret_teardown_restore', is($SIG{USR1}, $previous, 'previous handler restored'));
	}

	{
		local $SIG{USR1} = $previous;
		local $Object::Configure::_original_usr1_handler;
		local $Object::Configure::_usr1_guard;
		Object::Configure::register_object('Unit::Teardown', my $obj = bless {}, 'Unit::Teardown');
		my $on_top = sub { 'third party' };
		$SIG{USR1} = $on_top;
		undef $Object::Configure::_usr1_guard;
		covered('ret_teardown_on_top', is($SIG{USR1}, $on_top, 'handler installed on top is left alone'));
	}

	done_testing();
};

# ---------------------------------------------------------------------------
# reload_config() - full re-merge and kept parsers
# ---------------------------------------------------------------------------

# Strategy: build objects through configure() over a two-level hierarchy,
# then drive reload_config() directly (no signals, so this runs everywhere).
# Proves, one behaviour each: an edit to the ancestor's file now reaches the
# object; three objects sharing two files cost two parsers per pass; without
# Config::Abstraction::reload() (pre-0.44) values still update; a reload()
# that dies is reported with the documented warning and not counted.
# Declare the parent: the reload path calls ->can() on the child objects, and
# a parent named in @ISA that does not exist makes Perl warn
{ package Unit::SrcBase; }	## no critic (ProhibitMultiplePackages)
@Unit::SrcChild::ISA = ('Unit::SrcBase');

subtest 'reload_config() - ancestors re-merged, files parsed once per pass' => sub {
	my $dir   = tempdir(CLEANUP => 1);
	my $base  = create_test_config($dir, 'unit-srcbase.yml',  "Unit__SrcBase:\n  a: base1\n");
	my $child = create_test_config($dir, 'unit-srcchild.yml', "Unit__SrcChild:\n  b: child1\n");

	local %Object::Configure::_object_registry = ();
	local %Object::Configure::_config_sources  = ();
	local $Object::Configure::_config_abstraction_can_reload = $Object::Configure::_config_abstraction_can_reload;

	my @objs = map {
		my $obj = bless Object::Configure::configure('Unit::SrcChild', { config_file => $child }), 'Unit::SrcChild';
		Object::Configure::register_object('Unit::SrcChild', $obj);
		$obj;
	} 1 .. $CFG{shared_objects};

	my $news = 0;
	my $real_new = \&Config::Abstraction::new;
	my $guard = mock_scoped('Config::Abstraction::new' => sub { $news++; return $real_new->(@_) });

	create_test_config($dir, 'unit-srcbase.yml',  "Unit__SrcBase:\n  a: base2\n");
	create_test_config($dir, 'unit-srcchild.yml', "Unit__SrcChild:\n  b: child2\n");
	my $count = Object::Configure::reload_config();
	my $ok = is($count, $CFG{shared_objects}, 'every object reloaded');
	$ok = is_deeply([ map { "$_->{a}/$_->{b}" } @objs ], [ ('base2/child2') x $CFG{shared_objects} ],
		'ancestor and own file both re-applied') && $ok;
	covered('ret_reload_ancestors', $ok);
	covered('ret_reload_shared_parse', is($news, 2, 'two files: two parsers, however many objects'));

	$Object::Configure::_config_abstraction_can_reload = 0;
	create_test_config($dir, 'unit-srcbase.yml', "Unit__SrcBase:\n  a: base3\n");
	Object::Configure::reload_config();
	covered('ret_reload_fallback', is($objs[0]{a}, 'base3', 'without reload(): new parsers, values still update'));

	$Object::Configure::_config_abstraction_can_reload = 1;
	undef $guard;
	my $die = mock_scoped('Config::Abstraction::reload' => sub { die "rollback\n" });
	my @warnings;
	{
		local $SIG{__WARN__} = sub { push @warnings, @_ };
		$count = Object::Configure::reload_config();
	}
	$ok = ok((grep { /\A\Q$MSG{cant_load}\E.*: rollback/ } @warnings), 'failed reload() reported');
	$ok = is($count, 0, 'and not counted') && $ok;
	$ok = is($objs[0]{a}, 'base3', 'object keeps its values') && $ok;
	covered('msg_reload_cant_load', $ok);

	done_testing();
};

# ---------------------------------------------------------------------------
# configure() - opt-in config file cache
# ---------------------------------------------------------------------------

{
	package Unit::HashCache;	## no critic (ProhibitMultiplePackages)
	sub new { return bless { data => {} }, shift }
	sub get { return $_[0]{data}{ $_[1] } }
	sub set { $_[0]{data}{ $_[1] } = $_[2]; return $_[2] }
}

# Strategy: the documented croak for anything that is not a get/set object,
# checked for each way of failing (plain hash, object without set, string).
subtest 'configure() - cache argument validated' => sub {
	my $ok = 1;
	foreach my $bad ({}, bless({}, 'Unit::NoSet'), 'CHI') {
		$ok = throws_ok(sub { Object::Configure::configure('Unit::BadCache', { cache => $bad }) },
			croak_re($MSG{bad_cache}), 'rejected: ' . (ref($bad) || 'string')) && $ok;
	}
	covered('msg_configure_bad_cache', $ok);

	done_testing();
};

# Strategy: count parses.  The second configure() of an unchanged class must
# not call Config::Abstraction->new at all, give the same result, and pass
# the cache through to the returned hash.  Editing a file makes exactly that
# file a miss.  A cache that dies is reported and configure() still works.
@Unit::CacheChild::ISA = ('Unit::CacheBase');
subtest 'configure() - cache hits skip parsing; edits and failures do not' => sub {
	my $dir   = tempdir(CLEANUP => 1);
	my $base  = create_test_config($dir, 'unit-cachebase.yml',  "Unit__CacheBase:\n  a: base\n");
	my $child = create_test_config($dir, 'unit-cachechild.yml', "Unit__CacheChild:\n  b: child\n");
	my $cache = Unit::HashCache->new();
	my %args  = (config_file => $child, cache => $cache, logger => $CFG{null_logger});

	my $news = 0;
	my $real_new = \&Config::Abstraction::new;
	my $guard = mock_scoped('Config::Abstraction::new' => sub { $news++; return $real_new->(@_) });

	my $first = Object::Configure::configure('Unit::CacheChild', { %args });
	is($news, 2, 'first call parses both files');

	$news = 0;
	my $second = Object::Configure::configure('Unit::CacheChild', { %args });
	my $ok = is($news, 0, 'second call parses nothing');
	$ok = is_deeply([ @{$second}{qw(a b)} ], [ @{$first}{qw(a b)} ], 'same settings') && $ok;
	covered('ret_configure_cache_hit', $ok);
	covered('ret_configure_cache_passthrough', is($second->{cache}, $cache, 'cache left in the returned hash'));

	create_test_config($dir, 'unit-cachebase.yml', "Unit__CacheBase:\n  a: edited base\n");
	$news = 0;
	my $third = Object::Configure::configure('Unit::CacheChild', { %args });
	covered('ret_configure_cache_invalidated', is_deeply([ $news, $third->{a} ], [ 1, 'edited base' ],
		'edited file re-parsed, the other still cached'));

	my @warnings;
	{
		local $SIG{__WARN__} = sub { push @warnings, @_ };
		no warnings 'once';
		local *Unit::DownCache::get = sub { die "connection refused\n" };
		local *Unit::DownCache::set = sub { die "connection refused\n" };
		my $result = Object::Configure::configure('Unit::CacheChild', { %args, cache => bless({}, 'Unit::DownCache') });
		is($result->{b}, 'child', 'configure() still works with a dead cache');
	}
	covered('msg_cache_get_failed', ok((grep { /\A\Q$MSG{cache_get}\Econnection refused/ } @warnings), 'get failure reported'));
	covered('msg_cache_set_failed', ok((grep { /\A\Q$MSG{cache_set}\Econnection refused/ } @warnings), 'set failure reported'));

	done_testing();
};

# --- Ledger completion check ---
# Any remaining ledger entry represents a POD-documented message that no subtest
# above exercised.  fail() makes the omission visible and actionable.
subtest 'API ledger: all documented messages were exercised' => sub {
	if(%ledger) {
		for my $key (sort keys %ledger) {
			fail("Untested POD message '$key': $ledger{$key}");
		}
	} else {
		pass('All documented messages were triggered by subtests');
	}

	done_testing();
};

done_testing();
