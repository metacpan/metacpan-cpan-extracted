#!/usr/bin/env perl

use strict;
use warnings;
use Test::Most;
use Test::Mockingbird 0.10;
use File::Temp qw(tempdir);
use File::Spec;
use Log::Abstraction;
use Scalar::Util qw(blessed isweak);
use Test::Returns;
use Readonly;
use Errno qw(ENOENT);
use POSIX ();
use Time::HiRes ();

# Load the module under test
BEGIN { use_ok('Object::Configure') }

# Test helper: create a temp config file
sub create_test_config {
	my ($dir, $filename, $content) = @_;
	my $path = File::Spec->catfile($dir, $filename);
	open my $fh, '>', $path or die "Cannot write $path: $!";
	print $fh $content;
	close $fh;
	return $path;
}

subtest 'configure() - basic functionality with no config file' => sub {
	my $class = 'Test::Class::One';
	my $params = {
		foo => 'bar',
		timeout => 30
	};

	my $result = Object::Configure::configure($class, $params);

	ok(ref($result) eq 'HASH', 'Returns hashref');
	is($result->{foo}, 'bar', 'Preserves original params');
	is($result->{timeout}, 30, 'Preserves timeout param');
	ok(blessed($result->{logger}), 'Logger is blessed object');
	isa_ok($result->{logger}, 'Log::Abstraction', 'Logger');

	done_testing();
};

subtest 'configure() - preserves coderefs automatically' => sub {
	my $class = 'Test::Class::Two';
	my $callback = sub { return 'test' };
	my $params = {
		on_error => $callback,
		timeout => 30
	};

	my $result = Object::Configure::configure($class, $params);

	is(ref($result->{on_error}), 'CODE', 'Coderef preserved');
	is($result->{on_error}, $callback, 'Same coderef returned');
	is($result->{on_error}->(), 'test', 'Coderef still works');
	is($result->{timeout}, 30, 'Other params preserved');

	done_testing();
};

subtest 'configure() - preserves blessed objects automatically' => sub {
	my $class = 'Test::Class::Three';
	my $obj = bless { data => 'test' }, 'Some::Class';
	my $params = {
		custom_obj => $obj,
		timeout => 30
	};

	my $result = Object::Configure::configure($class, $params);

	ok(blessed($result->{custom_obj}), 'Object is still blessed');
	is($result->{custom_obj}, $obj, 'Same object returned');
	is($result->{custom_obj}{data}, 'test', 'Object data intact');
	is($result->{timeout}, 30, 'Other params preserved');

	done_testing();
};

subtest 'configure() - throws on undefined class' => sub {
	# Partition boundary: undef and empty string are the two terminal-invalid inputs.
	# Premise: guard clause fires before any config work — prove both gates.
	throws_ok {
		Object::Configure::configure(undef, {});
	} qr/configure: what class do you want to configure/, 'Croaks on undef class';

	throws_ok {
		Object::Configure::configure('', {});
	} qr/configure: what class do you want to configure/, 'Croaks on empty-string class';

	done_testing();
};

subtest 'configure() - handles logger parameter as hashref' => sub {
	my $class = 'Test::Class::Logger';
	my $params = {
		logger => { level => 'debug' }
	};

	my $result = Object::Configure::configure($class, $params);

	ok(blessed($result->{logger}), 'Logger created from hashref');
	isa_ok($result->{logger}, 'Log::Abstraction', 'Logger');

	done_testing();
};

subtest 'configure() - handles logger parameter as arrayref' => sub {
	my $class = 'Test::Class::LoggerArray';
	my @messages;
	my $params = {
		logger => \@messages
	};

	my $result = Object::Configure::configure($class, $params);

	ok(blessed($result->{logger}), 'Logger created from arrayref');
	isa_ok($result->{logger}, 'Log::Abstraction', 'Logger');
	is($result->{logger}{array}, \@messages, 'Array preserved in logger');

	done_testing();
};

subtest 'configure() - handles logger parameter as coderef' => sub {
	my $class = 'Test::Class::LoggerCode';
	my $logger_sub = sub { warn "log: @_" };
	my $params = {
		logger => $logger_sub
	};

	my $result = Object::Configure::configure($class, $params);

	ok(blessed($result->{logger}), 'Logger created from coderef');
	isa_ok($result->{logger}, 'Log::Abstraction', 'Logger');

	done_testing();
};

subtest 'configure() - loads config file when provided' => sub {
	my $temp_dir = tempdir(CLEANUP => 1);
	my $config_content = <<'EOF';
---
Test__Class__ConfigFile:
  from_config: "yes"
  timeout: 60
EOF
	create_test_config($temp_dir, 'test.yml', $config_content);

	my $class = 'Test::Class::ConfigFile';
	my $params = {
		config_file => 'test.yml',
		config_dirs => [$temp_dir],
		timeout => 30
	};

	my $result = Object::Configure::configure($class, $params);

	is($result->{from_config}, 'yes', 'Config value loaded');
	is($result->{timeout}, 60, 'Config overrides default');
	ok(defined($result->{_config_file}), '_config_file set');
	ok(ref($result->{_config_files}) eq 'ARRAY', '_config_files is array');

	done_testing();
};

subtest 'configure() - throws on unreadable config file without config_dirs' => sub {
	my $class = 'Test::Class::BadConfig';
	my $params = {
		config_file => '/nonexistent/config.yml'
	};

	throws_ok {
		Object::Configure::configure($class, $params);
	} qr/Test::Class::BadConfig: \/nonexistent\/config\.yml/, 'Croaks on missing config';

	done_testing();
};

subtest '_find_class_config_file() - finds files with various extensions' => sub {
	my $temp_dir = tempdir(CLEANUP => 1);
	create_test_config($temp_dir, 'my-test-class.yml', "---\ntest: 1\n");

	my $found = Object::Configure::_find_class_config_file(
		'My::Test::Class',
		'base.yml',
		[$temp_dir]
	);

	ok(defined($found), 'Found config file');
	like($found, qr/my-test-class\.yml$/, 'Correct filename');
	ok(-r $found, 'File is readable');

	done_testing();
};

subtest '_find_class_config_file() - tries multiple extensions' => sub {
	my $temp_dir = tempdir(CLEANUP => 1);
	create_test_config($temp_dir, 'my-test.conf', "# test");

	my $found = Object::Configure::_find_class_config_file(
		'My::Test',
		'base.yml',
		[$temp_dir]
	);

	ok(defined($found), 'Found .conf file when .yml not present');
	like($found, qr/my-test\.conf$/, 'Found .conf extension');

	done_testing();
};

subtest '_find_class_config_file() - returns undef when file not found' => sub {
	my $temp_dir = tempdir(CLEANUP => 1);

	my $found = Object::Configure::_find_class_config_file(
		'My::Nonexistent::Class',
		'base.yml',
		[$temp_dir]
	);

	ok(!defined($found), 'Returns undef for nonexistent file');

	done_testing();
};

subtest '_get_inheritance_chain() - single class with no parents' => sub {
	my @chain = Object::Configure::_get_inheritance_chain('Test::Standalone');

	ok(scalar(@chain) > 0, 'Chain not empty');
	ok(grep({ $_ eq 'UNIVERSAL' } @chain), 'UNIVERSAL in chain');
	ok(grep({ $_ eq 'Test::Standalone' } @chain), 'Class itself in chain');

	done_testing();
};

subtest '_get_inheritance_chain() - class with parent' => sub {
	{
		package Test::Parent;
		sub new { bless {}, shift }
	}
	{
		package Test::Child;
		use base 'Test::Parent';
		sub new { bless {}, shift }
	}

	my @chain = Object::Configure::_get_inheritance_chain('Test::Child');

	ok(grep({ $_ eq 'UNIVERSAL' } @chain), 'UNIVERSAL in chain');
	ok(grep({ $_ eq 'Test::Parent' } @chain), 'Parent in chain');
	ok(grep({ $_ eq 'Test::Child' } @chain), 'Child in chain');

	# Verify order: UNIVERSAL, Parent, Child
	my %positions;
	for my $i (0..$#chain) {
		$positions{$chain[$i]} = $i;
	}
	ok($positions{'UNIVERSAL'} < $positions{'Test::Parent'}, 'UNIVERSAL before Parent');
	ok($positions{'Test::Parent'} < $positions{'Test::Child'}, 'Parent before Child');

	done_testing();
};

subtest '_get_inheritance_chain() - UNIVERSAL appears exactly once' => sub {
	my @chain = Object::Configure::_get_inheritance_chain('Test::Solo');

	my $universal_count = grep { $_ eq 'UNIVERSAL' } @chain;
	is($universal_count, 1, 'UNIVERSAL appears exactly once');

	done_testing();
};

subtest '_deep_merge() - merges two hashes' => sub {
	my $base = {
		foo => 1,
		bar => 2,
		nested => { a => 1 }
	};
	my $overlay = {
		bar => 3,
		baz => 4,
		nested => { b => 2 }
	};

	my $result = Object::Configure::_deep_merge($base, $overlay);

	is($result->{foo}, 1, 'Base value preserved');
	is($result->{bar}, 3, 'Overlay overrides base');
	is($result->{baz}, 4, 'New value from overlay');
	is($result->{nested}{a}, 1, 'Nested base value preserved');
	is($result->{nested}{b}, 2, 'Nested overlay value added');

	done_testing();
};

subtest '_deep_merge() - handles non-hash inputs' => sub {
	my $result1 = Object::Configure::_deep_merge('not_hash', { foo => 1 });
	is_deeply($result1, { foo => 1 }, 'Returns overlay when base not hash');

	my $result2 = Object::Configure::_deep_merge({ foo => 1 }, 'not_hash');
	is($result2, 'not_hash', 'Returns overlay when overlay not hash (overlay takes precedence)');

	my $result3 = Object::Configure::_deep_merge('not_hash', 'also_not_hash');
	is($result3, 'also_not_hash', 'Returns overlay when neither is hash');

	done_testing();
};

subtest 'instantiate() - creates object with configuration' => sub {
	{
		package Test::Instantiable;
		sub new {
			my ($class, $params) = @_;
			return bless $params, $class;
		}
	}

	my $obj = Object::Configure::instantiate(
		class => 'Test::Instantiable',
		foo => 'bar'
	);

	ok(blessed($obj), 'Object is blessed');
	isa_ok($obj, 'Test::Instantiable', 'Object');
	is($obj->{foo}, 'bar', 'Parameter passed through');
	ok(blessed($obj->{logger}), 'Logger added');

	done_testing();
};

subtest 'register_object() - requires both arguments' => sub {
	throws_ok {
		Object::Configure::register_object('Some::Class', undef);
	} qr/register_object: Usage/, 'Croaks with undef object';

	throws_ok {
		Object::Configure::register_object(undef, {});
	} qr/register_object: Usage/, 'Croaks with undef class';

	done_testing();
};

subtest 'register_object() - adds to registry' => sub {
	my $obj = bless { foo => 'bar' }, 'Test::Registerable';

	Object::Configure::register_object('Test::Registerable', $obj);

	ok(exists($Object::Configure::_object_registry{'Test::Registerable'}),
		'Registry entry created');
	ok(scalar(@{$Object::Configure::_object_registry{'Test::Registerable'}}) > 0,
		'Object added to registry');

	# Cleanup
	delete $Object::Configure::_object_registry{'Test::Registerable'};

	done_testing();
};

subtest 'get_signal_handler_info() - returns info hash' => sub {
	my $info = Object::Configure::get_signal_handler_info();

	ok(ref($info) eq 'HASH', 'Returns hashref');
	ok(exists($info->{original_usr1}), 'Has original_usr1 key');
	ok(exists($info->{current_usr1}), 'Has current_usr1 key');
	ok(exists($info->{hot_reload_active}), 'Has hot_reload_active key');
	ok(exists($info->{watcher_pid}), 'Has watcher_pid key');

	done_testing();
};

subtest 'reload_config() - returns count' => sub {
	# Should return 0 when no objects registered
	my $count = Object::Configure::reload_config();

	ok(defined($count), 'Returns defined value');
	is($count, 0, 'Returns 0 when no objects registered');

	done_testing();
};

subtest 'disable_hot_reload() - safe to call when not enabled' => sub {
	lives_ok {
		Object::Configure::disable_hot_reload();
	} 'Safe to call when hot reload not enabled';

	done_testing();
};

subtest 'restore_signal_handlers() - safe to call when not set' => sub {
	lives_ok {
		Object::Configure::restore_signal_handlers();
	} 'Safe to call when no handlers were installed';

	done_testing();
};

subtest 'configure() - carp_on_warn is forwarded to the logger' => sub {
	# Premise 1: configure() extracts carp_on_warn from params.
	# Premise 2: _build_logger receives it and passes it to Log::Abstraction.
	# Conclusion: result->{logger}{carp_on_warn} == 1.
	my $result = Object::Configure::configure('Test::Class::CarpOnWarn', {
		carp_on_warn => 1,
		timeout      => 30,
	});

	isa_ok($result->{logger}, 'Log::Abstraction', 'Logger');
	is($result->{logger}{carp_on_warn}, 1, 'carp_on_warn propagated to logger');

	done_testing();
};

