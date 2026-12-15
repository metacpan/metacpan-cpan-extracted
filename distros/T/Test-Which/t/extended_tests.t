#!/usr/bin/env perl

# Extended tests for Test::Which.
#
# These drive the execution paths that the other tests do not reach: the
# Windows command forms, the fallback used without IPC::Run3, timeouts, the
# error messages and verbose output. Expected results come from the POD.
#
# Strategy:
#  * Mock programs are small shell scripts in a temporary folder.
#  * What which_ok reports to Test::Builder is intercepted by run_logged(),
#    so that skip reasons and diagnostics can be compared exactly.
#  * Results are cached by path and flags, so each program has its own name.

use strict;
use warnings;

use Test::Needs 'Readonly', 'Test::Returns';
use Test::Most;

use File::Spec;
use File::Temp qw(tempdir);
use Readonly;
use Test::Returns;
use FindBin qw($Bin);
use lib "$Bin/lib";
use MockScripts qw(can_run_scripts);

use Test::Which qw(which_ok);

plan(skip_all => 'This system cannot run shell script mock programs') unless can_run_scripts();

Readonly my %config => (
	version => '1.2.3',
	older => '1.0.0',
	newer => '2.0.0',
	short_timeout => 1,	# seconds
	slow_time => 4,	# seconds, between short_timeout and long_timeout
	long_timeout => 30,	# seconds, generous for a slow test machine
	hang_time => 15,	# seconds, longer than short_timeout
	max_wait => 12,	# seconds, less than hang_time
	default_timeout => 5,	# seconds, as given in the POD
	windows => 'MSWin32',
);

Readonly my @VERBOSE_VARS => qw(TEST_WHICH_VERBOSE TEST_VERBOSE HARNESS_IS_VERBOSE);

Readonly my $FORMATS => q{(expected format: '>=1.2.3', '>2.0', '==1.5', or '1.5')};

Readonly my %BOOLEAN => (type => 'boolean');

my $dir = tempdir(CLEANUP => 1);

# Show internal state, but only when the tester asks for it. Test::Most has
# its own explain(), which prints for itself, so Test::More's is named here.
sub debug {
	my @state = @_;
	diag(Test::More::explain(@state)) if $ENV{TEST_VERBOSE};
}

# Create an executable shell script and return its full path
sub mock_program {
	my ($name, $body, $folder) = @_;
	$folder = $dir unless defined $folder;

	my $path = File::Spec->catfile($folder, $name);
	open(my $fh, '>', $path) or die "Cannot create $path: $!";
	print $fh "#!/bin/sh\n$body\n";
	close $fh;
	chmod(0755, $path) or die "Cannot chmod $path: $!";
	return $path;
}

# A program that prints the given version, whatever it is asked
sub version_program {
	my ($name, $version) = @_;
	$version = $config{version} unless defined $version;

	return mock_program($name, "echo '$name version $version'");
}

# Run a block and record what it tells Test::Builder, instead of letting it
# affect this test file. $verbose names the one verbose variable to turn on.
sub run_logged {
	my ($code, $verbose) = @_;

	my %log = (ok => [], skip => [], diag => [], plan => [], warn => []);
	local @ENV{@VERBOSE_VARS} = ('') x @VERBOSE_VARS;
	local $ENV{$verbose} = 1 if defined $verbose;
	local $SIG{__WARN__} = sub { push @{ $log{warn} }, $_[0] };

	{
		no warnings 'redefine';
		local *Test::Builder::ok = sub { push @{ $log{ok} }, $_[2]; return 1 };
		local *Test::Builder::skip = sub { push @{ $log{skip} }, $_[1]; return 1 };
		local *Test::Builder::diag = sub { push @{ $log{diag} }, $_[1]; return 0 };
		local *Test::Builder::plan = sub { shift; push @{ $log{plan} }, [@_]; return 1 };
		$log{result} = $code->();
	}

	debug(\%log);
	return \%log;
}

# Check that which_ok fails and gives exactly this reason
sub fails_with {
	my ($args, $reason, $name) = @_;

	my $log = run_logged(sub { which_ok(@{$args}) });

	is($log->{result}, 0, "$name: returns false");
	is_deeply($log->{skip}, [$reason], "$name: skip reason");
	returns_ok($log->{result}, \%BOOLEAN, "$name: returns a boolean");
}

# Check that which_ok passes
sub passes {
	my ($args, $name) = @_;

	my $log = run_logged(sub { which_ok(@{$args}) });

	is($log->{result}, 1, "$name: returns true");
	is_deeply($log->{skip}, [], "$name: nothing skipped");
	returns_ok($log->{result}, \%BOOLEAN, "$name: returns a boolean");
}

