#!/usr/bin/env perl

use strict;
use warnings;
use Test::Most;
use Test::Needs;
use Test::Mockingbird 0.10;
use File::Temp qw(tempdir tempfile);
use File::Spec;
use POSIX qw(EACCES ENOENT);
use Scalar::Util qw(blessed isweak);
use Errno qw(EACCES ENOENT);
use File::stat ();
use Readonly;
use Test::Mockingbird::TimeTravel qw(now freeze_time advance_time);

use Test::Returns;

Readonly my $VERY_DEEP_RECURSION => 50;   # nested hash depth for stack-pressure test
Readonly my $LARGE_PARAM_COUNT   => 500;  # number of params for DoS resilience test
Readonly my $LARGE_KEY_COUNT     => 500;  # keys in the large (but allowed) config file
Readonly my $MAX_CONFIG_SIZE     => 16 * 1024;	# mirrors $MAX_CONFIG_FILE_SIZE in the module

# Robustness-suite tunables (see the "Robustness suite" block near the end)
Readonly my $SENTINEL        => 'caller_value_kept';	# proves caller keys survive
Readonly my $DEV_NULL        => '/dev/null';
Readonly my $DEV_URANDOM     => '/dev/urandom';
Readonly my $DEVICE_TIMEOUT  => 5;		# seconds before a device read counts as a hang
Readonly my $REGEX_TIMEOUT   => 1;		# sub-second budget, rounded up for alarm()
Readonly my $REGEX_REPEAT    => 20_000;	# repetitions in near-miss regex inputs
Readonly my $FAST_FAIL_LIMIT => 3;		# real seconds; must be < the module's 5 s KILL_TIMEOUT
Readonly my $EPOCH_BASE      => 1_700_000_000;	# arbitrary frozen epoch for time travel
Readonly my $TIME_STEP       => 3;		# simulated seconds per time() call
Readonly my $CHILD_LIFETIME  => 60;		# watcher stub sleeps this long unless killed
Readonly my $LOW_FD_LIMIT    => 3;		# soft RLIMIT_NOFILE: only stdin/out/err fit
Readonly my $HUGE_ELEMENTS   => 1_000_000;	# EXTENDED_TESTING array size
Readonly my $HUGE_BYTES      => 100 * 1024 * 1024;	# EXTENDED_TESTING string size (100MB)

# Stable, documented message prefixes (POD "Error messages" sections)
Readonly my %MSG => (
	invalid_class => 'Object::Configure: configure: invalid class name (must be a valid Perl package name): ',
	params_hash   => 'Object::Configure: configure: params must be a hash reference',
	dirs_array    => 'Object::Configure: configure: config_dirs must be an array reference',
	traversal     => ': config_file contains path traversal sequences: ',
	no_settings   => 'no settings could be read (is a parser for this format installed?)',
	reload_failed => 'Failed to reload config for object: ',
	callback_code => 'Object::Configure::enable_hot_reload: callback must be a code reference',
	cb_failed     => 'Object::Configure: hot reload callback failed: ',
	too_large     => 'config file is too large (',
	no_chain      => 'Object::Configure: Cannot chain to non-code USR1 handler: main::no_such_handler',
);

# Load the module under test
BEGIN { use_ok('Object::Configure') }

# Helper: create temp config file
sub create_test_config {
	my ($dir, $filename, $content) = @_;
	my $path = File::Spec->catfile($dir, $filename);
	open my $fh, '>', $path or die "Cannot write $path: $!";
	binmode($fh);	# no \r\n on Windows, so sizes are exact (see the size-limit tests)
	print $fh $content;
	close $fh;
	return $path;
}

subtest 'Edge case: Empty class name' => sub {
	plan tests => 1;

	throws_ok {
		Object::Configure::configure('', {});
	} qr/configure: what class do you want to configure/,
		'Empty string class name throws';
};

subtest 'Edge case: Class name with special characters' => sub {
	plan tests => 2;

	# Class with numbers
	my $result1 = Object::Configure::configure('Test::Class123', {});
	ok(defined($result1), 'Class with numbers works');

	# Class with underscores
	my $result2 = Object::Configure::configure('Test_Class_Name', {});
	ok(defined($result2), 'Class with underscores works');
};

subtest 'Edge case: Very long class name' => sub {
	plan tests => 1;

	my $long_class = 'A' x 255;  # 255 character class name
	my $result = Object::Configure::configure($long_class, {});

	ok(defined($result), 'Very long class name works');
};

subtest 'Edge case: Empty params hashref' => sub {
	plan tests => 2;

	my $result = Object::Configure::configure('Test::Class', {});

	ok(defined($result), 'Empty params works');
	ok(blessed($result->{logger}), 'Logger still created');
};

subtest 'Edge case: Deeply nested blessed objects' => sub {
	plan tests => 3;

	my $obj1 = bless { data => 'level1' }, 'Level1';
	my $obj2 = bless { nested => $obj1, data => 'level2' }, 'Level2';
	my $obj3 = bless { nested => $obj2, data => 'level3' }, 'Level3';

	my $result = Object::Configure::configure('Test::Class', {
		deep_obj => $obj3
	});

	ok(blessed($result->{deep_obj}), 'Top level object preserved');
	ok(blessed($result->{deep_obj}{nested}), 'Second level object preserved');
	ok(blessed($result->{deep_obj}{nested}{nested}), 'Third level object preserved');
};

subtest 'Edge case: Circular reference in blessed object' => sub {
	plan tests => 2;

	my $obj = bless { data => 'test' }, 'Circular';
	$obj->{self} = $obj;  # Circular reference

	my $result = Object::Configure::configure('Test::Class', {
		circular => $obj
	});

	ok(blessed($result->{circular}), 'Circular object preserved');
	is($result->{circular}{self}, $result->{circular}, 'Circular reference intact');
};

subtest 'Edge case: Coderef that dies' => sub {
	plan tests => 2;

	my $die_sub = sub { die "I die!" };

	my $result = Object::Configure::configure('Test::Class', {
		on_error => $die_sub
	});

	is(ref($result->{on_error}), 'CODE', 'Dying coderef preserved');

	throws_ok {
		$result->{on_error}->();
	} qr/I die!/, 'Coderef still dies when called';
};

subtest 'Edge case: Multiple coderefs referencing same closure variable' => sub {
	plan tests => 3;

	my $shared = 0;
	my $increment = sub { $shared++ };
	my $get_value = sub { $shared };

	my $result = Object::Configure::configure('Test::Class', {
		inc => $increment,
		get => $get_value
	});

	is($result->{get}->(), 0, 'Initial value is 0');
	$result->{inc}->();
	$result->{inc}->();
	is($result->{get}->(), 2, 'Shared closure variable updated');
	is($shared, 2, 'Original variable also updated');
};

subtest 'Edge case: Config file with malformed YAML' => sub {
	plan tests => 1;

	my $temp_dir = tempdir(CLEANUP => 1);
	create_test_config($temp_dir, 'malformed.yml', "This is not valid YAML: { [ }");

	# Config::Abstraction should handle this gracefully
	lives_ok {
		Object::Configure::configure('Test::Malformed', {
			config_file => 'malformed.yml',
			config_dirs => [$temp_dir]
		});
	} 'Malformed YAML does not crash (may warn)';
};

subtest 'Edge case: Config file with empty content' => sub {
	plan tests => 2;

	my $temp_dir = tempdir(CLEANUP => 1);
	create_test_config($temp_dir, 'empty.yml', '');

	my $result = Object::Configure::configure('Test::Empty', {
		config_file => 'empty.yml',
		config_dirs => [$temp_dir],
		timeout => 30
	});

	ok(defined($result), 'Empty config file handled');
	is($result->{timeout}, 30, 'Default params preserved');
};

subtest 'Edge case: Config file with only comments' => sub {
	plan tests => 2;

	my $temp_dir = tempdir(CLEANUP => 1);
	create_test_config($temp_dir, 'comments.yml', <<'EOF');
# This is a comment
# Another comment
---
# More comments
EOF

	my $result = Object::Configure::configure('Test::Comments', {
		config_file => 'comments.yml',
		config_dirs => [$temp_dir],
		value => 'default'
	});

	ok(defined($result), 'Comment-only config handled');
	is($result->{value}, 'default', 'Defaults preserved');
};

subtest 'Edge case: Config with unicode characters' => sub {
	plan tests => 2;

	my $temp_dir = tempdir(CLEANUP => 1);
	create_test_config($temp_dir, 'unicode.yml', <<'EOF');
---
Test__Unicode:
  name: "Tëst Üñíçødé"
  emoji: "🎉🔥"
  chinese: "测试"
EOF

	my $result = Object::Configure::configure('Test::Unicode', {
		config_file => 'unicode.yml',
		config_dirs => [$temp_dir]
	});

	like($result->{name}, qr/T.st/, 'Unicode name loaded');
	ok(defined($result->{emoji}), 'Emoji loaded');
};

subtest 'Edge case: Very large config file' => sub {
	plan tests => 3;

	my $temp_dir = tempdir(CLEANUP => 1);

	# Generate a large config (500 keys, about 10K) that is still under the
	# 16K config-file size limit; files over the limit are tested further down
	my $large_config = "---\nTest__Large:\n";
	for my $i (1..$LARGE_KEY_COUNT) {
		$large_config .= "  key_$i: value_$i\n";
	}
	create_test_config($temp_dir, 'large.yml', $large_config);

	my $result = Object::Configure::configure('Test::Large', {
		config_file => 'large.yml',
		config_dirs => [$temp_dir]
	});

	ok(defined($result), 'Large config loaded');
	is($result->{key_1}, 'value_1', 'First key loaded');
	is($result->{"key_$LARGE_KEY_COUNT"}, "value_$LARGE_KEY_COUNT", 'Last key loaded');
};

