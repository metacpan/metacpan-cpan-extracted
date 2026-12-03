#!/usr/bin/env perl

use strict;
use warnings;
use Test::Most;
use Test::Mockingbird 0.10;
use File::Temp qw(tempdir);
use File::Spec;
use Readonly;
use Scalar::Util qw(blessed weaken);
use Time::HiRes qw(sleep);

# Object::Configure has no optional dependencies of its own, but its config
# reader (Config::Abstraction) loads optional parsers on demand.  Those are
# hidden per child process with -MTest::Without::Module (a module cannot be
# unloaded once used), so it is only loaded here to fail early if missing.
use Test::Without::Module ();
use Test::Returns;
use Errno qw(EACCES);
use Config;

# Load required modules
BEGIN {
	use_ok('Object::Configure');
	use_ok('Config::Abstraction');
	use_ok('Log::Abstraction');
}

# Helper: create temp config file
sub create_test_config {
	my ($dir, $filename, $content) = @_;
	my $path = File::Spec->catfile($dir, $filename);
	open my $fh, '>', $path or die "Cannot write $path: $!";
	print $fh $content;
	close $fh;
	return $path;
}

subtest 'End-to-end: Simple class with configuration file' => sub {
	my $temp_dir = tempdir(CLEANUP => 1);

	# Create config file
	my $config_content = <<'EOF';
---
My__Simple__App:
  timeout: 60
  retries: 5
  api_key: "secret123"
  logger:
    level: debug
EOF
	create_test_config($temp_dir, 'app.yml', $config_content);

	# Define test class - pass temp_dir as parameter instead of closure
	{
		package My::Simple::App;
		use Object::Configure;

		sub new {
			my ($class, %args) = @_;
			my $config_dirs = delete $args{_config_dirs} || [];
			my $params = Object::Configure::configure($class, {
				config_file => 'app.yml',
				config_dirs => $config_dirs,
				timeout => 30,  # Default value
				%args
			});
			return bless $params, $class;
		}

		sub get_timeout { $_[0]->{timeout} }
		sub get_retries { $_[0]->{retries} }
		sub get_api_key { $_[0]->{api_key} }
	}

	# Create instance - pass temp_dir explicitly
	my $app = My::Simple::App->new(_config_dirs => [$temp_dir]);
	ok(blessed($app), 'App created');

	# Verify configuration was loaded and merged
	is($app->get_timeout, 60, 'Config overrides default timeout');
	is($app->get_retries, 5, 'Config value loaded');
	is($app->get_api_key, 'secret123', 'Sensitive config loaded');
	ok(blessed($app->{logger}), 'Logger initialized');
	isa_ok($app->{logger}, 'Log::Abstraction');

	done_testing();
};

subtest 'End-to-end: Inheritance chain with UNIVERSAL config' => sub {
	my $temp_dir = tempdir(CLEANUP => 1);

	# Create universal config
	my $universal_config = <<'EOF';
---
UNIVERSAL:
  timeout: 30
  retries: 3
  log_level: info
EOF
	create_test_config($temp_dir, 'universal.yml', $universal_config);

	# Create parent config
	my $parent_config = <<'EOF';
---
My__Base__Service:
  timeout: 60
  base_url: "https://api.example.com"
EOF
	create_test_config($temp_dir, 'my-base-service.yml', $parent_config);

	# Create child config
	my $child_config = <<'EOF';
---
My__API__Client:
  timeout: 120
  api_version: "v2"
EOF
	create_test_config($temp_dir, 'my-api-client.yml', $child_config);

	# Define class hierarchy - pass config_dirs as parameter
	{
		package My::Base::Service;
		use Object::Configure;

		sub new {
			my ($class, %args) = @_;
			my $config_dirs = delete $args{_config_dirs} || [];
			my $params = Object::Configure::configure($class, {
				config_file => 'my-base-service.yml',
				config_dirs => $config_dirs,
				%args
			});
			return bless $params, $class;
		}
	}

	{
		package My::API::Client;
		use base 'My::Base::Service';
		use Object::Configure;

		sub new {
			my ($class, %args) = @_;
			my $config_dirs = delete $args{_config_dirs} || [];
			my $params = Object::Configure::configure($class, {
				config_file => 'my-api-client.yml',
				config_dirs => $config_dirs,
				%args
			});
			return bless $params, $class;
		}
	}

	# Test parent class
	my $base = My::Base::Service->new(_config_dirs => [$temp_dir]);
	ok(blessed($base), 'Base service created');
	is($base->{timeout}, 60, 'Parent: timeout from parent config');
	is($base->{retries}, 3, 'Parent: retries from UNIVERSAL');
	is($base->{log_level}, 'info', 'Parent: log_level from UNIVERSAL');
	is($base->{base_url}, 'https://api.example.com', 'Parent: base_url from parent config');

	# Test child class
	my $child = My::API::Client->new(_config_dirs => [$temp_dir]);
	ok(blessed($child), 'API client created');
	is($child->{timeout}, 120, 'Child: timeout from child config');
	is($child->{retries}, 3, 'Child: retries from UNIVERSAL');
	is($child->{log_level}, 'info', 'Child: log_level from UNIVERSAL');
	is($child->{base_url}, 'https://api.example.com', 'Child: base_url from parent');
	is($child->{api_version}, 'v2', 'Child: api_version from child config');

	done_testing();
};

subtest 'End-to-end: Multiple instances with different configs' => sub {
	my $temp_dir = tempdir(CLEANUP => 1);

	# Create two different config files
	my $config1 = <<'EOF';
---
Multi__Instance__App:
  instance_id: "instance_1"
  timeout: 30
  api_endpoint: "https://api1.example.com"
EOF
	create_test_config($temp_dir, 'instance1.yml', $config1);

	my $config2 = <<'EOF';
---
Multi__Instance__App:
  instance_id: "instance_2"
  timeout: 60
  api_endpoint: "https://api2.example.com"
EOF
	create_test_config($temp_dir, 'instance2.yml', $config2);

	# Define class - pass config_dirs as parameter
	{
		package Multi::Instance::App;
		use Object::Configure;

		sub new {
			my ($class, %args) = @_;
			my $config_dirs = delete $args{_config_dirs} || [];
			my $params = Object::Configure::configure($class, {
				config_dirs => $config_dirs,
				%args
			});
			return bless $params, $class;
		}
	}

	# Create two instances with different configs
	my $app1 = Multi::Instance::App->new(
		config_file => 'instance1.yml',
		_config_dirs => [$temp_dir]
	);
	my $app2 = Multi::Instance::App->new(
		config_file => 'instance2.yml',
		_config_dirs => [$temp_dir]
	);

	# Verify they maintain separate state
	is($app1->{instance_id}, 'instance_1', 'Instance 1: correct ID');
	is($app1->{timeout}, 30, 'Instance 1: correct timeout');
	is($app1->{api_endpoint}, 'https://api1.example.com', 'Instance 1: correct endpoint');

	is($app2->{instance_id}, 'instance_2', 'Instance 2: correct ID');
	is($app2->{timeout}, 60, 'Instance 2: correct timeout');
	is($app2->{api_endpoint}, 'https://api2.example.com', 'Instance 2: correct endpoint');

	# Verify they don't interfere with each other
	isnt($app1->{instance_id}, $app2->{instance_id}, 'Instances are separate');
	isnt($app1->{logger}, $app2->{logger}, 'Loggers are separate');

	done_testing();
};

subtest 'End-to-end: Coderef and object preservation through configuration' => sub {
	my $temp_dir = tempdir(CLEANUP => 1);

	my $config = <<'EOF';
---
Callback__App:
  timeout: 30
  api_key: "key123"
EOF
	create_test_config($temp_dir, 'callback.yml', $config);

	# Define class - pass config_dirs as parameter
	{
		package Callback::App;
		use Object::Configure;

		sub new {
			my ($class, %args) = @_;
			my $config_dirs = delete $args{_config_dirs} || [];
			my $params = Object::Configure::configure($class, {
				config_file => 'callback.yml',
				config_dirs => $config_dirs,
				%args
			});
			return bless $params, $class;
		}

		sub trigger_error {
			my $self = shift;
			$self->{on_error}->(@_) if $self->{on_error};
		}

		sub trigger_success {
			my $self = shift;
			$self->{on_success}->(@_) if $self->{on_success};
		}
	}

	# Custom context object
	my $ctx = bless { user => 'test_user' }, 'Custom::Context';

	# Callback tracking
	my $error_called = 0;
	my $success_called = 0;
	my @error_args;
	my @success_args;

	my $app = Callback::App->new(
		_config_dirs => [$temp_dir],
		on_error => sub {
			$error_called++;
			@error_args = @_;
		},
		on_success => sub {
			$success_called++;
			@success_args = @_;
		},
		context => $ctx
	);

	# Verify coderefs preserved
	is(ref($app->{on_error}), 'CODE', 'Error callback is coderef');
	is(ref($app->{on_success}), 'CODE', 'Success callback is coderef');

	# Verify object preserved
	is($app->{context}, $ctx, 'Context object preserved');
	is($app->{context}{user}, 'test_user', 'Context data intact');

	# Verify callbacks work
	$app->trigger_error('test error');
	is($error_called, 1, 'Error callback executed');
	is($error_args[0], 'test error', 'Error callback received args');

	$app->trigger_success('test success');
	is($success_called, 1, 'Success callback executed');
	is($success_args[0], 'test success', 'Success callback received args');

	# Verify config values still loaded
	is($app->{timeout}, 30, 'Config loaded alongside callbacks');
	is($app->{api_key}, 'key123', 'Config values intact');

	done_testing();
};

subtest 'Integration: Config::Abstraction and Log::Abstraction' => sub {
	my $temp_dir = tempdir(CLEANUP => 1);

	my $config = <<'EOF';
---
Integration__Test:
  timeout: 45
  logger:
    level: debug
    file: /tmp/integration_test.log
EOF
	create_test_config($temp_dir, 'integration.yml', $config);

	{
		package Integration::Test;
		use Object::Configure;

		sub new {
			my ($class, %args) = @_;
			my $config_dirs = delete $args{_config_dirs} || [];
			my $params = Object::Configure::configure($class, {
				config_file => 'integration.yml',
				config_dirs => $config_dirs,
				%args
			});
			return bless $params, $class;
		}

		sub log_message {
			my ($self, $msg) = @_;
			$self->{logger}->debug($msg);
		}
	}

	my $obj = Integration::Test->new(_config_dirs => [$temp_dir]);
	ok(blessed($obj), 'Integration test object created');

	# Verify Config::Abstraction integration
	is($obj->{timeout}, 45, 'Config::Abstraction loaded values');

	# Verify Log::Abstraction integration
	isa_ok($obj->{logger}, 'Log::Abstraction');

	# Test that logger works
	lives_ok {
		$obj->log_message('Test message');
	} 'Logger functions correctly';

	done_testing();
};