local $ENV{PATH} = "$dir:$ENV{PATH}";

# Every operator that VERSION COMPARISON lists, on both sides of the limit
subtest 'all documented operators' => sub {
	version_program('opprog');

	my %true = (
		'>=' => $config{version}, '>' => $config{older},
		'<=' => $config{version}, '<' => $config{newer},
		'==' => $config{version}, '=' => $config{version},
		'!=' => $config{older},
	);
	my %false = (
		'>=' => $config{newer}, '>' => $config{version},
		'<=' => $config{older}, '<' => $config{version},
		'==' => $config{older}, '=' => $config{older},
		'!=' => $config{version},
	);

	for my $op (sort keys %true) {
		passes(['opprog' => "$op$true{$op}"], "string $op");
		passes(['opprog', { version => "$op$true{$op}" }], "hashref $op");

		# "=" means the same as "==", which is how it is reported
		my $shown = $op eq '=' ? '==' : $op;
		fails_with(
			['opprog' => "$op$false{$op}"],
			"Version issue for opprog: found $config{version} but need $shown$false{$op}",
			"false $op",
		);
	}

	passes(['opprog' => $config{version}], 'bare version means exactly');
};

# The skip messages listed under DIAGNOSTICS
subtest 'exact error messages' => sub {
	version_program('msgprog');
	mock_program('wordsprog', "echo 'no digits here'");

	fails_with(
		['no-such-program-xyz'],
		q{Missing required program 'no-such-program-xyz'},
		'missing program',
	);
	fails_with(
		['msgprog' => '>=abc'],
		"Version issue for msgprog: invalid constraint '>=abc' $FORMATS",
		'bad string constraint',
	);
	fails_with(
		['msgprog', { version => 'abc' }],
		"Version issue for msgprog: invalid constraint in hashref 'abc' $FORMATS",
		'bad hashref constraint',
	);
	fails_with(
		['msgprog', { version => [] }],
		'Version issue for msgprog: unsupported version spec type in hashref: ARRAY',
		'unsupported version type',
	);
	fails_with(
		['msgprog', { version_flag => '-v' }],
		q{Version issue for msgprog: hashref constraint must contain 'version' key},
		'no version key',
	);
	fails_with(
		['wordsprog' => '>=1'],
		'Version issue for wordsprog: no version detected',
		'no version, string',
	);
	fails_with(
		['wordsprog', { version => '>=1' }],
		'Version issue for wordsprog: no version detected for hashref constraint',
		'no version, hashref',
	);

	my $pattern = qr/^9\./;
	fails_with(
		['msgprog', { version => $pattern }],
		"Version issue for msgprog: found version $config{version} but doesn't match pattern $pattern",
		'pattern mismatch',
	);
	passes(['msgprog', { version => qr/^1\./ }], 'pattern match');

	fails_with(
		['no-such-one', 'msgprog' => ">=$config{newer}"],
		"Missing required program 'no-such-one'; "
			. "Version issue for msgprog: found $config{version} but need >=$config{newer}",
		'two problems are joined',
	);
};

# A suffix cannot be compared; the POD promises a failure and a warning
subtest 'versions that cannot be parsed' => sub {
	version_program('suffixprog');

	my $log = run_logged(sub { which_ok('suffixprog' => '>=1.0-beta') });
	is($log->{result}, 0, 'suffix in the constraint fails');
	like($log->{warn}[0], qr/^Failed to parse required version '1\.0-beta': /, 'warns about the constraint');

	$log = run_logged(sub {
		which_ok('suffixprog', { version => '>=1.0', extractor => sub { return 'x.y' } });
	});
	is($log->{result}, 0, 'unreadable found version fails');
	like($log->{warn}[0], qr/^Failed to parse found version 'x\.y': /, 'warns about the found version');
};

# Every kind of argument that is not a normal name or constraint
subtest 'argument list handling' => sub {
	version_program('argprog');

	fails_with(
		[undef],
		q{Missing required program 'Undefined program name at position 0, skipping'},
		'undef name',
	);
	fails_with(
		['argprog', undef],
		q{Missing required program 'Undefined program name at position 1, skipping'},
		'undef after a name',
	);
	fails_with(
		['argprog', []],
		q{Missing required program 'Program name at position 1 cannot be a reference, skipping'},
		'arrayref is not a constraint',
	);
	passes([], 'empty list');
	passes(['argprog', 'argprog'], 'a name is not taken as a constraint');
};