subtest 'Edge case: Config with very long string values' => sub {
	plan tests => 2;

	my $temp_dir = tempdir(CLEANUP => 1);
	my $long_string = 'A' x 10000;

	my $config = "---\nTest__Long__String:\n  long_value: \"$long_string\"\n";
	create_test_config($temp_dir, 'longstring.yml', $config);

	my $result = Object::Configure::configure('Test::Long::String', {
		config_file => 'longstring.yml',
		config_dirs => [$temp_dir]
	});

	ok(defined($result->{long_value}), 'Long string loaded');
	is(length($result->{long_value}), 10000, 'String length correct');
};

subtest 'Edge case: Config with deeply nested structures' => sub {
	plan tests => 3;

	my $temp_dir = tempdir(CLEANUP => 1);
	create_test_config($temp_dir, 'nested.yml', <<'EOF');
---
Test__Nested:
  level1:
    level2:
      level3:
        level4:
          level5:
            deep_value: "found_me"
EOF

	my $result = Object::Configure::configure('Test::Nested', {
		config_file => 'nested.yml',
		config_dirs => [$temp_dir]
	});

	ok(defined($result->{level1}), 'Level 1 exists');
	ok(ref($result->{level1}) eq 'HASH', 'Level 1 is hash');
	is($result->{level1}{level2}{level3}{level4}{level5}{deep_value}, 'found_me', 'Deep value accessible');
};

subtest 'Edge case: Multiple config_dirs with same filename' => sub {
	plan tests => 2;

	my $temp_dir1 = tempdir(CLEANUP => 1);
	my $temp_dir2 = tempdir(CLEANUP => 1);

	# Create same filename in both dirs with different content
	create_test_config($temp_dir1, 'multi.yml', <<'EOF');
---
Test__Multi__Dir__Unique__No__Conflict:
  source: "dir1"
  value: 100
EOF

	create_test_config($temp_dir2, 'multi.yml', <<'EOF');
---
Test__Multi__Dir__Unique__No__Conflict:
  source: "dir2"
  value: 200
EOF

	# First dir should take precedence
	my $multi_result = Object::Configure::configure('Test::Multi::Dir::Unique::No::Conflict', {
		config_file => 'multi.yml',
		config_dirs => [$temp_dir1, $temp_dir2]
	});

	ok(defined($multi_result->{source}), 'Config loaded');
	is($multi_result->{source}, 'dir1', 'First dir takes precedence');
};

subtest 'Edge case: Config file path with special characters' => sub {
	plan tests => 1;

	my $temp_dir = tempdir(CLEANUP => 1);

	# Create file with spaces and special chars in name
	my $special_file = 'test-file_with spaces.yml';
	create_test_config($temp_dir, $special_file, <<'EOF');
---
Test__Special__Path:
  value: "loaded"
EOF

	my $result = Object::Configure::configure('Test::Special::Path', {
		config_file => $special_file,
		config_dirs => [$temp_dir]
	});

	is($result->{value}, 'loaded', 'Special characters in filename handled');
};

subtest 'Boundary: Zero values in config' => sub {
	plan tests => 4;

	my $temp_dir = tempdir(CLEANUP => 1);
	create_test_config($temp_dir, 'zeros.yml', <<'EOF');
---
Test__Zeros:
  zero_int: 0
  zero_string: "0"
  zero_float: 0.0
  empty_string: ""
EOF

	my $result = Object::Configure::configure('Test::Zeros', {
		config_file => 'zeros.yml',
		config_dirs => [$temp_dir]
	});

	is($result->{zero_int}, 0, 'Zero integer preserved');
	is($result->{zero_string}, '0', 'Zero string preserved');
	ok($result->{zero_float} == 0, 'Zero float preserved (numeric comparison)');
	is($result->{empty_string}, '', 'Empty string preserved');
};

subtest 'Boundary: Negative values in config' => sub {
	plan tests => 2;

	my $temp_dir = tempdir(CLEANUP => 1);
	create_test_config($temp_dir, 'negative.yml', <<'EOF');
---
Test__Negative:
  negative_int: -42
  negative_float: -3.14
EOF

	my $result = Object::Configure::configure('Test::Negative', {
		config_file => 'negative.yml',
		config_dirs => [$temp_dir]
	});

	is($result->{negative_int}, -42, 'Negative integer preserved');
	is($result->{negative_float}, -3.14, 'Negative float preserved');
};

subtest 'Boundary: Very large numbers' => sub {
	plan tests => 2;

	my $temp_dir = tempdir(CLEANUP => 1);
	create_test_config($temp_dir, 'bignums.yml', <<'EOF');
---
Test__Big__Numbers:
  big_int: 9223372036854775807
  big_float: 1.7976931348623157e+308
EOF

	my $result = Object::Configure::configure('Test::Big::Numbers', {
		config_file => 'bignums.yml',
		config_dirs => [$temp_dir]
	});

	ok($result->{big_int} > 0, 'Large integer loaded');
	ok($result->{big_float} > 0, 'Large float loaded');
};

subtest 'Pathological: Param key starting with underscore' => sub {
	plan tests => 2;

	my $temp_dir = tempdir(CLEANUP => 1);

	# Create a minimal config
	create_test_config($temp_dir, 'internal.yml', <<'EOF');
---
Test__Internal__Keys__Unique:
  from_config: "yes"
EOF

	my $internal_result = Object::Configure::configure('Test::Internal::Keys::Unique', {
		_private => 'user_value',
		public => 'value',
		config_file => 'internal.yml',
		config_dirs => [$temp_dir]
	});

	ok(defined($internal_result->{_private}), 'Underscore param preserved');
	is($internal_result->{_private}, 'user_value', 'Underscore param value correct');
};

subtest 'Pathological: Param key "logger" with non-standard value' => sub {
	plan tests => 2;

	my $result = Object::Configure::configure('Test::Class', {
		logger => 42  # Number, not logger-like
	});

	ok(blessed($result->{logger}), 'Logger still created from number');
	isa_ok($result->{logger}, 'Log::Abstraction');
};

subtest 'Pathological: registering same object multiple times' => sub {
	plan tests => 2;

	my $obj = bless { value => 'test' }, 'Test::Duplicate';

	lives_ok {
		Object::Configure::register_object('Test::Duplicate', $obj);
		Object::Configure::register_object('Test::Duplicate', $obj);
		Object::Configure::register_object('Test::Duplicate', $obj);
	} 'Registering same object multiple times does not crash';

	my $registry = $Object::Configure::_object_registry{'Test::Duplicate'};
	ok(scalar(@$registry) >= 3, 'Object registered multiple times');

	# Cleanup
	delete $Object::Configure::_object_registry{'Test::Duplicate'};
};

subtest 'Pathological: reload_config with dead object references' => sub {
	plan tests => 1;

	# Create object and register it
	{
		my $obj = bless { _config_file => '/tmp/test.yml' }, 'Test::Dead';
		Object::Configure::register_object('Test::Dead', $obj);
		# $obj goes out of scope and gets garbage collected
	}

	# Try to reload - should handle dead references gracefully
	lives_ok {
		Object::Configure::reload_config();
	} 'reload_config handles dead object references';

	# Cleanup
	delete $Object::Configure::_object_registry{'Test::Dead'};
};

subtest 'Pathological: instantiate with class that croaks in new()' => sub {
	plan tests => 1;

	{
		package Test::Broken::New;
		sub new { die "I refuse to be created!" }
	}

	throws_ok {
		Object::Configure::instantiate(
			class => 'Test::Broken::New',
			timeout => 30
		);
	} qr/I refuse to be created!/, 'Broken constructor propagates error';
};

subtest 'Pathological: Config with array values' => sub {
	plan tests => 3;

	my $temp_dir = tempdir(CLEANUP => 1);
	create_test_config($temp_dir, 'arrays.yml', <<'EOF');
---
Test__Arrays:
  list:
    - item1
    - item2
    - item3
  nested:
    - [a, b, c]
    - [d, e, f]
EOF

	my $result = Object::Configure::configure('Test::Arrays', {
		config_file => 'arrays.yml',
		config_dirs => [$temp_dir]
	});

	ok(ref($result->{list}) eq 'ARRAY', 'Array value loaded');
	is(scalar(@{$result->{list}}), 3, 'Array has correct length');
	is($result->{list}[0], 'item1', 'Array element accessible');
};

subtest 'Edge case: Class in deep inheritance hierarchy' => sub {
	plan tests => 2;

	{
		package Edge::Level1;
		sub new { bless {}, shift }
	}
	{
		package Edge::Level2;
		use base 'Edge::Level1';
	}
	{
		package Edge::Level3;
		use base 'Edge::Level2';
	}
	{
		package Edge::Level4;
		use base 'Edge::Level3';
	}
	{
		package Edge::Level5;
		use base 'Edge::Level4';
	}

	my $result = Object::Configure::configure('Edge::Level5', {
		timeout => 30
	});

	ok(defined($result), 'Deep inheritance works');
	is($result->{timeout}, 30, 'Params preserved through deep inheritance');
};

# =============================================================================
# Param-type boundary: undef second arg defaults to empty hashref
# The configure() signature is: configure($class, $params_ref).
# $params_ref // {} means undef silently becomes {}, which is intentional.
# =============================================================================
subtest 'Boundary: undef params defaults to empty hashref (no crash)' => sub {
	plan tests => 2;

	my $result;
	lives_ok { $result = Object::Configure::configure('Test::UndefParams', undef) }
		'configure() with undef params does not die';
	ok(ref($result) eq 'HASH', 'Returns a hashref when params=undef');
};