subtest 'Integration: instantiate() workflow' => sub {
	my $temp_dir = tempdir(CLEANUP => 1);

	my $config = <<'EOF';
---
Third__Party__Class:
  timeout: 100
  api_key: "instantiate_key"
EOF
	create_test_config($temp_dir, 'thirdparty.yml', $config);

	# Simulate third-party class we can't modify
	{
		package Third::Party::Class;

		sub new {
			my ($class, $params) = @_;
			return bless $params, $class;
		}

		sub get_timeout { $_[0]->{timeout} }
		sub get_api_key { $_[0]->{api_key} }
	}

	# Use instantiate to make it configurable
	my $obj = Object::Configure::instantiate(
		class => 'Third::Party::Class',
		config_file => 'thirdparty.yml',
		config_dirs => [$temp_dir]
	);

	ok(blessed($obj), 'Object created');
	isa_ok($obj, 'Third::Party::Class');
	is($obj->get_timeout, 100, 'Config applied via instantiate');
	is($obj->get_api_key, 'instantiate_key', 'Config key loaded');
	ok(blessed($obj->{logger}), 'Logger added by instantiate');

	done_testing();
};

subtest 'Stateful: Hot reload configuration changes' => sub {
	SKIP: {
		skip 'Hot reload not supported on Windows', 1 if $^O eq 'MSWin32';
		skip 'Skipping hot reload test - requires forking and signal handling', 1;

		my $temp_dir = tempdir(CLEANUP => 1);

		# Create initial config
		my $config_path = create_test_config($temp_dir, 'hotreload.yml', <<'EOF');
---
HotReload__App:
  timeout: 30
  value: "initial"
EOF

		{
			package HotReload::App;
			use Object::Configure;

			sub new {
				my ($class, %args) = @_;
				my $config_dirs = delete $args{_config_dirs} || [];
				my $params = Object::Configure::configure($class, {
					config_file => 'hotreload.yml',
					config_dirs => $config_dirs,
					%args
				});
				my $self = bless $params, $class;
				Object::Configure::register_object($class, $self) if $params->{_config_file};
				return $self;
			}

			sub get_timeout { $_[0]->{timeout} }
			sub get_value { $_[0]->{value} }
		}

		my $app = HotReload::App->new(_config_dirs => [$temp_dir]);
		is($app->get_timeout, 30, 'Initial timeout');
		is($app->get_value, 'initial', 'Initial value');

		# Modify config file
		sleep(0.1);  # Ensure mtime changes
		create_test_config($temp_dir, 'hotreload.yml', <<'EOF');
---
HotReload__App:
  timeout: 60
  value: "updated"
EOF

		# Trigger reload
		my $count = Object::Configure::reload_config();
		ok($count >= 0, 'Reload executed');

		# Note: In-place update means the object's values should change
		# This test verifies the reload mechanism works
	}

	done_testing();
};

subtest 'Concurrency: Multiple objects registered for hot reload' => sub {
	my $temp_dir = tempdir(CLEANUP => 1);

	my $config = <<'EOF';
---
Concurrent__App:
  timeout: 30
EOF
	create_test_config($temp_dir, 'concurrent.yml', $config);

	{
		package Concurrent::App;
		use Object::Configure;

		sub new {
			my ($class, %args) = @_;
			my $config_dirs = delete $args{_config_dirs} || [];
			my $params = Object::Configure::configure($class, {
				config_file => 'concurrent.yml',
				config_dirs => $config_dirs,
				%args
			});
			my $self = bless $params, $class;
			Object::Configure::register_object($class, $self) if $params->{_config_file};
			return $self;
		}
	}

	# Create multiple instances
	my @apps;
	for (1..5) {
		push @apps, Concurrent::App->new(_config_dirs => [$temp_dir]);
	}

	# Verify all registered
	is(scalar(@apps), 5, 'Created 5 instances');

	# Verify they're all in the registry
	my $registry = $Object::Configure::_object_registry{'Concurrent::App'};
	ok(defined($registry), 'Registry exists for class');
	ok(scalar(@$registry) >= 5, 'At least 5 objects registered');

	# Reload should affect all
	my $count = Object::Configure::reload_config();
	ok($count >= 5, 'Reload affected multiple objects');

	# Cleanup
	delete $Object::Configure::_object_registry{'Concurrent::App'};

	done_testing();
};

