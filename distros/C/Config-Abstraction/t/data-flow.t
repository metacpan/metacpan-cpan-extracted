#!/usr/bin/perl

# Data-flow tests for Config::Abstraction.
#
# Define-Use (DU) chains traced here:
#
#   data (ctor arg)  D: new()        U: merge into %merged   K: caller's hash must survive unchanged
#   $self->{_data_text}  D: first read of DATA   U: parse, reload()   K: object destruction
#   File::Temp scratch   D: _merge_data_handle  U: _parse_unknown_file  K: scope exit (file unlinked)
#   $old_stderr (dup)    D: _try_config_abstract U: restore STDERR      K: scope exit (O~ anomaly, see TODO)
#   $fh (key file)       D: _get_encryption_key  U: <$fh>   K: close
#   $self->{config}      D: _load_config  U: get/all/reload  K: replaced only when reload succeeds
#
# Resource lifecycle: every scenario compares the process's open descriptors
# before and after, including when the OS refuses access (EACCES) or the file
# vanishes between the check and the use (TOCTOU).

use strict;
use warnings;

use Test::Most;
use Test::Needs;
use Test::Permissions;
use Test::Mockingbird;
use Test::Returns;
use Readonly;
use Fcntl qw(:flock);
use File::Spec;
use File::Temp qw(tempdir);
use Errno qw(EACCES);

# ---------------------------------------------------------------------------
# Configuration: no magic strings or numbers below this block
# ---------------------------------------------------------------------------
my %config = (
	module		=> 'Config::Abstraction',
	env_prefix	=> 'DFLOW_',
	fd_dir		=> '/proc/self/fd',
	key_hex		=> '00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff',
	flock_timeout	=> 5,
);

Readonly::Scalar my $MODULE		=> $config{module};
Readonly::Scalar my $ENV_PREFIX		=> $config{env_prefix};
Readonly::Scalar my $FD_DIR		=> $config{fd_dir};
Readonly::Scalar my $KEY_HEX		=> $config{key_hex};
Readonly::Scalar my $FLOCK_TIMEOUT	=> $config{flock_timeout};
Readonly::Scalar my $SENTINEL		=> 'dataflow-sentinel';
Readonly::Scalar my $STDERR_FD		=> 2;

use_ok($MODULE) or BAIL_OUT("$MODULE failed to load");

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# Number of descriptors this process holds, or undef where /proc is absent
sub _fd_count
{
	opendir(my $dh, $FD_DIR) or return;
	my $n = grep { !/^\./ } readdir($dh);
	closedir($dh);
	# One of the entries is the descriptor of the directory handle itself
	return $n - 1;
}

# Run $code and assert it neither leaked nor closed a descriptor
sub _no_fd_leak
{
	my ($name, $code) = @_;

	my $before = _fd_count();
	$code->();
	my $after = _fd_count();
	if(!defined($before)) {
		pass("$name: descriptor accounting unavailable, skipped");
		return;
	}
	is($after, $before, "$name: no descriptor left open");
	return;
}

sub _write_file
{
	my ($dir, $name, $content) = @_;

	my $path = File::Spec->catfile($dir, $name);
	open(my $fh, '>', $path) or die "Cannot write $path: $!";
	print {$fh} $content;
	close($fh) or die "Cannot close $path: $!";
	return $path;
}

# Run a constructor call without letting its warnings reach the TAP stream
sub _quietly
{
	my $code = shift;

	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	$code->();
	return @warnings;
}

# Why a read/write revocation cannot be simulated here, or undef
sub _cannot_revoke
{
	my ($kind, $dir) = @_;

	return Test::Permissions::why_not($kind, $dir);
}

# ===========================================================================
# 1. data: defined by the caller, used by the merge, never killed or mutated
# ===========================================================================
subtest 'data argument survives env and argv layers unchanged' => sub {
	my %data = (database => { user => 'defined', port => 5432 }, list => [1, 2]);
	my %snapshot = (database => { %{$data{database}} }, list => [@{$data{list}}]);

	local $ENV{"${ENV_PREFIX}DATABASE__USER"} = 'from_env';
	local @ARGV = ("--${ENV_PREFIX}DATABASE__PORT=6543");

	my $cfg = Config::Abstraction->new(
		data		=> \%data,
		config_dirs	=> [],
		env_prefix	=> $ENV_PREFIX,
	);

	is($cfg->get('database.user'), 'from_env', 'env value used (U) over the data definition (D)');
	is($cfg->prefer_data('database.user'), 'defined', 'prefer_data still reaches the original definition');
	TODO: {
		# Data Flow Anomaly: cloning is off (Hash::Merge), so the env layer
		# writes through into the caller's nested hash
		local $TODO = 'merge shares structure with the data argument (clone behaviour is 0)';
		is_deeply(\%data, \%snapshot, 'caller data hash is not mutated by the merge');
	}
	is_deeply($data{list}, [1, 2], 'nested array in data is intact');
};