# =============================================================================
# Param-type boundary: non-hashref second arg should die with a Perl type error.
# configure() checks the params type up front and croaks with a clear message
# rather than leaving strict-mode deref to fail with "Not a HASH reference".
# =============================================================================
subtest 'Boundary: non-hashref params (arrayref) dies' => sub {
	plan tests => 1;

	throws_ok {
		Object::Configure::configure('Test::ArrayParams', []);
	} qr/params must be a hash reference/,
		'Arrayref params croaks with a clear message';
};

# =============================================================================
# Global variable integrity: $@ must not be clobbered by configure().
# Object::Configure uses "local $@" internally to prevent eval blocks in
# Config::Abstraction / Return::Set from clobbering the caller's $@.
# =============================================================================
subtest 'Global integrity: configure() preserves caller $@' => sub {
	plan tests => 1;

	$@ = 'caller_error_sentinel';
	Object::Configure::configure('Test::AtPreserve', {});
	is($@, 'caller_error_sentinel', 'configure() does not clobber caller $@');
};

# =============================================================================
# Global variable integrity: $_ must not be mutated by configure().
# The module iterates over hash keys internally; if it ever uses $_ without
# localization, this test will catch the regression.
# =============================================================================
subtest 'Global integrity: configure() preserves caller $_' => sub {
	plan tests => 1;

	local $_ = 'underscore_sentinel';
	Object::Configure::configure('Test::UnderscorePreserve', {});
	is($_, 'underscore_sentinel', 'configure() does not clobber caller $_');
};

# =============================================================================
# Timer integrity: configure() must not call alarm() or reset a running alarm.
# A caller that relies on an alarm-based timeout would be silently broken if
# configure() resets the countdown.
# =============================================================================
subtest 'Timer integrity: configure() does not interfere with alarm()' => sub {
	plan tests => 1;

	SKIP: {
		skip 'alarm() not available on Windows', 1 if $^O eq 'MSWin32';

		alarm(120);
		Object::Configure::configure('Test::AlarmPreserve', {});
		my $remaining = alarm(0);
		ok($remaining > 0, 'A running alarm() is still ticking after configure()');
	}
};

# =============================================================================
# Return-type contract: configure() must always return a hashref, even in list
# context.  Return::Set::set_return enforces the type contract.
# =============================================================================
subtest 'Return type: configure() always returns a hashref' => sub {
	plan tests => 2;

	my $result = Object::Configure::configure('Test::ReturnType', { k => 'v' });

	returns_ok($result, { type => 'hashref' }, 'configure() satisfies hashref schema');
	ok(exists $result->{k}, 'Caller params preserved in returned hashref');
};

# =============================================================================
# Return-type contract: reload_config() must always return a non-negative integer.
# =============================================================================
subtest 'Return type: reload_config() returns a non-negative integer' => sub {
	plan tests => 2;

	my $count = Object::Configure::reload_config();

	returns_ok($count, { type => 'integer' }, 'reload_config() satisfies integer schema');
	ok($count >= 0, 'reload_config() with empty/already-pruned registry returns >= 0');
};

# =============================================================================
# Security: null byte in class name must be rejected.
# Null bytes in env_prefix would corrupt Config::Abstraction's env-variable
# lookup (env key = "Foo\x00Bar__key").  The class-name regex blocks this.
# =============================================================================
subtest 'Security: null byte in class name is rejected' => sub {
	plan tests => 1;

	throws_ok {
		Object::Configure::configure("Foo\x00Bar", {});
	} qr/configure: invalid class name/,
		'Null-byte class name is rejected before env_prefix is built';
};

# =============================================================================
# Security: CRLF injection in class name must be rejected.
# A class name containing \r\n would split carp() output lines and could
# inject fake log entries (log-forging / CWE-117).
# =============================================================================
subtest 'Security: CRLF injection in class name is rejected' => sub {
	plan tests => 2;

	throws_ok {
		Object::Configure::configure("Foo\rBar", {});
	} qr/configure: invalid class name/, 'CR in class name rejected';

	throws_ok {
		Object::Configure::configure("Foo\nBar", {});
	} qr/configure: invalid class name/, 'LF in class name rejected';
};

# =============================================================================
# Security: space / shell metacharacters in class name must be rejected.
# A class name like "Foo ; rm -rf /" would propagate into carp messages and
# env_prefix lookups.  The regex guard blocks all non-identifier characters.
# =============================================================================
subtest 'Security: shell metacharacters in class name rejected' => sub {
	plan tests => 4;

	for my $bad_class ('Foo Bar', 'Foo;Bar', 'Foo|Bar', 'Foo$Bar') {
		throws_ok {
			Object::Configure::configure($bad_class, {});
		} qr/configure: invalid class name/,
			"'$bad_class' is rejected as an invalid class name";
	}
};

# =============================================================================
# Boundary: falsy-but-defined config_file values must be treated as "no file".
# configure() has: if($config_file) {...}  Both 0 and "" are falsy, so they
# follow the no-file path and should not trigger the -r check or traversal guard.
# =============================================================================
subtest 'Boundary: falsy config_file values are ignored gracefully' => sub {
	plan tests => 2;

	lives_ok {
		Object::Configure::configure('Test::FalsyFile0', { config_file => 0 });
	} 'config_file => 0 does not crash';

	lives_ok {
		Object::Configure::configure('Test::FalsyFileStr', { config_file => '' });
	} 'config_file => "" does not crash';
};

# =============================================================================
# Filesystem hostility: config_file pointing to a directory.
# A directory is readable (-r returns true) but is not a plain file.
# configure() should not crash; Config::Abstraction will return false/undef
# and the code carps and continues.
# =============================================================================
subtest 'Filesystem: config_file that is a directory (not a plain file)' => sub {
	plan tests => 2;

	my $temp_dir = tempdir(CLEANUP => 1);

	my $result;
	lives_ok {
		$result = Object::Configure::configure('Test::DirAsFile', {
			config_file => $temp_dir,	# directory, not a file
		});
	} 'Passing a directory as config_file does not crash';

	ok(ref($result) eq 'HASH', 'Returns a hashref even with a directory config_file');
};

# =============================================================================
# Filesystem hostility: dangling symlink as config_file.
# A symlink whose target was deleted fails -r (Perl returns false/undef for
# unreadable paths).  Without config_dirs, configure() croaks with the OS error.
# =============================================================================
subtest 'Filesystem: dangling symlink as config_file' => sub {
	plan tests => 1;

	SKIP: {
		skip 'symlink() not available on this platform', 1
			unless eval { symlink('', ''); 1 };

		my $temp_dir  = tempdir(CLEANUP => 1);
		my $target    = File::Spec->catfile($temp_dir, 'ghost.yml');
		my $link_path = File::Spec->catfile($temp_dir, 'dangling.yml');

		# Create then immediately delete the target so the link dangles.
		open(my $fh, '>', $target) or skip "Cannot create symlink target: $!", 1;
		close $fh;
		symlink($target, $link_path) or skip "Cannot create symlink: $!", 1;
		unlink $target;

		# Without config_dirs the -r check fails and configure() croaks with OS error.
		throws_ok {
			Object::Configure::configure('Test::DanglingLink', {
				config_file => $link_path,
			});
		} qr/.+/, 'Dangling symlink config_file triggers OS error croak';
	}
};

# =============================================================================
# Filesystem hostility: unreadable config file (no config_dirs supplied).
# configure() checks -r and, if it fails and no config_dirs is given, croaks
# with the OS error string (EACCES, locale-independent via $!).
#
# "$> == 0" is not a reliable test for whether chmod 0000 makes a file
# unreadable (Cygwin Administrators, CAP_DAC_OVERRIDE, fakeroot, mounts
# that ignore modes), so Test::Permissions probes it.  It is optional:
# without it this subtest is skipped.
# =============================================================================
subtest 'Filesystem: unreadable config file without config_dirs croaks' => sub {
	test_needs 'Test::Permissions';
	plan tests => 1;

	my $dir = tempdir(CLEANUP => 1);

	SKIP: {
		skip Test::Permissions::why_not('read', $dir), 1
			unless Test::Permissions::can_revoke_read($dir);

		my $path = create_test_config($dir, 'unreadable.yml', "---\n");

		# Derive the expected OS error string from Perl's own $! layer (locale-safe).
		local $! = EACCES;
		my $expected_msg = "$!";

		# with_revoked restores the mode even if the block dies
		Test::Permissions::with_revoked(read => $path, sub {
			throws_ok {
				Object::Configure::configure('Test::Unreadable', {
					config_file => $path,
				});
			} qr/\Q$expected_msg\E/,
				'Unreadable config file without config_dirs croaks with OS error';
		});
	}
};

# =============================================================================
# _deep_merge boundary: both args undef — should return undef (not crash).
# The function is documented to handle non-hash args gracefully by returning
# the overlay value unchanged.
# =============================================================================
subtest 'Boundary: _deep_merge(undef, undef) returns undef without crashing' => sub {
	plan tests => 2;

	my $result;
	lives_ok {
		$result = Object::Configure::_deep_merge(undef, undef);
	} '_deep_merge(undef, undef) does not crash';

	ok(!defined($result), '_deep_merge(undef, undef) returns undef');
};

# =============================================================================
# _deep_merge boundary: base = undef, overlay = hashref → returns overlay.
# The "overlay wins" rule must hold even when base is undef (not a hash).
# =============================================================================
subtest 'Boundary: _deep_merge(undef, hashref) returns the overlay' => sub {
	plan tests => 2;

	my $overlay = { a => 1, b => 2 };
	my $result  = Object::Configure::_deep_merge(undef, $overlay);

	is($result, $overlay, '_deep_merge(undef, hashref) returns the overlay reference');
	is($result->{a}, 1,   'Overlay key "a" accessible in result');
};

