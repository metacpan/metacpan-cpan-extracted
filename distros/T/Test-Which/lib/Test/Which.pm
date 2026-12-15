package Test::Which;

use strict;
use warnings;

use parent 'Exporter';

use File::Which qw(which);
use version ();	# provide version->parse
use Test::Builder;

our @EXPORT_OK = qw(which_ok);
our %EXPORT_TAGS = ( all => \@EXPORT_OK );

my %VERSION_CACHE;
my $TEST = Test::Builder->new();
our $TIMEOUT = 5;	# Seconds

# Characters that cmd.exe treats specially: a version_flag holding one is refused
my $WINDOWS_UNSAFE = qr/[&|<>^%!"\r\n]/;

=head1 NAME

Test::Which - Skip tests if external programs are missing from PATH (with version checks)

=head1 VERSION

Version 0.08

=cut

our $VERSION = '0.08';

=head1 SYNOPSIS

Each pattern below is separate. Use the one that fits your test.

Pattern 1: skip the whole test file.

  use strict;
  use warnings;
  use Test::Which 'ffmpeg' => '>=6.0', 'convert' => '>=7.1';
  use Test::More;

  ok(1, 'this runs only if both programs are good enough');
  done_testing();

Pattern 2: skip one subtest only.

  use Test::More;
  use Test::Which qw(which_ok);

  subtest 'needs ffmpeg' => sub {
      which_ok 'ffmpeg' => '>=6.0' or return;   # "or return" is important
      ok(1, 'tests that use ffmpeg go here');
  };

  done_testing();

Pattern 3: choose what to run with C<if>.

  if (which_ok('git', 'make')) {
      # tests that use git and make
  }

Pattern 4: match the version with a regular expression.

  which_ok 'bash', { version => qr/^5\./ };

Pattern 5: the program uses an unusual option to print its version.

  which_ok 'java', { version => '>=11.0.0', version_flag => '-version' };

Pattern 6: find the version yourself.

  which_ok 'myprogram', {
      version   => '>=2.0.0',
      extractor => sub {
          my $output = shift;
          return unless defined $output;   # the program printed nothing
          return $output =~ /Build (\d+\.\d+\.\d+)/ ? $1 : undef;
      },
  };

Pattern 7: give the full path of the program.

  which_ok '/usr/local/bin/myprogram' => '>=1.0.0';

=head1 DESCRIPTION

C<Test::Which> mirrors L<Test::Needs> but checks for executables in PATH.
It can also check version constraints using a built-in heuristic that tries
common version flags (--version, -version, -v, -V) and extracts version numbers
from the output.

If a version is requested but cannot be determined, the requirement fails.

Key features:

=over 4

=item * Compile-time and runtime checking of program availability

=item * Version comparison with standard operators (>=, >, <, <=, ==, !=)

=item * Regular expression matching for version strings

=item * Custom version flag support for non-standard programs

=item * Custom version extraction for unusual output formats

=item * Caching to avoid repeated program execution

=item * Cross-platform support (Unix, Linux, macOS, Windows)

=back

=head1 TERMS USED IN THIS DOCUMENT

=over 4

=item B<PATH>

A list of folders, held in an environment variable. Your computer looks in
these folders when you type the name of a program.

=item B<Program>

A file that your computer can run, such as C<ffmpeg> or C<git>.
It is not a Perl module. To check for Perl modules, use L<Test::Needs>.

=item B<Constraint>

A rule about the version, such as C<'E<gt>=6.0'> ("6.0 or newer").

=item B<Skip>

A test that is reported as "not run". A skip is not a failure.

=item B<Subtest>

A named group of tests, made with C<subtest> from L<Test::More>.

=item B<Version flag>

The option that makes a program print its version, such as C<--version>.

=item B<Extractor>

Your own Perl function that reads the program's output and returns the
version.

=item B<Hashref>

A set of C<name =E<gt> value> pairs inside C<{ }>.

=back

=head2 Before you start

You need Perl 5.8 or newer and the module L<File::Which>.
L<IPC::Run3> is optional. It is used if it is installed.

B<The module runs the programs that it checks>, to read their versions.
Only check programs that you trust.

=head1 COMMON PITFALLS

=head2 which_ok does not stop your code

When a check fails, C<which_ok> records one skip and returns false.
The lines after it still run. Always test the result:

  which_ok 'ffmpeg' or return;       # inside a subtest
  if (which_ok('ffmpeg')) { ... }    # anywhere

Write C<or return>, not C<|| return>. Without parentheses, C<||> binds to
the last argument, so the result of C<which_ok> is never tested.

=head2 A successful which_ok counts as a test

It records one passing test. Count it if you use
C<use Test::More tests =E<gt> N>.

=head2 Constraints must be written in an exact form

A string is read as a constraint only if it starts with C<E<gt>=>, C<E<lt>=>,
C<==>, C<=>, C<!=>, C<E<gt>> or C<E<lt>>, or if it is only digits and dots.
Any other string is read as the name of the next program. These are all
reported as missing programs:

  which_ok 'git' => ' >=2.0';   # space at the start
  which_ok 'git' => 'v2.0';     # letter "v"

Versions with letters, such as C<'E<gt>=1.0-beta'>, cannot be compared.
The check fails with a warning.

=head2 undef is not "no constraint"

C<which_ok 'git', undef> fails. C<undef> is read as a second program with
no name. To mean "any version", write nothing after the name.
C<{ version =E<gt> undef }> also fails, with a Perl warning.

=head2 Hashref constraints are not merged

A hashref must contain the C<version> key. C<{ version_flag =E<gt> '-v' }>
alone fails, and so does C<{ extractor =E<gt> \&f }> alone.

Perl keeps only the last of two equal keys, so this checks only C<E<lt>4.0.0>:

  { version => '>=3.0.0', version => '<4.0.0' }      # wrong

For a range, name the program twice. Each entry is checked separately, and
all of them must pass:

  which_ok 'python3' => '>=3.8.0', 'python3' => '<4.0.0';

Options are not shared between the two entries. Unknown keys are ignored,
so check the spelling of each key.

=head2 The exit status of the program is ignored

Any output is searched for a number, even an error message such as
C<error 7: unknown option>. That number can then pass your check. If a
program rejects the usual flags, set C<version_flag> or C<extractor>.

=head2 Verbose output also runs programs

When verbose output is on (see L</VERBOSE OUTPUT>), programs are also run
if they have no constraint. For the others, the version shown is the one
that the check found, including one from your C<extractor>.

=head2 The time limit uses alarm

An C<alarm> that your own code started is cancelled.

=head2 The import list contains programs

In C<use Test::Which ...>, every item except C<which_ok> and C<:all> is
treated as a program name or a constraint. C<which_ok> is exported even if
you do not ask for it.

Put the C<use Test::Which> line before any test plan or test. If a plan
already exists when a check fails, Perl stops with an error.

=head2 Calling which_ok with nothing passes

An empty list, such as an empty array, records a passing test.

=head1 ENCODING

The safe choice is ASCII. The details are:

=over 4

=item * B<Program names and paths>

Non-ASCII names, including UTF-8 names, work when you pass the same bytes
that the file system uses. In a script saved as UTF-8, this is the normal
result when you do B<not> write C<use utf8>. With C<use utf8> (or with
decoded text), a name may or may not be found. Encode it first with
C<Encode::encode('UTF-8', $name)>. Emoji are only safe as encoded bytes.
Messages that contain decoded non-ASCII text can cause a
C<Wide character> warning.

=item * B<Constraint strings>

ASCII only. Digits from other alphabets are rejected.

=item * B<Program output>

It is read as raw bytes and is not decoded. UTF-8 text and emoji around the
version number do no harm. If your C<extractor> needs characters, call
C<Encode::decode> yourself.

=item * B<version_flag>

Passed to the program without any conversion. Use ASCII, or encoded bytes.

=back

=head1 EXAMPLES

=head2 Basic Usage

Check for program availability without version constraints:

  use Test::Which qw(which_ok);

  which_ok 'perl', 'ffmpeg', 'convert';

=head2 Version Constraints

Check programs with minimum version requirements:

  # String constraints with comparison operators
  which_ok 'perl' => '>=5.10';
  which_ok 'ffmpeg' => '>=4.0', 'convert' => '>=7.1';

  # Exact version match
  which_ok 'node' => '==18.0.0';

  # Version range
  which_ok 'python' => '>=3.8', 'python' => '<4.0';

=head2 Hashref Syntax

Use hashrefs for more complex constraints:

  # String version in hashref
  which_ok 'perl', { version => '>=5.10' };

  # Regex matching
  which_ok 'perl', { version => qr/5\.\d+/ };
  which_ok 'ffmpeg', { version => qr/^[4-6]\./ };

=head2 Custom Version Flags

Some programs use non-standard flags to display version information:

  # Java uses -version (single dash)
  which_ok 'java', {
      version => '>=11',
      version_flag => '-version'
  };

  # Try multiple flags in order
  which_ok 'myprogram', {
      version => '>=2.0',
      version_flag => ['--show-version', '-version', '--ver']
  };

  # Program prints version without any flag
  which_ok 'sometool', {
      version => '>=1.0',
      version_flag => '',
      timeout => 10,	# seconds - the default is 5
  };

  # Windows-specific flag
  which_ok 'cmd', {
      version => qr/\d+/,
      version_flag => '/?'
  } if $^O eq 'MSWin32';

If C<version_flag> is not specified, the module tries these flags in order:
C<--version>, C<-version>, C<-v>, C<-V> (and C</?>, C<-?> on Windows)

=head2 Custom Version Extraction

For programs with unusual version output formats:

  which_ok 'myprogram', {
      version => '>=1.0',
      extractor => sub {
          my $output = shift;
          return undef unless defined $output;
          return $1 if $output =~ /Build (\d+\.\d+)/;
          return undef;
      }
  };

The extractor receives the program's output and should return the version
string or undef if no version could be found.
The output is undef if the program printed nothing.
If the extractor dies, your test dies too.

=head2 Mixed Usage

Combine different constraint types:

  which_ok
      'perl' => '>=5.10',           # String constraint
      'ffmpeg',                      # No constraint
      'convert', { version => qr/^7\./ };  # Regex constraint

=head2 Compile-Time Checking

Skip entire test files if requirements aren't met:

  use Test::Which 'ffmpeg' => '>=6.0', 'convert' => '>=7.1';

  # Test file is skipped if either program is missing or the version is too old
  # No tests below this line will run if requirements aren't met

=head2 Runtime Checking in Subtests

Check requirements for individual subtests:

  use Test::Which qw(which_ok);

  subtest 'video conversion' => sub {
      which_ok 'ffmpeg' => '>=4.0' or return;
      # ... tests using ffmpeg
  };

  subtest 'image processing' => sub {
      which_ok 'convert' => '>=7.0' or return;
      # ... tests using ImageMagick
  };

=head2 Absolute Paths

You can specify absolute paths instead of searching PATH:

  which_ok '/usr/local/bin/myprogram' => '>=1.0';

The program must be executable.

=head1 VERSION DETECTION

The module attempts to detect version numbers using these strategies in order:

=over 4

=item 1. Look for version near the word "version" (case-insensitive)

Matches patterns like: C<ffmpeg version 4.2.7>, C<Version: 2.1.0>

=item 2. Extract dotted version from first line of output

Common for programs that print version info prominently

=item 3. Find any dotted version number in output

Fallback for less standard formats

=item 4. Look for single number near "version"

For programs that use simple integer versioning

=item 5. Use any standalone number found

Last resort - least reliable

=back

=head1 VERSION COMPARISON

Version comparison uses Perl's L<version> module. Versions are normalized
to have the same number of components before comparison to avoid
C<version.pm>'s parsing quirks.

For example:

=over 4

=item * C<2020.10> becomes C<2020.10.0>

=item * C<2020.10.15> stays C<2020.10.15>

=item * Then they are compared correctly

=back

Supported operators: C<< >= >>, C<< > >>, C<< <= >>, C<< < >>, C<==>, C<=> (the same as C<==>), C<!=>

=head1 CACHING

Version detection results are cached to avoid repeated program execution.
Each unique combination of program path and version flags creates a separate
cache entry.

A run that is stopped by the time limit is not cached.

Cache benefits:

=over 4

=item * Faster repeated checks in test suites

=item * Reduced system load

=item * Works across multiple test files in the same process

=back

The cache persists for the lifetime of the Perl process.

=head1 VERBOSE OUTPUT

Set environment variables to see detected versions:

  TEST_WHICH_VERBOSE=1 prove -v t/mytest.t
  TEST_VERBOSE=1 perl t/mytest.t
  prove -v t/mytest.t  # HARNESS_IS_VERBOSE is set automatically

Output includes the detected version for each checked program:

  # perl: version 5.38.0
  # ffmpeg: version 6.1.1

=head1 PLATFORM SUPPORT

=over 4

=item * B<Unix/Linux/macOS>: Full support for all features

=item * B<Windows>: Basic functionality supported. Complex shell features
(STDERR redirection, empty flags) may have limitations.

=back

=head1 DIAGNOSTICS

Common error messages:

=over 4

=item C<Missing required program 'foo'>

The program 'foo' could not be found in PATH.
If the name shown is a version or says C<Undefined program name>, check the
argument list. See L</COMMON PITFALLS>.

=item C<Version issue for /x/foo: found at /x/foo but not executable>

You gave a full path, and there is no file that can be run at that path.
The same message is used if the file does not exist.

=item C<Version issue for foo: no version detected>

The program exists but the module couldn't extract a version number from
its output. Try specifying a custom C<version_flag> or C<extractor>.

=item C<Version issue for foo: found 1.0 but need >=2.0>

The program's version doesn't meet the constraint.

=item C<Version issue for foo: found version 1.0 but doesn't match pattern>

For regex constraints, the detected version didn't match the pattern.

=item C<hashref constraint must contain 'version' key>

When using hashref syntax, you must include a C<version> key.

=item C<invalid constraint 'foo'>

The version constraint string couldn't be parsed. Use formats like
C<'>=1.2.3'>, C<'>2.0'>, or C<'1.5'>.

=item C<Missing required program 'Undefined program name at position N, skipping'>

An argument where a name was expected is C<undef>.

=item C<Missing required program 'Program name at position N cannot be a reference, skipping'>

A reference, such as an arrayref, was given where a name was expected.

=item C<Version issue for foo: no version detected for hashref constraint>

As C<no version detected>, for a hashref constraint. It is also given when
C<extractor> returns C<undef> or is not a code reference.

=item C<Version issue for foo: invalid constraint in hashref 'x' (expected format: ...)>

The C<version> string in a hashref could not be parsed.

=item C<Version issue for foo: unsupported version spec type in hashref: ARRAY>

C<version> must be a string or a C<qr//> pattern.

=item C<Version issue for foo: invalid timeout 'x' (expected a whole number of seconds)>

C<timeout> must be 0 or a positive whole number.

=item C<Test::Which requirements not met: ...>

A check on the C<use> line failed, so the whole file is skipped.

=item C<Failed to parse found version 'x'> and C<Failed to parse required version 'x'>

Warnings. A version could not be compared, so the check fails.

=item C<Invalid version_flag type: HASH>

A warning. C<version_flag> must be a string or an arrayref.

=item C<Unsafe version_flag ignored: x>

A warning, on Windows only. The flag holds a character that C<cmd.exe> treats
specially, such as C<&> or C<|>, so it is not used.

=back

=head1 FUNCTIONS/METHODS

=head2 which_ok @programs_or_pairs

Checks the named programs (with optional version constraints).
If any requirement is not met, the current test or subtest is skipped
via L<Test::Builder>.

Returns true if all requirements are met, false otherwise.

"Skipped" means that one skip is recorded. Your code continues, so use
C<or return> or C<if>.

B<Arguments:> a list. Each program name may be followed by one constraint:

=over 4

=item * a string, such as C<'E<gt>=1.2.3'>, C<'E<lt>2.0.0'> or C<'1.5.0'> (exactly 1.5.0)

=item * a hashref with these keys

=over 4

=item * C<version> (required): a constraint string, or a C<qr//> pattern

=item * C<version_flag> (optional): a string, or an arrayref of strings tried in order

=item * C<extractor> (optional): a code reference. If it is not a code
reference, no version is found.

=item * C<timeout> (optional): whole seconds to wait for the program, for this
check only. C<0> means no limit. The default is C<$Test::Which::TIMEOUT>,
which is 5.

=back

=back

B<Example:>

  which_ok('git', 'perl' => '>=5.10.0') or return;

=head3 API SPECIFICATION

=head4 Input

The arguments are a flat list. This schema describes one program and its
optional constraint; the pair may be repeated. To validate a pair with
L<Params::Validate::Strict>, pass it as the named values C<name> and
C<constraint>.

  {
      name       => { type => 'string', min => 1 },
      constraint => { type => ['string', 'hashref'], optional => 1 },
  }

The keys of a hashref constraint are:

  {
      version      => { type => ['string', 'regex'] },
      version_flag => { type => ['string', 'arrayref'], optional => 1 },
      extractor    => { type => 'coderef', optional => 1 },
      timeout      => { type => 'integer', min => 0, optional => 1 },
  }

A bad argument does not make C<which_ok> die. It records a skip.

=head4 Output

  { type => 'boolean' }

=cut

# runtime function, returns true if all present & satisfy versions, otherwise calls skip
sub which_ok {
	my (@args) = @_;

	my $res = _check_requirements(@args);
	my @missing = @{ $res->{missing} };
	my @bad = @{ $res->{bad_version} };

	if (@missing || @bad) {
		my @msgs;
		push @msgs, map { "Missing required program '$_'" } @missing;
		push @msgs, map { "Version issue for $_->{name}: $_->{reason}" } @bad;
		my $msg = join('; ', @msgs);
		$TEST->skip($msg);
		return 0;
	}

	_report_versions($res->{checked});

	# Actually run a passing test
	$TEST->ok(1, 'Required programs available: ' . join(', ', map { $_->{name} } @{ $res->{checked} }));
	return 1;
}

# Helper: run a program with one of the version flags and capture output
sub _capture_version_output {
	my ($path, $custom_flags) = @_;

	return undef unless defined $path;

	# Refuse a bad type before the cache is used, so that it can neither read
	# nor spoil the entry for the default flags
	if (defined $custom_flags && ref($custom_flags) && ref($custom_flags) ne 'ARRAY') {
		warn "Invalid version_flag type: ", ref($custom_flags);
		return undef;
	}

	# Determine flags to try
	my @flags;
	if (!defined $custom_flags) {
		@flags = qw(--version -version -v -V);
		push @flags, qw(/? -?) if $^O eq 'MSWin32';
	}
	elsif (ref($custom_flags) eq 'ARRAY') {
		@flags = @$custom_flags;
	}
	else {
		@flags = ($custom_flags);	# allow empty string ''
	}

	# NUL cannot be part of an argument, so different lists of flags cannot
	# share a key. 'custom' keeps an empty list apart from the default flags
	my $cache_key = $path;
	if (defined $custom_flags) {
		$cache_key = join("\0", $path, 'custom', map { defined $_ ? $_ : '' } @flags);
	}
	return $VERSION_CACHE{$cache_key} if exists $VERSION_CACHE{$cache_key};

	# timeout (default to 5 seconds if not set)
	my $timeout = defined $TIMEOUT ? $TIMEOUT : 5;

	my $is_win = ($^O eq 'MSWin32') ? 1 : 0;
	my $is_bat = ($path =~ /\.(bat|cmd)$/i) ? 1 : 0;
	my $timed_out = 0;

	FLAG:
	for my $flag (@flags) {

		# On Windows the command can pass through cmd.exe
		if ($is_win && defined $flag && $flag =~ $WINDOWS_UNSAFE) {
			warn "Unsafe version_flag ignored: $flag\n";
			next FLAG;
		}

		# Build command / args
		my @cmd;
		if ($is_win && $is_bat) {
			# For .bat/.cmd on Windows, call cmd.exe /c "prog [flag]"
			# Build a single command string for cmd.exe /c; quote path if it contains spaces
			my $path_part = ($path =~ /[\s&()^|<>]/) ? qq{"$path"} : $path;
			my $cmdstr = $path_part;
			$cmdstr .= " $flag" if defined $flag && length $flag;
			@cmd = ('cmd.exe', '/c', $cmdstr);
		} else {
			# Normal argv-style call for binaries / scripts
			@cmd = ($path);
			push @cmd, $flag if defined $flag && length $flag;
		}

		my ($stdout, $stderr) = ('', '');
		my $ok = 0;

		# Try IPC::Run3 (preferred) in argv-mode
		if (eval { require IPC::Run3; 1 }) {
			# Each run has its own anonymous temporary files. A program that was
			# stopped by the time limit may still be running, and would write into
			# files that IPC::Run3 reused for the next run
			eval {
				open(my $out_fh, '+>', undef) or die "Cannot create a temporary file: $!";
				open(my $err_fh, '+>', undef) or die "Cannot create a temporary file: $!";
				local $SIG{ALRM} = sub { die 'TIMEOUT' };
				alarm $timeout;
				IPC::Run3::run3(\@cmd, \undef, $out_fh, $err_fh);
				alarm 0;
				($stdout, $stderr) = map { seek($_, 0, 0); local $/; scalar <$_> } $out_fh, $err_fh;
			};
			if ($@) {
				$timed_out = 1 if $@ =~ /TIMEOUT/;
				next FLAG;
			}
			$ok = ($stdout ne '' || $stderr ne '');

			# Only Windows gets a second try through the shell. Elsewhere a
			# program that printed nothing would just be run twice
			next FLAG unless $ok || $is_win;
		}

		# Fallback to shell qx{} if IPC::Run3 is not available, or on Windows
		# if it gave no output
		if (!$ok) {
			my $shell_cmd;
			if ($is_win && $is_bat) {
				# Use cmd.exe /c "prog [flag]" and capture stderr
				my $path_part = ($path =~ /[\s&()^|<>]/) ? qq{"$path"} : $path;
				my $inner = $path_part;
				$inner .= " $flag" if defined $flag && length $flag;
				$shell_cmd = qq{cmd.exe /c "$inner" 2>&1};
			}
			elsif ($is_win) {
				# Non-bat on Windows — quote path and append flag
				my $flagpart = defined $flag && length $flag ? " $flag" : '';
				$shell_cmd = qq{"$path"$flagpart 2>&1};
			}
			else {
				# Unix: single-quote the path; if flag present pass it unquoted (shell will split)
				my $escaped = $path;
				$escaped =~ s/'/'\\''/g;
				if (defined $flag && length $flag) {
					# If flag contains spaces, shell will treat it as one word if quoted; use simple approach
					my $f = $flag;
					$f =~ s/'/'\\''/g;
					$shell_cmd = qq{'$escaped' '$f' 2>&1};
				} else {
					$shell_cmd = qq{'$escaped' 2>&1};
				}
			}

			eval {
				local $SIG{ALRM} = sub { die 'TIMEOUT' };
				alarm $timeout;
				$stdout = qx{$shell_cmd};
				alarm 0;
			};
			if ($@) {
				$timed_out = 1 if $@ =~ /TIMEOUT/;
				next FLAG;
			}
			$ok = ($stdout ne '');
		}

		next FLAG unless $ok;

		# Merge outputs (IPC::Run3 already gave us stderr separately)
		my $output = $stdout . $stderr;

		# Normalize newlines on Windows
		$output =~ s/\r\n/\n/g if $is_win;

		# Cache and return
		$VERSION_CACHE{$cache_key} = $output;
		return $output;
	}

	# Nothing worked — cache failure. A run that was stopped by the time limit
	# is not cached, as a later check may allow it longer
	$VERSION_CACHE{$cache_key} = undef unless $timed_out;
	return undef;
}

# The version to show in verbose output: the one that the check found, which
# may come from an extractor. A program with no constraint has not been run yet
sub _reported_version {
	my ($r) = @_;

	return $r->{version} if exists $r->{version};
	return _extract_version(_capture_version_output($r->{path}, $r->{version_flag}));
}

# Show the versions that were found, if any verbose variable is set
sub _report_versions {
	my ($checked) = @_;

	return unless $ENV{TEST_WHICH_VERBOSE} || $ENV{TEST_VERBOSE} || $ENV{HARNESS_IS_VERBOSE};

	for my $r (@{$checked}) {
		my $version = _reported_version($r);

		if (defined $version) {
			$TEST->diag("$r->{name}: version $version");
		} else {
			$TEST->diag("$r->{name}: found but version unknown");
		}
	}
}

# Extract the first version-like token from output
sub _extract_version {
	my $output = $_[0];

	return undef unless defined $output;

	# Look for version near the word "version"
	# Handles: "ffmpeg version 4.2.7", "Version: 2.1.0", "ImageMagick 7.1.0-4"
	if ($output =~ /version[:\s]+v?(\d+(?:\.\d+)+)/i) {
		return $1;
	}

	# Look at first line (common pattern)
	my ($first_line) = split /\n/, $output;
	# A leading "v" (as in "v18.0.0") is allowed, else the first number is lost
	if ($first_line =~ /\b[vV]?(\d+\.\d+(?:\.\d+)*)\b/) {
		return $1;
	}

	# Any dotted version number
	if ($output =~ /\b[vV]?(\d+\.\d+(?:\.\d+)*)\b/) {
		return $1;
	}

	# Single number near "version"
	if ($output =~ /version[:\s]+v?(\d+)\b/i) {
		return $1;
	}

	# Just a standalone number (least reliable)
	if ($output =~ /\b[vV]?(\d+)\b/) {
		return $1;
	}

	return undef;
}

# Compare two versions given an operator
sub _version_satisfies {
	my ($found, $op, $required) = @_;

	return 0 unless defined $found;

	# Normalize version strings to have same number of components
	my @found_parts = split /\./, $found;
	my @req_parts = split /\./, $required;

	# Pad to same length, and to at least three parts: version.pm treats
	# a two-part string as a decimal, so that 1.10 would be less than 1.9
	my $max_len = @found_parts > @req_parts ? @found_parts : @req_parts;
	$max_len = 3 if $max_len < 3;
	push @found_parts, (0) x ($max_len - @found_parts);
	push @req_parts, (0) x ($max_len - @req_parts);

	my $found_normalized = join('.', @found_parts);
	my $req_normalized = join('.', @req_parts);

	# Parse with version.pm
	my $vf = eval { version->parse($found_normalized) };
	if ($@) {
		warn "Failed to parse found version '$found': $@";
		return 0;
	}

	my $vr = eval { version->parse($req_normalized) };
	if ($@) {
		warn "Failed to parse required version '$required': $@";
		return 0;
	}

	# Return explicit 1 or 0
	my $result;
	if ($op eq '>=') { $result = $vf >= $vr }
	elsif ($op eq '>')  { $result = $vf >  $vr }
	elsif ($op eq '<=') { $result = $vf <= $vr }
	elsif ($op eq '<')  { $result = $vf <  $vr }
	elsif ($op eq '==') { $result = $vf == $vr }
	elsif ($op eq '!=') { $result = $vf != $vr }

	return $result ? 1 : 0;
}

# Parse a constraint like ">=1.2.3" into (op, ver)
sub _parse_constraint {
	my $spec = $_[0];

	return unless defined $spec;

	if ($spec =~ /^\s*(>=|<=|==|!=|=|>|<)\s*([0-9][\w\.\-]*)\s*$/) {
		return ($1 eq '=' ? '==' : $1, $2);
	}
	# allow bare version (implies ==)
	if ($spec =~ /^\s*(\d+(?:\.\d+)*)\s*$/) {
		return ('==', $1);
	}

	# If we get here, it's invalid
	# Return empty list, but caller should provide an helpful error
	return;
}

# Core check routine. Accepts a list of program => maybe_constraint pairs,
# or simple program names in the list form.
sub _check_requirements {
	my (@args) = @_;

	# Normalize into array of hashrefs: { name => ..., constraint => undef or '>=1' or {version => ...} }
	my @reqs;
	my $i = 0;

	my @missing;
	while ($i < @args) {
		my $name = $args[$i];

		# Validate program name
		unless (defined $name) {
			push @missing, "Undefined program name at position $i, skipping";
			$i++;
			next;
		}

		if (ref $name) {
			push @missing, "Program name at position $i cannot be a reference, skipping";
			$i++;
			next;
		}

		$i++;

		# Check if next argument is a constraint
		my $constraint = undef;
		if ($i < @args) {
			my $next = $args[$i];

			if (defined $next) {
				# String constraint: >=1.2.3, >1.0, or bare version 1.2.3
				if (!ref($next)) {
					if ($next =~ /^(?:>=|<=|==|!=|=|>|<)/ || $next =~ /^\d+(?:\.\d+)*$/) {
						$constraint = $next;
						$i++;
					}
					# Otherwise it's probably the next program name, don't consume it
				} elsif (ref($next) eq 'HASH') {
					# Hashref constraint: { version => qr/.../ } or similar
					$constraint = $next;
					$i++;
				}
				# Other refs (ARRAY, CODE, etc.) - treat as next program name, don't consume
			}
		}

		push @reqs, { name => $name, constraint => $constraint };
	}

	my @bad_version;
	my @checked;

	for my $r (@reqs) {
		my $name = $r->{name};
		my $want = $r->{constraint};

		my $path = $name;
		if ($name !~ m{^/} && $name !~ m{^[A-Za-z]:[\\/]}) {
			# Not an absolute path, search in PATH
			$path = which($name);
			unless ($path) {
				push @missing, $name;
				next;
			}
		}

		# Verify it's executable. A folder has the execute bit but is not a program
		unless (-f $path && -x _) {
			push @bad_version, {
				name => $name,
				reason => "found at $path but not executable"
			};
			next;
		}

		# No version constraint - just check if it exists
		if (!defined $want) {
			push @checked, { name => $name, path => $path, constraint => undef, version_flag => undef };
			next;
		}

		# Extract custom version flags if provided
		my $version_flag = undef;

		# Handle hashref constraints
		if (ref($want) eq 'HASH') {
			# Currently support { version => ... } and { version_flag => ... }

			# Extract version_flag if present
			$version_flag = $want->{version_flag} if exists $want->{version_flag};

			# The empty string is a valid flag, meaning "run with no flag"
			if(defined $version_flag) {
				$r->{version_flag} = $version_flag;
			}

			my $limit = $want->{'timeout'};
			if (defined $limit && $limit !~ /^[0-9]+\z/) {
				push @bad_version, {
					name => $name,
					reason => "invalid timeout '$limit' (expected a whole number of seconds)"
				};
				next;
			}

			# A timeout applies to this check only: "local" restores the
			# previous value when this block is left
			local $TIMEOUT = defined $limit ? $limit : $TIMEOUT;

			if (exists $want->{version}) {
				my $version_spec = $want->{version};
				my $found;
				if (exists $want->{extractor}) {
					my $extractor = $want->{extractor};
					if (ref($extractor) eq 'CODE') {
						my $out = _capture_version_output($path, $version_flag);
						$found = $extractor->($out);
					}
				} else {
					my $out = _capture_version_output($path, $version_flag);
					$found = _extract_version($out);
				}

				unless (defined $found) {
					push @bad_version, {
						name => $name,
						reason => 'no version detected for hashref constraint'
					};
					next;
				}

				$r->{version} = $found;

				# Regex constraint
				if (ref($version_spec) eq 'Regexp') {
					unless ($found =~ $version_spec) {
						push @bad_version, {
							name => $name,
							reason => "found version $found but doesn't match pattern $version_spec"
						};
						next;
					}
				} elsif (!ref($version_spec)) {
					# String constraint within hashref (treat like normal string constraint)
					my ($op, $ver) = _parse_constraint($version_spec);
					unless (defined $op) {
						push @bad_version, {
							name => $name,
							reason => "invalid constraint in hashref '$version_spec' (expected format: '>=1.2.3', '>2.0', '==1.5', or '1.5')"
						};
						next;
					}
					unless (_version_satisfies($found, $op, $ver)) {
						push @bad_version, {
							name => $name,
							reason => "found $found but need $op$ver"
						};
						next;
					}
				} else {
					# Unsupported type in hashref
					push @bad_version, {
						name => $name,
						reason => "unsupported version spec type in hashref: " . ref($version_spec)
					};
					next;
				}
			} else {
				# Hashref without 'version' key
				push @bad_version, {
					name => $name,
					reason => "hashref constraint must contain 'version' key"
				};
				next;
			}
		} else {
			# Handle string constraints: the argument loop above only keeps
			# a plain string or a hashref
			my ($op, $ver) = _parse_constraint($want);
			unless (defined $op) {
				push @bad_version, {
					name => $name,
					reason => "invalid constraint '$want' (expected format: '>=1.2.3', '>2.0', '==1.5', or '1.5')"
				};
				next;
			}

			my $out = _capture_version_output($path);
			my $found = _extract_version($out);

			unless (defined $found) {
				push @bad_version, {
					name => $name,
					reason => 'no version detected'
					};
				next;
			}

			unless (_version_satisfies($found, $op, $ver)) {
				push @bad_version, {
					name => $name,
					reason => "found $found but need $op$ver"
				};
				next;
			}
			$r->{version} = $found;
		}

		# If we got here, the program passed all checks
		$r->{path} = $path;
		push @checked, $r;
	}

	return {
		missing => \@missing,
		bad_version => \@bad_version,
		checked => \@checked
	};
}

=head2 import

Perl calls this method for you when it reads C<use Test::Which ...>.
You do not normally call it yourself.

It does two things. First, it gives your file the C<which_ok> function.
Second, if the line names any programs, it checks them at once, before the
rest of your file is compiled. The arguments are the same as for C<which_ok>.

If a check fails, the whole test file is skipped and the script stops.
If all checks pass, nothing is counted as a test. It returns nothing useful.

B<Example:>

  use Test::Which 'git', 'perl' => '>=5.10.0';

=head3 API SPECIFICATION

=head4 Input

  {
      class    => { type => 'string', min => 1, position => 0 },
      programs => { type => 'arrayref', optional => 1, position => 1 },
  }

C<programs> stands for the rest of the list, in the same form as for
C<which_ok>.

=head4 Output

  { type => 'void' }

=cut

# import: allow compile-time checks like `use Test::Which 'prog' => '>=1.2';`
sub import {
	my $class = shift;
	$class->export_to_level(1, $class, @EXPORT_OK);

	# Only run requirement checks if any args remain. The function name and
	# the export tag are not programs
	my @reqs = grep { $_ ne 'which_ok' && $_ ne ':all' } @_;

	return unless @reqs;

	my $res = _check_requirements(@reqs);
	my @missing = @{ $res->{missing} };
	my @bad = @{ $res->{bad_version} };

	if (@missing || @bad) {
		my @msgs;
		push @msgs, map { "Missing required program '$_'" } @missing;
		push @msgs, map { "Version issue for $_->{name}: $_->{reason}" } @bad;
		my $msg = join('; ', @msgs);
		$TEST->plan(skip_all => "Test::Which requirements not met: $msg");
	}

	_report_versions($res->{checked});
}

1;

__END__

=head1 SUPPORT

This module is provided as-is without any warranty.

=head1 SEE ALSO

=over 4

=item * L<Test Dashboard|https://nigelhorne.github.io/Test-Which/coverage/>

=item * L<Test::Needs> - Similar module for checking Perl module availability

=item * L<File::Which> - Used internally to locate programs

=item * L<version> - Used for version comparison

=item * L<Test::Builder> - Used for test integration

=back

=head1 LIMITATIONS

=over 4

=item * Version detection is heuristic-based and may fail for programs with
unusual output formats.
Use custom C<version_flag> or C<extractor> for such cases,
though even those may break.

=item * Each program run has a time limit (5 seconds by default). The limit
uses C<alarm>, which may not work on all systems, such as Windows. A program
that is stopped this way may continue to run in the background.

=item * Cache persists for process lifetime - updated programs won't be re-detected
without restarting the test process.

=item * Requires programs to be in PATH or specified with absolute paths.

=back

=head1 AUTHOR

Nigel Horne, C<< <njh at nigelhorne.com> >>

=encoding utf8

=head1 FORMAL SPECIFICATION

This section uses the Z notation. You do not need it to use the module.

Shared definitions:

  [NAME, VERSION, TEXT]

  Result ::= pass | missing | bad

  State
    cache   : PATH × FLAGS ⇸ TEXT ∪ {none}
    timeout : ℕ
    log     : seq {ok, skip, skip_all}

  Init
    State
    cache = ∅ ∧ timeout = 5 ∧ log = ⟨⟩

  check : NAME × CONSTRAINT → Result
  check(n, c) = missing   ⇔ n is relative ∧ n ∉ dom PATH
  check(n, c) = pass      ⇔ executable(n) ∧ (c = none ∨ satisfies(found(n, c), c))
  check(n, c) = bad       otherwise

=head2 which_ok

  WhichOk
    ΔState
    reqs? : seq (NAME × CONSTRAINT)
    r!    : 𝔹

    r! ⇔ (∀ q : ran reqs? • check(q) = pass)
    timeout' = timeout
    r! ⇒ log' = log ⁀ ⟨ok⟩
    ¬ r! ⇒ log' = log ⁀ ⟨skip⟩
    cache ⊆ cache'

=head2 import

  Import
    ΔState
    reqs? : seq (NAME × CONSTRAINT)

    timeout' = timeout
    reqs? = ⟨⟩ ⇒ θState' = θState
    (∀ q : ran reqs? • check(q) = pass) ⇒ log' = log
    (∃ q : ran reqs? • check(q) ≠ pass) ⇒ log' = log ⁀ ⟨skip_all⟩
    cache ⊆ cache'

=head1 STATE DIAGRAM

The life of one test file:

                  +---------------------+
                  |       START         |
                  | cache empty,        |
                  | timeout = 5         |
                  +---------------------+
                             |
                             | use Test::Which ...
                             | (which_ok is exported)
                             v
                  +---------------------+  a check fails    +---------------+
                  |  COMPILE CHECK      |------------------>| FILE SKIPPED  |
                  | (only if programs   |  plan skip_all    | (script ends) |
                  |  are named)         |                   +---------------+
                  +---------------------+
                             |
                             | all pass, or no programs named
                             v
                  +---------------------+
           +----->|       READY         |<-----+
           |      +---------------------+      |
           |                 |                 |
           |                 | which_ok(...)   |
           |                 v                 |
           |      +---------------------+      |
           |      |      CHECKING       |      |
           |      | find, run, compare  |      |
           |      +---------------------+      |
           |          |            |           |
           | all pass |            | any fail  |
           | log ok,  |            | log skip, |
           | return 1 |            | return 0  |
           +----------+            +-----------+

Side effects of CHECKING (and of COMPILE CHECK):

=over 4

=item * A program that has not been run with these flags is run, and its
output (or "no output") is stored in the cache, unless the time limit
stopped it.

=item * A C<timeout> key sets the time limit for that one check.

=item * With verbose output on, versions are printed after all checks pass.

=back

The cache is never emptied while the process runs.

=head1 LICENCE AND COPYRIGHT

Copyright 2025-2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it,
please let me know.

=cut