# Absolute paths, both forms, as described under "Absolute Paths"
subtest 'absolute paths' => sub {
	my $path = version_program('absprog');
	passes([$path => ">=$config{version}"], 'absolute path');

	for my $bad ("$dir/no-such-file", 'C:\\no\\such.exe', 'C:/no/such.exe', $dir) {
		fails_with(
			[$bad],
			"Version issue for $bad: found at $bad but not executable",
			"not a runnable file ($bad)",
		);
	}

	my $plain = File::Spec->catfile($dir, 'notexecutable');
	open(my $fh, '>', $plain) or die "Cannot create $plain: $!";
	close $fh;
	SKIP: {
		skip('every file is executable for this user', 3) if -x $plain;
		fails_with(
			[$plain],
			"Version issue for $plain: found at $plain but not executable",
			'no execute permission',
		);
	}
};

# Non-ASCII names given as bytes work, as ENCODING says
subtest 'non-ASCII program name' => sub {
	my $name = "caf\xc3\xa9";
	mock_program($name, "echo 'version $config{version}'");

	passes([$name => ">=$config{version}"], 'UTF-8 bytes');
};

# Output that holds no usable text must fail quietly, not warn
subtest 'blank output' => sub {
	mock_program('blankprog', "printf '\\n\\n'");

	my $log = run_logged(sub { which_ok('blankprog' => '>=1') });
	is($log->{result}, 0, 'blank lines give no version');
	is_deeply($log->{warn}, [], 'no warnings');

	is(Test::Which::_extract_version('version 7'), '7', 'single number after "version"');
};

# The three kinds of version_flag, and one that is not allowed
subtest 'version_flag types' => sub {
	mock_program('flagprog', qq{[ "\$1" = "-q" ] && echo 'version $config{version}'});

	passes(['flagprog', { version => '>=1', version_flag => '-q' }], 'string flag');
	passes(['flagprog', { version => '>=1', version_flag => ['-x', '-q'] }], 'second flag in a list');

	my $log = run_logged(sub {
		which_ok('flagprog', { version => '>=1', version_flag => {} });
	});
	is($log->{result}, 0, 'hashref flag fails');
	like($log->{warn}[0], qr/^Invalid version_flag type: HASH/, 'warns about the type');
};

# The extractor is the caller's code, so check what it gets and what it may do
subtest 'extractor' => sub {
	version_program('exprog');
	mock_program('mute', 'exit 0');

	my @seen;
	my $keep = sub { push @seen, $_[0]; return $config{version} };

	passes(['exprog', { version => '>=1', extractor => $keep }], 'extractor result is used');
	like($seen[0], qr/^exprog version/, 'receives the program output');

	@seen = ();
	passes(['mute', { version => '>=1', extractor => $keep }], 'silent program');
	is($seen[0], undef, 'receives undef when nothing was printed');

	fails_with(
		['exprog', { version => '>=1', extractor => 'not code' }],
		'Version issue for exprog: no version detected for hashref constraint',
		'extractor is not a code reference',
	);

	throws_ok {
		run_logged(sub {
			which_ok('exprog', { version => '>=1', extractor => sub { die "boom\n" } });
		});
	} qr/^boom$/, 'a dying extractor kills the caller';
};

# A second check of the same path and flags must not run the program again
subtest 'cache' => sub {
	my $count = File::Spec->catfile($dir, 'runs');
	mock_program('cacheprog', "echo run >> '$count'; echo 'version $config{version}'");

	passes(['cacheprog' => '>=1'], 'first check');
	passes(['cacheprog' => '>=1'], 'second check');

	open(my $fh, '<', $count) or die "Cannot read $count: $!";
	my @runs = <$fh>;
	close $fh;
	is(scalar @runs, 1, 'program ran once');

	is(Test::Which::_capture_version_output(undef), undef, 'no path gives no output');
};

# Each verbose variable turns the messages on for which_ok
subtest 'verbose output from which_ok' => sub {
	version_program('loud');
	mock_program('vague', "echo 'no digits'");

	for my $var (@VERBOSE_VARS) {
		my $log = run_logged(sub { which_ok('loud', 'vague') }, $var);

		is_deeply(
			$log->{diag},
			["loud: version $config{version}", 'vague: found but version unknown'],
			$var,
		);
		is_deeply($log->{ok}, ['Required programs available: loud, vague'], "$var: test name");
	}

	is_deeply(run_logged(sub { which_ok('loud') })->{diag}, [], 'quiet by default');
};