# =============================================================================
# _deep_merge boundary: overlay is a scalar (not a hash) → overlay replaces base.
# This exercises the early-return guard: "return $overlay unless ref($overlay) eq HASH".
# =============================================================================
subtest 'Boundary: _deep_merge(hashref, scalar) returns the scalar overlay' => sub {
	plan tests => 1;

	my $result = Object::Configure::_deep_merge({ a => 1 }, 'scalar_wins');
	is($result, 'scalar_wins', 'Scalar overlay replaces a base hashref entirely');
};

# =============================================================================
# _deep_merge boundary: overlay is an arrayref → wholesale replacement, no recursion.
# _deep_merge is documented NOT to merge arrays; overlay array replaces base.
# =============================================================================
subtest 'Boundary: _deep_merge(hashref, arrayref) returns the arrayref overlay' => sub {
	plan tests => 2;

	my $overlay = [1, 2, 3];
	my $result  = Object::Configure::_deep_merge({ a => 1 }, $overlay);

	is($result, $overlay, 'Arrayref overlay replaces base hashref');
	is(ref($result), 'ARRAY', 'Result is the arrayref, not a hash');
};

# =============================================================================
# _deep_merge stack pressure: very deeply nested hash merge must not overflow.
# This is a smoke test to confirm the recursion depth is manageable; it is NOT
# a circular-reference test (circular refs are not guarded — see LIMITATIONS).
# =============================================================================
subtest 'Boundary: _deep_merge with deep nesting does not overflow stack' => sub {
	plan tests => 1;

	# Build a VERY_DEEP_RECURSION-level nested hashref.
	my $deep = {};
	my $cursor = $deep;
	for my $i (1 .. $VERY_DEEP_RECURSION) {
		$cursor->{level} = {};
		$cursor = $cursor->{level};
	}
	$cursor->{leaf} = 'found';

	my $result;
	lives_ok {
		$result = Object::Configure::_deep_merge({}, $deep);
	} "Merging a ${VERY_DEEP_RECURSION}-level nested hash does not crash";
};

# =============================================================================
# register_object() guard: both class and obj must be defined.
# The function croaks with a usage message when either arg is undef.
# =============================================================================
subtest 'Guard: register_object() croaks when class or obj is undef' => sub {
	plan tests => 2;

	throws_ok {
		Object::Configure::register_object(undef, bless({}, 'Some::Class'));
	} qr/register_object.*Usage/i,
		'register_object(undef, obj) croaks with usage message';

	throws_ok {
		Object::Configure::register_object('Some::Class', undef);
	} qr/register_object.*Usage/i,
		'register_object(class, undef) croaks with usage message';
};

# =============================================================================
# register_object() with unblessed hashref: register_object has no blessed()
# check beyond the Usage guard; an unblessed hashref is stored as a weak ref.
# reload_config() should silently skip it (blessed($obj) returns false).
# =============================================================================
subtest 'Edge: register_object() rejects unblessed hashref (security fix S2)' => sub {
	plan tests => 1;

	# Security fix S2: register_object() now enforces blessed() at registration
	# time to prevent DoS via registry flooding with unblessed entries that
	# cause reload_config() to iterate over them on every SIGUSR1.
	my $plain = { _config_file => '/nonexistent.yml' };

	throws_ok {
		Object::Configure::register_object('Test::UnblessedReg', $plain);
	} qr/register_object: \$obj must be a blessed reference/,
		'register_object() croaks when passed an unblessed hashref';
};

# =============================================================================
# _reload_object_config() security: object whose _config_file contains a
# traversal sequence must be silently rejected (carp, not croak) to prevent
# a deserialization/registry-poisoning attack from reading arbitrary files.
# =============================================================================
subtest 'Security: _reload_object_config() rejects traversal path in _config_file' => sub {
	plan tests => 2;

	my $evil_obj = bless {
		_config_file => '../../etc/passwd',
	}, 'Test::TraversalReload';

	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, $_[0] };

	lives_ok {
		Object::Configure::_reload_object_config($evil_obj);
	} '_reload_object_config() does not die on traversal path';

	ok(
		grep({ /traversal/i } @warnings),
		'_reload_object_config() carps when traversal path detected in _config_file'
	);
};

# =============================================================================
# disable_hot_reload() idempotency: calling it when no watcher is running must
# be a safe no-op (documented in the POD: "Safe to call even if hot reload is
# not currently enabled").
# =============================================================================
subtest 'Idempotency: disable_hot_reload() is safe when no watcher is running' => sub {
	plan tests => 1;

	# Ensure no watcher is running before we call disable.
	%Object::Configure::_config_watchers = ();

	lives_ok {
		Object::Configure::disable_hot_reload();
	} 'disable_hot_reload() with no watcher is a no-op';
};

# =============================================================================
# enable_hot_reload() interval clamping: zero and negative intervals must be
# replaced by $DEFAULT_INTERVAL (10s) to prevent a CPU-saturating busy-loop
# in the child process.
# =============================================================================
subtest 'Security: enable_hot_reload() clamps zero/negative interval to default' => sub {
	SKIP: {
		skip 'Hot reload (fork) not supported on Windows', 2 if $^O eq 'MSWin32';
		skip 'Skipping fork-based test in this environment', 2
			if $ENV{NO_FORK_TESTS};

		plan tests => 2;

		# Zero interval
		%Object::Configure::_config_watchers = ();
		my $pid1 = Object::Configure::enable_hot_reload(interval => 0);
		ok($pid1 > 0, 'enable_hot_reload(interval=>0) forks a watcher (non-zero PID)');
		Object::Configure::disable_hot_reload();

		# Negative interval
		%Object::Configure::_config_watchers = ();
		my $pid2 = Object::Configure::enable_hot_reload(interval => -9999);
		ok($pid2 > 0, 'enable_hot_reload(interval=>-9999) forks a watcher (non-zero PID)');
		Object::Configure::disable_hot_reload();
	}
};

# =============================================================================
# enable_hot_reload() double-call guard: a second enable() while a watcher is
# already running must not fork a second child (the "return if %_config_watchers"
# guard). Verified by checking the PID returned is the same.
# =============================================================================
subtest 'Guard: enable_hot_reload() does not double-fork' => sub {
	SKIP: {
		skip 'Hot reload (fork) not supported on Windows', 2 if $^O eq 'MSWin32';
		skip 'Skipping fork-based test in this environment', 2
			if $ENV{NO_FORK_TESTS};

		plan tests => 2;

		%Object::Configure::_config_watchers = ();
		my $pid1 = Object::Configure::enable_hot_reload(interval => 30);
		my $pid2 = Object::Configure::enable_hot_reload(interval => 30);

		ok($pid1 > 0, 'First enable_hot_reload() forked a watcher');
		# Second call returns undef (hits "return if %_config_watchers")
		ok(!defined($pid2), 'Second enable_hot_reload() is a no-op (returns undef)');

		Object::Configure::disable_hot_reload();
	}
};

# =============================================================================
# Upstream failure (Mockingbird): Config::Abstraction::new returns false (0).
# When Config::Abstraction fails to parse a file it returns false/undef and may
# set $@.  configure() should carp and continue rather than crashing.
# =============================================================================
subtest 'Upstream failure: Config::Abstraction::new returning false is handled' => sub {
	plan tests => 2;

	my $temp_dir = tempdir(CLEANUP => 1);
	create_test_config($temp_dir, 'mock_fail.yml', "---\nMock__Fail:\n  k: v\n");

	my @carped;
	local $SIG{__WARN__} = sub { push @carped, $_[0] };

	{
		# Force Config::Abstraction::new to return 0 (simulates YAML parse failure).
		no warnings 'redefine';
		local *Config::Abstraction::new = sub {
			$@ = 'Simulated YAML parse error at line 1';
			return 0;
		};

		my $result;
		lives_ok {
			$result = Object::Configure::configure('Mock::Fail', {
				config_file => 'mock_fail.yml',
				config_dirs => [$temp_dir],
			});
		} 'configure() survives Config::Abstraction::new returning false';

		ok(ref($result) eq 'HASH', 'Returns a hashref even when config loading fails');
	}
};

# =============================================================================
# DoS resilience: a very large number of params must not crash or time-out.
# Hash iteration is O(N); $LARGE_PARAM_COUNT=500 is far below practical limits.
# =============================================================================
subtest 'DoS resilience: large params hash is handled without crash' => sub {
	plan tests => 2;

	my %big_params;
	for my $i (1 .. $LARGE_PARAM_COUNT) {
		$big_params{"param_$i"} = "value_$i";
	}

	my $result;
	lives_ok {
		$result = Object::Configure::configure('Test::BigParams', \%big_params);
	} "$LARGE_PARAM_COUNT-key params hash does not crash configure()";

	is($result->{param_1}, 'value_1', 'First key survives the big-params round-trip');
};

# =============================================================================
# Context safety: configure() must not behave differently in list context.
# The return value is always a single hashref; list context must NOT flatten it.
# =============================================================================
subtest 'Context safety: configure() return is stable in list context' => sub {
	plan tests => 2;

	my @list_result = Object::Configure::configure('Test::ListContext', { k => 'v' });

	is(scalar(@list_result), 1,  'configure() in list context returns exactly one item');
	is(ref($list_result[0]), 'HASH', 'That one item is a hashref');
};

# =============================================================================
# Regression: class name with a digit-first :: component was accepted before the
# regex was tightened to [A-Za-z_]\w* per component.  Verify the fix holds.
# Regression reference: class-name regex bug fixed during session (bad::1Bad).
# =============================================================================
subtest 'Regression: digit-first :: component still rejected' => sub {
	plan tests => 3;

	for my $bad ('Bad::1Component', '1::Bad', 'A::B::2C') {
		throws_ok {
			Object::Configure::configure($bad, {});
		} qr/configure: invalid class name/,
			"'$bad' is correctly rejected";
	}
};