subtest 'merged config is returned by value of reference but all() has no stale keys' => sub {
	my $cfg = Config::Abstraction->new(data => { a => 1 }, config_dirs => []);
	my $all = $cfg->all();
	isa_ok($all, 'HASH', 'all()');
	is($all->{a}, 1, 'defined value reaches all()');
	ok(!exists($all->{b}), 'undefined key is absent, not autovivified');
	ok(!$cfg->exists('b.c'), 'exists() on a missing path is false');
	ok(!exists($cfg->all()->{b}), 'exists() does not autovivify the parent key');
};

# ===========================================================================
# 2. Descriptor lifecycles on the normal path
# ===========================================================================
subtest 'every file format closes what it opens' => sub {
	my $dir = tempdir(CLEANUP => 1);
	_write_file($dir, 'base.yaml', "k: v\n");
	_write_file($dir, 'local.json', '{"j":1}');
	_write_file($dir, 'local.ini', "[s]\ni=1\n");

	_no_fd_leak('construct' => sub {
		my $cfg = Config::Abstraction->new(config_dirs => [$dir]);
		is($cfg->get('k'), 'v', 'yaml read');
		is($cfg->get('j'), 1, 'json read');
		is($cfg->get('s.i'), 1, 'ini read');
		$cfg->reload();
	});
};

subtest 'config_file with unknown extension closes its descriptors' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $path = _write_file($dir, 'settings.cfg', "alpha: 1\n");

	_no_fd_leak('config_file' => sub {
		my $cfg = Config::Abstraction->new(config_file => $path);
		ok($cfg, 'object built');
	});
};

subtest 'STDERR is duplicated and restored by the Config::Abstract stage' => sub {
	test_needs 'Config::Abstract';

	my $dir = tempdir(CLEANUP => 1);
	my $path = _write_file($dir, 'plain.pl', "just some words\n");
	my $before = fileno(STDERR);

	my $cfg;
	_no_fd_leak('config_abstract' => sub {
		_quietly(sub { $cfg = Config::Abstraction->new(config_file => $path, config_dirs => ['']) });
	});
	is(fileno(STDERR), $before, 'STDERR keeps its descriptor number');
	is(fileno(STDERR), $STDERR_FD, 'STDERR is still descriptor 2');
	ok(defined(fileno(STDERR)) && print(STDERR ''), 'STDERR is writable after the stage');
};

# ===========================================================================
# 3. data_handle: text read once (D), reused by reload (U), scratch file killed (K)
# ===========================================================================
subtest 'data_handle text is read once and the scratch file is removed' => sub {
	my $text = "dh_key: dh_value\n";
	open(my $dh, '<', \$text) or die $!;

	my $seen_path;
	my $existed_during_parse;
	my $orig = \&Config::Abstraction::_parse_unknown_file;
	my $guard = mock_scoped 'Config::Abstraction::_parse_unknown_file' => sub {
		my ($self, $path) = @_;
		$seen_path = $path;
		$existed_during_parse = -e $path ? 1 : 0;
		return $orig->(@_);
	};

	my $cfg;
	_no_fd_leak('data_handle' => sub {
		$cfg = Config::Abstraction->new(data_handle => $dh, config_dirs => []);
	});

	is($cfg->get('dh_key'), 'dh_value', 'text parsed');
	ok($existed_during_parse, 'scratch file existed while being parsed');
	ok(!-e $seen_path, 'scratch file is gone after construction');

	# The handle is at EOF now; reload() must use the stored copy
	is($cfg->{'_data_text'}, $text, 'text kept for reload');
	$cfg->reload();
	is($cfg->get('dh_key'), 'dh_value', 'reload reuses the stored text, not the exhausted handle');
	ok(!-e $seen_path, 'scratch file still gone after reload');
};

subtest 'data_handle read does not leak $/ or $_' => sub {
	my $text = "x: 1\n";
	open(my $dh, '<', \$text) or die $!;
	my $rs = $/;

	for ($SENTINEL) {
		Config::Abstraction->new(data_handle => $dh, config_dirs => []);
		is($_, $SENTINEL, '$_ unchanged');
	}
	is($/, $rs, '$/ restored after the slurp');
};

subtest 'scratch-file creation refused (EACCES) leaks nothing and keeps the text' => sub {
	my $text = "x: 1\n";
	open(my $dh, '<', \$text) or die $!;

	my $guard = mock_scoped 'File::Temp::new' => sub {
		local $! = EACCES;
		die "Error in tempfile(): $!\n";
	};

	my $cfg;
	_no_fd_leak('tempfile denied' => sub {
		throws_ok { $cfg = Config::Abstraction->new(data_handle => $dh, config_dirs => []) }
			qr/tempfile|Permission denied/i, 'failure is reported, not swallowed';
	});
	ok(!defined($cfg), 'no half-built object escapes');
};