subtest 'Spy: Verify Config::Abstraction is called correctly' => sub {
	my $temp_dir = tempdir(CLEANUP => 1);

	my $config = <<'EOF';
---
Spy__Test__App:
  timeout: 30
EOF
	create_test_config($temp_dir, 'spy.yml', $config);

	{
		package Spy::Test::App;
		use Object::Configure;

		sub new {
			my ($class, %args) = @_;
			my $config_dirs = delete $args{_config_dirs} || [];
			my $params = Object::Configure::configure($class, {
				config_file => 'spy.yml',
				config_dirs => $config_dirs,
				%args
			});
			return bless $params, $class;
		}
	}

	# Spy on Config::Abstraction::new using correct syntax
	my $spy = spy 'Config::Abstraction::new';

	my $app = Spy::Test::App->new(_config_dirs => [$temp_dir]);

	# Get captured calls
	my @calls = $spy->();

	# Verify Config::Abstraction was called
	ok(scalar(@calls) > 0, 'Config::Abstraction::new was called');

	# Verify it was called with config_file argument
	my $found_config_file = 0;
	for my $call (@calls) {
		# $call->[0] is method name, $call->[1] is invocant, rest are args
		my @args = @{$call}[2..$#{$call}];
		next unless @args;  # Skip if no args

		# Handle hashref argument (common in OO constructors)
		if (@args == 1 && ref($args[0]) eq 'HASH') {
			if ($args[0]{config_file} && $args[0]{config_file} =~ /spy\.yml$/) {
				$found_config_file = 1;
				last;
			}
		} elsif (@args % 2 == 0) {  # Even number of args - can be a hash
			my %args = @args;
			if ($args{config_file} && $args{config_file} =~ /spy\.yml$/) {
				$found_config_file = 1;
				last;
			}
		}
	}
	ok($found_config_file, 'Config::Abstraction called with correct config file');

	done_testing();
};

subtest 'Spy: Verify Log::Abstraction is initialized' => sub {
	# Spy on Log::Abstraction::new using correct syntax
	my $spy = spy 'Log::Abstraction::new';

	{
		package Spy::Logger::Test;
		use Object::Configure;

		sub new {
			my ($class, %args) = @_;
			my $params = Object::Configure::configure($class, { %args });
			return bless $params, $class;
		}
	}

	my $app = Spy::Logger::Test->new();

	# Get captured calls
	my @calls = $spy->();

	ok(scalar(@calls) >= 1, 'Log::Abstraction::new was called');

	# Verify logger was created with carp_on_warn parameter
	my $has_carp_on_warn = 0;
	for my $call (@calls) {
		# $call->[0] is method name, $call->[1] is invocant, rest are args
		my @args = @{$call}[2..$#{$call}];
		next unless @args;  # Skip if no args

		# Handle hashref argument (common in OO constructors)
		if (@args == 1 && ref($args[0]) eq 'HASH') {
			if (exists $args[0]{carp_on_warn}) {
				$has_carp_on_warn = 1;
				last;
			}
		} elsif (@args % 2 == 0) {  # Even number of args - can be a hash
			my %args = @args;
			if (exists $args{carp_on_warn}) {
				$has_carp_on_warn = 1;
				last;
			}
		}
	}
	ok($has_carp_on_warn, 'Logger initialized with carp_on_warn parameter');

	done_testing();
};

subtest 'End-to-end: Environment variable configuration' => sub {
	# Set environment variables
	local $ENV{'EnvVar__Test__timeout'} = 90;
	local $ENV{'EnvVar__Test__api_key'} = 'env_key_123';

	{
		package EnvVar::Test;
		use Object::Configure;

		sub new {
			my $class = shift;
			my $params = Object::Configure::configure($class, {
				timeout => 30,  # Default
				@_
			});
			return bless $params, $class;
		}
	}

	my $app = new_ok('EnvVar::Test');

	# Verify environment variables override defaults
	is($app->{timeout}, 90, 'Environment variable overrides default');
	is($app->{api_key}, 'env_key_123', 'Environment variable loaded');

	done_testing();
};

subtest 'Integration: Manual hot reload updates object properties' => sub {
	my $temp_dir = tempdir(CLEANUP => 1);

	# Create initial config
	my $config_path = create_test_config($temp_dir, 'manual_reload.yml', <<'EOF');
---
Manual__Reload__Test:
  timeout: 30
  value: "initial"
  status: "active"
EOF

	{
		package Manual::Reload::Test;
		use Object::Configure;

		sub new {
			my ($class, %args) = @_;
			my $config_dirs = delete $args{_config_dirs} || [];
			my $params = Object::Configure::configure($class, {
				config_file => 'manual_reload.yml',
				config_dirs => $config_dirs,
				%args
			});
			my $self = bless $params, $class;
			Object::Configure::register_object($class, $self) if $params->{_config_file};
			return $self;
		}
	}

	my $obj = Manual::Reload::Test->new(_config_dirs => [$temp_dir]);

	# Verify initial values
	is($obj->{timeout}, 30, 'Initial timeout');
	is($obj->{value}, 'initial', 'Initial value');
	is($obj->{status}, 'active', 'Initial status');

	# Modify config file
	sleep(0.2);  # Ensure mtime changes
	create_test_config($temp_dir, 'manual_reload.yml', <<'EOF');
---
Manual__Reload__Test:
  timeout: 60
  value: "updated"
  status: "reloaded"
EOF

	# Manually trigger reload
	my $count = Object::Configure::reload_config();
	ok($count >= 1, 'Reload executed and affected at least one object');

	# Verify object was updated in-place
	is($obj->{timeout}, 60, 'Timeout updated after reload');
	is($obj->{value}, 'updated', 'Value updated after reload');
	is($obj->{status}, 'reloaded', 'Status updated after reload');

	# Cleanup
	delete $Object::Configure::_object_registry{'Manual::Reload::Test'};

	done_testing();
};

subtest 'Integration: _on_config_reload hook is called' => sub {
	my $temp_dir = tempdir(CLEANUP => 1);

	# Create initial config
	create_test_config($temp_dir, 'hook_test.yml', <<'EOF');
---
Hook__Test__App:
  timeout: 30
  value: "initial"
EOF

	{
		package Hook::Test::App;
		use Object::Configure;

		sub new {
			my ($class, %args) = @_;
			my $config_dirs = delete $args{_config_dirs} || [];
			my $params = Object::Configure::configure($class, {
				config_file => 'hook_test.yml',
				config_dirs => $config_dirs,
				%args
			});
			my $self = bless $params, $class;
			$self->{_reload_count} = 0;
			$self->{_last_reload_config} = undef;
			Object::Configure::register_object($class, $self) if $params->{_config_file};
			return $self;
		}

		sub _on_config_reload {
			my ($self, $new_config) = @_;
			$self->{_reload_count}++;
			$self->{_last_reload_config} = $new_config;
		}
	}

	my $obj = Hook::Test::App->new(_config_dirs => [$temp_dir]);

	is($obj->{_reload_count}, 0, 'Hook not called yet');
	ok(!defined($obj->{_last_reload_config}), 'No reload config yet');

	# Modify config
	sleep(0.2);
	create_test_config($temp_dir, 'hook_test.yml', <<'EOF');
---
Hook__Test__App:
  timeout: 60
  value: "reloaded"
EOF

	# Trigger reload
	Object::Configure::reload_config();

	# Verify hook was called
	is($obj->{_reload_count}, 1, 'Hook called once');
	ok(defined($obj->{_last_reload_config}), 'Hook received new config');
	is(ref($obj->{_last_reload_config}), 'HASH', 'New config is hashref');
	is($obj->{_last_reload_config}{timeout}, 60, 'Hook received updated timeout');

	# Cleanup
	delete $Object::Configure::_object_registry{'Hook::Test::App'};

	done_testing();
};

subtest 'Integration: Syslog logger configuration' => sub {
	my $temp_dir = tempdir(CLEANUP => 1);

	# Create config with syslog logger
	my $config = <<'EOF';
---
Syslog__Test__App:
  timeout: 30
  logger:
    syslog: local0
    level: info
EOF
	create_test_config($temp_dir, 'syslog.yml', $config);

	{
		package Syslog::Test::App;
		use Object::Configure;

		sub new {
			my ($class, %args) = @_;
			my $config_dirs = delete $args{_config_dirs} || [];
			my $params = Object::Configure::configure($class, {
				config_file => 'syslog.yml',
				config_dirs => $config_dirs,
				%args
			});
			return bless $params, $class;
		}
	}

	my $app = Syslog::Test::App->new(_config_dirs => [$temp_dir]);

	# Verify logger was created
	ok(blessed($app->{logger}), 'Logger created');
	isa_ok($app->{logger}, 'Log::Abstraction');

	# Verify syslog configuration was applied
	# Note: We can't easily verify internal syslog setup without accessing
	# Log::Abstraction internals, but we can verify it was created without error
	ok(defined($app->{logger}), 'Syslog logger initialized');
	is($app->{timeout}, 30, 'Other config values loaded');

	done_testing();
};

subtest 'End-to-end: logger=NULL integration test' => sub {
	my $temp_dir = tempdir(CLEANUP => 1);

	# Create config without logger settings
	my $config = <<'EOF';
---
Null__Logger__Integration:
  timeout: 45
  api_key: "test123"
EOF
	create_test_config($temp_dir, 'nulllogger.yml', $config);

	{
		package Null::Logger::Integration;
		use Object::Configure;

		sub new {
			my ($class, %args) = @_;
			my $config_dirs = delete $args{_config_dirs} || [];
			my $params = Object::Configure::configure($class, {
				config_file => 'nulllogger.yml',
				config_dirs => $config_dirs,
				%args
			});
			return bless $params, $class;
		}

		sub has_logger {
			my $self = shift;
			return $self->{logger} ne 'NULL';
		}
	}

	# Test with logger=NULL
	my $app = Null::Logger::Integration->new(
		_config_dirs => [$temp_dir],
		logger => 'NULL'
	);

	# Verify logger is NULL
	is($app->{logger}, 'NULL', 'Logger is NULL as requested');
	ok(!$app->has_logger, 'has_logger returns false');

	# Verify other config still loaded
	is($app->{timeout}, 45, 'Config timeout loaded');
	is($app->{api_key}, 'test123', 'Config api_key loaded');

	done_testing();
};

# =============================================================================
# Env var precedence: env vars (level 4) override config file values (level 3)
# Validates the POD-documented precedence table end-to-end through Config::Abstraction.
# =============================================================================
subtest 'End-to-end: env var wins over config file value for the same key' => sub {
	my $temp_dir = tempdir(CLEANUP => 1);

	create_test_config($temp_dir, 'envprio.yml', <<'YAML');
---
EnvPrio__Test:
  timeout: 30
  source: config_file
YAML

	# timeout via env var should override config file's timeout: 30
	local %ENV;
	$ENV{'EnvPrio__Test__timeout'} = 999;

	my $result = Object::Configure::configure('EnvPrio::Test', {
		config_file => 'envprio.yml',
		config_dirs => [$temp_dir],
	});

	is($result->{timeout}, 999,         'Env var timeout overrides config-file timeout');
	is($result->{source}, 'config_file','Config-file-only key unaffected by unrelated env var');

	done_testing();
};

# =============================================================================
# GC: dead weak refs must be pruned from the registry by reload_config()
# Bug fix verified: grep { defined $_ } checked the ref-to-scalar (always truthy);
# fixed to grep { defined $$_ } which checks the weakened referent.
# =============================================================================
subtest 'GC: dead weak references are pruned from the registry on reload_config()' => sub {
	{
		package GC::Prune::Test;
		sub new { bless {}, shift }
	}

	my $temp_dir = tempdir(CLEANUP => 1);
	create_test_config($temp_dir, 'gc.yml', "---\nGC__Prune__Test:\n  k: v\n");

	# Create an object in a nested scope so it is eligible for GC when scope exits.
	{
		my $obj = bless {
			_config_file => File::Spec->catfile($temp_dir, 'gc.yml'),
		}, 'GC::Prune::Test';
		Object::Configure::register_object('GC::Prune::Test', $obj);
		# $obj goes out of scope here; the weakened registry ref becomes undef
	}

	# Trigger GC explicitly (Perl's ref-counting frees immediately in scalar scope).
	# reload_config() should detect the dead ref and prune it.
	Object::Configure::reload_config();

	my $reg = $Object::Configure::_object_registry{'GC::Prune::Test'};
	my $dead_pruned =
		!defined($reg) ||
		!@{ $reg } ||
		!grep { defined($$_) } @{ $reg };

	ok($dead_pruned, 'Dead weak refs pruned from registry after reload_config()');

	delete $Object::Configure::_object_registry{'GC::Prune::Test'};

	done_testing();
};

# =============================================================================
# Logger arrayref: messages are captured end-to-end through configure() + logger
# Verifies the full path: arrayref logger spec → Log::Abstraction → message captured.
# =============================================================================
subtest 'Integration: arrayref logger captures log output end-to-end' => sub {
	my @captured;

	# Arrayref logger: configure() stashes it before Config::Abstraction runs so no
	# site-local UNIVERSAL logger config can override it.
	# Use ->warn() rather than ->debug(): 'debug' has syslog-priority 7, which is above
	# the Log::Abstraction default threshold (warning = 4), so it would be silently dropped.
	my $result = Object::Configure::configure('Test::ArrayLogger', {
		logger => \@captured,
	});

	$result->{logger}->warn('hello from test');

	# Log::Abstraction stores { level => ..., message => ... } hashrefs in the array.
	ok(scalar(@captured) > 0, 'At least one log message captured');
	ok(
		grep({ ref($_) eq 'HASH' ? $_->{message} =~ /hello from test/i : $_ =~ /hello from test/i } @captured),
		'Correct message text captured in array'
	);

	done_testing();
};

# =============================================================================
# Logger isolation: two objects with separate arrayref loggers must not share output.
# Verifies that Log::Abstraction instances are independent (no singleton leakage).
# =============================================================================
subtest 'Concurrency: two objects with separate arrayref loggers do not share output' => sub {
	my @log_a;
	my @log_b;

	# Use arrayref loggers (stashed before config merge) and ->warn() (syslog priority 4,
	# always below the default threshold of 4) so messages are never filtered.
	my $obj_a = Object::Configure::configure('Test::IsolatedLogger::A', {
		logger => \@log_a,
	});
	my $obj_b = Object::Configure::configure('Test::IsolatedLogger::B', {
		logger => \@log_b,
	});

	$obj_a->{logger}->warn('message for A');
	$obj_b->{logger}->warn('message for B');

	# Log::Abstraction stores { level => ..., message => ... } hashrefs in the array.
	my $msg = sub { ref($_[0]) eq 'HASH' ? $_[0]->{message} : "$_[0]" };

	ok(grep({ $msg->($_) =~ /message for A/i } @log_a), 'A logger captured A message');
	ok(grep({ $msg->($_) =~ /message for B/i } @log_b), 'B logger captured B message');
	ok(!grep({ $msg->($_) =~ /message for B/i } @log_a), 'A logger did not receive B message');
	ok(!grep({ $msg->($_) =~ /message for A/i } @log_b), 'B logger did not receive A message');

	done_testing();
};

# =============================================================================
# 3-level deep inheritance merge order: UNIVERSAL < GrandParent < Parent < Child
# Validates that the deepest (child-most) config wins for overlapping keys, while
# unique keys from each level are preserved (no accidental overwrite).
# =============================================================================
subtest 'End-to-end: 3-level inheritance merge preserves correct priority order' => sub {
	my $temp_dir = tempdir(CLEANUP => 1);

	# UNIVERSAL: provides global_key and shared_key
	create_test_config($temp_dir, 'universal.yml', <<'YAML');
---
UNIVERSAL:
  global_key: from_universal
  shared_key: universal
YAML

	# GrandParent: overrides shared_key, adds gp_key
	create_test_config($temp_dir, 'my-gp.yml', <<'YAML');
---
My__GP:
  shared_key: grandparent
  gp_key: from_gp
YAML

	# Parent: overrides shared_key, adds parent_key
	create_test_config($temp_dir, 'my-parent.yml', <<'YAML');
---
My__Parent:
  shared_key: parent
  parent_key: from_parent
YAML

	# Child: overrides shared_key, adds child_key
	create_test_config($temp_dir, 'my-child.yml', <<'YAML');
---
My__Child:
  shared_key: child
  child_key: from_child
YAML

	{
		package My::GP;
		sub new { bless {}, shift }
	}
	{
		package My::Parent;
		use base 'My::GP';
		sub new { bless {}, shift }
	}
	{
		package My::Child;
		use base 'My::Parent';
		sub new { bless {}, shift }
	}

	my $result = Object::Configure::configure('My::Child', {
		config_file => 'my-child.yml',
		config_dirs => [$temp_dir],
	});

	# Child's shared_key wins over all ancestors
	is($result->{shared_key}, 'child',        'Child overrides shared_key from all ancestors');
	# Unique keys from each level are preserved
	is($result->{global_key}, 'from_universal', 'global_key inherited from UNIVERSAL');
	is($result->{gp_key},     'from_gp',       'gp_key inherited from GrandParent');
	is($result->{parent_key}, 'from_parent',   'parent_key inherited from Parent');
	is($result->{child_key},  'from_child',    'child_key from Child itself');

	done_testing();
};

# =============================================================================
# _config_file_stats tracking: after configure() loads a real file, the stats
# hash must contain a File::stat entry for that path (used for hot-reload change
# detection in _run_config_watcher).
# =============================================================================
subtest 'Integration: _config_file_stats populated after configure() with real file' => sub {
	my $temp_dir = tempdir(CLEANUP => 1);
	my $config_path = create_test_config($temp_dir, 'stats.yml',
		"---\nStats__Test:\n  k: v\n");

	# Clear any prior state from earlier subtests
	%Object::Configure::_config_file_stats = ();

	# Pass the absolute path directly so -r $config_file is true and configure()
	# populates _config_file_stats via the primary-file branch (not the fallback
	# directory scan, which does not update the stats hash).
	Object::Configure::configure('Stats::Test', {
		config_file => $config_path,
	});

	my $tracked = scalar keys %Object::Configure::_config_file_stats;
	ok($tracked > 0, '_config_file_stats has at least one entry after configure()');

	my ($tracked_path) = grep { /stats\.yml$/ } keys %Object::Configure::_config_file_stats;
	ok(defined($tracked_path), 'stats.yml path is tracked in _config_file_stats');

	done_testing();
};

# =============================================================================
# Security E2E: path-traversal and invalid class name are rejected at the
# constructor level — i.e., the full class-constructor → configure() call path.
# =============================================================================
subtest 'Security E2E: invalid class and traversal path rejected in constructor workflow' => sub {
	{
		package Security::E2E::Good;
		use Object::Configure;
		sub new {
			my ($class, %args) = @_;
			return bless Object::Configure::configure($class, \%args), $class;
		}
	}

	# The class name passed to configure() is the Perl package name — it is always
	# developer-controlled.  But instantiate() accepts a class name from params.
	# Verify that a hostile class string is rejected before any config I/O.
	throws_ok {
		Object::Configure::instantiate(class => "Hostile\nInjection", timeout => 5);
	} qr/configure: invalid class name/,
		'instantiate() with newline in class name rejected by configure()';

	# Path traversal in config_file must be rejected even inside a constructor.
	throws_ok {
		Object::Configure::configure('Security::E2E::Good', {
			config_file => '../../etc/passwd',
		});
	} qr/config_file contains path traversal sequences/,
		'configure() rejects traversal path in full constructor workflow';

	done_testing();
};

subtest 'Integration: Signal handler chaining' => sub {
	SKIP: {
		skip 'Signal handlers not supported on Windows', 1 if $^O eq 'MSWin32';

		# Save original handler
		my $original = $SIG{USR1} || 'DEFAULT';

		# Set a custom handler
		my $custom_called = 0;
		$SIG{USR1} = sub { $custom_called = 1 };

		# Register an object (which installs Object::Configure's handler)
		{
			package SignalChain::Test;
			sub new { bless {}, shift }
		}

		my $obj = bless {}, 'SignalChain::Test';
		Object::Configure::register_object('SignalChain::Test', $obj);

		# Verify handler was replaced
		isnt($SIG{USR1}, $original, 'Signal handler changed');

		# Get handler info
		my $info = Object::Configure::get_signal_handler_info();
		ok($info->{hot_reload_active}, 'Hot reload active after registration');

		# Restore
		Object::Configure::restore_signal_handlers();

		# Cleanup
		delete $Object::Configure::_object_registry{'SignalChain::Test'};
		$SIG{USR1} = $original;
	}

	done_testing();
};

# #############################################################################
# CROSS-MODULE WORKFLOWS UNDER STRESS
#
# Object::Configure sits between the caller, Config::Abstraction (files and
# environment), Log::Abstraction (logging) and the OS (filesystem, fork,
# signals).  The subtests below exercise whole workflows across those
# boundaries: missing optional parsers, permission drops, misbehaving
# collaborators, many objects at once, and first-time users who know none
# of the conventions.
# #############################################################################

Readonly my %ITEST => (
	windows        => 'MSWin32',
	idle_interval  => 3600,	# watcher interval that never fires by itself
	watch_interval => 1,	# shortest interval the watcher accepts
	signal_wait    => 6,	# seconds to wait for a watcher signal
	poll_step      => 0.1,	# seconds between checks while waiting
	latency        => 0.3,	# seconds of injected collaborator latency
	latency_slack  => 2,	# seconds allowed on top of the injected latency
	instances      => 5,	# objects created at once in the concurrency tests
	repeat         => 3,	# calls in the repeated-call tests

	# Parsers Config::Abstraction loads on demand for the formats
	# Object::Configure searches (.yml .yaml .json .conf)
	optional_parsers => [ qw(YAML::XS JSON::Parse TOML::Tiny Config::IniFiles Config::Auto Config::General) ],
);

Readonly my %IMSG => (
	cant_load     => q{Warning: Can't load configuration from },
	no_settings   => ': no settings could be read (is a parser for this format installed?)',
	reload_failed => 'Failed to reload config for object: ',
	dirs_array    => 'Object::Configure: configure: config_dirs must be an array reference',
);

# State dumps only under prove -v
sub verbose_diag { diag(@_) if $ENV{TEST_VERBOSE}; return; }

# Poll $cond until true or $limit seconds pass (signals cut each sleep short)
sub wait_until {
	my ($cond, $limit) = @_;
	my $deadline = Time::HiRes::time() + $limit;
	until($cond->()) {
		return 0 if Time::HiRes::time() > $deadline;
		sleep($ITEST{poll_step});
	}
	return 1;
}

# Run a Perl script in a clean child process that sees this test's @INC,
# optionally with some modules hidden.  Returns the child's "key<TAB>value..."
# output lines, read back from a file (portable: no list-form pipe opens).
sub run_child {
	my ($script, $hidden, @args) = @_;
	my $out = File::Spec->catfile(tempdir(CLEANUP => 1), 'child.out');
	local $ENV{PERL5LIB} = join($Config{path_sep}, grep { !ref } @INC);
	my @hide = @{$hidden} ? ('-MTest::Without::Module=' . join(',', @{$hidden})) : ();

	system($^X, @hide, $script, $out, @args) == 0
		or return [ "child\tfailed\t$?" ];
	open(my $fh, '<', $out) or return [ "child\tno-output\t$!" ];
	chomp(my @lines = <$fh>);
	close($fh);
	return \@lines;
}

# A user's own class written the documented way: configure() in new(),
# register for hot reload when a file was loaded
{
	package ITest::Service;
	sub new {
		my ($class, %args) = @_;
		my $self = bless Object::Configure::configure($class, \%args), $class;
		Object::Configure::register_object($class, $self) if $self->{_config_file};
		return $self;
	}

	package ITest::Service::Child;
	our @ISA = ('ITest::Service');

	package ITest::Other;
	our @ISA = ('ITest::Service');
}

# =============================================================================
# Optional parsers: every combination present/absent
# =============================================================================

# Strategy: Object::Configure documents YAML, JSON and conf files, and
# Config::Abstraction reads them with parsers it loads only if installed.
# For every combination of the installed optional parsers being hidden, a
# fresh child process configures one class per format.  Whatever is
# missing, configure() must never die, must keep the caller's values and
# must not emit "uninitialized" warnings; each format must load whenever
# the parser it needs is present.  Before 0.27 a .conf file with no usable
# parser made configure() crash ("Can't use string as a HASH ref").
subtest 'Optional parsers: every present/absent combination degrades gracefully' => sub {
	my $dir = tempdir(CLEANUP => 1);
	create_test_config($dir, 'fmt-yaml.yml',   "---\nFmt__Yaml:\n  source: yaml\n");
	create_test_config($dir, 'fmt-json.json',  qq({"Fmt__Json":{"source":"json"}}\n));
	create_test_config($dir, 'fmt-conf.conf',  "[Fmt__Conf]\nsource=conf\n");
	create_test_config($dir, 'fmt-colon.conf', "Fmt__Colon:\n  source: colon\n");

	my $script = create_test_config($dir, 'matrix-child.pl', <<'CHILD');
use strict;
use warnings;
use Object::Configure;

my ($out, $dir, @parsers) = @ARGV;
my $uninit = 0;
local $SIG{__WARN__} = sub { $uninit++ if $_[0] =~ /uninitialized/ };

open(my $fh, '>', $out) or die "$out: $!";
foreach my $case (['Fmt::Yaml', 'fmt-yaml.yml'], ['Fmt::Json', 'fmt-json.json'],
		['Fmt::Conf', 'fmt-conf.conf'], ['Fmt::Colon', 'fmt-colon.conf']) {
	my ($class, $file) = @{$case};
	my $p = eval { Object::Configure::configure($class, { config_file => "$dir/$file", mine => 1 }) };
	(my $err = $@ // '') =~ s/\s+/ /g;
	print {$fh} join("\t", 'result', $class, ($@ ? 'died' : 'ok'),
		($p && $p->{mine}) // '', ($p && $p->{source}) // '', $err), "\n";
}
foreach my $parser (@parsers) {
	print {$fh} join("\t", 'avail', $parser, (eval "require $parser; 1") ? 1 : 0), "\n";
}
print {$fh} "uninit\t$uninit\n";
close($fh);
CHILD

	# Only parsers installed here can be hidden; absent ones are absent in every run
	my @installed = grep { my $m = $_; eval "require $m; 1" } @{ $ITEST{optional_parsers} };
	my $combos = 2 ** scalar(@installed);
	verbose_diag("installed optional parsers: @installed ($combos combinations)");

	# Which parser each fixture needs, and the value it carries when loaded
	my %needs = (
		'Fmt::Yaml'  => [ 'YAML::XS',         'yaml'  ],
		'Fmt::Conf'  => [ 'Config::IniFiles', 'conf'  ],
		'Fmt::Colon' => [ 'YAML::XS',         'colon' ],
	);

	my @json_without_yaml;
	foreach my $mask (0 .. $combos - 1) {
		my @hidden = map { $installed[$_] } grep { $mask & (1 << $_) } 0 .. $#installed;
		my $label  = @hidden ? "without @hidden" : 'all installed parsers present';
		my $lines  = run_child($script, \@hidden, $dir, @{ $ITEST{optional_parsers} });

		my (%result, %avail, $uninit, @problems);
		foreach my $line (@{$lines}) {
			my ($kind, @f) = split /\t/, $line, -1;
			if($kind eq 'result') {
				$result{$f[0]} = { status => $f[1], mine => $f[2], source => $f[3], error => $f[4] };
			} elsif($kind eq 'avail') {
				$avail{$f[0]} = $f[1];
			} elsif($kind eq 'uninit') {
				$uninit = $f[0];
			} else {
				push @problems, "child: @f";
			}
		}

		foreach my $class (sort keys %result) {
			my $r = $result{$class};
			push @problems, "$class died: $r->{error}" if $r->{status} ne 'ok';
			push @problems, "$class lost the caller's value" if $r->{mine} ne '1';
			if(my $need = $needs{$class}) {
				my ($parser, $value) = @{$need};
				push @problems, "$class not loaded although $parser is present"
					if $avail{$parser} && $r->{source} ne $value;
			}
		}
		push @problems, 'expected 4 results, got ' . scalar(keys %result) if keys(%result) != 4;
		push @problems, "$uninit uninitialized-value warning(s)" if $uninit;

		# .json is read with JSON::MaybeXS, a hard dependency, so it should load
		# in every combination; tracked separately (see the TODO below)
		push @json_without_yaml, $label
			if $result{'Fmt::Json'} && $result{'Fmt::Json'}{source} ne 'json' && !$avail{'YAML::XS'};
		push @problems, 'Fmt::Json not loaded'
			if $result{'Fmt::Json'} && $result{'Fmt::Json'}{source} ne 'json' && $avail{'YAML::XS'};

		ok(!@problems, $label) or diag(join("\n", @problems));
	}

	TODO: {
		local $TODO = 'Config::Abstraction 0.43 misreads .json files when YAML::XS is not installed';
		ok(!@json_without_yaml, '.json loads whatever optional parsers are missing')
			or verbose_diag("combinations: @json_without_yaml");
	}

	done_testing();
};

# =============================================================================
# Environmental permission drops
# =============================================================================

# Strategy: take search permission away from directories the workflow
# touches.  A locked entry in config_dirs must be skipped in favour of the
# next directory; a config_file inside a locked directory must fail with a
# clear EACCES croak without poisoning later calls; and a registered object
# whose file becomes unreachable must ride out a reload unchanged, then pick
# up edits once access returns.
subtest 'Permission drops: unsearchable directories in config and reload workflows' => sub {
	eval { require Test::Permissions; 1 }
		or plan skip_all => 'Test::Permissions not installed';
	my $root = tempdir(CLEANUP => 1);
	plan skip_all => 'chmod cannot make a directory unsearchable here'
		unless Test::Permissions::can_revoke_search($root);

	my $locked = File::Spec->catdir($root, 'locked');
	my $open   = File::Spec->catdir($root, 'open');
	mkdir($_) or die "mkdir $_: $!" for ($locked, $open);
	my $locked_file = create_test_config($locked, 'i-test-perm.yml', "---\nITest__Perm:\n  where: locked\nITest__Service:\n  where: locked\n");
	create_test_config($open, 'i-test-perm.yml', "---\nITest__Perm:\n  where: open\nITest__Service:\n  where: open\n");

	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	my $eacces = do { local $! = EACCES; "$!" };

	Test::Permissions::with_revoked(search => $locked, sub {
		my $obj = ITest::Service->new(config_file => 'i-test-perm.yml', config_dirs => [ $locked, $open ]);
		is($obj->{where}, 'open', 'locked config_dirs entry skipped, next directory used');

		throws_ok { Object::Configure::configure('ITest::Perm', { config_file => $locked_file }) }
			qr/\AITest::Perm: \Q$locked_file\E: \Q$eacces\E at /, 'file in a locked directory: clear EACCES croak';

		my $after = Object::Configure::configure('ITest::Perm', { config_file => 'i-test-perm.yml', config_dirs => [$open] });
		is($after->{where}, 'open', 'a failed call does not poison the next one');
	});

	# Hot reload across a permission drop and recovery
	local %Object::Configure::_object_registry = ();
	my $obj = ITest::Service->new(config_file => $locked_file);
	is($obj->{where}, 'locked', 'loaded while accessible');

	create_test_config($locked, 'i-test-perm.yml', "---\nITest__Perm:\n  where: edited\nITest__Service:\n  where: edited\n");
	my $count = Test::Permissions::with_revoked(search => $locked, sub { Object::Configure::reload_config() });
	is($count, 0, 'reload with the directory locked: nothing reloaded');
	is($obj->{where}, 'locked', 'object keeps its last good values');

	is(Object::Configure::reload_config(), 1, 'access restored: reload succeeds');
	is($obj->{where}, 'edited', 'and picks up the edit');
	is(scalar(@warnings), 0, 'no warnings anywhere in the workflow') or diag(@warnings);

	done_testing();
};

# Strategy: point a file logger into a directory without create permission.
# Configuring, logging and reloading must all keep working - a log sink is
# never allowed to take the application down.  Ideally the failure would
# also be reported; Log::Abstraction does not do that yet, so that part is
# a TODO rather than a silent omission.
subtest 'Permission drops: file logger in a directory without create permission' => sub {
	eval { require Test::Permissions; 1 }
		or plan skip_all => 'Test::Permissions not installed';
	my $root = tempdir(CLEANUP => 1);
	plan skip_all => 'chmod cannot stop file creation here'
		unless Test::Permissions::can_revoke_create($root);

	my $no_create = File::Spec->catdir($root, 'no-create');
	mkdir($no_create) or die "mkdir $no_create: $!";
	my $log_file = File::Spec->catfile($no_create, 'app.log');
	my $cfg = create_test_config($root, 'i-test-log.yml',
		"---\nITest__Log:\n  k: v\n  logger:\n    file: $log_file\n    level: debug\n");

	local %Object::Configure::_object_registry = ();
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };

	Test::Permissions::with_revoked(create => $no_create, sub {
		my $obj;
		lives_ok { $obj = ITest::Service->new(config_file => $cfg) } 'configure() with an uncreatable log file';
		lives_ok { $obj->{logger}->info('hello'); $obj->{logger}->warn('careful') } 'logging does not die';
		is(Object::Configure::reload_config(), 1, 'reload still succeeds (and logs best-effort)');
		ok(!-e $log_file, 'no log file appeared');
	});
	verbose_diag("warnings: @warnings");

	TODO: {
		local $TODO = 'Log::Abstraction does not report a log file it cannot open';
		ok(scalar(@warnings), 'the logging failure is reported');
	}

	done_testing();
};

# =============================================================================
# Subsystem sabotage
# =============================================================================

# Strategy: spy on Config::Abstraction (no behaviour change) while a child
# class with base and child files is configured: exactly one constructor
# call per file, each with that file and that class's env prefix.  Then add
# latency to the same collaborator: configure() must take roughly the
# injected time per file - no retries, no hang.
subtest 'Sabotage: Config::Abstraction calls are exact, and latency is not amplified' => sub {
	my $dir   = tempdir(CLEANUP => 1);
	my $base  = create_test_config($dir, 'itest-service.yml', "---\nITest__Service:\n  tier: base\n");
	my $child = create_test_config($dir, 'itest-service-child.yml', "---\nITest__Service__Child:\n  leaf: child\n");
	local %Object::Configure::_object_registry = ();

	my $spy = spy('Config::Abstraction', 'new');
	my $obj = ITest::Service::Child->new(config_file => $child);
	my @calls = $spy->();
	restore_all();

	my %seen = map {
		my (undef, undef, %args) = @{$_};
		($args{config_file} // 'env-only') => $args{env_prefix};
	} @calls;
	verbose_diag(explain(\%seen));
	is(scalar(@calls), 2, 'one Config::Abstraction->new per file');
	is($seen{$base},  'ITest__Service__',        'base file with the base env prefix');
	is($seen{$child}, 'ITest__Service__Child__', 'child file with the child env prefix');
	is_deeply([ @{$obj}{qw(tier leaf)} ], [qw(base child)], 'both files merged');

	my $real_new = \&Config::Abstraction::new;
	my $calls = 0;
	my $guard = mock_scoped('Config::Abstraction', 'new', sub {
		$calls++;
		sleep($ITEST{latency});
		return $real_new->(@_);
	});
	my $started = Time::HiRes::time();
	ITest::Service::Child->new(config_file => $child);
	my $elapsed = Time::HiRes::time() - $started;

	is($calls, 2, 'latency does not trigger retries');
	cmp_ok($elapsed, '<', 2 * $ITEST{latency} + $ITEST{latency_slack}, 'elapsed time tracks the injected latency');

	done_testing();
};

# Strategy: make the child's file time out inside Config::Abstraction (the
# base file still loads).  configure() must fail fast with the upstream
# exception unchanged, and nothing may be left behind that breaks the next
# call once the collaborator recovers (no cascading failure).
subtest 'Sabotage: upstream timeout fails fast and does not cascade' => sub {
	my $dir   = tempdir(CLEANUP => 1);
	create_test_config($dir, 'itest-service.yml', "---\nITest__Service:\n  tier: base\n");
	my $child = create_test_config($dir, 'itest-service-child.yml', "---\nITest__Service__Child:\n  leaf: child\n");
	local %Object::Configure::_object_registry = ();

	my $real_new = \&Config::Abstraction::new;
	{
		my $guard = mock_scoped('Config::Abstraction', 'new', sub {
			my ($class, %args) = @_;
			die "upstream timeout\n" if ($args{config_file} // '') eq $child;
			return $real_new->(@_);
		});
		my $started = Time::HiRes::time();
		throws_ok { ITest::Service::Child->new(config_file => $child) }
			qr/\Aupstream timeout\n\z/, 'timeout propagates unchanged';
		cmp_ok(Time::HiRes::time() - $started, '<', $ITEST{latency_slack}, 'and promptly');
	}
	ok(!%Object::Configure::_object_registry, 'no half-built object registered');

	my $obj = ITest::Service::Child->new(config_file => $child);
	is_deeply([ @{$obj}{qw(tier leaf)} ], [qw(base child)], 'next call, after recovery, is complete');

	done_testing();
};

# Strategy: have Config::Abstraction hand back payloads that are not a hash
# of settings - the shapes a buggy or partly-installed parser stack can
# produce.  configure() must warn with the documented message, keep the
# caller's values and carry on; reload must leave a live object alone and
# still reload the others.
subtest 'Sabotage: malformed payloads from Config::Abstraction' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $cfg = create_test_config($dir, 'i-test-payload.yml', "---\nITest__Payload:\n  k: file\n");
	my $ok_cfg = create_test_config($dir, 'i-test-healthy.yml', "---\nITest__Healthy:\n  k: new\n");

	foreach my $payload ('', 'garbage', [ 1, 2 ], \'scalar', bless({}, 'Not::Settings'), undef) {
		my $label = ref($payload) || (defined($payload) ? "'$payload'" : 'undef');
		my $guard = mock_scoped('Config::Abstraction', 'merge_defaults', sub { return $payload });

		my @warnings;
		local $SIG{__WARN__} = sub { push @warnings, @_ };
		my $result;
		lives_ok { $result = Object::Configure::configure('ITest::Payload', { config_file => $cfg, mine => 1 }) }
			"payload $label: configure() lives";
		is($result->{mine}, 1, "payload $label: caller value kept");
		like($warnings[0] // '', qr/\A\Q$IMSG{cant_load}$cfg$IMSG{no_settings}\E/, "payload $label: documented warning");
	}

	# Reload: one object gets garbage, its neighbour must still be reloaded
	local %Object::Configure::_object_registry = ();
	my $victim  = bless { _config_file => $cfg,    k => 'old' }, 'ITest::Payload';
	my $healthy = bless { _config_file => $ok_cfg, k => 'old' }, 'ITest::Healthy';
	Object::Configure::register_object(ref($_), $_) for ($victim, $healthy);

	my $real_merge = \&Config::Abstraction::merge_defaults;
	my $guard = mock_scoped('Config::Abstraction', 'merge_defaults', sub {
		my ($self, %args) = @_;
		return '' if $args{section} eq 'ITest__Payload';
		return $real_merge->(@_);
	});
	my $count = Object::Configure::reload_config();
	is($count, 1, 'only the healthy object counted');
	is($victim->{k},  'old', 'garbage payload left the object alone');
	is($healthy->{k}, 'new', 'neighbour reloaded regardless');

	done_testing();
};

# Strategy: real malformed files, no mocks.  However the parsers react,
# configure() must not die and the caller's values must survive.
subtest 'Sabotage: malformed JSON and YAML files on disk' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my %files = (
		'ITest::BadJson' => create_test_config($dir, 'bad.json', qq({"ITest__BadJson": {"k": \n)),
		'ITest::BadYaml' => create_test_config($dir, 'bad.yml',  "---\nITest__BadYaml:\n  k: [unclosed\n  : :\n"),
	);
	local $SIG{__WARN__} = sub { verbose_diag("warning: @_") };

	foreach my $class (sort keys %files) {
		my $result;
		lives_ok { $result = Object::Configure::configure($class, { config_file => $files{$class}, mine => 1 }) }
			"$class: configure() lives";
		is($result->{mine}, 1, "$class: caller value kept");
	}

	done_testing();
};

# Strategy: break Log::Abstraction two ways.  A logger whose sink dies must
# not make a reload count as failed (the settings are already applied; that
# used to be reported as "Failed to reload").  A logger that cannot even be
# built fails configure() fast with its own exception, and the next call
# works once it recovers.
subtest 'Sabotage: Log::Abstraction failures do not cascade' => sub {
	{
		package ITest::DeadSink;
		sub new  { return bless {}, shift }
		sub info { die "log sink down\n" }
	}
	my $dir = tempdir(CLEANUP => 1);
	my $cfg = create_test_config($dir, 'i-test-sink.yml', "---\nITest__Sink:\n  k: new\n");
	local %Object::Configure::_object_registry = ();

	my $obj = bless { _config_file => $cfg, k => 'old', logger => ITest::DeadSink->new }, 'ITest::Sink';
	Object::Configure::register_object('ITest::Sink', $obj);
	my @warnings;
	{
		local $SIG{__WARN__} = sub { push @warnings, @_ };
		is(Object::Configure::reload_config(), 1, 'dead log sink: reload still counted');
	}
	is($obj->{k}, 'new', 'settings applied');
	ok(!grep({ /\A\Q$IMSG{reload_failed}\E/ } @warnings), 'not reported as a failed reload');

	{
		my $guard = mock_scoped('Log::Abstraction', 'new', sub { die "logger timed out\n" });
		throws_ok { Object::Configure::configure('ITest::NoLogger', {}) }
			qr/\Alogger timed out\n\z/, 'logger construction failure propagates unchanged';
	}
	isa_ok(Object::Configure::configure('ITest::NoLogger', {})->{logger}, 'Log::Abstraction',
		'next call after recovery');

	done_testing();
};

# =============================================================================
# Concurrency: many independent objects
# =============================================================================

# Strategy: build several objects through new() at once - different
# classes, the same class from different files, the same file twice - each
# with its own arrayref logger.  Settings, nested settings and log output
# must stay with their own object.
subtest 'Concurrency: independent objects from new() do not interfere' => sub {
	my $dir = tempdir(CLEANUP => 1);
	local %Object::Configure::_object_registry = ();

	my (@objects, @logs);
	foreach my $n (1 .. $ITEST{instances}) {
		my $file = create_test_config($dir, "svc-$n.yml",
			"---\nITest__Service:\n  id: $n\n  nested:\n    level: $n\n");
		push @logs, [];
		push @objects, new_ok('ITest::Service' => [ config_file => $file, logger => $logs[-1] ]);
	}
	my $twin = new_ok('ITest::Service' => [ config_file => File::Spec->catfile($dir, 'svc-1.yml') ]);

	$_->{logger}->warn("from $_->{id}") for @objects;
	$objects[0]{nested}{level} = 'tampered';

	foreach my $n (1 .. $ITEST{instances}) {
		my $obj = $objects[$n - 1];
		is($obj->{id}, $n, "object $n kept its own id");
		is(scalar(@{ $logs[$n - 1] }), 1, "object $n logged only to its own array");
		like($logs[$n - 1][0]{message} // '', qr/from $n\b/, "object $n log line is its own");
		is($obj->{nested}{level}, $n, "object $n nested settings untouched") if $n > 1;
	}
	is($twin->{nested}{level}, 1, 'same file, separate object: nested settings not shared');
	returns_ok($twin, { type => 'object' }, 'new() returns an object');

	done_testing();
};

# Strategy: the real hot-reload loop with several objects across two
# classes.  Editing one class's file must update every object of that
# class - and nothing else - through an actual watcher signal.
subtest 'Concurrency: hot reload updates exactly the objects whose file changed' => sub {
	plan skip_all => 'Hot reload is not supported on Windows' if $^O eq $ITEST{windows};

	my $dir = tempdir(CLEANUP => 1);
	my $svc_file   = create_test_config($dir, 'conc-svc.yml',   "---\nITest__Service:\n  v: one\n");
	my $other_file = create_test_config($dir, 'conc-other.yml', "---\nITest__Other:\n  v: one\n");

	local %Object::Configure::_object_registry   = ();
	local %Object::Configure::_config_watchers   = ();
	local %Object::Configure::_config_file_stats = ();
	local $Object::Configure::_original_usr1_handler;
	local $SIG{USR1} = 'DEFAULT';

	my @svc   = map { ITest::Service->new(config_file => $svc_file) } 1 .. $ITEST{instances};
	my $other = ITest::Other->new(config_file => $other_file);

	my $reloads = 0;
	my $pid = Object::Configure::enable_hot_reload(
		interval => $ITEST{watch_interval},
		callback => sub { $reloads++ },
	);
	my $ok = eval {
		returns_ok($pid, { type => 'integer', min => 1 }, 'watcher started');
		create_test_config($dir, 'conc-svc.yml', "---\nITest__Service:\n  v: two-longer\n");
		ok(wait_until(sub { $reloads }, $ITEST{signal_wait}), 'watcher signalled a reload');
		is_deeply([ map { $_->{v} } @svc ], [ ('two-longer') x $ITEST{instances} ], 'every object of the edited class updated');
		is($other->{v}, 'one', 'the other class untouched');
		1;
	};
	my $err = $@;
	Object::Configure::disable_hot_reload();	# always: never leave a watcher behind
	fail("unexpected exception: $err") unless $ok;
	ok(!kill(0, $pid), 'watcher reaped');

	done_testing();
};

# =============================================================================
# Zero-assumption first-time users
# =============================================================================

# Strategy: a brand-new process with no config files, no registrations and
# no handlers, calling the public entry points in an unhelpful order:
# reload before anything exists, restore and disable before enable, then
# minimal calls with every optional argument omitted.  Every call must give
# a safe default and the whole run must be warning-free.
subtest 'First-time user: public entry points in any order, from a clean process' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $script = create_test_config($dir, 'first-time.pl', <<'CHILD');
use strict;
use warnings;
use Object::Configure;

my ($out, $windows) = @ARGV;
my @warnings;
local $SIG{__WARN__} = sub { push @warnings, @_ };

{
	package First::Thing;
	sub new { my ($class, $args) = @_; return bless { %{$args} }, $class; }
}

my %r;
$r{reload_before_anything} = Object::Configure::reload_config();
my $info = Object::Configure::get_signal_handler_info();
$r{info_inactive} = (!$info->{hot_reload_active} && !defined($info->{watcher_pid})
	&& !defined($info->{original_usr1})) ? 1 : 0;
$r{restore_before_register} = scalar(my @restored = Object::Configure::restore_signal_handlers());
$r{disable_before_enable}   = scalar(my @disabled = Object::Configure::disable_hot_reload());

my $min = Object::Configure::configure('First::Min');
$r{configure_one_arg} = (ref($min) eq 'HASH' && ref($min->{logger})
	&& !exists($min->{_config_file})) ? 1 : 0;

my $thing = Object::Configure::instantiate(class => 'First::Thing');
$r{instantiate_class_only} = (ref($thing) eq 'First::Thing') ? 1 : 0;
Object::Configure::register_object('First::Thing', $thing);
$r{reload_without_files} = Object::Configure::reload_config();

if($^O eq $windows) {
	$r{enable_disable_cycle} = 1;
} else {
	my $pid = Object::Configure::enable_hot_reload();
	Object::Configure::disable_hot_reload();
	$r{enable_disable_cycle} = ($pid && !kill(0, $pid)) ? 1 : 0;
}
Object::Configure::restore_signal_handlers();
$r{warnings} = scalar(@warnings);

open(my $fh, '>', $out) or die "$out: $!";
print {$fh} map { "$_\t$r{$_}\n" } sort keys %r;
print {$fh} map { "warning\t$_" } @warnings;
close($fh);
CHILD

	my %got = map { split(/\t/, $_, 2) } grep { !/^warning\t/ } @{ run_child($script, [], $ITEST{windows}) };
	verbose_diag(explain(\%got));
	is_deeply(\%got, {
		reload_before_anything  => 0,
		info_inactive           => 1,
		restore_before_register => 0,
		disable_before_enable   => 0,
		configure_one_arg       => 1,
		instantiate_class_only  => 1,
		reload_without_files    => 0,
		enable_disable_cycle    => 1,
		warnings                => 0,
	}, 'every entry point safe, in any order, warning-free');

	done_testing();
};

# Strategy: the raw inputs a newcomer actually types.  An empty config_dirs
# list must fail as helpfully as no list at all (it used to load nothing,
# silently); a single directory given as a string must be named as the
# mistake; and a trailing slash or a repeated directory must still find
# the file exactly once.
subtest 'First-time user: unnormalised and minimal inputs' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $path = create_test_config($dir, 'i-test-raw.yml', "---\nITest__Raw:\n  k: v\n");
	my $missing = File::Spec->catfile($dir, 'missing.yml');

	throws_ok { Object::Configure::configure('ITest::Raw', { config_file => $missing, config_dirs => [] }) }
		qr/\AITest::Raw: \Q$missing\E: /, 'empty config_dirs: helpful croak, as with none';
	throws_ok { Object::Configure::configure('ITest::Raw', { config_file => 'i-test-raw.yml', config_dirs => $dir }) }
		qr/\A\Q$IMSG{dirs_array}\E at /, 'directory as a string: named as the mistake';

	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	my $result = Object::Configure::configure('ITest::Raw', {
		config_file => 'i-test-raw.yml',
		config_dirs => [ "$dir/", $dir, "$dir/" ],
	});
	is($result->{k}, 'v', 'found through a trailing-slash, repeated directory list');
	is(scalar(@{ $result->{_config_files} }), 1, 'loaded exactly once');
	is(scalar(@warnings), 0, 'no warnings') or diag(@warnings);

	done_testing();
};

# Strategy: call the same entry points repeatedly, as a long-running
# program does.  Results must be identical each time, per-call state must
# not accumulate, and registrations must vanish with their objects.
subtest 'First-time user: repeated calls are stable and do not accumulate state' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $cfg = create_test_config($dir, 'i-test-repeat.yml', "---\nITest__Repeat:\n  k: v\n");
	local %Object::Configure::_object_registry = ();

	my @results = map { Object::Configure::configure('ITest::Repeat', { config_file => $cfg }) } 1 .. $ITEST{repeat};
	my $stats_size = scalar(keys %Object::Configure::_config_file_stats);
	Object::Configure::configure('ITest::Repeat', { config_file => $cfg }) for 1 .. $ITEST{repeat};

	is_deeply([ map { $_->{k} } @results ], [ ('v') x $ITEST{repeat} ], 'same answer every time');
	is(scalar(keys %Object::Configure::_config_file_stats), $stats_size, 'watched-file table does not grow');

	{
		my @objects = map { ITest::Service->new(config_file => $cfg) } 1 .. $ITEST{repeat};
		is(scalar(@{ $Object::Configure::_object_registry{'ITest::Service'} }), $ITEST{repeat},
			'one registration per object (push semantics)');
	}
	is(Object::Configure::reload_config(), 0, 'objects gone: nothing to reload');
	ok(!exists $Object::Configure::_object_registry{'ITest::Service'}, 'and their registrations pruned');

	done_testing();
};

# #############################################################################
# SIGUSR1 daisy chaining, end to end: real signals, real files, and child
# processes for the teardown that happens at program exit.
# #############################################################################

# A third-party class configured through instantiate()
{
	package Chain::Widget;	## no critic (ProhibitMultiplePackages)
	sub new { my ($class, $params) = @_; return bless { %{$params} }, $class }
}

# Strategy: the program's own SIGUSR1 handler exists before any object is
# registered.  After instantiate() registers an object, a real signal (sent
# to ourselves) must both reload the edited config file AND reach the
# program's handler.  Then a third party installs a handler on top of ours
# that chains to us, as well-behaved code does: one signal must reach all
# three.
subtest 'Daisy chain: a real SIGUSR1 reloads config and reaches every handler' => sub {
	plan skip_all => 'SIGUSR1 not available on Windows' if $^O eq $ITEST{windows};

	my $dir  = tempdir(CLEANUP => 1);
	my $path = create_test_config($dir, 'chain-widget.yml', "---\nChain__Widget:\n  colour: red\n");

	my @seen;
	local $SIG{USR1} = sub { push @seen, "program:$_[0]" };
	local $Object::Configure::_original_usr1_handler;
	local $Object::Configure::_usr1_guard;
	local %Object::Configure::_object_registry = ();
	local %Object::Configure::_config_watchers = ();

	my $widget = Object::Configure::instantiate(class => 'Chain::Widget', config_file => $path);
	is($widget->{colour}, 'red', 'initial value loaded');

	create_test_config($dir, 'chain-widget.yml', "---\nChain__Widget:\n  colour: blue and green\n");
	kill('USR1', $$);
	ok(wait_until(sub { @seen && $widget->{colour} eq 'blue and green' }, $ITEST{signal_wait}),
		'one signal: object reloaded');
	is_deeply(\@seen, [ 'program:USR1' ], 'one signal: program handler called once, with the signal name');

	my $ours = $SIG{USR1};
	local $SIG{USR1} = sub { push @seen, 'third-party'; $ours->(@_) };
	@seen = ();
	create_test_config($dir, 'chain-widget.yml', "---\nChain__Widget:\n  colour: violet\n");
	kill('USR1', $$);
	ok(wait_until(sub { @seen >= 2 && $widget->{colour} eq 'violet' }, $ITEST{signal_wait}),
		'stacked: object reloaded through the third-party handler');
	is_deeply(\@seen, [ 'third-party', 'program:USR1' ], 'stacked: every handler called, outermost first');
	verbose_diag(explain(Object::Configure::get_signal_handler_info()));

	done_testing();
};

# Child script for the teardown tests.  Its END block is compiled before
# Object::Configure is loaded, so it runs after the module's END and sees
# what the teardown left in $SIG{USR1}.
my $TEARDOWN_CHILD = <<'CHILD';
use strict;
use warnings;

my ($out, $mode) = @ARGV;
our ($program, $top);
my @log;

END {
	my $now = $SIG{USR1};
	my $who = !ref($now)                     ? "string:$now"
	        : ($program && $now == $program) ? 'program'
	        : ($top && $now == $top)         ? 'third-party'
	        :                                  'other';
	open(my $fh, '>>', $out) or die "$out: $!";
	print $fh "after_end\t$who\n";
	close($fh);
}

use Object::Configure;

$program = sub { push @log, 'program' };
$SIG{USR1} = $program;
Object::Configure::register_object('Child::Obj', my $obj = bless {}, 'Child::Obj');

if($mode eq 'on_top') {
	my $ours = $SIG{USR1};
	$top = sub { push @log, 'third-party'; $ours->(@_) };
	$SIG{USR1} = $top;
}

kill('USR1', $$);
for (1 .. 100) { last if @log && $log[-1] eq 'program'; select(undef, undef, undef, 0.05) }

open(my $fh, '>', $out) or die "$out: $!";
print $fh "chain\t@log\n";
close($fh);
CHILD

# Strategy: run a real program to completion.  With nothing else touching
# SIGUSR1, the program's own handler must be back in place after
# Object::Configure's END; with a third-party handler installed on top of
# ours, that handler must be left alone.  The exit status must be clean.
subtest 'Teardown at exit: previous handler restored, later handlers kept' => sub {
	plan skip_all => 'SIGUSR1 not available on Windows' if $^O eq $ITEST{windows};

	my $dir    = tempdir(CLEANUP => 1);
	my $script = create_test_config($dir, 'teardown-child.pl', $TEARDOWN_CHILD);

	my %expect = (
		plain  => { chain => 'program',             after_end => 'program' },
		on_top => { chain => 'third-party program', after_end => 'third-party' },
	);
	foreach my $mode (sort keys %expect) {
		my $lines = run_child($script, [], $mode);
		verbose_diag("$mode: @{$lines}");
		my %got = map { split /\t/, $_, 2 } @{$lines};
		is_deeply(\%got, $expect{$mode}, "$mode: handlers chained and teardown correct, clean exit");
	}

	done_testing();
};

# #############################################################################
# Hot reload re-merges every file, end to end
# #############################################################################

{
	package Merge::Base;	## no critic (ProhibitMultiplePackages)
	sub new { my ($class, $params) = @_; return bless { %{$params} }, $class }
	package Merge::Child;	## no critic (ProhibitMultiplePackages)
	our @ISA = ('Merge::Base');
}

# Strategy: three objects built by instantiate() over universal.yml, an
# ancestor file and the class's own file.  Each step edits files and sends a
# real SIGUSR1 (a direct reload_config() call on Windows, which has no
# SIGUSR1), then checks every object:
#   1. edits to universal.yml and the ancestor's file now take effect, with
#      the child's file still winning where keys overlap;
#   2. the same with Config::Abstraction's reload() unavailable (pre-0.44);
#   3. a deleted ancestor file is skipped and the rest are re-merged: a key
#      only it set keeps its last value (a3); a key it shared with a lower
#      file falls back to that file (shared: universal).
subtest 'Hot reload: universal, ancestor and own files are all re-merged' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my %file = (
		universal => 'universal.yml',
		base      => 'merge-base.yml',
		child     => 'merge-child.yml',
	);
	my $write = sub {
		my ($tag) = @_;
		create_test_config($dir, $file{universal}, "UNIVERSAL:\n  u: u$tag\n  shared: universal\n");
		create_test_config($dir, $file{base},      "Merge__Base:\n  a: a$tag\n  shared: base\n");
		create_test_config($dir, $file{child},     "Merge__Child:\n  c: c$tag\n");
	};
	$write->(1);

	local $SIG{USR1} = 'DEFAULT' unless $^O eq $ITEST{windows};
	local $Object::Configure::_original_usr1_handler;
	local $Object::Configure::_usr1_guard;
	local %Object::Configure::_object_registry = ();
	local %Object::Configure::_config_watchers = ();
	local %Object::Configure::_config_sources  = ();
	local $Object::Configure::_config_abstraction_can_reload = $Object::Configure::_config_abstraction_can_reload;

	my @objs = map {
		Object::Configure::instantiate(class => 'Merge::Child', config_file => File::Spec->catfile($dir, $file{child}))
	} 1 .. $ITEST{instances};
	my $state = sub { [ map { join('/', map { $_ // 'undef' } @{$_}{qw(u a c shared)}) } @objs ] };
	is_deeply($state->(), [ ('u1/a1/c1/base') x $ITEST{instances} ], 'initial merge');

	my $reload = sub {
		my ($expect, $label) = @_;
		if($^O eq $ITEST{windows}) {
			Object::Configure::reload_config();
		} else {
			kill('USR1', $$);
		}
		ok(wait_until(sub { $state->()->[-1] eq $expect }, $ITEST{signal_wait}), "$label: reload seen");
		is_deeply($state->(), [ ($expect) x $ITEST{instances} ], "$label: every object updated");
		verbose_diag("$label: " . explain($state->()));
	};

	$write->(2);
	$reload->('u2/a2/c2/base', 'with reload()');

	$Object::Configure::_config_abstraction_can_reload = 0;
	$write->(3);
	$reload->('u3/a3/c3/base', 'without reload()');

	unlink(File::Spec->catfile($dir, $file{base})) or die "unlink: $!";
	create_test_config($dir, $file{universal}, "UNIVERSAL:\n  u: u4\n  shared: universal\n");
	create_test_config($dir, $file{child},     "Merge__Child:\n  c: c4\n");
	$reload->('u4/a3/c4/universal', 'ancestor file deleted');

	done_testing();
};

# #############################################################################
# Opt-in config file cache, end to end (real CHI)
# #############################################################################

{
	package Cached::Base;	## no critic (ProhibitMultiplePackages)
	sub new { my ($class, $params) = @_; return bless { %{$params} }, $class }
	package Cached::Child;	## no critic (ProhibitMultiplePackages)
	our @ISA = ('Cached::Base');
}

# Strategy: objects built through instantiate() with a CHI cache must match
# objects built without one, on the first call, on a cached call, after a
# file is edited and after the class's environment variable changes.
subtest 'Cache: results identical to uncached configure(), and kept fresh' => sub {
	plan skip_all => 'CHI not installed' unless eval { require CHI; 1 };

	my $dir   = tempdir(CLEANUP => 1);
	my $child = File::Spec->catfile($dir, 'cached-child.yml');
	create_test_config($dir, 'cached-base.yml',  "Cached__Base:\n  a: base\n  shared: base\n");
	create_test_config($dir, 'cached-child.yml', "Cached__Child:\n  b: child\n  shared: child\n");

	local %Object::Configure::_object_registry = ();
	my $cache = CHI->new(driver => 'RawMemory', global => 0);
	my $both  = sub {
		my %args = (class => 'Cached::Child', config_file => $child, logger => 'NULL');
		my ($plain, $cached) = map { Object::Configure::instantiate(%args, %{$_}) } {}, { cache => $cache };
		return [ map { join('/', map { $_ // 'undef' } @{$_}{qw(a b shared)}) } $plain, $cached ];
	};

	my $first = $both->();
	is($first->[1], $first->[0], 'first call matches uncached');
	is($both->()->[1], $first->[0], 'cached call matches uncached');

	create_test_config($dir, 'cached-base.yml', "Cached__Base:\n  a: edited\n  shared: base\n");
	my $edited = $both->();
	is_deeply($edited, [ ('edited/child/child') x 2 ], 'edited ancestor file seen through the cache');

	local $ENV{Cached__Child__b} = 'from env';
	is_deeply($both->(), [ ('edited/from env/child') x 2 ], 'changed environment variable seen through the cache');

	done_testing();
};

# #############################################################################
# The watcher never signals a process that has no handler
# #############################################################################

# Child script: hot reload is started in an order that used to leave
# SIGUSR1 unhandled, then a config file is edited.  Before the fix the
# watcher's signal met Perl's default action and ended the child, so it
# never wrote its output.
my $ORDER_CHILD = <<'CHILD';
use strict;
use warnings;
use Object::Configure;
use Time::HiRes qw(sleep time);
use POSIX ();

my ($out, $mode, $file) = @ARGV;
my $write = sub {
	open(my $fh, '>', $file) or die "$file: $!";
	print $fh "Order__Obj:\n  value: $_[0]\n";
	close($fh);
};
$write->('first');

my $obj = bless Object::Configure::configure('Order::Obj', { config_file => $file, logger => 'NULL' }), 'Order::Obj';
my $callbacks = 0;
my %report;

if($mode eq 'parent_dies') {
	# Die without running END blocks, so nothing stops the watcher: it must
	# notice on its own that its parent has gone
	Object::Configure::register_object('Order::Obj', $obj);
	my $pid = Object::Configure::enable_hot_reload(interval => 1);
	open(my $fh, '>', $out) or die "$out: $!";
	print $fh "watcher\t$pid\n";
	close($fh);
	POSIX::_exit(0);
}

if($mode eq 'enable_first') {
	# The watcher is started before any object is registered
	Object::Configure::enable_hot_reload(interval => 1, callback => sub { $callbacks++ });
	$report{handler} = ref(Object::Configure::get_signal_handler_info()->{current_usr1}) || 'none';
	Object::Configure::register_object('Order::Obj', $obj);
	sleep 1.5;
	$write->('second, longer value');
	my $deadline = time() + 6;
	sleep 0.1 until $callbacks || time() > $deadline;
} else {
	# Restoring the handlers while the watcher runs
	Object::Configure::register_object('Order::Obj', $obj);
	my $pid = Object::Configure::enable_hot_reload(interval => 1);
	Object::Configure::restore_signal_handlers();
	$report{watcher} = kill(0, $pid) ? 'running' : 'stopped';
	$write->('second, longer value');
	sleep 2.5;
}

$report{survived} = 1;
$report{callbacks} = $callbacks ? 'yes' : 'no';
$report{value} = $obj->{value};
Object::Configure::disable_hot_reload();
open(my $fh, '>', $out) or die "$out: $!";
print $fh map { "$_\t$report{$_}\n" } sort keys %report;
close($fh);
CHILD

# Strategy: run each risky order in a child process, so that a regression
# kills the child, not the test.  enable_hot_reload() before
# register_object() must install the handler itself, and the edit must then
# be reloaded; restore_signal_handlers() while watching must stop the
# watcher, so the later edit sends nothing.
subtest 'Hot reload: no ordering of calls lets SIGUSR1 end the program' => sub {
	plan skip_all => 'SIGUSR1 not available on Windows' if $^O eq $ITEST{windows};

	my $dir    = tempdir(CLEANUP => 1);
	my $script = create_test_config($dir, 'order-child.pl', $ORDER_CHILD);
	my %expect = (
		enable_first => { survived => 1, handler => 'CODE', callbacks => 'yes', value => 'second, longer value' },
		restore      => { survived => 1, watcher => 'stopped', callbacks => 'no', value => 'first' },
	);
	foreach my $mode (sort keys %expect) {
		my $file  = File::Spec->catfile($dir, "order-obj-$mode.yml");
		my $lines = run_child($script, [], $mode, $file);
		verbose_diag("$mode: @{$lines}");
		my %got = map { split /\t/, $_, 2 } @{$lines};
		is_deeply(\%got, $expect{$mode}, "$mode: program survives the edit");
	}

	done_testing();
};

# Strategy: a program that dies abruptly (no END blocks, so no
# disable_hot_reload()) leaves its watcher behind.  The watcher must see that
# its parent has gone and exit within a poll or two.  Before the fix it ran
# forever: it held this test's output pipe open, so prove hung, and it would
# have sent SIGUSR1 to whatever process adopted it.  If it is still alive the
# test fails and kills it, so a regression cannot hang the run.
subtest 'Hot reload: an orphaned watcher exits on its own' => sub {
	plan skip_all => 'SIGUSR1 not available on Windows' if $^O eq $ITEST{windows};

	# kill(0, $pid) cannot tell whether the watcher has exited: when the
	# process that adopts the orphan never reaps it (a container's PID 1 is
	# often "tail -f /dev/null", as in GitHub's Alpine job), the watcher stays
	# a zombie, and kill(0) succeeds on a zombie.  Exiting closes every file
	# descriptor, zombie or not, so the test waits for end-of-file on a pipe
	# whose write end only the child and its watcher hold.
	my ($reader, $writer);
	{
		local $^F = 1024;	# not close-on-exec: the child must inherit it
		pipe($reader, $writer) or die "pipe: $!";
	}

	my $dir    = tempdir(CLEANUP => 1);
	my $script = create_test_config($dir, 'order-child.pl', $ORDER_CHILD);
	my $lines  = run_child($script, [], 'parent_dies', File::Spec->catfile($dir, 'order-obj-orphan.yml'));
	close($writer);	# now only the watcher, if it still runs, holds it
	my %got    = map { split /\t/, $_, 2 } @{$lines};
	my $pid    = $got{watcher};

	ok(defined($pid) && $pid =~ /\A\d+\z/ && $pid > 1, 'child started a watcher') or return;

	my $gone     = 0;
	my $deadline = Time::HiRes::time() + $ITEST{signal_wait};
	while(!$gone && (my $left = $deadline - Time::HiRes::time()) > 0) {
		my $bits = '';
		vec($bits, fileno($reader), 1) = 1;
		next unless select(my $ready = $bits, undef, undef, $left) > 0;
		$gone = 1 unless sysread($reader, my $byte, 1);	# 0: end of file
	}
	close($reader);
	ok($gone, 'watcher exited after its parent died');
	verbose_diag("watcher $pid " . ($gone ? 'exited' : 'still running'));
	kill('KILL', $pid) unless $gone;

	done_testing();
};

done_testing();