# import is what "use Test::Which ..." calls
subtest 'import' => sub {
	version_program('impprog');
	mock_program('impvague', "echo 'no digits'");

	my $log = run_logged(sub { Test::Which->import('which_ok'); return 1 });
	is_deeply($log->{plan}, [], 'which_ok alone checks nothing');

	my @returned = Test::Which->import();
	is(scalar @returned, 0, 'returns nothing without programs');

	$log = run_logged(sub { Test::Which->import('impprog' => '>=1'); return 1 });
	is_deeply($log->{plan}, [], 'passing check plans nothing');
	is_deeply($log->{ok}, [], 'and counts no test');

	$log = run_logged(sub { Test::Which->import('no-such-import', 'impprog' => ">=$config{newer}"); return 1 });
	is_deeply(
		$log->{plan},
		[[skip_all => 'Test::Which requirements not met: '
			. "Missing required program 'no-such-import'; "
			. "Version issue for impprog: found $config{version} but need >=$config{newer}"]],
		'failing check skips everything',
	);

	for my $var (@VERBOSE_VARS) {
		$log = run_logged(sub { Test::Which->import('impprog', 'impvague'); return 1 }, $var);
		is_deeply(
			$log->{diag},
			["impprog: version $config{version}", 'impvague: found but version unknown'],
			"$var: messages go to diag",
		);
	}
};

# The real skip_all, contained in a subtest so that only it is skipped
subtest 'import really skips' => sub {
	Test::Which->import('no-such-program-at-all');
	fail('not reached');
};

# Programs that never finish are stopped, by both ways of running them
subtest 'timeout' => sub {
	mock_program('hang', "exec sleep $config{hang_time}");
	mock_program('hang2', "exec sleep $config{hang_time}");

	local $Test::Which::TIMEOUT = $config{default_timeout};

	my $start = time();
	fails_with(
		['hang', { version => '>=1', version_flag => '-x', timeout => $config{short_timeout} }],
		'Version issue for hang: no version detected for hashref constraint',
		'timeout with IPC::Run3',
	);
	cmp_ok(time() - $start, '<', $config{max_wait}, 'did not wait for ever');

	# Hide IPC::Run3 to reach the shell fallback
	local %INC = %INC;
	delete $INC{'IPC/Run3.pm'};
	local @INC = (sub { die "hidden\n" if $_[1] eq 'IPC/Run3.pm'; return }, @INC);

	fails_with(
		['hang2', { version => '>=1', version_flag => '-x', timeout => $config{short_timeout} }],
		'Version issue for hang2: no version detected for hashref constraint',
		'timeout with the shell',
	);

	$Test::Which::TIMEOUT = undef;
	version_program('notimeout');
	passes(['notimeout' => '>=1'], 'undefined TIMEOUT falls back to the default');
};