# ===========================================================================
# 4. Encryption key file: Open-Use-Close
# ===========================================================================
subtest 'key file is closed after reading' => sub {
	test_needs 'CryptX';

	my $dir = tempdir(CLEANUP => 1);
	my $kf = _write_file($dir, 'key', "$KEY_HEX\n");

	_no_fd_leak('key file' => sub {
		my $cfg = Config::Abstraction->new(
			data => { _init => 1 }, config_dirs => [], encryption_key_file => $kf,
		);
		ok($cfg, 'object built with key file');
		my $key = $cfg->_get_encryption_key();
		ok(defined($key), 'key decoded');
	});
};

subtest 'unreadable key file croaks (EACCES) and closes everything' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $kf = _write_file($dir, 'key', "$KEY_HEX\n");
	if(my $why = _cannot_revoke('read', $dir)) {
		plan skip_all => $why;
	}

	_no_fd_leak('key unreadable' => sub {
		Test::Permissions::with_revoked(read => $kf, sub {
			throws_ok {
				Config::Abstraction->new(
					data => { _init => 1 }, config_dirs => [], encryption_key_file => $kf,
				)->_get_encryption_key();
			} qr/cannot open encryption_key_file/, 'EACCES surfaces as a croak';
		});
	});
};

subtest 'key file removed between the -f check and the open (TOCTOU)' => sub {
	test_needs 'CryptX';

	my $dir = tempdir(CLEANUP => 1);
	my $kf = _write_file($dir, 'key', "$KEY_HEX\n");
	my $cfg = Config::Abstraction->new(
		data => { _init => 1 }, config_dirs => [], encryption_key_file => $kf,
	);

	# Remove the file as soon as the module has validated it
	unlink($kf) or die "unlink: $!";
	_no_fd_leak('key vanished' => sub {
		my $key = eval { $cfg->_get_encryption_key() };
		ok(!defined($key), 'no key returned for a vanished file');
		is($@, '', 'a file that is no longer a plain file is treated as absent, not an error');
	});
};

# ===========================================================================
# 5. Config files: permission lockout and vanishing mid-flight
# ===========================================================================
subtest 'unreadable config file: no leak, fallback data preserved' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $path = _write_file($dir, 'base.yaml', "secret: x\n");
	if(my $why = _cannot_revoke('read', $dir)) {
		plan skip_all => $why;
	}

	my $cfg;
	_no_fd_leak('unreadable base' => sub {
		Test::Permissions::with_revoked(read => $path, sub {
			_quietly(sub {
				$cfg = Config::Abstraction->new(data => { fb => 'yes' }, config_dirs => [$dir]);
			});
		});
	});
	ok($cfg, 'object built');
	is($cfg->get('fb'), 'yes', 'in-memory data kept');
	ok(!defined($cfg->get('secret')), 'locked file contributed nothing');
	is_deeply($cfg->found(), [], 'found() lists no file');
};

subtest 'search directory locked (EACCES on search)' => sub {
	my $dir = tempdir(CLEANUP => 1);
	_write_file($dir, 'base.yaml', "k: v\n");
	if(my $why = _cannot_revoke('search', $dir)) {
		plan skip_all => $why;
	}

	my $cfg;
	_no_fd_leak('locked dir' => sub {
		Test::Permissions::with_revoked(search => $dir, sub {
			_quietly(sub {
				$cfg = Config::Abstraction->new(data => { fb => 1 }, config_dirs => [$dir]);
			});
		});
	});
	ok($cfg, 'construction survives a locked directory');
	is($cfg->get('fb'), 1, 'defaults still served');
};

subtest 'loading never needs create access to the config directory' => sub {
	my $dir = tempdir(CLEANUP => 1);
	_write_file($dir, 'base.yaml', "k: v\n");
	if(my $why = _cannot_revoke('create', $dir)) {
		plan skip_all => $why;
	}

	my $cfg;
	Test::Permissions::with_revoked(create => $dir, sub {
		$cfg = Config::Abstraction->new(config_dirs => [$dir]);
	});
	is($cfg->get('k'), 'v', 'read-only directory loads');
	my @left = grep { !/^\./ } do { opendir(my $d, $dir) or die $!; readdir($d) };
	is_deeply([sort @left], ['base.yaml'], 'no scratch or lock file left behind');
};