subtest 'configure() - croak_on_error=0 is preserved in result' => sub {
	# Prove the param survives the merge and is not reset by a default.
	my $result = Object::Configure::configure('Test::Class::CroakOnError', {
		croak_on_error => 0,
		timeout        => 30,
	});

	is($result->{croak_on_error}, 0, 'croak_on_error=0 preserved');

	done_testing();
};

subtest 'configure() - logger set to NULL' => sub {
	my $temp_dir = tempdir(CLEANUP => 1);

	# Create an empty config file to prevent Config::Abstraction from
	# looking in default locations like ~/conf/local.yaml
	my $config_content = <<'EOF';
---
Test__Class__NullLogger__Unique__No__Config:
  timeout: 30
EOF
	create_test_config($temp_dir, 'empty.yml', $config_content);

	# Use a very unique class name that won't have config anywhere
	my $class = 'Test::Class::NullLogger::Unique::No::Config';
	my $params = {
		logger => 'NULL',
		timeout => 30,
		config_file => 'empty.yml',
		config_dirs => [$temp_dir]
	};

	my $result = Object::Configure::configure($class, $params);

	is($result->{logger}, 'NULL', 'Logger remains NULL when set to NULL');

	done_testing();
};

subtest 'configure() - preserves multiple coderefs' => sub {
	my $class = 'Test::Class::MultiCode';
	my $cb1 = sub { return 1 };
	my $cb2 = sub { return 2 };
	my $params = {
		on_error => $cb1,
		on_success => $cb2,
		timeout => 30
	};

	my $result = Object::Configure::configure($class, $params);

	is(ref($result->{on_error}), 'CODE', 'First coderef preserved');
	is(ref($result->{on_success}), 'CODE', 'Second coderef preserved');
	is($result->{on_error}->(), 1, 'First coderef works');
	is($result->{on_success}->(), 2, 'Second coderef works');

	done_testing();
};

subtest '_build_logger() - undef spec yields default Log::Abstraction' => sub {
	# Premise: undef means "no preference" — a default logger must be constructed.
	my $logger = Object::Configure::_build_logger(undef, 0);
	isa_ok($logger, 'Log::Abstraction', 'Default logger');

	done_testing();
};

subtest '_build_logger() - NULL string yields the literal NULL sentinel' => sub {
	# Premise: caller explicitly opts out of logging.
	# Conclusion: return value is the string 'NULL', not a blessed object.
	my $logger = Object::Configure::_build_logger('NULL', 0);
	is($logger, 'NULL', 'NULL sentinel returned as-is');
	ok(!blessed($logger), 'NULL sentinel is not blessed');

	done_testing();
};

subtest '_build_logger() - arrayref spec yields logger with array stash' => sub {
	my @buf;
	my $logger = Object::Configure::_build_logger(\@buf, 0);
	isa_ok($logger, 'Log::Abstraction', 'Logger from arrayref');
	is($logger->{array}, \@buf, 'Buffer wired into logger');

	done_testing();
};

subtest '_build_logger() - hashref spec merges options' => sub {
	my $logger = Object::Configure::_build_logger({ level => 'debug' }, 0);
	isa_ok($logger, 'Log::Abstraction', 'Logger from hashref');

	done_testing();
};

subtest '_build_logger() - blessed Log::Abstraction passes through unchanged' => sub {
	# Premise: caller already owns a logger instance — no reconstruction needed.
	# Conclusion: identity preserved (same reference returned).
	my $existing = Log::Abstraction->new();
	my $logger   = Object::Configure::_build_logger($existing, 0);
	is($logger, $existing, 'Pre-built logger returned by identity');

	done_testing();
};

subtest '_build_logger() - carp_on_warn forwarded for every constructing spec type' => sub {
	# Prove the flag reaches the object for the three constructing spec types.
	for my $spec (undef, { level => 'info' }, []) {
		my $label  = !defined($spec) ? 'undef' : (ref($spec) || $spec);
		my $logger = Object::Configure::_build_logger($spec, 1);
		is($logger->{carp_on_warn}, 1, "carp_on_warn=1 propagated for spec=$label");
	}

	done_testing();
};

subtest '_deep_merge() - three-level nesting: grandchild overrides grandparent' => sub {
	# Boundary: prove recursion depth >= 3 is correct (not just 2).
	my $base = { a => { b => { c => 1, d => 2 } } };
	my $over = { a => { b => { c => 9 } } };
	my $r    = Object::Configure::_deep_merge($base, $over);

	is($r->{a}{b}{c}, 9, 'Grandchild key overridden');
	is($r->{a}{b}{d}, 2, 'Sibling grandchild key preserved');

	done_testing();
};

subtest '_find_class_config_file() - finds file in same dir as primary (no config_dirs)' => sub {
	# Prove the base-dir probe works without config_dirs.
	# Premise: primary file and ancestor file share the same directory.
	my $temp_dir = tempdir(CLEANUP => 1);
	my $primary  = File::Spec->catfile($temp_dir, 'child.yml');
	open my $fh, '>', $primary or die $!;
	print $fh "---\n";
	close $fh;

	my $ancestor = File::Spec->catfile($temp_dir, 'my-ancestor.yml');
	open $fh, '>', $ancestor or die $!;
	print $fh "---\n";
	close $fh;

	my $found = Object::Configure::_find_class_config_file(
		'My::Ancestor',
		$primary,
		undef		# no config_dirs
	);

	ok(defined($found),                   'File found via primary dir');
	like($found, qr/my-ancestor\.yml$/, 'Correct ancestor filename');

	done_testing();
};

# =============================================================================
# Security guard S2: configure() class-name validation
# Premise: configure() rejects any $class that is not a syntactically legal Perl
# package name before it propagates into env_prefix, croak messages, or the cache.
# Each input below is a distinct equivalence partition with a unique failure mode.
# =============================================================================
subtest 'configure() - rejects invalid class names (S2 security guard)' => sub {
	my @bad_classes = (
		['1Bad',           'starts with digit'],
		['Bad::1Bad',      'component starts with digit'],
		['Bad|Class',      'shell pipe metachar'],
		["Bad\nClass",     'newline injection'],
		["Bad\0Class",     'null-byte injection'],
		['::Bad',          'leading double-colon (empty first component)'],
		['Bad@Class',      'at-sign'],
		['Bad Class',      'space character'],
	);

	for my $pair (@bad_classes) {
		my ($bad, $label) = @$pair;
		throws_ok {
			Object::Configure::configure($bad, {});
		} qr/configure: invalid class name/,
			"Croaks for $label";
	}

	# Boundary: the two smallest valid class names must NOT trigger the guard.
	lives_ok { Object::Configure::configure('A',  {}) } 'Single letter class is valid';
	lives_ok { Object::Configure::configure('_A', {}) } 'Underscore-prefixed class is valid';

	done_testing();
};

# =============================================================================
# Security guard S1: configure() path-traversal rejection in config_file
# Exploit: Config::Abstraction parses any readable file as conf.  A path like
# "../../etc/passwd" with $RE_PATH_TRAVERSAL sequences would reach the filesystem
# before the guard fires.  The guard must croak BEFORE any -r probe.
# =============================================================================
subtest 'configure() - path traversal in config_file triggers croak (S1 security guard)' => sub {
	my @traversal_paths = (
		'../etc/passwd',
		'../../etc/passwd',
		'foo/../etc/passwd',
		'/safe/../etc/passwd',
	);

	for my $path (@traversal_paths) {
		throws_ok {
			Object::Configure::configure('Test::PathTraversal::Guard', {
				config_file => $path,
			});
		} qr/config_file contains path traversal sequences/,
			"Croaks on traversal path: $path";
	}

	done_testing();
};

# =============================================================================
# configure() with undef params
# Premise: $_[1] // {} treats undef identically to an empty hashref.
# Conclusion: the result must be a valid config with a logger, not a crash.
# =============================================================================
subtest 'configure() - undef params argument treated as empty hashref' => sub {
	my $result = Object::Configure::configure('Test::UndefParams', undef);

	ok(ref($result) eq 'HASH', 'Returns hashref');
	ok(blessed($result->{logger}), 'Logger created from default');
	isa_ok($result->{logger}, 'Log::Abstraction', 'Logger');

	done_testing();
};

# =============================================================================
# configure() with environment variables (no config file)
# Premise: when no config_file is supplied, configure() merges env vars for the
# class and its ancestors via Config::Abstraction.
# =============================================================================
subtest 'configure() - env vars are merged when no config_file given' => sub {
	local %ENV;
	$ENV{'Test__EnvMerge__timeout'} = '99';

	my $result = Object::Configure::configure('Test::EnvMerge', {});

	is($result->{timeout}, 99, 'Env var Test__EnvMerge__timeout merged into result');

	done_testing();
};

# =============================================================================
# _build_logger() - scalar spec (non-NULL, non-ref, non-blessed)
# Premise: an arbitrary string is forwarded to Log::Abstraction as the 'logger' key.
# =============================================================================
subtest '_build_logger() - scalar spec forwarded to Log::Abstraction' => sub {
	my $logger = Object::Configure::_build_logger('syslog', 0);
	isa_ok($logger, 'Log::Abstraction', 'Logger created from scalar spec');

	done_testing();
};

# =============================================================================
# _reconfigure_logger()
# This private helper replaces a live object's logger from a new config spec.
# =============================================================================
subtest '_reconfigure_logger() - replaces logger in-place using new spec' => sub {
	my $obj = bless { carp_on_warn => 0, logger => Log::Abstraction->new() },
		'Test::Reconfigure';
	my $old_logger = $obj->{logger};

	Object::Configure::_reconfigure_logger($obj, 'logger', { level => 'debug' });

	ok(blessed($obj->{logger}), 'Logger key replaced with blessed object');
	isa_ok($obj->{logger}, 'Log::Abstraction', 'Replacement logger');
	isnt($obj->{logger}, $old_logger, 'A new instance was created, not the old one');

	done_testing();
};

subtest '_reconfigure_logger() - propagates carp_on_warn from object to new logger' => sub {
	# Premise 1: $obj->{carp_on_warn} = 1.
	# Premise 2: _reconfigure_logger reads carp_on_warn from $obj.
	# Conclusion: the new logger has carp_on_warn = 1.
	my $obj = bless { carp_on_warn => 1 }, 'Test::Reconfigure::CarpOnWarn';
	Object::Configure::_reconfigure_logger($obj, 'logger', {});

	is($obj->{logger}{carp_on_warn}, 1, 'carp_on_warn propagated from object to new logger');

	done_testing();
};

# =============================================================================
# _reload_object_config()
# Tests guard clauses and key-filtering logic of this private reload helper.
# =============================================================================
subtest '_reload_object_config() - returns early for an unblessed argument' => sub {
	# Guard: blessed() check must fire before any filesystem access.
	lives_ok {
		Object::Configure::_reload_object_config({ _config_file => '/etc/passwd' });
	} 'Silently ignores an unblessed hashref';

	done_testing();
};

subtest '_reload_object_config() - rejects path traversal in _config_file (S1b)' => sub {
	# Exploit: a deserialization gadget or malicious config merge could poison
	# $obj->{_config_file} with a traversal path, redirecting hot-reload to read
	# arbitrary system files.  The S1b guard must carp and return early.
	my $obj = bless { _config_file => '../../etc/passwd' },
		'Test::Reload::PathCheck';

	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };

	Object::Configure::_reload_object_config($obj);

	ok(grep({ /traversal/i } @warnings),
		'carp emitted for traversal path in _config_file');

	done_testing();
};

subtest '_reload_object_config() - does not update private keys, does update public keys' => sub {
	# Private keys (^_) are intentionally skipped to protect internal bookkeeping.
	my $temp_dir = tempdir(CLEANUP => 1);
	my $config_content = <<'YAML';
---
Test__Reload__Private:
  public_key: updated_value
YAML
	my $config_file = create_test_config($temp_dir, 'test-reload-private.yml', $config_content);

	my $obj = bless {
		_config_file => $config_file,
		public_key   => 'original',
		_private_key => 'preserved',
	}, 'Test::Reload::Private';

	Object::Configure::_reload_object_config($obj);

	is($obj->{public_key},   'updated_value', 'Public key updated from reloaded config file');
	is($obj->{_private_key}, 'preserved',     'Private key not overwritten (skipped by ^_ guard)');

	done_testing();
};

# =============================================================================
# register_object() — weak-reference storage
# Premise: Scalar::Util::weaken is applied so the registry does not keep objects alive.
# =============================================================================
subtest 'register_object() - stores a weak reference to the object' => sub {
	my $obj = bless { value => 42 }, 'Test::WeakRefCheck';
	Object::Configure::register_object('Test::WeakRefCheck', $obj);

	my $stored_ref = $Object::Configure::_object_registry{'Test::WeakRefCheck'}[-1];

	# $$stored_ref is the scalar that was weakened by weaken($$obj_ref) in register_object.
	ok(isweak($$stored_ref), 'Registry entry holds a weak reference to the object');

	# Cleanup so it does not interfere with reload_config() tests.
	delete $Object::Configure::_object_registry{'Test::WeakRefCheck'};

	done_testing();
};

# =============================================================================
# get_signal_handler_info() — hot_reload_active reflects real state
# =============================================================================
Readonly my $WINDOWS => 'MSWin32';	# Windows has no SIGUSR1, so never active