# =============================================================================
# Regression: _reload_object_config() traversal guard must fire BEFORE the -f
# filesystem check.  Previously the guard came after -f, so a traversal path to
# a non-existent file was silently ignored instead of being rejected (carped).
# =============================================================================
subtest 'Regression: traversal guard in _reload_object_config fires before -f check' => sub {
	plan tests => 2;

	# Use a traversal path that does NOT exist on this filesystem.
	my $nonexistent_traversal = '/this/path/does/../not/exist.yml';

	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, $_[0] };

	my $obj = bless { _config_file => $nonexistent_traversal }, 'Test::TraversalNonExist';

	lives_ok {
		Object::Configure::_reload_object_config($obj);
	} '_reload_object_config does not die on nonexistent traversal path';

	ok(
		grep({ /traversal/i } @warnings),
		'Traversal guard fires (carp issued) even when file does not exist'
	);
};

# =============================================================================
# instantiate() guard: missing or undef class key must croak.
# =============================================================================
subtest 'Guard: instantiate() without a class key croaks' => sub {
	plan tests => 2;

	throws_ok {
		Object::Configure::instantiate(timeout => 30);
	} qr/.+/,
		'instantiate() without class key dies with some error';

	throws_ok {
		Object::Configure::instantiate(class => undef, timeout => 30);
	} qr/configure: what class do you want to configure|invalid class name/,
		'instantiate() with undef class dies';
};

# =============================================================================
# Filesystem: config_dirs list contains an entry that is actually a plain file.
# The code iterates config_dirs with File::Spec->catfile($dir, $config_file);
# if $dir is itself a file, catfile concatenates normally and -r on the result
# is simply false.  Must not crash.
# =============================================================================
subtest 'Filesystem: config_dirs entry that is a plain file (not a dir) is ignored' => sub {
	plan tests => 2;

	my ($fh, $plain_file) = tempfile(SUFFIX => '.txt', UNLINK => 1);
	print $fh "I am a file, not a directory\n";
	close $fh;

	my $result;
	lives_ok {
		$result = Object::Configure::configure('Test::FileDirEntry', {
			config_file => 'nonexistent.yml',
			config_dirs => [$plain_file],	# a plain file, not a directory
		});
	} 'config_dirs entry that is a plain file does not crash';

	ok(ref($result) eq 'HASH', 'Returns hashref even with bogus config_dirs entry');
};

# =============================================================================
# Filesystem: config_dirs contains an empty string.
# File::Spec->catfile('', 'foo.yml') is a valid call; -r on the result is false.
# Must not crash.
# =============================================================================
subtest 'Filesystem: config_dirs with empty-string entry is handled gracefully' => sub {
	plan tests => 1;

	lives_ok {
		Object::Configure::configure('Test::EmptyDirEntry', {
			config_file => 'nonexistent.yml',
			config_dirs => [''],
		});
	} 'Empty-string config_dirs entry does not crash configure()';
};

# =============================================================================
# Pathological: params hash with keys that collide with configure()'s internal
# bookkeeping keys (_config_file, _config_files, config_dirs, config_file).
# The caller's values must not permanently overwrite or erase internal state.
# =============================================================================
subtest 'Pathological: caller params with internal bookkeeping key names' => sub {
	plan tests => 2;

	my $result = Object::Configure::configure('Test::KeyCollision', {
		_config_file  => 'caller_supplied',
		_config_files => ['caller_list'],
	});

	# configure() only sets _config_file if it does not already exist (line 633),
	# so a caller-supplied value is preserved as-is.
	ok(defined($result->{_config_file}),  '_config_file key survived the round-trip');
	ok(defined($result->{_config_files}), '_config_files key survived the round-trip');
};


# #############################################################################
# Robustness suite (2026-12): hostile input, filesystem oddities, upstream
# failure propagation, signal/process safety, time travel, resource limits.
# Every subtest below is self-contained and localises any package state it
# touches so it cannot leak into the subtests above or into the END block.
# #############################################################################