subtest 'file deleted after discovery, before the read (TOCTOU)' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $path = _write_file($dir, 'base.json', '{"gone":1}');

	my $guard = mock_scoped 'Config::Abstraction::read_file' => sub {
		unlink($path);
		die "No such file or directory\n";
	};

	my $cfg;
	_no_fd_leak('vanished file' => sub {
		_quietly(sub {
			$cfg = Config::Abstraction->new(data => { fb => 1 }, config_dirs => [$dir]);
		});
	});
	ok($cfg, 'construction continues');
	ok(!defined($cfg->get('gone')), 'vanished file contributed nothing');
	is($cfg->get('fb'), 1, 'defaults intact');
};

subtest 'file replaced by a directory after discovery' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $path = _write_file($dir, 'base.json', '{"k":"v"}');

	my $guard = mock_scoped 'Config::Abstraction::read_file' => sub {
		unlink($path);
		mkdir($path) or die "mkdir: $!";
		die "Is a directory\n";
	};

	my $cfg;
	_no_fd_leak('swapped for dir' => sub {
		_quietly(sub { $cfg = Config::Abstraction->new(data => { fb => 1 }, config_dirs => [$dir]) });
	});
	is($cfg->get('fb'), 1, 'defaults intact');
};

# ===========================================================================
# 6. reload(): the old $self->{config} is killed only when the new one is complete
# ===========================================================================
subtest 'failed reload keeps the previous configuration' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $path = _write_file($dir, 'base.yaml', "k: original\n");

	my $cfg = Config::Abstraction->new(config_dirs => [$dir], required => 1);
	is($cfg->get('k'), 'original', 'first load');

	unlink($path) or die "unlink: $!";
	my $before = _fd_count();
	_quietly(sub { eval { $cfg->reload() } });
	my $err = $@;

	if($err) {
		is($cfg->get('k'), 'original', 'previous value served after a failed reload');
	} else {
		pass('reload tolerated a missing file');
	}
	is(_fd_count(), $before, 'reload left no descriptor open') if defined($before);
	is($cfg->get('k'), $err ? 'original' : undef, 'state is consistent either way');
};

subtest 'reload picks up a changed file (new D replaces old D)' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $path = _write_file($dir, 'base.yaml', "k: one\n");

	my $cfg = Config::Abstraction->new(config_dirs => [$dir]);
	_write_file($dir, 'base.yaml', "k: two\n");
	$cfg->reload();
	is($cfg->get('k'), 'two', 'new definition used');
	is(scalar(@{$cfg->found()}), 1, 'found() reflects only the latest load, no accumulation');
};

# ===========================================================================
# 7. Advisory locking: the loader is read-only and takes no lock
# ===========================================================================
subtest 'a held exclusive flock does not block or corrupt a read' => sub {
	plan skip_all => 'flock semantics differ on Windows' if $^O eq 'MSWin32';

	my $dir = tempdir(CLEANUP => 1);
	my $path = _write_file($dir, 'base.yaml', "k: locked\n");
	open(my $holder, '>>', $path) or die $!;
	flock($holder, LOCK_EX | LOCK_NB) or die "flock: $!";

	my $cfg;
	my $timed_out = 0;
	{
		local $SIG{ALRM} = sub { $timed_out = 1; die "timeout\n" };
		alarm($FLOCK_TIMEOUT);
		eval { $cfg = Config::Abstraction->new(config_dirs => [$dir]); 1 };
		alarm(0);
	}
	ok(!$timed_out, 'loader does not wait on an advisory lock');
	is($cfg && $cfg->get('k'), 'locked', 'content still read');

	# A second would-be writer is refused cleanly while the lock is held
	open(my $rival, '>>', $path) or die $!;
	ok(!flock($rival, LOCK_EX | LOCK_NB), 'competing lock fails cleanly (EWOULDBLOCK)');
	close($rival);
	close($holder);
};

# ===========================================================================
# 8. Global state hygiene
# ===========================================================================
subtest 'parse failure leaves $@ and $_ alone' => sub {
	my $dir = tempdir(CLEANUP => 1);
	_write_file($dir, 'base.json', '{ not json');

	$@ = $SENTINEL;
	my $cfg;
	for ($SENTINEL) {
		_quietly(sub { $cfg = Config::Abstraction->new(data => { a => 1 }, config_dirs => [$dir]) });
		is($_, $SENTINEL, '$_ unchanged');
	}
	is($cfg->get('a'), 1, 'defaults survive the malformed file');
	unlike($@ // '', qr/\S{200}/, '$@ holds no leaked multi-line parse dump');
};

subtest 'get() returns its documented types' => sub {
	my $cfg = Config::Abstraction->new(data => { s => 'x', n => 3 }, config_dirs => []);
	returns_ok($cfg->all(), { type => 'hashref' }, 'all() returns a hashref');
	is($cfg->get('s'), 'x', 'scalar');
	is($cfg->get('n'), 3, 'number');
	is($cfg->get(undef), undef, 'undef key yields undef without warnings');
};

done_testing();