subtest 'get_signal_handler_info() - hot_reload_active matches $_original_usr1_handler state' => sub {
	my $info = Object::Configure::get_signal_handler_info();

	is(
		$info->{hot_reload_active} ? 1 : 0,
		(defined($Object::Configure::_original_usr1_handler) && $^O ne $WINDOWS) ? 1 : 0,
		'hot_reload_active is true IFF $_original_usr1_handler is defined (never on Windows)'
	);

	done_testing();
};

# =============================================================================
# restore_signal_handlers() — after synthetic handler installation
# =============================================================================
subtest 'restore_signal_handlers() - clears handler state and restores SIG{USR1}' => sub {
	SKIP: {
		skip 'SIGUSR1 not available on Windows', 2 if $^O eq 'MSWin32';

		# Temporarily fake the installed-handler state so we can verify restoration.
		local $Object::Configure::_original_usr1_handler;
		local $SIG{USR1};

		$Object::Configure::_original_usr1_handler = 'DEFAULT';
		$SIG{USR1} = sub { };    # synthetic placeholder handler

		Object::Configure::restore_signal_handlers();

		ok(!defined($Object::Configure::_original_usr1_handler),
			'$_original_usr1_handler cleared after restore');
		is($SIG{USR1}, 'DEFAULT', 'SIG{USR1} restored to the saved value');
	}

	done_testing();
};

# =============================================================================
# enable_hot_reload() — early-return guard when already watching
# Premise: if %_config_watchers is non-empty, a second call must return immediately
# without forking another child (which would leave an orphaned watcher process).
# =============================================================================
subtest 'enable_hot_reload() - returns early when watcher already active' => sub {
	SKIP: {
		skip 'SIGUSR1 not available on Windows', 1 if $^O eq 'MSWin32';

		local %Object::Configure::_config_watchers;
		$Object::Configure::_config_watchers{pid} = 99999;    # fake active watcher

		my $ret = Object::Configure::enable_hot_reload(interval => 5);

		ok(!defined($ret), 'Returns undef when watcher already active (no double-fork)');
	}

	done_testing();
};

# =============================================================================
# _find_class_config_file() — config_dirs element with trailing slash
# Premise: File::Spec->catfile copes with a trailing slash itself, so the search
# needs no string surgery on $dir. The caller's config_dirs element must be
# unchanged after the call (map/grep alias $_, so a careless s/// would mutate it).
# =============================================================================
subtest '_find_class_config_file() - trailing slash in config_dirs is stripped without mutating caller' => sub {
	my $temp_dir = tempdir(CLEANUP => 1);
	create_test_config($temp_dir, 'my-trailing.yml', "---\ntest: 1\n");

	my @dirs = ("$temp_dir/");    # intentional trailing slash
	my $orig = $dirs[0];          # captured before the call

	# Clear cache so this fresh temp_dir is not shadowed by a prior undef sentinel.
	my $cache_key = join("\0", 'My::Trailing', 'base.yml', $dirs[0]);
	delete $Object::Configure::_find_cache{$cache_key};

	my $found = Object::Configure::_find_class_config_file(
		'My::Trailing',
		'base.yml',
		\@dirs
	);

	ok(defined($found),             'File found despite trailing slash in config_dirs entry');
	like($found, qr/my-trailing\.yml$/, 'Correct filename returned');
	is($dirs[0], $orig,             'config_dirs element not mutated by the trailing-slash strip');

	done_testing();
};

# =============================================================================
# _get_inheritance_chain() — memoization cache populated on first call
# Premise: %_chain_cache is populated after the first call; second call is O(1).
# =============================================================================
subtest '_get_inheritance_chain() - populates %_chain_cache on first call' => sub {
	my $class = 'Test::Memo::Chain::New';
	delete $Object::Configure::_chain_cache{$class};    # ensure cold start

	my @chain1 = Object::Configure::_get_inheritance_chain($class);
	ok(exists($Object::Configure::_chain_cache{$class}), 'Cache entry created after first call');

	my @chain2 = Object::Configure::_get_inheritance_chain($class);
	is_deeply(\@chain1, \@chain2, 'Second (memoized) call returns identical chain');

	done_testing();
};

# =============================================================================
# _deep_merge() — arrayref in overlay replaces base arrayref wholesale
# Design invariant: arrays are NOT merged element-by-element; overlay wins entirely.
# =============================================================================
subtest '_deep_merge() - arrayref overlay replaces base arrayref wholesale' => sub {
	my $base    = { list => [1, 2, 3], other => 'keep' };
	my $overlay = { list => [4, 5] };

	my $result = Object::Configure::_deep_merge($base, $overlay);

	is_deeply($result->{list}, [4, 5], 'Overlay arrayref replaces base arrayref entirely');
	is($result->{other}, 'keep',       'Unrelated base key preserved');

	done_testing();
};

# =============================================================================
# Memory cycle check — configure() result must be GC-friendly
# =============================================================================
subtest 'configure() result has no circular references (memory-cycle check)' => sub {
	eval { require Test::Memory::Cycle; 1 } or do {
		plan skip_all => 'Test::Memory::Cycle not installed';
		return;
	};

	my $result = Object::Configure::configure('Test::MemCycle', { foo => 'bar' });

	Test::Memory::Cycle::memory_cycle_ok($result, 'No circular refs in configure() output');

	done_testing();
};

# =============================================================================
# Regression tests for the 0.27 critique fixes
# =============================================================================

# Before 0.27 the config-file path deleted coderefs and arrayref loggers from
# the caller's own hash and only re-attached them to the merged copy.
subtest 'configure() - caller hash is not mutated on the config-file path' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $cfg = create_test_config($dir, 'no-mutate.yml', "---\nNo__Mutate:\n  k: v\n");

	my $cb   = sub { 1 };
	my @log;
	my %args = (config_file => $cfg, cb => $cb, logger => \@log);

	my $result = Object::Configure::configure('No::Mutate', \%args);

	is($result->{k}, 'v', 'Config file value merged');
	is($result->{cb}, $cb, 'Coderef re-attached to the result');
	is($args{cb}, $cb, 'Caller hash still holds its coderef');
	is($args{logger}, \@log, 'Caller hash still holds its arrayref logger');
	isnt($result, \%args, 'Result is a new hash, not the caller\'s');

	done_testing();
};

# File::Spec->catfile('', 'x.yml') is '/x.yml', so a bare config_file used to
# make the ancestor search look in the root directory and miss the base file.
subtest 'configure() - bare config_file finds ancestor file in current directory' => sub {
	require Cwd;
	my $dir  = tempdir(CLEANUP => 1);
	my $orig = Cwd::getcwd();
	create_test_config($dir, 'bare-base.yml',  "---\nBare__Base:\n  retries: 3\n");
	create_test_config($dir, 'bare-child.yml', "---\nBare__Child:\n  timeout: 60\n");

	{
		no strict 'refs';
		@{'Bare::Child::ISA'} = ('Bare::Base');
	}

	chdir $dir or die "chdir $dir: $!";
	my $result = eval { Object::Configure::configure('Bare::Child', { config_file => 'bare-child.yml' }) };
	my $err = $@;
	chdir $orig or die "chdir $orig: $!";

	is($err, '', 'configure() lives');
	is($result->{timeout}, 60, 'Child file value loaded');
	is($result->{retries}, 3, 'Base file value inherited from the same (relative) directory');
	is_deeply($result->{_config_files}, ['bare-base.yml', 'bare-child.yml'],
		'Each file loaded once, base first');

	done_testing();
};

subtest '_config_candidates() - relative, absolute and de-duplicated names' => sub {
	is_deeply([ Object::Configure::_config_candidates('', 'my-class', '.yml') ],
		[qw(my-class.yml my-class.conf my-class.yaml my-class.json)],
		'Empty dir gives bare names; primary extension first, not repeated');

	is_deeply([ Object::Configure::_config_candidates('', 'my-class', '') ],
		[qw(my-class my-class.conf my-class.yml my-class.yaml my-class.json)],
		'No extension: extensionless name tried first');

	my $dir = File::Spec->catdir(File::Spec->tmpdir(), 'cfg');
	my ($first) = Object::Configure::_config_candidates($dir, 'my-class', '.json');
	is($first, File::Spec->catfile($dir, 'my-class.json'), 'Directory joined with File::Spec');

	done_testing();
};

# A file found only through config_dirs was loaded but never watched.
subtest 'configure() - file found via config_dirs is tracked for hot reload' => sub {
	my $dir  = tempdir(CLEANUP => 1);
	my $path = create_test_config($dir, 'dirs-tracked.yml', "---\nDirs__Tracked:\n  k: v\n");

	local %Object::Configure::_config_file_stats = ();
	my $result = Object::Configure::configure('Dirs::Tracked', {
		config_file => 'dirs-tracked.yml',
		config_dirs => [$dir],
	});

	is($result->{k}, 'v', 'Value loaded from config_dirs');
	ok(exists $Object::Configure::_config_file_stats{$path}, 'config_dirs hit is in _config_file_stats');

	done_testing();
};

# croak_on_error was documented but computed and discarded.
subtest 'configure() - croak_on_error is forwarded to the logger only when set' => sub {
	my @log;
	my $strict = Object::Configure::configure('Croak::On', { logger => \@log, croak_on_error => 1 });
	throws_ok { $strict->{logger}->error('boom') } qr/boom/, 'croak_on_error => 1: error() croaks';

	my @log2;
	my $lax = Object::Configure::configure('Croak::Off', { logger => \@log2 });
	lives_ok { $lax->{logger}->error('quiet') } 'croak_on_error unset: error() does not croak';

	done_testing();
};

subtest 'enable_hot_reload() - rejects a non-code callback before forking' => sub {
	local %Object::Configure::_config_watchers = ();
	throws_ok { Object::Configure::enable_hot_reload(callback => 'not code') }
		qr/callback must be a code reference/, 'Croaks on string callback';
	ok(!%Object::Configure::_config_watchers, 'No watcher was started');

	done_testing();
};

subtest '_file_changed() - appearance, removal and every watched field' => sub {
	require File::stat;
	my $dir  = tempdir(CLEANUP => 1);
	my $path = create_test_config($dir, 'watch.yml', "a: 1\n");
	my $orig = File::stat::stat($path);

	is(Object::Configure::_file_changed(undef, undef), 0, 'Absent -> absent: unchanged');
	is(Object::Configure::_file_changed(undef, $orig), 1, 'Absent -> present: changed');
	is(Object::Configure::_file_changed($orig, undef), 1, 'Present -> absent: changed');
	is(Object::Configure::_file_changed($orig, File::stat::stat($path)), 0, 'Same file: unchanged');

	# Roll mtime back (as cp -p or rsync -t would): the old '>' test missed this
	utime($orig->atime, $orig->mtime - 100, $path) or die "utime: $!";
	is(Object::Configure::_file_changed($orig, File::stat::stat($path)), 1, 'Older mtime: changed');

	# Same mtime, different size
	create_test_config($dir, 'watch.yml', "a: 1\nb: 2\n");
	utime($orig->atime, $orig->mtime, $path) or die "utime: $!";
	is(Object::Configure::_file_changed($orig, File::stat::stat($path)), 1, 'Same mtime, new size: changed');

	done_testing();
};

subtest 'reload_config() - counts only objects with a config file to re-read' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $cfg = create_test_config($dir, 'count-real.yml', "---\nCount__Real:\n  k: v\n");

	local %Object::Configure::_object_registry = ();
	my $with    = bless { _config_file => $cfg }, 'Count::Real';
	my $without = bless {}, 'Count::Real';
	Object::Configure::register_object('Count::Real', $_) for ($with, $without);
	Object::Configure::restore_signal_handlers();

	is(Object::Configure::reload_config(), 1, 'Only the object with a file is counted');
	is($with->{k}, 'v', 'That object was updated');

	done_testing();
};

# #############################################################################
# HOSTILE-INPUT AND FAILURE-INJECTION SUITE
#
# Everything below tries to break, bypass or corrupt the module: malformed
# arguments, poisoned global state, collaborators that fail mid-flight,
# signal handlers that misbehave, and resource floods.  Exact error strings
# are asserted so that a message regression is caught, not just "it died".
# #############################################################################

# Tunables and fixtures, named so the intent of each number is obvious
Readonly my %CFG => (
	sentinel       => 'caller-owned sentinel',	# value a helper must not overwrite
	poll_step      => 0.1,	# seconds between checks while waiting for a signal
	signal_wait    => 6,	# max seconds to wait: watcher interval plus generous slack
	watch_interval => 1,	# shortest interval the watcher accepts
	kill_timeout   => 5,	# mirrors $KILL_TIMEOUT in the module
	flood_count    => 1000,	# objects pushed at the registry in the flood test
	signal_name    => 'USR1',
	sig_default    => 'DEFAULT',
	sig_ignore     => 'IGNORE',
	windows        => 'MSWin32',
	exit_status    => 3,
	signal_mask    => 127,	# low bits of a wait status: the signal that ended the child	# arbitrary $? value DESTROY must preserve
	prune_floor    => 64,	# mirrors $REGISTRY_PRUNE_MIN in the module
	short_lived    => 10_000,	# registrations of objects that die at once
	live_objects   => 50,	# objects kept alive through pruning
	dead_per_live  => 5,	# dead registrations interleaved per live one
);