# Hostile inputs covered (class name):
#   numeric-only "0" (falsy but defined), trailing/leading/tripled "::",
#   old-style "'" separator, high-bit byte, invalid UTF-8 sequence,
#   embedded newline, leading space, inner space, and references
#   (glob, array, code) whose stringification is "GLOB(0x...)" etc.
# Expected: each croaks with the documented "invalid class name" text,
# never the "what class" text (that is reserved for undef/'').
subtest 'Input: hostile class names croak with the documented message' => sub {
	my @hostile = (
		[ '0',              'numeric-only (falsy) name' ],
		[ 'Foo::',          'trailing ::' ],
		[ '::Foo',          'leading ::' ],
		[ 'Foo:::Bar',      'tripled colon' ],
		[ "Foo'Bar",        q{old-style ' package separator} ],
		[ "Foo\xff",        'high-bit byte' ],
		[ "Foo\xC3\x28",    'invalid UTF-8 byte sequence' ],
		[ "Foo\n",          'trailing newline (\z, not $)' ],
		[ ' Foo',           'leading space' ],
		[ 'Foo Bar',        'inner space' ],
		[ \*STDOUT,         'typeglob reference' ],
		[ [ 'Foo' ],        'array reference' ],
		[ sub { 'Foo' },    'code reference' ],
	);
	plan tests => scalar(@hostile);

	for my $case (@hostile) {
		my ($class, $label) = @{$case};
		throws_ok {
			Object::Configure::configure($class, {});
		} qr/\Q$MSG{invalid_class}\E/, "Rejected: $label";
	}
};

# Hostile inputs covered (params): scalar ref, code ref, glob ref, a plain
# string (the configure($class, %args) slip), and a blessed hash (not a plain
# hashref, so the documented contract rejects it).
subtest 'Input: non-hashref params croak with the documented message' => sub {
	my @bad = (
		[ \'x',               'scalar reference' ],
		[ sub { {} },         'code reference' ],
		[ \*STDERR,           'glob reference' ],
		[ 'config_file',      'plain string (flattened hash slip)' ],
		[ bless({}, 'Blessed::Params'), 'blessed hashref' ],
	);
	plan tests => scalar(@bad);

	for my $case (@bad) {
		my ($params, $label) = @{$case};
		throws_ok {
			Object::Configure::configure('Edge::Params', $params);
		} qr/\Q$MSG{params_hash}\E/, "Rejected params: $label";
	}
};

# Hostile inputs covered (config_dirs): string, hashref, coderef, scalar ref,
# and the defined-but-falsy values 0 and ''.  undef is the "absent" value and
# must be accepted.
subtest 'Input: non-arrayref config_dirs croaks; undef is accepted' => sub {
	my @bad = (
		[ '/etc/myapp',     'plain string' ],
		[ { d => '/tmp' },  'hashref' ],
		[ sub { '/tmp' },   'coderef' ],
		[ \'/tmp',          'scalar ref' ],
		[ 0,                'numeric zero' ],
		[ '',               'empty string' ],
	);
	plan tests => scalar(@bad) + 1;

	for my $case (@bad) {
		my ($dirs, $label) = @{$case};
		throws_ok {
			Object::Configure::configure('Edge::Dirs', { config_dirs => $dirs });
		} qr/\Q$MSG{dirs_array}\E/, "Rejected config_dirs: $label";
	}

	lives_ok {
		Object::Configure::configure('Edge::Dirs', { config_dirs => undef });
	} 'config_dirs => undef is treated as absent';
};

# Hostile inputs covered (config_file traversal): bare "..", trailing "/..",
# leading "../", embedded "/../".  Near misses that are NOT traversal ("..foo",
# "foo..", and on Unix "...") must get the ordinary missing-file error
# instead, so the guard is neither too weak nor too broad.
# Windows strips trailing dots and spaces from each path component, so there
# "..." and ".. " open ".." and are traversal; "\" is a separator too.
# (Regression: CI run 46924771185 found "..." loading the parent directory.)
subtest 'Security: traversal guard is exact (no false negatives or positives)' => sub {
	my $windows   = ($^O eq 'MSWin32');
	my @traversal = ('..', 'conf/..', '../conf.yml', 'a/../b.yml',
		($windows ? ('...', '.. ', '..\\conf.yml', 'a\\..\\b.yml', 'a/.../b.yml') : ()));
	my @near_miss = ('..foo', 'foo..', ($windows ? () : ('...')));
	plan tests => @traversal + @near_miss;

	local $! = ENOENT;
	my $enoent = "$!";

	for my $path (@traversal) {
		throws_ok {
			Object::Configure::configure('Edge::Trav', { config_file => $path });
		} qr/\Q$MSG{traversal}\E/, "Traversal rejected: '$path'";
	}
	for my $path (@near_miss) {
		throws_ok {
			Object::Configure::configure('Edge::Trav', { config_file => $path });
		} qr/\AEdge::Trav: \Q$path\E: \Q$enoent\E/, "Not traversal, plain ENOENT: '$path'";
	}
};

# Filesystem: a file whose name contains a space, a newline, ';' and a
# "$(...)" command substitution.  Must load normally and must not be passed
# through a shell (the canary file must not appear).
subtest 'Filesystem: shell metacharacters and newline in config_file name' => sub {
	# Win32 file names cannot contain a newline (or several of the others)
	plan skip_all => 'Newline is not allowed in Windows file names' if $^O eq 'MSWin32';
	plan tests => 3;

	my $dir    = tempdir(CLEANUP => 1);
	my $canary = "edge_cases_PWNED_$$";	# slash-free so it stays one file name
	my $name   = "my conf;\$(touch $canary)\nx.yml";
	my $path   = create_test_config($dir, $name, "Edge__Meta:\n  k: v\n");

	my $result;
	lives_ok {
		$result = Object::Configure::configure('Edge::Meta', { config_file => $path });
	} 'configure() lives with metacharacters in the file name';
	is($result->{k}, 'v', 'Settings are read from the oddly named file');
	ok(!-e $canary && !-e File::Spec->catfile($dir, $canary), q{No shell interpreted the file name});
	diag("canary path: $canary") if $ENV{TEST_VERBOSE};
};

# Filesystem: character devices and whitespace-only files.  /dev/null reads
# as empty; /dev/urandom is endless binary.  Neither may hang, crash, or wipe
# the caller's own keys.  Each read is fenced by an alarm so a regression
# that slurps the device fails instead of hanging the suite.
subtest 'Filesystem: character devices and whitespace-only file' => sub {
	plan tests => 3;

	my $dir = tempdir(CLEANUP => 1);
	my $ws  = create_test_config($dir, 'ws.yml', "   \n\t\n  \n");

	SKIP: {
		skip 'No /dev/null or alarm() on this platform', 2
			if $^O eq 'MSWin32' || !-c $DEV_NULL;

		for my $device (grep { -c $_ } ($DEV_NULL, $DEV_URANDOM)) {
			my $result = eval {
				local $SIG{ALRM} = sub { die "TIMEOUT\n" };
				alarm($DEVICE_TIMEOUT);
				my $r = Object::Configure::configure('Edge::Dev', {
					config_file => $device, keep => $SENTINEL,
				});
				alarm(0);
				$r;
			};
			alarm(0);
			diag("device $device: ", ($@ || 'ok')) if $ENV{TEST_VERBOSE};
			is(ref($result) && $result->{keep}, $SENTINEL,
				"$device: returns quickly with caller keys intact");
		}
		pass('/dev/urandom absent; skipped') if !-c $DEV_URANDOM;
	}

	my $result = Object::Configure::configure('Edge::WS', {
		config_file => $ws, keep => $SENTINEL,
	});
	is($result->{keep}, $SENTINEL, 'Whitespace-only file keeps caller keys');
};

# Regression (commit cbfa9e2, "Leave the passed in hash alone"): configure()
# used to delete coderefs/objects/loggers from the CALLER's hash on the
# config-file path, so a re-used args hash silently lost them.
subtest 'Regression: caller params hash is never mutated' => sub {
	plan tests => 4;

	my $dir  = tempdir(CLEANUP => 1);
	my $path = create_test_config($dir, 'mut.yml', "Edge__Mut:\n  k: v\n");

	my $code = sub { 1 };
	my $obj  = bless {}, 'Edge::Thing';
	my %args = (config_file => $path, cb => $code, thing => $obj, logger => 'NULL');
	my %before = %args;

	Object::Configure::configure('Edge::Mut', \%args);

	is_deeply([ sort keys %args ], [ sort keys %before ], 'No keys added or removed');
	is($args{cb},     $code,  'Coderef still in caller hash');
	is($args{thing},  $obj,   'Object still in caller hash');
	is($args{logger}, 'NULL', 'Logger still in caller hash');
};

# Regression (commit a5e5e86, "Preserve $!"): the -r/-f probes set $! on
# every miss.  configure() and reload_config() (which runs inside a signal
# handler) must leave the caller's errno untouched.
subtest 'Regression: configure() and reload_config() preserve caller $!' => sub {
	plan tests => 2;

	my $dir = tempdir(CLEANUP => 1);
	create_test_config($dir, 'errno.yml', "Edge__Errno:\n  k: v\n");

	local $! = EACCES;
	my $expect = 0 + $!;

	Object::Configure::configure('Edge::Errno', {
		config_file => 'errno.yml',
		config_dirs => [ File::Spec->catdir($dir, 'missing'), $dir ],
	});
	is(0 + $!, $expect, 'configure() left $! alone after probe misses');

	local %Object::Configure::_object_registry = ();
	$! = EACCES;
	Object::Configure::reload_config();
	is(0 + $!, $expect, 'reload_config() left $! alone');
};

# Regression (commit ddce71b, "Fix crash"): config_dirs => [] used to search
# nowhere and silently load nothing; it must behave as if absent and croak
# with the locale's ENOENT text for a missing file.
subtest 'Regression: empty config_dirs counts as none (missing file croaks)' => sub {
	plan tests => 1;

	local $! = ENOENT;
	my $enoent = "$!";
	throws_ok {
		Object::Configure::configure('Edge::EmptyDirs', {
			config_file => 'does-not-exist.yml', config_dirs => [],
		});
	} qr/\AEdge::EmptyDirs: does-not-exist\.yml: \Q$enoent\E/, 'ENOENT croak with empty config_dirs';
};

# Upstream failure (regression for ddce71b): Config::Abstraction::merge_defaults
# returns a non-hash ('' when no parser exists for the format, or undef / 0
# from a broken upstream).  configure() must warn with the documented text and
# keep the caller's values, never replace them with the scalar.
subtest 'Upstream: merge_defaults returning a non-hash does not wipe settings' => sub {
	my @failures = (undef, 0, '');
	plan tests => 3 * @failures;

	my $dir  = tempdir(CLEANUP => 1);
	my $path = create_test_config($dir, 'upstream.yml', "Edge__Up:\n  k: v\n");

	for my $bad (@failures) {
		my $label = defined($bad) ? "'$bad'" : 'undef';
		my $guard = mock_scoped('Config::Abstraction::merge_defaults' => sub { $bad });

		my $result;
		warning_like {
			$result = Object::Configure::configure('Edge::Up', {
				config_file => $path, keep => $SENTINEL,
			});
		} qr/\Q$MSG{no_settings}\E/, "merge_defaults => $label: documented warning";
		is(ref($result), 'HASH', "merge_defaults => $label: still a hashref");
		is($result->{keep}, $SENTINEL, "merge_defaults => $label: caller keys kept");
	}
};

# Upstream failure during hot reload: the parser returns a non-hash, then
# Config::Abstraction::new throws.  reload_config() must count neither,
# warn (not die) for the exception, and leave the object's values alone.
subtest 'Upstream: reload survives non-hash results and exceptions' => sub {
	plan tests => 5;

	my $dir  = tempdir(CLEANUP => 1);
	my $path = create_test_config($dir, 'reload.yml', "Edge__Reload:\n  k: v\n");
	my $obj  = bless { k => 'original', _config_file => $path }, 'Edge::Reload';

	local %Object::Configure::_object_registry = (
		'Edge::Reload' => [ do { my $r = \$obj; $r } ],
	);

	{
		my $guard = mock_scoped('Config::Abstraction::merge_defaults' => sub { '' });
		is(Object::Configure::_reload_object_config($obj), 0,
			'_reload_object_config returns 0 on a non-hash result');
		is($obj->{k}, 'original', 'Object untouched by the failed reload');
	}

	{
		my $guard = mock_scoped('Config::Abstraction::new' => sub { die "upstream timeout\n" });
		my $count;
		warning_like {
			$count = Object::Configure::reload_config();
		} qr/\Q$MSG{reload_failed}\E.*upstream timeout/s, 'Exception becomes a carp';
		is($count, 0, 'Failed reload is not counted');
		is($obj->{k}, 'original', 'Object untouched after the exception');
	}
};

# Filesystem during reload: the config file vanishes after registration
# (deleted by an editor or deploy).  Reload reports 0 and keeps old values.
subtest 'Filesystem: reload after the config file is deleted' => sub {
	plan tests => 2;

	my $dir  = tempdir(CLEANUP => 1);
	my $path = create_test_config($dir, 'gone.yml', "Edge__Gone:\n  k: v\n");
	my $obj  = bless { k => 'kept', _config_file => $path }, 'Edge::Gone';
	unlink $path or die "unlink $path: $!";

	local %Object::Configure::_object_registry = (
		'Edge::Gone' => [ do { my $r = \$obj; $r } ],
	);
	is(Object::Configure::reload_config(), 0, 'Nothing reloaded');
	is($obj->{k}, 'kept', 'Old value retained');
};

# Bug found by this suite: a third-party new() that signals failure by
# returning undef (or an unblessed ref) made instantiate() croak with the
# internal "register_object: Usage" text, hiding the real failure.  The POD
# says instantiate() returns what new() built; only blessed objects can be
# registered, so anything else must be returned unregistered.
subtest 'Bug fix: instantiate() when new() returns undef or an unblessed ref' => sub {
	plan tests => 4;

	my $dir = tempdir(CLEANUP => 1);
	create_test_config($dir, 'edge-undefnew.yml', "Edge__UndefNew:\n  k: v\n");
	create_test_config($dir, 'edge-plainnew.yml', "Edge__PlainNew:\n  k: v\n");

	no strict 'refs';	## no critic (ProhibitNoStrict)
	*{'Edge::UndefNew::new'} = sub { return };
	*{'Edge::PlainNew::new'} = sub { return { %{ $_[1] } } };
	use strict 'refs';

	local %Object::Configure::_object_registry = ();

	my $obj;
	lives_ok {
		$obj = Object::Configure::instantiate(
			class => 'Edge::UndefNew', config_file => "$dir/edge-undefnew.yml",
		);
	} 'new() returning undef does not croak inside instantiate()';
	ok(!defined($obj), 'undef from new() is passed back to the caller');

	lives_ok {
		$obj = Object::Configure::instantiate(
			class => 'Edge::PlainNew', config_file => "$dir/edge-plainnew.yml",
		);
	} 'new() returning an unblessed hashref does not croak';
	ok(!exists($Object::Configure::_object_registry{'Edge::PlainNew'}),
		'Unblessed result was not registered for hot reload');
};

# Hostile inputs covered (enable_hot_reload callback): string (a sub name),
# hashref, arrayref.  Must croak synchronously with the documented text and
# must NOT have forked a watcher before croaking.
subtest 'Input: enable_hot_reload() rejects non-code callbacks before forking' => sub {
	my @bad = ('main::handler', {}, []);
	plan tests => 2 * @bad;

	for my $cb (@bad) {
		local %Object::Configure::_config_watchers = ();
		my $label = ref($cb) || 'string';
		throws_ok {
			Object::Configure::enable_hot_reload(callback => $cb, interval => 1);
		} qr/\Q$MSG{callback_code}\E/, "callback ($label) rejected";
		ok(!%Object::Configure::_config_watchers, "No watcher started ($label)");
		Object::Configure::disable_hot_reload() if %Object::Configure::_config_watchers;
	}
};

# Security: poisoned watcher PIDs.  $$ (self), non-numeric, numeric-with-junk,
# scientific notation, and empty string must never be signalled; state must
# still be cleared so enable_hot_reload() can start a real watcher later.
# PIDs 0, 1 and negatives are NOT exercised here: a regression would signal
# the whole process group / init, which no test may risk.
subtest 'Security: disable_hot_reload() never signals a poisoned PID' => sub {
	my @poison = ($$, 'abc', "${$}abc", '1e3', '');
	plan tests => 2 * @poison;

	for my $pid (@poison) {
		my $signalled = 0;
		local $SIG{TERM} = sub { $signalled++ };
		local %Object::Configure::_config_watchers = (pid => $pid);

		Object::Configure::disable_hot_reload();
		is($signalled, 0, "PID '$pid' was not signalled");
		ok(!%Object::Configure::_config_watchers, "State cleared for PID '$pid'");
	}
};

# Time travel: a watcher that ignores SIGTERM must be SIGKILLed once
# $KILL_TIMEOUT passes.  Object::Configure::time is redirected to the
# TimeTravel clock, which jumps forward on every call, so the escalation
# happens immediately instead of after five real seconds.
subtest 'Time travel: SIGTERM-ignoring watcher is escalated to SIGKILL' => sub {
	plan tests => 3;

	SKIP: {
		skip 'Signals not supported on Windows', 3 if $^O eq 'MSWin32';

		pipe(my $rd, my $wr) or die "pipe: $!";
		my $pid = fork();
		skip "fork failed: $!", 3 unless defined $pid;

		if($pid == 0) {
			close $rd;
			$SIG{TERM} = 'IGNORE';
			syswrite($wr, "R");	# ready: TERM is now ignored
			close $wr;
			sleep($CHILD_LIFETIME);
			POSIX::_exit(0);
		}
		close $wr;
		sysread($rd, my $ready, 1);
		close $rd;

		freeze_time($EPOCH_BASE);
		my $guard = mock_scoped('Object::Configure::time' => sub {
			my $t = now();
			advance_time($TIME_STEP => 'seconds');
			return $t;
		});

		local %Object::Configure::_config_watchers = (pid => $pid);
		my $started = CORE::time();
		Object::Configure::disable_hot_reload();
		my $elapsed = CORE::time() - $started;
		undef $guard;
		Test::Mockingbird::TimeTravel::restore_all();

		diag("escalation took ${elapsed}s real time") if $ENV{TEST_VERBOSE};
		cmp_ok($elapsed, '<', $FAST_FAIL_LIMIT, 'Escalation did not wait for real time');
		is(waitpid($pid, POSIX::WNOHANG()), -1, 'Watcher was reaped');
		ok(!%Object::Configure::_config_watchers, 'Watcher state cleared');
		kill('KILL', $pid) if kill(0, $pid);	# belt and braces
	}
};

# Signal safety: the SIGUSR1 handler must never die.  A dying hot-reload
# callback becomes a carp, and a sub-NAME (string) previous handler cannot
# be chained, which is reported rather than executed.
subtest 'Signal safety: dying callback and string USR1 handler are reported' => sub {
	plan tests => 2;

	SKIP: {
		skip 'No SIGUSR1 on Windows', 2 if $^O eq 'MSWin32';

		local $Object::Configure::_original_usr1_handler;
		local %Object::Configure::_object_registry = ();
		local %Object::Configure::_config_watchers = (callback => sub { die "cb boom\n" });
		local $SIG{USR1} = 'main::no_such_handler';

		my $obj = bless {}, 'Edge::Sig';
		Object::Configure::register_object('Edge::Sig', $obj);

		my @warnings;
		{
			local $SIG{__WARN__} = sub { push @warnings, $_[0] };
			$SIG{USR1}->('USR1');
		}
		diag("handler warnings: @warnings") if $ENV{TEST_VERBOSE};

		ok((grep { /\Q$MSG{cb_failed}\E.*cb boom/s } @warnings), 'Dying callback carped');
		ok((grep { /\Q$MSG{no_chain}\E/ } @warnings), 'String handler reported, not run');
	}
};

# Boundaries of _file_changed: absent/absent, absent/present, present/absent,
# identical snapshots.  Uses real File::stat objects for one temp file.
subtest 'Boundary: _file_changed() presence transitions' => sub {
	plan tests => 4;

	my ($fh, $path) = tempfile(UNLINK => 1);
	print $fh "x\n";
	close $fh;
	my $st = File::stat::stat($path);

	is(Object::Configure::_file_changed(undef, undef), 0, 'absent -> absent: unchanged');
	is(Object::Configure::_file_changed(undef, $st),   1, 'absent -> present: changed');
	is(Object::Configure::_file_changed($st, undef),   1, 'present -> absent: changed');
	is(Object::Configure::_file_changed($st, File::stat::stat($path)), 0, 'same file: unchanged');
};

# Regression (documented in CLAUDE.md): _config_candidates('') must yield bare
# names; File::Spec->catfile('', 'x.yml') is '/x.yml', which searched '/'.
# Also the primary extension must not be probed twice.
subtest 'Regression: _config_candidates with empty dir never roots at /' => sub {
	plan tests => 3;

	my @names = Object::Configure::_config_candidates('', 'edge-cls', '.yml');
	ok(!(grep { m{\A/} } @names), 'No candidate starts with /');
	is($names[0], 'edge-cls.yml', 'Primary extension first');
	is(scalar(grep { $_ eq 'edge-cls.yml' } @names), 1, 'Primary extension not duplicated');
};

# Conflicting sources: a config file that sets both a plain key and a logger
# hash, against a caller who passed the same key and an explicit 'NULL'.
# The file must win for the plain key; the concrete 'NULL' must win the logger.
subtest 'Conflict: file beats caller key, concrete caller logger beats file' => sub {
	plan tests => 2;

	my $dir  = tempdir(CLEANUP => 1);
	my $path = create_test_config($dir, 'conflict.yml',
		"Edge__Conflict:\n  k: from_file\n  logger:\n    level: debug\n");

	my $result = Object::Configure::configure('Edge::Conflict', {
		config_file => $path, k => 'from_caller', logger => 'NULL',
	});
	is($result->{k}, 'from_file', 'Config file overrides caller key');
	is($result->{logger}, 'NULL', 'Explicit NULL logger survives the file');
};

# Circular reference in a caller value that the config file also sets as a
# hash.  _deep_merge recurses only over the overlay's keys, so it must
# terminate; the alarm turns a regression into a failure, not a hang.
subtest 'Pathological: circular caller hash merged with a file hash' => sub {
	plan tests => 2;

	my $dir  = tempdir(CLEANUP => 1);
	my $path = create_test_config($dir, 'circ.yml', "Edge__Circ:\n  opts:\n    x: 1\n");

	my $loop = { y => 2 };
	$loop->{self} = $loop;

	my $result = eval {
		local $SIG{ALRM} = sub { die "TIMEOUT\n" };
		alarm($REGEX_TIMEOUT) unless $^O eq 'MSWin32';
		my $r = Object::Configure::configure('Edge::Circ', { config_file => $path, opts => $loop });
		alarm(0) unless $^O eq 'MSWin32';
		$r;
	};
	is($@, '', 'Merge of a circular structure terminates');
	is($result->{opts}{x}, 1, 'File value merged into the circular hash');
};

# Regex performance: the class-name and traversal regexes run on caller
# input.  Long near-miss inputs (valid prefix, invalid last char; many
# '.' and '/' without a '..' segment) must be rejected in under a second.
subtest 'Performance: validation regexes are linear on long near-miss input' => sub {
	plan tests => 2;

	SKIP: {
		skip 'alarm() unreliable on Windows', 2 if $^O eq 'MSWin32';

		my $long_class = join('::', ('Ab_1') x $REGEX_REPEAT) . '!';
		my $long_path  = ('./.../' x $REGEX_REPEAT) . 'x.yml';

		for my $case ([ $long_class, {}, 'class name' ],
		              [ 'Edge::Re', { config_file => $long_path }, 'config_file' ]) {
			my ($class, $params, $label) = @{$case};
			my $err = '';
			eval {
				local $SIG{ALRM} = sub { die "TIMEOUT\n" };
				alarm($REGEX_TIMEOUT);
				eval { Object::Configure::configure($class, $params) };
				$err = $@;
				alarm(0);
			};
			alarm(0);
			unlike($@ || $err, qr/TIMEOUT/, "Long $label rejected within ${REGEX_TIMEOUT}s");
		}
	}
};

# Resource limits: in a forked child, lower the soft RLIMIT_NOFILE so the
# next open() fails with EMFILE.  configure() must either croak with the
# EMFILE text or return the caller's settings; it must not segfault, hang,
# or leak descriptors.  The real system limit is never approached.
subtest 'Resource limits: EMFILE during config read fails safely' => sub {
	plan tests => 1;

	SKIP: {
		skip 'Needs fork, BSD::Resource and /proc/self/fd', 1
			if $^O eq 'MSWin32' || !eval { require BSD::Resource; 1 } || !-d '/proc/self/fd';

		my $dir  = tempdir(CLEANUP => 1);
		my $path = create_test_config($dir, 'emfile.yml', "Edge__Emfile:\n  k: v\n");

		pipe(my $rd, my $wr) or die "pipe: $!";
		my $pid = fork();
		skip "fork failed: $!", 1 unless defined $pid;

		if($pid == 0) {
			close $rd;
			my $count_fds = sub { opendir(my $dh, '/proc/self/fd') or return -1; my $n = () = readdir($dh); return $n };
			my ($soft, $hard) = BSD::Resource::getrlimit(BSD::Resource::RLIMIT_NOFILE());
			my $before = $count_fds->();
			BSD::Resource::setrlimit(BSD::Resource::RLIMIT_NOFILE(), $LOW_FD_LIMIT, $hard);
			my $r = eval {
				Object::Configure::configure('Edge::Emfile', { config_file => $path, keep => $SENTINEL });
			};
			my $err = $@;
			BSD::Resource::setrlimit(BSD::Resource::RLIMIT_NOFILE(), $soft, $hard);
			my $after = $count_fds->();

			local $! = POSIX::EMFILE();
			my $emfile = "$!";
			my $safe = $err
				? ($err =~ /\Q$emfile\E/ ? 1 : 0)
				: ((ref($r) eq 'HASH' && $r->{keep} eq $SENTINEL) ? 1 : 0);
			my $leak = ($after == $before) ? 0 : 1;
			syswrite($wr, "$safe $leak $err");
			close $wr;
			POSIX::_exit(0);
		}
		close $wr;
		my $report = do { local $/; <$rd> } // '';
		close $rd;
		waitpid($pid, 0);
		my $status = $?;
		diag("child report: $report status: $status") if $ENV{TEST_VERBOSE};

		my ($safe, $leak) = split ' ', $report;
		ok($status == 0 && $safe && !$leak, 'EMFILE trapped, settings safe, no FD leak');
	}
};

# Large payloads (EXTENDED_TESTING only).  The POD sets no size limit, so the
# contract is: values pass through by reference (the shallow copy does not
# duplicate them) and configure() stays fast.  No size-limit croak is
# expected because none is documented.
subtest 'Resource limits: huge caller values pass through by reference' => sub {
	plan skip_all => 'Set EXTENDED_TESTING to run large-payload tests'
		unless $ENV{EXTENDED_TESTING};
	plan tests => 3;

	my @big_array  = (1) x $HUGE_ELEMENTS;
	my $big_string = 'x' x $HUGE_BYTES;

	my $started = CORE::time();
	my $result  = Object::Configure::configure('Edge::Huge', {
		list => \@big_array, blob => \$big_string,
	});
	my $elapsed = CORE::time() - $started;

	is($result->{list}, \@big_array,  'Large array not copied');
	is($result->{blob}, \$big_string, 'Large string not copied');
	cmp_ok($elapsed, '<', $FAST_FAIL_LIMIT, 'configure() fast with huge values');
};

# Helper: write a YAML config of exactly $size bytes for section $section.
# The settings come first; a trailing comment line pads to the exact size.
sub create_sized_config {
	my ($dir, $filename, $section, $size) = @_;
	my $body = "---\n${section}:\n  k: v\n";
	my $pad  = $size - length($body) - length("#\n");
	die "size $size too small for a padded config" if $pad < 0;
	return create_test_config($dir, $filename, $body . '#' . ('x' x $pad) . "\n");
}

# Size limit (16K): files are refused before any parser sees them.
# Hostile inputs / failure states covered:
#   exactly 16384 bytes (allowed: the limit is inclusive),
#   16385 bytes (one over: refused with the documented croak),
#   an oversized file reached through config_dirs,
#   an oversized ANCESTOR file next to a small child file,
#   a file that grows past the limit after load (hot reload must carp, not die,
#   and leave the object's settings alone).
subtest 'Size limit: config file at exactly the limit is loaded' => sub {
	plan tests => 2;

	my $dir  = tempdir(CLEANUP => 1);
	my $path = create_sized_config($dir, 'edge-atlimit.yml', 'Edge__AtLimit', $MAX_CONFIG_SIZE);
	is(-s $path, $MAX_CONFIG_SIZE, 'Fixture is exactly at the limit');

	my $result = Object::Configure::configure('Edge::AtLimit', { config_file => $path });
	is($result->{k}, 'v', 'File of exactly the limit is read');
};

subtest 'Size limit: one byte over the limit croaks with an explicit size error' => sub {
	plan tests => 3;

	my $dir  = tempdir(CLEANUP => 1);
	my $over = $MAX_CONFIG_SIZE + 1;
	my $path = create_sized_config($dir, 'edge-over.yml', 'Edge__Over', $over);

	my $parsed = 0;
	my $guard  = mock_scoped('Config::Abstraction::new' => sub { $parsed++; return });

	throws_ok {
		Object::Configure::configure('Edge::Over', { config_file => $path });
	} qr/\AEdge::Over: \Q$path\E: \Q$MSG{too_large}\E$over bytes; the limit is $MAX_CONFIG_SIZE bytes\)/,
		'Explicit size-limit croak naming the class, file, size and limit';
	is($parsed, 0, 'The oversized file never reached the parser');

	throws_ok {
		Object::Configure::configure('Edge::Over', {
			config_file => 'edge-over.yml', config_dirs => [ $dir ],
		});
	} qr/\Q$MSG{too_large}\E/, 'Also refused when found through config_dirs';
};

subtest 'Size limit: an oversized ancestor file is refused too' => sub {
	plan tests => 1;

	my $dir = tempdir(CLEANUP => 1);
	{
		no strict 'refs';	## no critic (ProhibitNoStrict)
		@{'Edge::SizeChild::ISA'} = ('Edge::SizeBase');
	}
	create_sized_config($dir, 'edge-sizebase.yml', 'Edge__SizeBase', $MAX_CONFIG_SIZE + 1);
	my $child = create_test_config($dir, 'edge-sizechild.yml', "Edge__SizeChild:\n  k: v\n");

	throws_ok {
		Object::Configure::configure('Edge::SizeChild', { config_file => $child });
	} qr/edge-sizebase\.yml: \Q$MSG{too_large}\E/, 'Ancestor file over the limit croaks';
};

subtest 'Size limit: file grown past the limit is refused on hot reload' => sub {
	plan tests => 4;

	my $dir  = tempdir(CLEANUP => 1);
	my $path = create_test_config($dir, 'edge-grow.yml', "Edge__Grow:\n  k: small\n");
	my $obj  = bless { k => 'small', _config_file => $path }, 'Edge::Grow';

	create_sized_config($dir, 'edge-grow.yml', 'Edge__Grow', $MAX_CONFIG_SIZE + 1);
	diag('grown file size: ', -s $path) if $ENV{TEST_VERBOSE};

	local %Object::Configure::_object_registry = (
		'Edge::Grow' => [ do { my $r = \$obj; $r } ],
	);

	my $count;
	warning_like {
		$count = Object::Configure::reload_config();
	} qr/_reload_object_config: \Q$path\E: \Q$MSG{too_large}\E/, 'Carp, not croak, from the reload path';
	is($count, 0, 'Refused reload is not counted');
	is($obj->{k}, 'small', 'Object keeps its previous settings');
	lives_ok {
		local $SIG{__WARN__} = sub { };	# the carp is asserted above
		Object::Configure::_reload_object_config($obj);
	} 'Direct call never dies';
};

# Security: the Windows traversal rules, checked on every platform by
# localising $^O (the guard reads it at call time).  Hostile inputs: every
# all-dots-and-spaces component with two or more dots, with / and \
# separators, at the start, middle and end.  Allowed: a single dot, dotted
# names, a drive-letter path.  The same inputs on Unix: only true ".."
# segments with "/" separators are traversal.
subtest 'Security: Windows traversal rules (simulated on any platform)' => sub {
	my %windows = (
		traversal => [ '..', '...', '.. ', '. ..', '.. .', '..\\x.yml', 'a\\..\\b', 'a\\...', 'a/.../b', "..\\\\" ],
		allowed   => [ '.', '. ', './a', '.\\a', '.hidden', 'a.b', 'a...b', '..foo', 'foo..', 'c:\\cfg\\app.yml' ],
	);
	my %unix = (
		traversal => [ '..', '../a', 'a/../b', 'a/..' ],
		allowed   => [ '...', '.. ', '. ..', '..\\x.yml', 'a\\..\\b', 'a/.../b', '..foo', 'foo..' ],
	);
	plan tests => 2;

	my @wrong;
	for my $case ([ 'MSWin32', \%windows ], [ 'linux', \%unix ]) {
		my ($os, $table) = @{$case};
		local $^O = $os;
		push @wrong, map { "$os: '$_' not rejected" }
			grep { !Object::Configure::_is_path_traversal($_) } @{ $table->{traversal} };
		push @wrong, map { "$os: '$_' wrongly rejected" }
			grep { Object::Configure::_is_path_traversal($_) } @{ $table->{allowed} };
	}
	diag(join("\n", @wrong)) if @wrong && $ENV{TEST_VERBOSE};
	is_deeply(\@wrong, [], 'Every input classified correctly on both platforms');

	{
		local $^O = 'MSWin32';
		throws_ok {
			Object::Configure::configure('Edge::WinTrav', { config_file => '...' });
		} qr/\Q$MSG{traversal}\E/, 'configure() refuses "..." on Windows before any probe';
	}
};

done_testing();