# Without IPC::Run3 the shell is used, so names and flags must be quoted
subtest 'shell fallback without IPC::Run3' => sub {
	local %INC = %INC;
	delete $INC{'IPC/Run3.pm'};
	local @INC = (sub { die "hidden\n" if $_[1] eq 'IPC/Run3.pm'; return }, @INC);

	mock_program("it's", qq{echo "version $config{version} got \$1" >&2});

	my $output = Test::Which::_capture_version_output("$dir/it's", q{a'b c});
	like($output, qr/got a'b c$/m, 'quote and space reach the program unchanged');

	passes(["it's", { version => '>=1', version_flag => '' }], 'no flag');

	mock_program('dumb', 'exit 0');
	is(Test::Which::_capture_version_output("$dir/dumb"), undef, 'no output from any flag');
};

# IPC::Run3 can die; the next flag must then be tried
subtest 'errors from IPC::Run3' => sub {
	SKIP: {
		skip('IPC::Run3 is not installed', 2) unless eval { require IPC::Run3; 1 };

		my $path = version_program('dierun');

		for my $error ('TIMEOUT', 'spawn failed') {
			my $calls = 0;
			no warnings 'redefine';
			local *IPC::Run3::run3 = sub { $calls++; die "$error\n" };

			is(Test::Which::_capture_version_output($path, ["-$error", '-b']), undef, "$error: no output");
			is($calls, 2, "$error: every flag is tried");
		}
	}
};

# Pretend to be Windows, to build its command lines. run3 is made to print
# nothing, so that the shell form is used as well.
subtest 'Windows command forms' => sub {
	SKIP: {
		skip('IPC::Run3 is not installed', 6) unless eval { require IPC::Run3; 1 };

		# Stand-in for cmd.exe: show the command line that it was given
		mock_program('cmd.exe', qq{printf 'version $config{version} [%s]\\r\\n' "\$2"});

		my $spaced = File::Spec->catdir($dir, 'with space');
		mkdir($spaced) or die "Cannot create $spaced: $!";

		my @commands;
		no warnings 'redefine';
		local *IPC::Run3::run3 = sub { push @commands, [@{ $_[0] }]; return 1 };
		local $^O = $config{windows};

		my $bat = mock_program('tool.bat', 'exit 0');
		my $output = Test::Which::_capture_version_output($bat, '-v');
		is_deeply($commands[-1], ['cmd.exe', '/c', "$bat -v"], '.bat runs through cmd.exe');
		is($output, "version $config{version} [$bat -v]\n", 'CRLF becomes LF');

		my $cmd = mock_program('tool.cmd', 'exit 0', $spaced);
		Test::Which::_capture_version_output($cmd, '');
		is_deeply($commands[-1], ['cmd.exe', '/c', qq{"$cmd"}], 'a path with a space is quoted');

		my $exe = mock_program('tool.exe', qq{echo "version $config{version} \$1"}, $spaced);
		is(
			Test::Which::_capture_version_output($exe, '-v'),
			"version $config{version} -v\n",
			'other programs run directly',
		);
		is(
			Test::Which::_capture_version_output($exe, ''),
			"version $config{version} \n",
			'and can run without a flag',
		);

		@commands = ();
		my $silent = mock_program('silent.exe', 'exit 0');
		Test::Which::_capture_version_output($silent);
		is_deeply(
			[map { $_->[1] } @commands],
			[qw(--version -version -v -V /? -?)],
			'the Windows flags are tried too',
		);
	}
};

# A timeout belongs to the check that names it
subtest 'timeout is for one check only' => sub {
	mock_program('slow', "sleep $config{slow_time}; echo 'version $config{version}'");
	version_program('quick');

	local $Test::Which::TIMEOUT = $config{long_timeout};

	passes(['quick', { version => '>=1', timeout => $config{short_timeout} }], 'quick program');
	is($Test::Which::TIMEOUT, $config{long_timeout}, 'global setting is unchanged');

	fails_with(
		['slow', { version => '>=1', version_flag => '-s', timeout => $config{short_timeout} }],
		'Version issue for slow: no version detected for hashref constraint',
		'short limit',
	);
	is($Test::Which::TIMEOUT, $config{long_timeout}, 'also unchanged after a failure');

	passes(['slow', { version => '>=1', version_flag => '-s' }], 'a stopped run is not cached');
};

# Verbose output shows the version that the check used
subtest 'verbose output uses the extractor' => sub {
	version_program('extloud');
	my $want = { version => '>=1', extractor => sub { return $config{newer} } };

	for my $var (@VERBOSE_VARS) {
		my $log = run_logged(sub { which_ok('extloud', $want) }, $var);
		is_deeply($log->{diag}, ["extloud: version $config{newer}"], "which_ok, $var");
	}

	my $log = run_logged(sub { Test::Which->import('extloud', $want); return 1 }, $VERBOSE_VARS[0]);
	is_deeply($log->{diag}, ["extloud: version $config{newer}"], 'import');
};

# ":all" is an export tag, not the name of a program
subtest 'the :all export tag' => sub {
	my $log = run_logged(sub { Test::Which->import(':all'); return 1 });
	is_deeply($log->{plan}, [], 'nothing is skipped');

	{
		package Local::AllTag;
		Test::Which->import(':all');
	}
	can_ok('Local::AllTag', 'which_ok');

	version_program('tagged');
	$log = run_logged(sub { Test::Which->import(':all', 'tagged' => '>=1'); return 1 });
	is_deeply($log->{plan}, [], 'programs after the tag are still checked');
};

# On Windows a command can pass through cmd.exe, so some flags are refused
subtest 'unsafe version_flag on Windows' => sub {
	local $^O = $config{windows};
	my $path = version_program('winflag');

	for my $flag ('&x', 'a|b', '>out', '%VAR%', qq{"q}) {
		my @warnings;
		local $SIG{__WARN__} = sub { push @warnings, $_[0] };

		is(Test::Which::_capture_version_output($path, $flag), undef, "$flag: not run");
		is_deeply(\@warnings, ["Unsafe version_flag ignored: $flag\n"], "$flag: warns");
	}
};

done_testing();