# Every message the module can emit, spelled once.  Croak appends " at FILE
# line N.", so the tests anchor on the start of the string.
Readonly my %MSG => (
	no_class       => 'Object::Configure: configure: what class do you want to configure?',
	bad_class      => 'Object::Configure: configure: invalid class name (must be a valid Perl package name): ',
	not_hash       => 'Object::Configure: configure: params must be a hash reference',
	dirs_not_array => 'Object::Configure: configure: config_dirs must be an array reference',
	traversal      => ': config_file contains path traversal sequences: ',
	env_traversal  => 'Object::Configure: config_path contains path traversal sequences: ',
	reg_usage      => 'Object::Configure::register_object: Usage ($class, $obj)',
	reg_blessed    => 'Object::Configure::register_object: $obj must be a blessed reference',
	cb_not_code    => 'Object::Configure::enable_hot_reload: callback must be a code reference',
	cb_failed      => 'Object::Configure: hot reload callback failed: ',
	reload_failed  => 'Failed to reload config for object: ',
	reload_trav    => 'Object::Configure: _reload_object_config: refusing path with traversal sequences: ',
	cant_load      => q{Warning: Can't load configuration from },
	no_chain       => 'Object::Configure: Cannot chain to non-code USR1 handler: ',
	hot_failed     => 'Object::Configure: hot reload failed: ',
	cache_get      => 'Object::Configure: cache get failed: ',
	cache_set      => 'Object::Configure: cache set failed: ',
);

# Regex for a croak: the whole message, then Carp's " at " location suffix
sub croak_re { my $msg = shift; return qr/\A\Q$msg\E at /; }

# Regex for a message whose tail varies (carp location, OS text, ...)
sub prefix_re { my $msg = shift; return qr/\A\Q$msg\E/; }

# Internal-state dumps are noise in a normal run; show them under prove -v
sub verbose_diag { diag(@_) if $ENV{TEST_VERBOSE}; return; }

# Poll $cond until true or $limit seconds pass; signals cut the sleep short,
# so a delivered SIGUSR1 is noticed promptly
sub wait_until {
	my ($cond, $limit) = @_;
	my $deadline = Time::HiRes::time() + $limit;
	until($cond->()) {
		return 0 if Time::HiRes::time() > $deadline;
		Time::HiRes::sleep($CFG{poll_step});
	}
	return 1;
}

# A classic C3 diamond: D isa (B, C); B and C both isa A
{
	package Diamond::A;
	package Diamond::B; our @ISA = ('Diamond::A');
	package Diamond::C; our @ISA = ('Diamond::A');
	package Diamond::D; use mro 'c3'; our @ISA = ('Diamond::B', 'Diamond::C');
}

# Constructible third-party stand-ins for instantiate()
{
	package Inst::Spy;
	sub new { my ($class, $args) = @_; return bless { %{$args} }, $class; }

	package Inst::Explodes;
	sub new { die "constructor exploded\n" }
}

# Counts its own destruction, to prove the registry holds no strong refs
{
	package Flood::Obj;
	our $destroyed = 0;
	sub new { return bless {}, shift }
	sub DESTROY { $destroyed++ }
}

# Records every _on_config_reload call, to prove the hook fires with new values
{
	package Reload::Hook;
	our @seen;
	sub _on_config_reload { my ($self, $params) = @_; push @seen, $params; return; }
}

# Writes its pid to a marker file if destroyed in any process other than the
# one that made it: detects a forked child running the parent's destructors
{
	package Function::Test::Canary;
	sub new { my ($class, $file) = @_; return bless { file => $file, pid => $$ }, $class; }
	sub DESTROY {
		my $self = shift;
		return if $$ == $self->{pid};
		open(my $fh, '>>', $self->{file}) or return;
		print {$fh} "$$\n";
		close($fh);
		return;
	}
}

# =============================================================================
# configure() - argument guards
# =============================================================================

# Strategy: undef and '' are what ref($self) yields when a constructor is
# called wrongly; both must stop at the first guard with the exact message.
subtest 'configure() - NEG: missing class croaks with the exact message' => sub {
	foreach my $bad (undef, '') {
		throws_ok { Object::Configure::configure($bad, {}) }
			croak_re($MSG{no_class}),
			'class ' . (defined($bad) ? q{''} : 'undef');
	}

	done_testing();
};

# Strategy: every name here would be dangerous or meaningless as an env-var
# prefix or cache key.  The guard must reject it before it reaches either,
# so the memo cache must stay clean too.
subtest 'configure() - NEG: hostile class names are rejected before any use' => sub {
	my @hostile = (
		'1Leading::Digit', 'Ok::9Component', "Trailing::Newline\n", 'Semi;colon',
		'Shell`id`', 'Ends::', '::Starts', 'Triple:::Colon', 'Has-Hyphen',
		"Nul\0Byte", 'Space Name', q{Apos'Trophe}, '$(reboot)', 'A::B::',
	);

	foreach my $bad (@hostile) {
		(my $label = $bad) =~ s/([^ -~])/sprintf('\\x%02x', ord $1)/ge;
		throws_ok { Object::Configure::configure($bad, {}) }
			prefix_re($MSG{bad_class} . $bad), "rejected: $label";
		ok(!exists $Object::Configure::_chain_cache{$bad}, "no cache entry for: $label");
	}

	done_testing();
};

# Strategy: configure($class, %args) is an easy slip; each non-hashref shape
# must get the module's own message, not a Perl deref error.
subtest 'configure() - NEG: non-hashref params croak with the exact message' => sub {
	foreach my $bad ([], 'string', sub { 1 }, \'scalar', 42) {
		throws_ok { Object::Configure::configure('Not::Hash', $bad) }
			croak_re($MSG{not_hash}), 'params: ' . (ref($bad) || $bad);
	}

	done_testing();
};

# Strategy: config_dirs => '/etc/app' (no brackets) used to die deep in the
# search with "Can't use string as an ARRAY ref".  It must be caught up
# front, with or without a config_file.
subtest 'configure() - NEG: non-arrayref config_dirs croaks with the exact message' => sub {
	my $dir = tempdir(CLEANUP => 1);

	foreach my $bad ($dir, { dir => $dir }, sub { $dir }) {
		throws_ok {
			Object::Configure::configure('Dirs::Bad', { config_file => 'x.yml', config_dirs => $bad })
		} croak_re($MSG{dirs_not_array}), 'with config_file: ' . (ref($bad) || 'string');
	}

	throws_ok { Object::Configure::configure('Dirs::Bad', { config_dirs => $dir }) }
		croak_re($MSG{dirs_not_array}), 'without config_file';

	done_testing();
};

# Strategy: each ".." form must be refused, naming the class as written
# (My::Trav, not My__Trav).  Look-alikes that are NOT traversal ('..hidden',
# 'a..b', and on Unix '...') must get past the guard and fail only because
# they do not exist, so the guard is shown to be neither too weak nor too
# broad.  On Windows a '...' segment opens '..' (trailing dots are stripped),
# so there it moves to the refused list.
subtest 'configure() - NEG: path traversal refused; look-alikes are not' => sub {
	my $class     = 'My::Trav';
	my $dots      = '/nonexistent/.../x.yml';
	my $windows   = ($^O eq $CFG{windows});

	foreach my $path ('../etc/passwd', 'a/../../b.yml', 'conf/..', '..', '/etc/app/../../shadow', ($windows ? ($dots) : ())) {
		throws_ok { Object::Configure::configure($class, { config_file => $path }) }
			croak_re("${class}$MSG{traversal}$path"), "refused: $path";
	}

	local $! = ENOENT;
	my $enoent = "$!";
	foreach my $path ('/nonexistent/..hidden.yml', '/nonexistent/a..b/c.yml', ($windows ? () : ($dots))) {
		throws_ok { Object::Configure::configure($class, { config_file => $path }) }
			croak_re("${class}: ${path}: $enoent"), "not traversal, just missing: $path";
	}

	done_testing();
};

# Strategy: the OS text comes from $!, so derive it the same way (locale-safe)
# and insist on the whole message, including the class name with '::'.
subtest 'configure() - NEG: unreadable config_file croaks with class, path and OS error' => sub {
	local $! = ENOENT;
	my $enoent = "$!";
	my $path   = '/nonexistent/missing.yml';

	throws_ok { Object::Configure::configure('Missing::File', { config_file => $path }) }
		croak_re("Missing::File: ${path}: $enoent"), 'exact message';

	done_testing();
};

# Strategy: config_path arrives from %ENV, i.e. from outside the program.  A
# traversal value must be refused before the watcher is told to stat it.
subtest 'configure() - NEG: config_path from the environment is traversal-checked' => sub {
	my $evil = '../../etc/shadow';
	local $ENV{Env__Trav__config_path} = $evil;
	local %Object::Configure::_config_file_stats = ();

	throws_ok { Object::Configure::configure('Env::Trav', {}) }
		croak_re($MSG{env_traversal} . $evil), 'exact message';
	ok(!%Object::Configure::_config_file_stats, 'nothing was queued for watching');

	done_testing();
};

# Strategy: make Config::Abstraction fail mid-flight (constructor returns
# false with $@ set).  configure() must warn with the file name and the
# cause, then carry on with the caller's values rather than die.
subtest 'configure() - NEG: Config::Abstraction failure mid-flight warns and continues' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $cfg = create_test_config($dir, 'ca-fail.yml', "---\nCa__Fail:\n  k: from_file\n");

	my $guard = mock_scoped('Config::Abstraction', 'new', sub { $@ = "parse exploded\n"; return; });

	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	my $result = Object::Configure::configure('Ca::Fail', { config_file => $cfg, k => 'caller' });

	is(scalar(@warnings), 1, 'exactly one warning');
	like($warnings[0], prefix_re("$MSG{cant_load}${cfg}: parse exploded"), 'warning names file and cause');
	is($result->{k}, 'caller', 'caller value kept when the file cannot be loaded');
	verbose_diag("warning: $warnings[0]");

	done_testing();
};

# Strategy: a real syntax error, no mocks.  Whatever Config::Abstraction does
# with it, configure() must neither die nor lose the caller's values.
subtest 'configure() - NEG: malformed YAML does not kill the constructor' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $cfg = create_test_config($dir, 'bad-yaml.yml', "---\nBad__Yaml:\n  k: [unclosed\n  : :\n");

	my $result;
	lives_ok { $result = Object::Configure::configure('Bad::Yaml', { config_file => $cfg, keep => 1 }) }
		'configure() lives';
	is($result->{keep}, 1, 'caller value survives');

	done_testing();
};

# Strategy: the logger is built after all merging; if Log::Abstraction dies
# there the original exception must reach the caller unaltered.
subtest 'configure() - NEG: logger construction failure propagates unchanged' => sub {
	my $guard = mock_scoped('Log::Abstraction', 'new', sub { die "logger backend down\n" });

	throws_ok { Object::Configure::configure('Logger::Down', {}) }
		qr/\Alogger backend down\n\z/, 'exception passes through verbatim';

	done_testing();
};

# Strategy: _config_file feeds instantiate()'s decision to register for hot
# reload, so it must name a file that was really read - the full path for a
# config_dirs hit - and be absent when nothing was found.
subtest 'configure() - _config_file names the file actually read, absent if none' => sub {
	my $dir  = tempdir(CLEANUP => 1);
	my $path = create_test_config($dir, 'cf-found.yml', "---\nCf__Found:\n  k: v\n");

	my $hit = Object::Configure::configure('Cf::Found', {
		config_file => 'cf-found.yml', config_dirs => [$dir],
	});
	is($hit->{_config_file}, $path, 'full path of the config_dirs hit');

	my $miss = Object::Configure::configure('Cf::Miss', {
		config_file => 'cf-miss.yml', config_dirs => [$dir],
	});
	ok(!exists $miss->{_config_file},  'no _config_file when nothing loaded');
	ok(!exists $miss->{_config_files}, 'no _config_files when nothing loaded');
	returns_ok($miss, { type => 'hashref' }, 'still a hashref');

	done_testing();
};

# =============================================================================
# instantiate()
# =============================================================================

# Strategy: a missing class is caught by Params::Get's usage check; a bad one
# by configure()'s guard.  Either way nothing may be registered.
subtest 'instantiate() - NEG: missing or invalid class croaks, nothing registered' => sub {
	local %Object::Configure::_object_registry = ();

	throws_ok { Object::Configure::instantiate() }
		qr/\AUsage: .*instantiate\(class => /, 'no arguments';
	throws_ok { Object::Configure::instantiate(class => 'bad;class') }
		prefix_re($MSG{bad_class} . 'bad;class'), 'invalid class name';
	ok(!%Object::Configure::_object_registry, 'registry untouched');

	done_testing();
};

# Strategy: the third-party constructor is the one step instantiate() cannot
# control.  A missing new() or a dying new() must surface as-is, and must not
# leave a half-made object registered for reload.
subtest 'instantiate() - NEG: constructor missing or dying mid-flight' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $cfg = create_test_config($dir, 'inst-explodes.yml', "---\nInst__Explodes:\n  k: v\n");
	local %Object::Configure::_object_registry = ();

	throws_ok { Object::Configure::instantiate(class => 'Inst::NoNew') }
		qr/\ACan't locate object method "new" via package "Inst::NoNew"/, 'class without new()';
	throws_ok { Object::Configure::instantiate(class => 'Inst::Explodes', config_file => $cfg) }
		qr/\Aconstructor exploded\n\z/, 'dying new() propagates verbatim';
	ok(!exists $Object::Configure::_object_registry{'Inst::Explodes'}, 'nothing registered');

	done_testing();
};

# Strategy: spy on register_object to prove instantiate() registers exactly
# once, with the right arguments, when a file was loaded - and not at all
# when the named file does not exist.
subtest 'instantiate() - registers only when a config file was really loaded' => sub {
	my $dir   = tempdir(CLEANUP => 1);
	my $empty = tempdir(CLEANUP => 1);	# the miss must search where the class file is not
	create_test_config($dir, 'inst-spy.yml', "---\nInst__Spy:\n  speed: 88\n");
	local %Object::Configure::_object_registry = ();
	local $Object::Configure::_original_usr1_handler = $CFG{sig_default};	# keep $SIG{USR1} alone

	my $spy = spy('Object::Configure', 'register_object');
	my $obj = Object::Configure::instantiate(
		class => 'Inst::Spy', config_file => 'inst-spy.yml', config_dirs => [$dir],
	);
	my $miss = Object::Configure::instantiate(
		class => 'Inst::Spy', config_file => 'no-such.yml', config_dirs => [$empty],
	);
	my @calls = $spy->();
	restore_all();

	isa_ok($obj, 'Inst::Spy');
	is($obj->{speed}, 88, 'config value reached the constructor');
	is($obj->{class}, 'Inst::Spy', 'class key kept as documented');
	is(scalar(@calls), 1, 'register_object called once (the miss did not register)');
	is($calls[0][1], 'Inst::Spy', 'registered under its class');
	is($calls[0][2], $obj, 'registered the returned object');
	returns_ok($obj, { type => 'object' }, 'returns an object');

	done_testing();
};

# =============================================================================
# register_object()
# =============================================================================

# Strategy: every missing-argument shape gets the usage message.
subtest 'register_object() - NEG: missing arguments croak with the exact message' => sub {
	local %Object::Configure::_object_registry = ();
	my $obj = bless {}, 'Reg::Usage';

	throws_ok { Object::Configure::register_object() } croak_re($MSG{reg_usage}), 'no args';
	throws_ok { Object::Configure::register_object(undef, $obj) } croak_re($MSG{reg_usage}), 'undef class';
	throws_ok { Object::Configure::register_object('Reg::Usage', undef) } croak_re($MSG{reg_usage}), 'undef obj';
	ok(!%Object::Configure::_object_registry, 'registry untouched');

	done_testing();
};

# Strategy: unblessed values would sit in the registry forever and be walked
# on every signal (registry flooding).  Each shape must be refused.
subtest 'register_object() - NEG: unblessed values are refused (registry poisoning)' => sub {
	local %Object::Configure::_object_registry = ();

	foreach my $bad ({}, [], sub { 1 }, \'scalar', 'Just::A::String', 42) {
		throws_ok { Object::Configure::register_object('Reg::Poison', $bad) }
			croak_re($MSG{reg_blessed}), 'refused: ' . (ref($bad) || $bad);
	}
	ok(!%Object::Configure::_object_registry, 'registry untouched');

	done_testing();
};

# Strategy: register a flood of short-lived objects.  If the registry held
# strong references they would never be destroyed (a leak); with weak refs
# they all die at once and the next reload prunes the class entirely.
subtest 'register_object() - NEG: object flood does not leak; reload prunes it all' => sub {
	local %Object::Configure::_object_registry = ();
	local $Object::Configure::_original_usr1_handler = $CFG{sig_default};
	local $Flood::Obj::destroyed = 0;

	Object::Configure::register_object('Flood::Obj', Flood::Obj->new) for 1 .. $CFG{flood_count};

	is($Flood::Obj::destroyed, $CFG{flood_count}, 'every object was freed despite registration');
	is(Object::Configure::reload_config(), 0, 'nothing left to reload');
	ok(!exists $Object::Configure::_object_registry{'Flood::Obj'}, 'class entry pruned');

	done_testing();
};

# Strategy: drive the installed SIGUSR1 handler directly (no real signal) and
# attack it: a dying callback, a non-code previous handler, and the benign
# DEFAULT/IGNORE values.  The handler must never throw, must pass the signal
# name on to the previous handler, and must install itself only once.
subtest 'register_object() - NEG: SIGUSR1 handler survives hostile callbacks and handlers' => sub {
	plan skip_all => 'SIGUSR1 not available on Windows' if $^O eq $CFG{windows};

	local %Object::Configure::_object_registry = ();
	local %Object::Configure::_config_watchers = ();
	local $Object::Configure::_original_usr1_handler;
	my @received;
	local $SIG{USR1} = sub { @received = @_ };
	my $previous = $SIG{USR1};

	Object::Configure::register_object('Sig::Chain', my $one = bless {}, 'Sig::Chain');
	my $installed = $SIG{USR1};
	isnt($installed, $previous, 'handler installed');
	is($Object::Configure::_original_usr1_handler, $previous, 'previous handler saved');

	Object::Configure::register_object('Sig::Chain', my $two = bless {}, 'Sig::Chain');
	is($SIG{USR1}, $installed, 'second registration does not reinstall');

	$installed->($CFG{signal_name});
	is_deeply(\@received, [ $CFG{signal_name} ], 'previous handler received the signal name');

	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };

	# A callback that dies must be reported, not thrown into random code
	$Object::Configure::_config_watchers{callback} = sub { die "callback exploded\n" };
	@received = ();
	lives_ok { $installed->($CFG{signal_name}) } 'dying callback does not escape';
	like($warnings[0] // '', prefix_re("$MSG{cb_failed}callback exploded"), 'failure reported');
	is_deeply(\@received, [ $CFG{signal_name} ], 'previous handler still chained after the failure');
	%Object::Configure::_config_watchers = ();

	# A sub *name* cannot be chained safely; warn rather than guess
	$Object::Configure::_original_usr1_handler = 'main::no_such_handler';
	@warnings = ();
	lives_ok { $installed->($CFG{signal_name}) } 'non-code previous handler does not throw';
	like($warnings[0] // '', prefix_re("$MSG{no_chain}main::no_such_handler"), 'and is reported');

	foreach my $benign ($CFG{sig_default}, $CFG{sig_ignore}) {
		$Object::Configure::_original_usr1_handler = $benign;
		@warnings = ();
		$installed->($CFG{signal_name});
		is(scalar(@warnings), 0, "previous handler $benign: silent");
	}
	verbose_diag(explain(Object::Configure::get_signal_handler_info()));

	done_testing();
};

# Strategy: pretend to be Windows.  No watcher may be forked and $SIG{USR1}
# must not be touched, yet the bookkeeping must still let restore run safely.
subtest 'Windows simulation - no fork, no handler, safe restore' => sub {
	local $^O = $CFG{windows};
	local %Object::Configure::_config_watchers = ();
	local %Object::Configure::_object_registry = ();
	local $Object::Configure::_original_usr1_handler;
	my $before = $SIG{USR1};

	my @ret = Object::Configure::enable_hot_reload(interval => $CFG{watch_interval});
	is(scalar(@ret), 0, 'enable_hot_reload() returns empty');
	ok(!%Object::Configure::_config_watchers, 'no watcher recorded');

	Object::Configure::register_object('Win::Sim', my $obj = bless {}, 'Win::Sim');
	is($SIG{USR1}, $before, 'register_object() left $SIG{USR1} alone');
	ok(defined $Object::Configure::_original_usr1_handler, 'previous handler still recorded');

	Object::Configure::restore_signal_handlers();
	is($SIG{USR1}, $before, 'restore left $SIG{USR1} alone');
	ok(!defined $Object::Configure::_original_usr1_handler, 'record cleared');

	# Defensive: if the guard ever regresses, do not leave a real watcher behind
	Object::Configure::disable_hot_reload() if %Object::Configure::_config_watchers;

	done_testing();
};

# =============================================================================
# restore_signal_handlers() / get_signal_handler_info()
# =============================================================================

# Strategy: restore is called from END, possibly more than once; it must be
# idempotent and return nothing.
subtest 'restore_signal_handlers() - idempotent and returns nothing' => sub {
	local $Object::Configure::_original_usr1_handler = $CFG{sig_default};
	# Win32 has no SIGUSR1; assigning to it warns "No such signal"
	local $SIG{USR1} = $CFG{sig_ignore} unless $^O eq $CFG{windows};

	my @first  = Object::Configure::restore_signal_handlers();
	my @second = Object::Configure::restore_signal_handlers();

	is(scalar(@first) + scalar(@second), 0, 'returns nothing, twice');
	ok(!defined $Object::Configure::_original_usr1_handler, 'record cleared');
	SKIP: {
		skip 'SIGUSR1 not available on Windows', 1 if $^O eq $CFG{windows};
		is($SIG{USR1}, $CFG{sig_default}, 'saved handler put back exactly once');
	}

	done_testing();
};

# Strategy: the info hash is a debugging snapshot.  Scribbling on it must not
# be a back door into the module's real state.
subtest 'get_signal_handler_info() - NEG: snapshot cannot modify module state' => sub {
	local %Object::Configure::_config_watchers = (pid => 4242);

	my $info = Object::Configure::get_signal_handler_info();
	returns_ok($info, { type => 'hashref' }, 'returns a hashref');
	is($info->{watcher_pid}, 4242, 'reports the recorded pid');

	$info->{watcher_pid} = 1;
	delete $info->{original_usr1};
	is($Object::Configure::_config_watchers{pid}, 4242, 'module state unchanged');

	# Never let the fake pid reach disable_hot_reload()
	%Object::Configure::_config_watchers = ();

	done_testing();
};

# =============================================================================
# enable_hot_reload() / disable_hot_reload()
# =============================================================================

# Strategy: a non-code callback would only blow up later inside the signal
# handler.  Each shape must be refused before any process is forked.
subtest 'enable_hot_reload() - NEG: every non-code callback refused before forking' => sub {
	local %Object::Configure::_config_watchers = ();

	foreach my $bad ({}, [], 'main::cb', \'scalar', 1, bless({}, 'Not::Code')) {
		throws_ok { Object::Configure::enable_hot_reload(callback => $bad) }
			croak_re($MSG{cb_not_code}), 'refused: ' . (ref($bad) || $bad);
	}
	ok(!%Object::Configure::_config_watchers, 'no watcher was started');

	done_testing();
};

# Strategy: poison the watcher record with pids that must never be signalled
# (ourselves, 0 = whole process group, garbage) or with no pid at all.  The
# call must survive, signal nothing, and still clear the record - otherwise
# enable_hot_reload() would think a watcher runs and never start one.
subtest 'disable_hot_reload() - NEG: poisoned pid is never signalled; state always cleared' => sub {
	foreach my $pid ($$, 0, '', 'abc', undef) {
		my $label = defined($pid) ? "'$pid'" : 'undef';
		local %Object::Configure::_config_watchers = (pid => $pid, callback => sub { 1 });

		my @ret;
		lives_ok { @ret = Object::Configure::disable_hot_reload() } "survives pid $label";
		ok(!%Object::Configure::_config_watchers, "state cleared for pid $label");
		is(scalar(@ret), 0, "returns nothing for pid $label");
	}

	done_testing();
};

# Strategy: a watcher that ignores SIGTERM must be escalated to SIGKILL after
# the grace period and reaped, so no zombie or orphan survives.  This test
# deliberately takes about five seconds.
subtest 'disable_hot_reload() - NEG: watcher ignoring SIGTERM is SIGKILLed and reaped' => sub {
	plan skip_all => 'Signals not available on Windows' if $^O eq $CFG{windows};

	pipe(my $reader, my $writer) or die "pipe: $!";
	my $pid = fork();
	die "fork: $!" unless defined $pid;
	if($pid == 0) {
		close($reader);
		$SIG{TERM} = $CFG{sig_ignore};
		syswrite($writer, 'R');	# tell the parent SIGTERM is now ignored
		sleep 1 while 1;
		POSIX::_exit(0);
	}
	close($writer);
	sysread($reader, my $ready, 1);	# wait until the child is stubborn

	local %Object::Configure::_config_watchers = (pid => $pid);
	my $started = Time::HiRes::time();
	Object::Configure::disable_hot_reload();
	my $elapsed = Time::HiRes::time() - $started;
	verbose_diag(sprintf('escalation took %.2fs', $elapsed));

	ok(!kill(0, $pid), 'stubborn child is gone and reaped');
	cmp_ok($elapsed, '>=', $CFG{kill_timeout} - 1, 'SIGTERM grace period was honoured first');
	ok(!%Object::Configure::_config_watchers, 'state cleared');

	done_testing();
};

# Strategy: the whole loop for real - configure, register, fork a watcher,
# edit the file, and wait for the signal to update the live object and run
# the callback.  disable_hot_reload() runs even if an assertion dies, so no
# watcher process can outlive the test.
subtest 'enable_hot_reload() - end to end: edit, signal, object updated, watcher reaped' => sub {
	plan skip_all => 'SIGUSR1 not available on Windows' if $^O eq $CFG{windows};

	my $dir = tempdir(CLEANUP => 1);
	my $cfg = create_test_config($dir, 'e2e-hot.yml', "---\nE2e__Hot:\n  level: one\n");

	local %Object::Configure::_object_registry   = ();
	local %Object::Configure::_config_watchers   = ();
	local %Object::Configure::_config_file_stats = ();
	local $Object::Configure::_original_usr1_handler;
	local $SIG{USR1} = $CFG{sig_default};

	my $obj = bless Object::Configure::configure('E2e::Hot', { config_file => $cfg }), 'E2e::Hot';
	is($obj->{level}, 'one', 'initial value loaded');
	Object::Configure::register_object('E2e::Hot', $obj);

	my $called = 0;
	my $pid = Object::Configure::enable_hot_reload(
		interval => $CFG{watch_interval},
		callback => sub { $called++ },
	);

	my $ok = eval {
		ok(defined($pid) && $pid > 1, 'watcher pid returned');
		is(Object::Configure::get_signal_handler_info()->{watcher_pid}, $pid, 'pid recorded');
		ok(!defined(scalar Object::Configure::enable_hot_reload()), 'second call does not fork again');

		# Different length, so the change is seen even within the same second
		create_test_config($dir, 'e2e-hot.yml', "---\nE2e__Hot:\n  level: two-longer\n");
		ok(wait_until(sub { $called }, $CFG{signal_wait}), 'callback ran after the edit');
		is($obj->{level}, 'two-longer', 'live object updated in place');
		1;
	};
	my $err = $@;
	Object::Configure::disable_hot_reload();
	fail("unexpected exception: $err") unless $ok;

	ok(!kill(0, $pid), 'watcher reaped');
	ok(!%Object::Configure::_config_watchers, 'state cleared');

	done_testing();
};

# =============================================================================
# _run_config_watcher() - run in a real child process
# =============================================================================

# Strategy: run the watcher in a fork against one file and attack it with
# the three changes that used to be missed or mishandled: an edit, a delete,
# and a re-create after the delete.  Each must produce a signal.  Then
# SIGTERM it: SIGTERM's default action must end it at once (a Perl handler
# could miss a signal that arrived just before sleep()), so the parent's
# destructors (the canary) never run in the child.
subtest '_run_config_watcher() - signals on edit, delete and re-create; ended by SIGTERM' => sub {
	plan skip_all => 'SIGUSR1 not available on Windows' if $^O eq $CFG{windows};

	my $dir    = tempdir(CLEANUP => 1);
	my $path   = create_test_config($dir, 'watched.yml', "a: 1\n");
	my $marker = File::Spec->catfile($dir, 'destroy-marker');
	my $canary = Function::Test::Canary->new($marker);

	my $signals = 0;
	local $SIG{USR1} = sub { $signals++ };
	local %Object::Configure::_config_file_stats = ($path => File::stat::stat($path));

	my $pid = fork();
	die "fork: $!" unless defined $pid;
	if($pid == 0) {
		eval { Object::Configure::_run_config_watcher($CFG{watch_interval}) };
		POSIX::_exit(1);	# reached only if the watcher returned or died
	}

	create_test_config($dir, 'watched.yml', "a: 1\nb: 2\n");
	ok(wait_until(sub { $signals >= 1 }, $CFG{signal_wait}), 'signal after edit');

	unlink($path) or die "unlink $path: $!";
	ok(wait_until(sub { $signals >= 2 }, $CFG{signal_wait}), 'signal after delete');

	create_test_config($dir, 'watched.yml', "a: 3\n");
	ok(wait_until(sub { $signals >= 3 }, $CFG{signal_wait}), 'signal after re-create (still watched)');

	kill('TERM', $pid);
	waitpid($pid, 0);
	is($? & $CFG{signal_mask}, POSIX::SIGTERM(), "ended by SIGTERM's default action");
	ok(!-e $marker, 'parent destructors did not run in the child');
	verbose_diag("signals received: $signals");

	done_testing();
};

# =============================================================================
# reload_config() / _reload_object_config() / _reconfigure_logger()
# =============================================================================

# Strategy: inject a failure for one object mid-loop.  The failure must be
# reported with the exact prefix, the next object must still be reloaded,
# only real successes counted, and the caller's $@ left alone.
subtest 'reload_config() - NEG: one object failing mid-flight does not stop the rest' => sub {
	local %Object::Configure::_object_registry = ();
	local $Object::Configure::_original_usr1_handler = $CFG{sig_default};

	my $bad  = bless { id => 'bad' },  'Mid::Flight';
	my $good = bless { id => 'good' }, 'Mid::Flight';
	Object::Configure::register_object('Mid::Flight', $_) for ($bad, $good);

	my $guard = mock_scoped('Object::Configure', '_reload_object_config', sub {
		my $obj = shift;
		die "injected failure\n" if $obj->{id} eq 'bad';
		$obj->{reloaded} = 1;
		return 1;
	});

	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	local $@ = $CFG{sentinel};
	my $count = Object::Configure::reload_config();

	is($count, 1, 'only the successful object counted');
	ok($good->{reloaded}, 'the object after the failure was still reloaded');
	is(scalar(@warnings), 1, 'one warning');
	like($warnings[0], prefix_re("$MSG{reload_failed}injected failure"), 'exact warning prefix');
	is($@, $CFG{sentinel}, q{caller's $@ preserved});
	returns_ok($count, { type => 'integer', min => 0 }, 'integer >= 0');

	done_testing();
};

# Strategy: anything that is not a blessed object must be turned away quietly.
subtest '_reload_object_config() - NEG: unblessed input returns false' => sub {
	foreach my $bad (undef, {}, [], 'Some::Class', sub { 1 }) {
		ok(!Object::Configure::_reload_object_config($bad), 'refused: ' . (ref($bad) || $bad // 'undef'));
	}

	done_testing();
};

# Strategy: a tampered object can point any of its three file keys at a
# traversal path.  Each must be refused with the exact warning, return
# false, and leave the object untouched.
subtest '_reload_object_config() - NEG: traversal in any file key is refused' => sub {
	my @cases = (
		[ _config_files => [ '../../etc/passwd' ] ],
		[ _config_file  => 'a/../../shadow' ],
		[ config_file   => '../x.yml' ],
	);

	foreach my $case (@cases) {
		my ($key, $value) = @{$case};
		my $path = ref($value) ? $value->[-1] : $value;
		my $obj  = bless { $key => $value, keep => 'me' }, 'Reload::Trav';

		my @warnings;
		local $SIG{__WARN__} = sub { push @warnings, @_ };
		ok(!Object::Configure::_reload_object_config($obj), "$key: returns false");
		is(scalar(@warnings), 1, "$key: one warning");
		like($warnings[0] // '', prefix_re($MSG{reload_trav} . $path), "$key: exact warning");
		is($obj->{keep}, 'me', "$key: object untouched");
	}

	done_testing();
};

# Strategy: a file that has vanished, or a parser that fails mid-flight,
# must leave the live object exactly as it was and report "not reloaded".
subtest '_reload_object_config() - NEG: vanished file or parser failure leaves object intact' => sub {
	my $dir = tempdir(CLEANUP => 1);

	my $gone = bless { _config_file => File::Spec->catfile($dir, 'gone.yml'), k => 'old' }, 'Reload::Gone';
	ok(!Object::Configure::_reload_object_config($gone), 'vanished file: false');
	is($gone->{k}, 'old', 'vanished file: untouched');

	my $cfg = create_test_config($dir, 'reload-ca.yml', "---\nReload__Ca:\n  k: new\n");
	my $obj = bless { _config_file => $cfg, k => 'old' }, 'Reload::Ca';
	my $guard = mock_scoped('Config::Abstraction', 'new', sub { return });
	is(Object::Configure::_reload_object_config($obj), 0, 'parser failure: 0');
	is($obj->{k}, 'old', 'parser failure: untouched');

	done_testing();
};

# Strategy: the happy path, checking every promise at once: public keys
# updated, private keys from the file ignored, a hashref logger rebuilt,
# the hook called with the new values, and an empty _config_files list
# falling back to _config_file.
subtest '_reload_object_config() - applies public keys, skips private ones, runs the hook' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $cfg = create_test_config($dir, 'reload-hook.yml',
		"---\nReload__Hook:\n  level: new\n  _secret: injected\n  logger:\n    level: debug\n");

	local @Reload::Hook::seen = ();
	my $obj = bless {
		_config_files => [], _config_file => $cfg,
		level => 'old', _secret => 'kept', logger => 'NULL',
	}, 'Reload::Hook';

	is(Object::Configure::_reload_object_config($obj), 1, 'returns 1');
	is($obj->{level}, 'new', 'public key updated');
	is($obj->{_secret}, 'kept', 'private key not overwritten from the file');
	isa_ok($obj->{logger}, 'Log::Abstraction', 'hashref logger rebuilt');
	is(scalar(@Reload::Hook::seen), 1, 'hook called once');
	is($Reload::Hook::seen[0]{level}, 'new', 'hook saw the new values');

	done_testing();
};

# Strategy: replace _build_logger to capture exactly what _reconfigure_logger
# passes: the spec plus both logger options taken from the object.
subtest '_reconfigure_logger() - forwards spec, carp_on_warn and croak_on_error' => sub {
	my @args;
	my $guard = mock_scoped('Object::Configure', '_build_logger', sub { @args = @_; return 'built' });

	my $obj  = bless { carp_on_warn => 1, croak_on_error => 0 }, 'Reconf::Args';
	my $spec = { level => 'debug' };
	my @ret  = Object::Configure::_reconfigure_logger($obj, 'logger', $spec);

	is_deeply(\@args, [ $spec, 1, 0 ], 'arguments forwarded');
	is($obj->{logger}, 'built', 'result stored under the given key');
	is(scalar(@ret), 0, 'returns nothing');

	done_testing();
};

# =============================================================================
# _build_logger()
# =============================================================================

# Strategy: croak_on_error is passed only when defined, so Log::Abstraction's
# own default stays in force otherwise; and keys in a hashref spec beat the
# defaults supplied by the caller.
subtest '_build_logger() - croak_on_error only when defined; spec keys win' => sub {
	my $strict = Object::Configure::_build_logger(undef, 0, 1);
	is($strict->{croak_on_error}, 1, 'defined croak_on_error forwarded');

	my $lax = Object::Configure::_build_logger(undef, 0, undef);
	ok(!$lax->{croak_on_error}, 'undef croak_on_error not forced on');

	my $spec_wins = Object::Configure::_build_logger({ carp_on_warn => 1 }, 0);
	is($spec_wins->{carp_on_warn}, 1, 'hashref spec overrides the default');

	returns_ok($strict, { type => 'object' }, 'returns an object');

	done_testing();
};

# =============================================================================
# _get_inheritance_chain()
# =============================================================================

# Strategy: C3 diamonds are where a hand-rolled DFS goes wrong.  Also check
# that trashing the returned list cannot reach the memo cache.
subtest '_get_inheritance_chain() - C3 diamond order; cache cannot be corrupted' => sub {
	my @expected = qw(UNIVERSAL Diamond::A Diamond::C Diamond::B Diamond::D);
	delete $Object::Configure::_chain_cache{'Diamond::D'};

	my @chain = Object::Configure::_get_inheritance_chain('Diamond::D');
	is_deeply(\@chain, \@expected, 'base-first C3 order with UNIVERSAL first');

	$_ = 'Hijacked' for @chain;
	push @chain, 'Evil::Class';
	is_deeply([ Object::Configure::_get_inheritance_chain('Diamond::D') ], \@expected,
		'caller edits do not leak into the cache');

	done_testing();
};

# =============================================================================
# _find_class_config_file() / _config_candidates() / _file_changed()
# =============================================================================

# Strategy: a directory named like a config file must not be "found", and a
# non-arrayref config_dirs must be ignored rather than dereferenced.
subtest '_find_class_config_file() - NEG: directories skipped; bad config_dirs ignored' => sub {
	my $dir = tempdir(CLEANUP => 1);
	mkdir(File::Spec->catfile($dir, 'dir-trap.yml')) or die "mkdir: $!";
	my $json = create_test_config($dir, 'dir-trap.json', "{}\n");
	my $base = File::Spec->catfile($dir, 'base.yml');

	my $found = Object::Configure::_find_class_config_file('Dir::Trap', $base);
	is($found, $json, 'directory skipped, next extension used');
	returns_ok($found, { type => 'string' }, 'returns a path string');

	# A string config_dirs never reaches this helper: configure(), its only
	# public caller, croaks first, so the helper relies on that and no longer
	# re-checks the type.  Prove the premise rather than the helper.
	throws_ok { Object::Configure::configure('Str::Dirs', { config_file => $base, config_dirs => $dir }) }
		qr/config_dirs must be an array reference/, 'string config_dirs is stopped by configure()';

	done_testing();
};

# Strategy: an unreadable file must be skipped in favour of a readable one.
# Skipped where chmod cannot make a file unreadable (root, some ACLs).
subtest '_find_class_config_file() - NEG: unreadable file is skipped' => sub {
	my $dir  = tempdir(CLEANUP => 1);
	my $yml  = create_test_config($dir, 'no-read.yml', "a: 1\n");
	my $json = create_test_config($dir, 'no-read.json', "{}\n");
	chmod(0, $yml);
	if(-r $yml) {
		chmod(0644, $yml);
		plan skip_all => 'chmod 0 does not make files unreadable here';
	}

	is(Object::Configure::_find_class_config_file('No::Read', File::Spec->catfile($dir, 'base.yml')),
		$json, 'unreadable .yml skipped, .json used');
	chmod(0644, $yml);

	done_testing();
};

# Strategy: whatever the primary extension, no candidate may be probed twice
# and the primary extension must always come first.
subtest '_config_candidates() - every extension: primary first, no duplicates' => sub {
	foreach my $ext ('', '.yml', '.conf', '.yaml', '.json', '.ini') {
		my @names = Object::Configure::_config_candidates('', 'cls', $ext);
		my %seen;
		ok(!grep({ $seen{$_}++ } @names), "ext '$ext': no duplicates");
		is($names[0], "cls$ext", "ext '$ext': primary extension first");
	}

	done_testing();
};

# Strategy: replace the file atomically by rename with identical size and
# mtime - only the inode differs.  That must still count as a change.
subtest '_file_changed() - NEG: atomic replace with same size and mtime is detected' => sub {
	my $dir    = tempdir(CLEANUP => 1);
	my $path   = create_test_config($dir, 'inode.yml', "same\n");
	my $before = File::stat::stat($path);

	my $tmp = create_test_config($dir, 'inode.tmp', "same\n");
	utime($before->atime, $before->mtime, $tmp) or die "utime: $!";
	rename($tmp, $path) or die "rename: $!";
	my $after = File::stat::stat($path);

	SKIP: {
		skip 'filesystem reports no inode numbers', 3 unless $before->ino;
		is($after->size,  $before->size,  'size identical');
		is($after->mtime, $before->mtime, 'mtime identical');
		is(Object::Configure::_file_changed($before, $after), 1, 'inode change alone is detected');
	}
	returns_ok(Object::Configure::_file_changed(undef, undef), { type => 'integer' }, 'returns 0/1');

	done_testing();
};

# =============================================================================
# _deep_merge()
# =============================================================================

# Strategy: type flips in both directions, undef overlays, and a check that
# neither input is altered (the merge is used on caller-owned data).
subtest '_deep_merge() - NEG: type flips and undef; inputs never modified' => sub {
	my $make_base    = sub { { nest => { x => 1 }, s => 'scalar', h => { y => 2 }, keep => 'k' } };
	my $make_overlay = sub { { nest => { z => 3 }, s => { now => 'hash' }, h => 'now scalar', u => undef } };
	my ($base, $overlay) = ($make_base->(), $make_overlay->());

	my $result = Object::Configure::_deep_merge($base, $overlay);

	is_deeply($result, {
		nest => { x => 1, z => 3 }, s => { now => 'hash' }, h => 'now scalar', u => undef, keep => 'k',
	}, 'merged as documented');
	is_deeply($base,    $make_base->(),    'base untouched');
	is_deeply($overlay, $make_overlay->(), 'overlay untouched');
	returns_ok($result, { type => 'hashref' }, 'returns a hashref');

	done_testing();
};

# =============================================================================
# Global-variable hygiene and garbage collection
# =============================================================================

# Strategy: helpers use map/grep/first/any, all of which alias $_, and the
# public routines run evals.  A caller's $_ and $@ must come back untouched.
subtest 'Helpers and public routines leave $_ and $@ untouched' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $cfg = create_test_config($dir, 'local-topic.yml', "---\nLocal__Topic:\n  k: v\n");
	my $st  = File::stat::stat($cfg);
	local %Object::Configure::_object_registry = ();

	my %calls = (
		configure               => sub { Object::Configure::configure('Local::Topic', { config_file => $cfg }) },
		reload_config           => sub { Object::Configure::reload_config() },
		_get_inheritance_chain  => sub { Object::Configure::_get_inheritance_chain('Diamond::D') },
		_find_class_config_file => sub { Object::Configure::_find_class_config_file('Topic::Probe', $cfg, [$dir]) },
		_config_candidates      => sub { Object::Configure::_config_candidates($dir, 'x', '.yml') },
		_file_changed           => sub { Object::Configure::_file_changed($st, $st) },
		_deep_merge             => sub { Object::Configure::_deep_merge({ a => { b => 1 } }, { a => { c => 2 } }) },
	);

	foreach my $name (sort keys %calls) {
		local $_ = $CFG{sentinel};
		local $@ = $CFG{sentinel};
		$calls{$name}->();
		is($_, $CFG{sentinel}, "$name preserves \$_");
		is($@, $CFG{sentinel}, "$name preserves \$\@");
	}

	done_testing();
};

# Strategy: run the main producers of long-lived data and prove none of them
# creates a reference cycle the garbage collector could not reclaim.
subtest 'No memory cycles in results or module state' => sub {
	eval { require Test::Memory::Cycle; 1 } or do {
		plan skip_all => 'Test::Memory::Cycle not installed';
		return;
	};

	my $dir = tempdir(CLEANUP => 1);
	my $cfg = create_test_config($dir, 'inst-spy.yml', "---\nInst__Spy:\n  speed: 1\n");
	local %Object::Configure::_object_registry = ();
	local $Object::Configure::_original_usr1_handler = $CFG{sig_default};
	my @log;

	my $params = Object::Configure::configure('Inst::Spy', { config_file => $cfg, logger => \@log, cb => sub { 1 } });
	Test::Memory::Cycle::memory_cycle_ok($params, 'configure() result');

	my $obj = Object::Configure::instantiate(class => 'Inst::Spy', config_file => $cfg);
	Test::Memory::Cycle::memory_cycle_ok($obj, 'instantiate() result');
	Test::Memory::Cycle::memory_cycle_ok(\%Object::Configure::_object_registry, 'registry (weak refs only)');
	Test::Memory::Cycle::memory_cycle_ok(Object::Configure::_build_logger(\@log, 0), '_build_logger() result');
	Test::Memory::Cycle::memory_cycle_ok(
		Object::Configure::_deep_merge({ a => { b => 1 } }, { a => { c => 2 } }), '_deep_merge() result');

	done_testing();
};

# =============================================================================
# SIGUSR1 daisy chaining (white box)
# =============================================================================

# Named handlers for the chaining tests (Perl resolves unqualified %SIG names
# in main::, so one of them lives there)
my @chain_calls;
sub main::fn_chain_named { push @chain_calls, [ 'named', @_ ]; return 'named-ret' }
sub Fn::Chain::qualified { push @chain_calls, [ 'qualified', @_ ]; return 'qual-ret' }

# Strategy: one call per kind of previous handler.  A coderef (plain or
# blessed) and a defined sub name are called with the signal name and their
# return value passed back; DEFAULT, IGNORE and undef do nothing silently;
# a name with no sub behind it warns; an exception from the previous handler
# propagates unchanged (Object::Configure must not swallow it).
subtest '_chain_usr1_handler() - every kind of previous handler' => sub {
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };

	my @got;
	my $code = sub { @got = @_; return 'code-ret' };
	is(Object::Configure::_chain_usr1_handler($code, $CFG{signal_name}), 'code-ret', 'coderef: return value passed back');
	is_deeply(\@got, [ $CFG{signal_name} ], 'coderef: receives the signal name');

	my $blessed = bless sub { return 'blessed-ret' }, 'Fn::Callable';
	is(Object::Configure::_chain_usr1_handler($blessed, $CFG{signal_name}), 'blessed-ret', 'blessed coderef is called');

	@chain_calls = ();
	is(Object::Configure::_chain_usr1_handler('Fn::Chain::qualified', $CFG{signal_name}), 'qual-ret', 'qualified name is called');
	is(Object::Configure::_chain_usr1_handler('fn_chain_named', $CFG{signal_name}), 'named-ret', 'unqualified name resolves in main::');
	is_deeply(\@chain_calls, [ [ 'qualified', $CFG{signal_name} ], [ 'named', $CFG{signal_name} ] ], 'named handlers got the signal name');

	foreach my $quiet ($CFG{sig_default}, $CFG{sig_ignore}, undef) {
		my @ret = Object::Configure::_chain_usr1_handler($quiet, $CFG{signal_name});
		is(scalar(@ret), 0, 'previous ' . ($quiet // 'undef') . ': nothing called, nothing returned');
	}
	is(scalar(@warnings), 0, 'no warnings so far');

	Object::Configure::_chain_usr1_handler('Fn::Chain::missing', $CFG{signal_name});
	like($warnings[0] // '', prefix_re("$MSG{no_chain}Fn::Chain::missing"), 'undefined name warns');

	throws_ok { Object::Configure::_chain_usr1_handler(sub { die "prev died\n" }, $CFG{signal_name}) }
		qr/\Aprev died\n\z/, 'exception from the previous handler propagates unchanged';

	done_testing();
};

# Strategy: the guard's DESTROY is the teardown.  Three states: our handler
# still live (restore the previous one), another handler on top of ours
# (leave it), and the error variables, which DESTROY must not disturb
# because it runs at END and in global destruction.
subtest 'Object::Configure::_Usr1Chain DESTROY - restores only while ours is live' => sub {
	plan skip_all => 'SIGUSR1 not available on Windows' if $^O eq $CFG{windows};

	my $previous = sub { 'previous' };
	my $ours     = sub { 'ours' };
	my $on_top   = sub { 'on top' };

	{
		local $SIG{USR1} = $ours;
		my $guard = Object::Configure::_Usr1Chain->new($ours, $previous);
		undef $guard;
		is($SIG{USR1}, $previous, 'ours live: previous handler put back');
	}
	{
		local $SIG{USR1} = $on_top;
		my $guard = Object::Configure::_Usr1Chain->new($ours, $previous);
		undef $guard;
		is($SIG{USR1}, $on_top, 'another handler on top: left in place');
	}
	{
		local $SIG{USR1} = $ours;
		my $guard = Object::Configure::_Usr1Chain->new($ours, $CFG{sig_default});
		local $@ = $CFG{sentinel};
		local $! = ENOENT;
		local $? = $CFG{exit_status};
		undef $guard;
		is($SIG{USR1}, $CFG{sig_default}, 'string previous handler put back');
		is_deeply([ $@, $! + 0, $? ], [ $CFG{sentinel}, ENOENT, $CFG{exit_status} ], '$@, $! and $? untouched');
	}

	done_testing();
};

# Strategy: the installed handler must reach the previous handler even when
# its own work fails.  reload_config() is mocked to die; the failure is
# reported with the documented text and the previous handler still runs.
subtest 'register_object() handler - failing reload still chains' => sub {
	plan skip_all => 'SIGUSR1 not available on Windows' if $^O eq $CFG{windows};

	my @received;
	local $SIG{USR1} = sub { @received = @_ };
	local $Object::Configure::_original_usr1_handler;
	local $Object::Configure::_usr1_guard;
	local %Object::Configure::_object_registry = ();
	local %Object::Configure::_config_watchers = ();

	Object::Configure::register_object('Fn::ChainFail', my $obj = bless {}, 'Fn::ChainFail');
	my $installed = $SIG{USR1};
	isa_ok($Object::Configure::_usr1_guard, 'Object::Configure::_Usr1Chain', 'guard created at install');

	my $guard = mock_scoped('Object::Configure::reload_config' => sub { die "reload broke\n" });
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };

	lives_ok { $installed->($CFG{signal_name}) } 'failing reload does not escape the handler';
	like($warnings[0] // '', prefix_re("$MSG{hot_failed}reload broke"), 'failure reported');
	is_deeply(\@received, [ $CFG{signal_name} ], 'previous handler still called');

	done_testing();
};

# =============================================================================
# Hot reload: kept parsers and full re-merge (white box)
# =============================================================================

# Strategy: one case per shape of object.  configure()'s parallel
# _config_files/_config_sections give every file with its own section; files
# without sections (hand-built objects) or with a length mismatch fall back
# to the most specific file and the object's own section; a scalar
# _config_file, then config_file, come next; no file at all gives nothing.
subtest '_reload_sources() - every object shape' => sub {
	my $class = 'Fn__Src';
	my @cases = (
		[ 'parallel lists',   { _config_files => [ 'b.yml', 'c.yml' ], _config_sections => [ 'Fn__Base', 'Fn__Src' ] },
			[ [ 'b.yml', 'Fn__Base' ], [ 'c.yml', 'Fn__Src' ] ] ],
		[ 'no sections',      { _config_files => [ 'b.yml', 'c.yml' ] },                                       [ [ 'c.yml', $class ] ] ],
		[ 'length mismatch',  { _config_files => [ 'b.yml', 'c.yml' ], _config_sections => [ 'Fn__Base' ] },  [ [ 'c.yml', $class ] ] ],
		[ 'scalar file',      { _config_file => 'p.yml', config_file => 'q.yml' },                              [ [ 'p.yml', $class ] ] ],
		[ 'config_file only', { config_file => 'q.yml' },                                                       [ [ 'q.yml', $class ] ] ],
		[ 'nothing',          {},                                                                               [] ],
	);
	plan tests => scalar(@cases);

	foreach my $case (@cases) {
		my ($label, $hash, $expect) = @{$case};
		is_deeply(Object::Configure::_reload_sources(bless({ %{$hash} }, 'Fn::Src'), $class), $expect, $label);
	}
};

# Strategy: count parser construction and reload() calls.  Without a pass
# hash every call builds a new parser and the cache is left alone; with one,
# the first call in a pass builds (or reloads) and later calls in the same
# pass reuse it; a new pass reloads in place on Config::Abstraction >= 0.44,
# and builds afresh when reload() is unavailable.
subtest '_source_settings() - once per pass, reload() or the 0.38 fallback' => sub {
	my $dir  = tempdir(CLEANUP => 1);
	my $file = create_test_config($dir, 'fn-src.yml', "Fn__Src:\n  k: v\n");

	my ($news, $reloads) = (0, 0);
	my $real_new = \&Config::Abstraction::new;
	my $guard = mock_scoped(
		'Config::Abstraction::new'    => sub { $news++; return $real_new->(@_) },
		'Config::Abstraction::reload' => sub { $reloads++; return $_[0] },
	);
	local %Object::Configure::_config_sources = ();
	local $Object::Configure::_config_abstraction_can_reload = 1;

	is(Object::Configure::_source_settings($file, 'Fn__Src')->{k}, 'v', 'no pass: settings read');
	is(Object::Configure::_source_settings($file, 'Fn__Src')->{k}, 'v', 'no pass: read again');
	is_deeply([ $news, $reloads, scalar(keys %Object::Configure::_config_sources) ], [ 2, 0, 0 ],
		'no pass: a new parser each time, cache untouched');

	($news, $reloads) = (0, 0);
	my %pass;
	Object::Configure::_source_settings($file, 'Fn__Src', \%pass) for 1 .. 3;
	is_deeply([ $news, $reloads ], [ 1, 0 ], 'first pass: one parser for three calls');
	is(scalar(keys %Object::Configure::_config_sources), 1, 'parser kept');

	%pass = ();
	Object::Configure::_source_settings($file, 'Fn__Src', \%pass) for 1 .. 3;
	is_deeply([ $news, $reloads ], [ 1, 1 ], 'second pass: kept parser reloaded once');

	local $Object::Configure::_config_abstraction_can_reload = 0;
	%pass = ();
	Object::Configure::_source_settings($file, 'Fn__Src', \%pass) for 1 .. 3;
	is_deeply([ $news, $reloads ], [ 2, 1 ], 'without reload(): one new parser per pass');

	done_testing();
};

# Strategy: reload() rolls back and dies when the file is broken.  That must
# be reported with the documented warning, add nothing to this reload, and
# drop the parser so the next pass parses afresh.
subtest '_refresh_source() - a failing reload() is reported and dropped' => sub {
	my $dir  = tempdir(CLEANUP => 1);
	my $file = create_test_config($dir, 'fn-fail.yml', "Fn__Fail:\n  k: v\n");

	local %Object::Configure::_config_sources = ();
	local $Object::Configure::_config_abstraction_can_reload = 1;
	my %pass;
	Object::Configure::_source_settings($file, 'Fn__Fail', \%pass);

	my $guard = mock_scoped('Config::Abstraction::reload' => sub { die "bad yaml\n" });
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	%pass = ();
	my $settings = Object::Configure::_source_settings($file, 'Fn__Fail', \%pass);

	ok(!defined($settings), 'nothing read from the failed file');
	like($warnings[0] // '', prefix_re("$MSG{cant_load}$file: bad yaml"), 'failure reported');
	is(scalar(keys %Object::Configure::_config_sources), 0, 'parser dropped');

	done_testing();
};

# Strategy: a reload pass prunes parsers that no live object used, so the
# cache cannot outgrow the set of files registered objects depend on.
subtest 'reload_config() - prunes parsers no live object uses' => sub {
	my $dir  = tempdir(CLEANUP => 1);
	my $file = create_test_config($dir, 'fn-prune.yml', "Fn__Prune:\n  k: v\n");

	local %Object::Configure::_object_registry = ();
	local %Object::Configure::_config_sources  = ('/gone.yml' . "\0" . 'Fn__Gone' => bless({}, 'Config::Abstraction'));
	my $obj = bless { _config_files => [ $file ], _config_sections => [ 'Fn__Prune' ] }, 'Fn::Prune';
	Object::Configure::register_object('Fn::Prune', $obj);

	is(Object::Configure::reload_config(), 1, 'object reloaded');
	is_deeply([ keys %Object::Configure::_config_sources ], [ "$file\0Fn__Prune" ], 'only the live parser is kept');

	undef $obj;
	Object::Configure::reload_config();
	is(scalar(keys %Object::Configure::_config_sources), 0, 'object gone: parser pruned');

	done_testing();
};

# =============================================================================
# Performance guarantees (white box)
# =============================================================================

# Strategy: register many short-lived objects with no reload in between.
# Dead weak references must be cleaned up by register_object() itself, so the
# list stays bounded (at most twice the live objects, plus the floor), and no
# live object may ever be dropped: every one must still be reloaded.
subtest 'register_object() - registry stays bounded; live objects kept' => sub {
	local %Object::Configure::_object_registry   = ();
	local %Object::Configure::_registry_prune_at = ();
	local $Object::Configure::_original_usr1_handler = $CFG{sig_default};	# keep $SIG{USR1} alone

	for (1 .. $CFG{short_lived}) {
		Object::Configure::register_object('Perf::Short', bless({}, 'Perf::Short'));
	}
	my $kept = scalar(@{ $Object::Configure::_object_registry{'Perf::Short'} });
	cmp_ok($kept, '<=', 2 * $CFG{prune_floor}, "$CFG{short_lived} dead objects leave at most " . 2 * $CFG{prune_floor} . " entries");
	verbose_diag("entries kept after $CFG{short_lived} short-lived registrations: $kept");

	my $dir  = tempdir(CLEANUP => 1);
	my $file = create_test_config($dir, 'perf-live.yml', "Perf__Live:\n  k: v\n");
	my @live;
	for my $i (1 .. $CFG{live_objects}) {
		push @live, bless { _config_file => $file }, 'Perf::Live';
		Object::Configure::register_object('Perf::Live', $live[-1]);
		Object::Configure::register_object('Perf::Live', bless({}, 'Perf::Live')) for 1 .. $CFG{dead_per_live};
	}
	is(Object::Configure::reload_config(), $CFG{live_objects}, 'every live object survived pruning and was reloaded');

	done_testing();
};

# Strategy: count Config::Abstraction->new calls on the environment-only path.
# A class with one parent has a chain of three (UNIVERSAL, parent, class), and
# the class's own parser doubles as the "is there any environment config"
# test, so exactly three parsers are built; and the merged values must be
# unchanged by the saving (parent, class and caller each contributing).
@Perf::EnvChild::ISA = ('Perf::EnvBase');
subtest 'configure() - environment-only path builds one parser per class' => sub {
	local $ENV{Perf__EnvBase__from_base}   = 'base';
	local $ENV{Perf__EnvBase__shared}      = 'base';
	local $ENV{Perf__EnvChild__from_child} = 'child';
	local $ENV{Perf__EnvChild__shared}     = 'child';

	my $news = 0;
	my $real_new = \&Config::Abstraction::new;
	my $guard = mock_scoped('Config::Abstraction::new' => sub { $news++; return $real_new->(@_) });

	my $result = Object::Configure::configure('Perf::EnvChild', { from_caller => 'caller', logger => 'NULL' });

	is($news, scalar(Object::Configure::_get_inheritance_chain('Perf::EnvChild')), 'one parser per class in the chain');
	is_deeply([ @{$result}{qw(from_base from_child from_caller shared)} ], [ qw(base child caller child) ],
		'ancestor, class and caller values merged with the class winning');

	done_testing();
};

# =============================================================================
# Config file cache (white box)
# =============================================================================

# A minimal get/set cache that returns stored references as-is, like CHI's
# RawMemory driver: the harshest case for sharing bugs.
{
	package Fn::RawCache;	## no critic (ProhibitMultiplePackages)
	sub new { return bless { data => {}, gets => 0, sets => 0 }, shift }
	sub get { my ($self, $k) = @_; $self->{gets}++; return $self->{data}{$k} }
	sub set { my ($self, $k, $v) = @_; $self->{sets}++; $self->{data}{$k} = $v; return $v }
}

# Strategy: a signature is "absent" for a missing file and changes when the
# file's contents (size or modification time) change.
subtest '_file_signature() - absent, present, changed' => sub {
	my $dir  = tempdir(CLEANUP => 1);
	my $path = File::Spec->catfile($dir, 'sig.yml');

	is(Object::Configure::_file_signature($path), 'absent', 'missing file');
	is(Object::Configure::_file_signature(undef), 'absent', 'undef path');

	create_test_config($dir, 'sig.yml', "a: 1\n");
	my $before = Object::Configure::_file_signature($path);
	like($before, qr/\A[^:]*:[^:]*:\d+:[\d.]+\z/, 'DEV:INODE:SIZE:MTIME');
	create_test_config($dir, 'sig.yml', "a: 22\n");
	isnt(Object::Configure::_file_signature($path), $before, 'edit changes the signature');

	done_testing();
};

# Strategy: one input at a time.  Each input the key must cover changes it;
# inputs it must ignore (another class's variables, unrelated arguments)
# leave it alone.  The file's own edit is covered above via the signature.
subtest '_cache_key() - covers every input, ignores the rest' => sub {
	my $dir     = tempdir(CLEANUP => 1);
	my $file    = create_test_config($dir, 'key.yml', "Fn__Key:\n  a: 1\n");
	my $section = 'Fn__Key';
	my $key     = sub { Object::Configure::_cache_key($file, $section) };

	local @ARGV = ('--verbose');
	local %ENV  = %ENV;
	delete @ENV{ grep { /\AFn__Key__/i } keys %ENV };
	my $base = $key->();
	like($base, qr/\A[0-9a-f]{40}\z/, 'a SHA-1 hex digest');
	is($key->(), $base, 'stable while nothing changes');

	my @covered = (
		[ 'class environment variable', sub { $ENV{Fn__Key__a} = 2 } ],
		# Windows reports %ENV names in upper case; Config::Abstraction
		# matches them case-insensitively, so the key must as well
		[ 'class environment variable, other case', sub { $ENV{FN__KEY__B} = 2 } ],
		[ 'environment name',           sub { $ENV{PLACK_ENV} = 'staging' } ],
		[ 'prefixed @ARGV argument',    sub { push @ARGV, '--Fn__Key__a=3' } ],
		[ 'section',                    sub { $section = 'Fn__Other' } ],
		[ 'file edited',                sub { create_test_config($dir, 'key.yml', "Fn__Key:\n  a: 100\n") } ],
	);
	foreach my $case (@covered) {
		my ($label, $change) = @{$case};
		local $ENV{PLACK_ENV} = $ENV{PLACK_ENV};
		local @ARGV = @ARGV;
		my $saved_section = $section;
		my $before = $key->();
		$change->();
		isnt($key->(), $before, "changes with: $label");
		$section = $saved_section;
	}

	my $now = $key->();
	{
		local $ENV{Fn__Unrelated__a} = 1;
		local @ARGV = (@ARGV, '--other=1', '--Fn__Unrelated__a=1');
		is($key->(), $now, "unchanged by another class's variables and unrelated arguments");
	}

	done_testing();
};

# Strategy: store then fetch, then break the entry one way at a time.  A
# valid entry comes back as a copy (changing it cannot reach the cache); a
# malformed entry, an entry of another format, or one whose recorded extra
# file has changed is a miss; a cache that dies is a reported miss.
subtest '_cache_fetch() / _cache_store() - validity, copies, failures' => sub {
	my $dir   = tempdir(CLEANUP => 1);
	my $extra = create_test_config($dir, 'extra.yml', "x: 1\n");
	my $cache = Fn::RawCache->new();
	my $fake  = bless { found => [ $extra ] }, 'Fn::FoundParser';
	no warnings 'once';
	local *Fn::FoundParser::found = sub { return $_[0]{found} };

	Object::Configure::_cache_store($cache, 'k1', $fake, { nested => { a => 1 } });
	my $got = Object::Configure::_cache_fetch($cache, 'k1');
	is_deeply($got, { nested => { a => 1 } }, 'valid entry returned');
	$got->{nested}{a} = 'changed by an object';
	is(Object::Configure::_cache_fetch($cache, 'k1')->{nested}{a}, 1, 'returned settings are a copy');

	ok(!defined(Object::Configure::_cache_fetch($cache, 'missing')), 'miss');
	foreach my $bad ('a string', [], { format => 99, settings => {}, files => [] }, { format => 1, settings => 'x', files => [] }) {
		$cache->{data}{bad} = $bad;
		ok(!defined(Object::Configure::_cache_fetch($cache, 'bad')), 'malformed or foreign entry is a miss');
	}

	create_test_config($dir, 'extra.yml', "x: 2222\n");
	ok(!defined(Object::Configure::_cache_fetch($cache, 'k1')), 'extra file changed: miss');

	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	my $broken = bless {}, 'Fn::BrokenCache';
	local *Fn::BrokenCache::get = sub { die "cache down\n" };
	local *Fn::BrokenCache::set = sub { die "cache full\n" };
	ok(!defined(Object::Configure::_cache_fetch($broken, 'k')), 'dying get() is a miss');
	Object::Configure::_cache_store($broken, 'k', $fake, {});
	like($warnings[0] // '', prefix_re("$MSG{cache_get}cache down"), 'get failure reported');
	like($warnings[1] // '', prefix_re("$MSG{cache_set}cache full"), 'set failure reported');

	done_testing();
};

done_testing();
