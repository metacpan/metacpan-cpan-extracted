#!/usr/bin/env perl
# Destructive, pathological, boundary and security tests: every subtest tries
# to break or subvert a public routine, module by module in dependency order.
#
# Strategy: the expected behaviour comes from each routine's POD (its
# MESSAGES table and FORMAL SPECIFICATION), never from what the code happens
# to do.  Hostile input is the obvious kind (undef, '', 0, references where
# text belongs, typeglobs, cycles, huge values, invalid UTF-8, characters
# from other scripts) and the environmental kind: unreadable files, disk full,
# a peer that hangs up, exhausted file descriptors, a clock that jumps.
# Collaborators are made to fail with Test::Mockingbird, returning the
# upstream failures a real one can (undef, '', 0, malformed JSON), so the
# tests see how a failure propagates.
#
# Errors are compared after strip_location(), because the catalogue text is
# what a person sees.  TEST_VERBOSE=1 adds diag output of internal state.
use strict;
use warnings;

use Compress::Raw::Zlib ();
use Errno qw(ENOENT ENOSPC EMFILE EISDIR);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use lib "$Bin/lib";
use Readonly;
use Test::Mockingbird;
use Test::Mockingbird::TimeTravel qw(now freeze_time advance_time);
use Test::Most;
use Test::Permissions qw(:revoke :guard);
use Test::Returns;
use Time::HiRes ();

use App::FileSync::Platform;
use App::FileSync;
use App::FileSync::Args;
use App::FileSync::Config;
use App::FileSync::Constants qw($MAX_DELETES $MAX_DELTA_BLOCK $SECONDS_PER_DAY);
use App::FileSync::Delta;
use App::FileSync::I18N qw(message strip_location);
use App::FileSync::IO;
use App::FileSync::Ignore;
use App::FileSync::Lock;
use App::FileSync::Merge;
use App::FileSync::Protocol;
use App::FileSync::Scan;
use App::FileSync::Server;
use App::FileSync::Snapshot;
use App::FileSync::Store;
use App::FileSync::Transport::SSH;
use App::FileSync::Trash;

# Values shared by many subtests, named for what they are for.
Readonly my %CONFIG => (
	win32           => 'MSWin32',
	sentinel        => 'sentinel: $_ must survive the call',
	huge_bytes      => 100 * 1024 * 1024,	# a 100 MB string
	max_path        => 4096,
	max_component   => 255,
	max_id          => 64,
	conflict_bytes  => 200,
	epoch_digits    => 15,
	time_budget     => 1,	# seconds a hostile regex input may take
	alarm_seconds   => 5,	# hard stop, so a regression hangs no CI job
	small_limit     => 1024,	# a shrunk protocol limit
	bomb_bytes      => 4 * 1024 * 1024,	# expands far past small_limit
	fd_limit        => 64,	# ulimit -n for the descriptor-exhaustion child
	fd_files        => 5,
	nesting         => 100_000,
	many_patterns   => 2_000,
	repeat          => 30,
	now             => '2026-11-28T12:00:00Z',
	trash_days      => 30,
	arabic_three    => "\x{663}",	# ARABIC-INDIC DIGIT THREE: \d matches it
	invalid_utf8    => "\xff\xfe\xc3",
	e_acute         => "\xc3\xa9",	# one character, two bytes
);

# Old behaviour is recorded where a test was written against a bug: see the
# comment in each such subtest.

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# Purpose: a fresh directory for one subtest, removed at exit.
sub scratch { return tempdir(CLEANUP => 1) }

# Purpose: diag only under TEST_VERBOSE, so a normal run stays quiet.
sub verbose { diag(@_) if $ENV{TEST_VERBOSE}; return }

# Purpose: the text the OS gives an errno, as the code under test reports it.
sub errno_text { my ($errno) = @_; local $! = $errno; return "$!" }

# Purpose: compare a raised error's text, without its location, exactly.
sub error_is {
	my ($code, $expected, $name) = @_;
	my $ok = eval { $code->(); 1 };
	my $error = $@;
	return fail("$name (it did not die)") if $ok;
	verbose("raw error for '$name': $error");
	return is(strip_location($error), $expected, $name);
}

# Purpose: as error_is, for an error whose tail varies by platform.
sub error_like {
	my ($code, $pattern, $name) = @_;
	my $ok = eval { $code->(); 1 };
	my $error = $@;
	return fail("$name (it did not die)") if $ok;
	verbose("raw error for '$name': $error");
	return like(strip_location($error), $pattern, $name);
}

# Purpose: run $code under a hard alarm and report how long it took, so a
# regex or loop that goes quadratic fails fast instead of hanging CI.
# Returns (seconds, result, error).
sub timed {
	my ($code) = @_;
	my $start = Time::HiRes::time();
	my $result;
	my $ok = eval {
		local $SIG{ALRM} = sub { die "timed out\n" };
		alarm $CONFIG{alarm_seconds};
		$result = $code->();
		alarm 0;
		1;
	};
	alarm 0;
	return (Time::HiRes::time() - $start, $result, $ok ? undef : $@);
}

# Purpose: write a file in one call, as bytes.
sub put_file {
	my ($path, $content) = @_;
	make_path(File::Basename::dirname($path));
	open my $fh, '>', $path or die "Cannot write $path: $!";
	binmode $fh;
	print {$fh} $content;
	close $fh or die "Cannot close $path: $!";
	return $path;
}

# Purpose: a Protocol whose peer has already sent $bytes and hung up.  A file
# rather than a pipe, so a payload larger than a pipe buffer cannot block.
sub protocol_from {
	my ($bytes) = @_;
	my $path = put_file(File::Spec->catfile(scratch(), 'wire'), $bytes);
	open my $in, '<', $path or die "Cannot read $path: $!";
	open my $out, '>', File::Spec->devnull() or die "Cannot open the null device: $!";
	return App::FileSync::Protocol->new(in => $in, out => $out);
}

# Purpose: an in-memory read handle, for the Delta stream readers.
sub string_handle {
	my ($bytes) = @_;
	open my $fh, '<', \$bytes or die "Cannot open a string: $!";
	binmode $fh;
	return $fh;
}

# Purpose: raw deflate, as Protocol::send_data produces it.
sub deflate_raw {
	my ($bytes) = @_;
	my ($deflater) = Compress::Raw::Zlib::Deflate->new(-WindowBits => -Compress::Raw::Zlib::MAX_WBITS());
	my ($out, $tail) = ('', '');
	$deflater->deflate($bytes, $out);
	$deflater->flush($tail);
	return $out . $tail;
}

# Purpose: can this process make symbolic links here?
sub can_symlink {
	my ($dir) = @_;
	my $link = File::Spec->catfile($dir, 'probe-link');
	my $ok = eval { symlink('nowhere', $link) } ? 1 : 0;
	unlink $link if $ok;
	return $ok;
}

# Purpose: a disk that is always full, where the OS offers one.
sub full_device { return -c '/dev/full' ? '/dev/full' : undef }

my $IS_WIN32 = $^O eq $CONFIG{win32};

# ===========================================================================
# App::FileSync: path and id validation, time parsing, names, JSON
# ===========================================================================

subtest 'validate_relpath: traversal and smuggling' => sub {
	# Strategy: every way a peer could name something outside the sync root,
	# or a name that would be split or truncated on the way to the disk.
	my @hostile = (
		[ undef,                       'missing path' ],
		[ \'notes.txt',                'path is not text' ],
		[ \*STDOUT,                    'path is not text' ],
		[ '',                          'empty path' ],
		[ '/etc/passwd',               'absolute path' ],
		[ 'C:evil',                    'drive-relative path' ],
		[ 'c:/windows',                'drive-relative path' ],
		[ 'a\\..\\b',                  'backslash in path' ],
		[ "a\0b",                      'NUL in path' ],
		[ "a\nb",                      'control character in path' ],
		[ "a\rb",                      'control character in path' ],
		[ "a\x7fb",                    'control character in path' ],
		[ "a\x1bb",                    'control character in path' ],
		[ '../x',                      'parent path component' ],
		[ 'a/../../x',                 'parent path component' ],
		[ 'a/..',                      'parent path component' ],
		[ './x',                       'dot path component' ],
		[ 'a//b',                      'empty path component' ],
		[ 'a/',                        'empty path component' ],
		[ 'x' x ($CONFIG{max_path} + 1), 'path is too long' ],
		[ 'x' x ($CONFIG{max_component} + 1), 'path component is too long' ],
	);
	for my $case (@hostile) {
		my ($path, $why) = @{$case};
		my @result = App::FileSync::validate_relpath($path);
		my $label = defined $path ? (ref $path ? ref $path : substr($path, 0, 20)) : 'undef';
		is_deeply(\@result, [ 0, $why ], "refused: $label");
	}

	# The limits themselves are allowed: an off-by-one would refuse them.
	is((App::FileSync::validate_relpath('x' x $CONFIG{max_component}))[0], 1, 'a 255-byte component is allowed');
	# 17 components of 240 bytes and 16 slashes: exactly 4096 bytes.
	my $at_limit = join('/', ('y' x 240) x 17);
	is(length($at_limit), $CONFIG{max_path}, '(the test path is 4096 bytes)');
	is((App::FileSync::validate_relpath($at_limit))[0], 1, 'a 4096-byte path is allowed');

	# Names that look dangerous to a shell are only names: the sync never
	# passes them to one.
	for my $odd ('-rf', '$(reboot)', '`id`', 'a;b', 'a b', '*', '..a', 'a..', '...', '~root', "caf$CONFIG{e_acute}") {
		returns_ok([ App::FileSync::validate_relpath($odd) ], { type => 'arrayref', min => 2, max => 2 }, "'$odd': two values");
		is((App::FileSync::validate_relpath($odd))[0], 1, "'$odd' is an ordinary name");
	}
};

subtest 'validate_relpath: a 100 MB path is refused at once' => sub {
	# Strategy: the length check comes before any regex, so a huge path costs
	# one length() and not a scan of 100 MB per pattern.
	my $huge = 'a/' x ($CONFIG{huge_bytes} / 2);
	my ($seconds, $result) = timed(sub { [ App::FileSync::validate_relpath($huge) ] });
	is_deeply($result, [ 0, 'path is too long' ], 'refused as too long');
	cmp_ok($seconds, '<', $CONFIG{time_budget}, 'in well under a second');
	verbose("100 MB validate_relpath: ${seconds}s");
};

subtest 'validate_relpath: Windows-special names' => sub {
	# Strategy: an alternate data stream ("a.txt:x"), a reserved device name
	# and a trailing dot all mean something else to Windows.  The spec only
	# refuses a leading drive letter today; see the backlog TODO.
	local $TODO = 'Windows-special names are not refused yet (backlog TODO in App::FileSync)';
	for my $name ('a.txt:stream', 'CON', 'dir/NUL.txt', 'trailing.') {
		is((App::FileSync::validate_relpath($name))[0], 0, "'$name' is refused");
	}
};

subtest 'validate_repo_name / validate_client_id: hostile ids' => sub {
	# Strategy: an id becomes a directory or file name on the server, so
	# anything that could climb out of its directory or confuse a shell must
	# be refused.
	my $cycle = {};
	$cycle->{self} = $cycle;
	for my $routine (\&App::FileSync::validate_repo_name, \&App::FileSync::validate_client_id) {
		for my $bad (undef, '', $cycle, \*STDERR, '../x', 'a/b', '.hidden', '-rf', "a\nb", 'a b', "a\0", '%s', "caf$CONFIG{e_acute}", 'x' x ($CONFIG{max_id} + 1)) {
			my @result = $routine->($bad);
			is($result[0], 0, 'refused: ' . (defined $bad ? (ref $bad || substr($bad, 0, 20)) : 'undef'));
			like($result[1], qr/\S/, '... with a reason');
		}
		is(($routine->('x' x $CONFIG{max_id}))[0], 1, 'an id of exactly the maximum length is allowed');
		is(($routine->('0'))[0], 1, "'0' is a valid id (false in Perl, but not empty)");
	}
};

subtest 'parse_since / parse_until: hostile times' => sub {
	# Strategy: the spec maps a date or an epoch to a natural number, and
	# anything else to when.bad.  Values that are "nearly" numbers are the
	# interesting ones.
	is(App::FileSync::parse_since(undef), undef, 'undef: no bound');
	is(App::FileSync::parse_since('0'), 0, "'0' is the epoch, not false");
	is(App::FileSync::parse_until('2026-01-01'), App::FileSync::parse_since('2026-01-02') - 1, 'a date ends one second before the next day');
	for my $bad ('', ' 1', '1 ', '-1', '+1', '1e9', '0x10', '1.5', "1\n", '2026-02-30', '2026-13-01', '2026-1-1', '26-01-01', 'yesterday', "2026-01-01\n") {
		error_like(sub { App::FileSync::parse_since($bad, '--since') }, qr/\ABad --since '/, "refused: '$bad'");
	}

	# Old: \d matched the digits of other scripts, so "\x{663}" (an
	# Arabic-Indic 3) was accepted and numified, with a warning, as 0.
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	error_like(sub { App::FileSync::parse_since($CONFIG{arabic_three}) }, qr/\ABad --since/, 'a non-ASCII digit is refused');
	is_deeply(\@warnings, [], '... without a numeric warning');

	# Old: an epoch of 400 digits became Inf, which is not a natural number.
	error_like(sub { App::FileSync::parse_since('9' x 400) }, qr/\ABad --since/, 'an epoch too long to be exact is refused');
	error_like(sub { App::FileSync::parse_until('1' x ($CONFIG{epoch_digits} + 1)) }, qr/\ABad --until/, '... as is one of 16 digits');
	my $longest = '9' x $CONFIG{epoch_digits};
	returns_ok(App::FileSync::parse_since($longest), { type => 'integer', min => 0 }, 'a 15-digit epoch is a whole number');
	is(App::FileSync::parse_since($longest), $longest, '... and exact');
};

subtest 'conflict_name: hostile ids, names and lengths' => sub {
	# Strategy: the id comes from a client and lands in a file name, so it
	# must never add a directory; the name must stay inside the byte budget.
	my $name = App::FileSync::conflict_name('docs/a.txt', '../../etc/passwd', 0);
	like($name, qr{\Adocs/a\.conflict-[A-Za-z0-9._-]+-19700101T000000Z\.txt\z}, 'a slash in the id cannot add a directory');
	unlike($name, qr{\.\./}, '... nor climb out of one');
	like(App::FileSync::conflict_name('a.txt', '', 0), qr/\.conflict-unknown-/, 'an empty id becomes "unknown"');
	like(App::FileSync::conflict_name('a.txt', undef, 0), qr/\.conflict-unknown-/, 'undef too');
	like(App::FileSync::conflict_name('a.txt', '$$$', 0), qr/\.conflict-_-/, 'an id of nothing but punctuation is flattened');
	returns_ok(App::FileSync::conflict_name('x', 'pc', 0), { type => 'string', min => 1 }, 'a one-byte name still gives a name');

	my $long = App::FileSync::conflict_name(('s' x 1000) . '.' . ('e' x 300), 'pc', 0);
	cmp_ok(length($long), '<=', $CONFIG{conflict_bytes}, 'a long stem and a long extension fit in 200 bytes');

	# Old: the stem was cut at a byte count, which could split a UTF-8
	# character; macOS refuses a name that is not valid UTF-8.
	for my $pad (0, 1) {
		my $stem = ('x' x $pad) . ($CONFIG{e_acute} x 150);
		my $cut = App::FileSync::conflict_name("$stem.txt", 'pc', 0);
		my $copy = $cut;
		ok(utf8::decode($copy), "a UTF-8 stem (offset $pad) is never cut mid-character");
		cmp_ok(length($cut), '<=', $CONFIG{conflict_bytes}, '... and still fits');
	}
	my $raw = App::FileSync::conflict_name(("\xff" x 300) . '.txt', 'pc', 0);
	cmp_ok(length($raw), '<=', $CONFIG{conflict_bytes}, 'bytes that were never UTF-8 still fit');
};

subtest 'json_decode / json_encode: malformed, deep and cyclic data' => sub {
	# Strategy: JSON arrives from a peer, so every malformed document must
	# raise rather than return something half-built, and a cycle or a deep
	# document must not exhaust the stack.
	for my $bad ('', ' ', '{', '{"a":}', '[1,]', "{\"a\":1}\0", 'NaN', 'undefined') {
		dies_ok { App::FileSync::json_decode($bad) } 'malformed JSON raises: ' . join('', map { sprintf '%%%02x', ord } split //, substr($bad, 0, 8));
	}
	dies_ok { App::FileSync::json_decode(undef) } 'undef raises';

	my $deep = ('[' x $CONFIG{nesting}) . (']' x $CONFIG{nesting});
	my ($seconds, undef, $error) = timed(sub { App::FileSync::json_decode($deep) });
	like($error, qr/nesting|depth/i, 'deeply nested JSON is refused, not recursed into');
	cmp_ok($seconds, '<', $CONFIG{time_budget}, '... quickly');

	my $cycle = {};
	$cycle->{self} = $cycle;
	(undef, undef, $error) = timed(sub { App::FileSync::json_encode($cycle) });
	ok(defined $error && $error !~ /timed out/, 'a cyclic structure raises instead of looping');

	# Invalid UTF-8 inside a string comes back as the same bytes: names are
	# bytes, and the sync must not "repair" them into different names.
	my $decoded = App::FileSync::json_decode(qq{"$CONFIG{invalid_utf8}"});
	is($decoded, $CONFIG{invalid_utf8}, 'invalid UTF-8 survives decoding byte for byte');
	ok(!utf8::is_utf8($decoded), '... as a byte string');
	is(App::FileSync::json_decode(App::FileSync::json_encode({ p => $CONFIG{invalid_utf8} }))->{p}, $CONFIG{invalid_utf8}, '... and a round trip');
};

# ===========================================================================
# App::FileSync::Args
# ===========================================================================

subtest 'Args::named: malformed argument lists' => sub {
	# Strategy: public routines validate with named(); a wrong-shaped call
	# must give a catalogued error naming the routine, never the validator's
	# own text.
	my $lock = File::Spec->catfile(scratch(), 'a.lock');

	# Old: an odd-length list (or one plain value) died with Params::Get's
	# "Usage: Params::Get->App::FileSync::Args::named()", naming internals.
	error_is(sub { App::FileSync::Lock::acquire($lock) }, 'Lock::acquire: arguments must be a hashref or name => value pairs', 'one positional value');
	error_is(sub { App::FileSync::Lock::acquire(path => $lock, 'nonblock') }, 'Lock::acquire: arguments must be a hashref or name => value pairs', 'an odd-length list');
	error_is(sub { App::FileSync::Lock::acquire(path => $lock, bogus => 1) }, "Lock::acquire: 'bogus' is not a known argument", 'an unknown name');
	error_is(sub { App::FileSync::Lock::acquire() }, "Lock::acquire: 'path' is required", 'nothing at all');
	error_like(sub { App::FileSync::Lock::acquire(path => \*STDOUT) }, qr/\ALock::acquire: /, 'a typeglob where a string belongs');
	error_like(sub { App::FileSync::Lock::acquire(path => '') }, qr/\ALock::acquire: 'path' must be at least 1 character long/, 'an empty path');

	my %args = (deletions => 1, base_size => 10);
	error_is(sub { App::FileSync::Merge::check_delete_limit(%args, max_deletes => 1.5) }, "Merge::check_delete_limit: 'max_deletes' must be a whole number, not '1.5'", 'a fraction for an integer');
	error_is(sub { App::FileSync::Merge::check_delete_limit(%args, max_deletes => 9**9**9) }, "Merge::check_delete_limit: 'max_deletes' must be a whole number, not 'Inf'", 'Inf for an integer');
	error_is(sub { App::FileSync::Merge::check_delete_limit(%args, max_deletes => $CONFIG{arabic_three}) }, "Merge::check_delete_limit: 'max_deletes' must be a whole number, not '$CONFIG{arabic_three}'", 'a non-ASCII digit for an integer');
	error_is(sub { App::FileSync::Merge::check_delete_limit(%args, max_deletes => -1) }, "Merge::check_delete_limit: 'max_deletes' must be at least 0, not -1", 'a negative count');
	error_is(sub { App::FileSync::Merge::check_delete_limit(%args, max_delete_percent => 101) }, "Merge::check_delete_limit: 'max_delete_percent' must be no more than 100, not 101", 'over 100 per cent');

	# A hashref is the other accepted form, and must not be mutated.
	my $given = { path => $lock, nonblock => 1 };
	my $fh = App::FileSync::Lock::acquire($given);
	ok($fh, 'a single hashref is accepted');
	is_deeply($given, { path => $lock, nonblock => 1 }, '... and left as it was');
};

subtest 'Args::named: NaN cannot slip past min and max' => sub {
	# Old: NaN compares false with everything, so a max_delete_percent of
	# NaN passed "min => 0, max => 100", and then "deletions > NaN" was false
	# too: every deletion was allowed and the mass-deletion guard was off.
	my $nan = 9**9**9 / 9**9**9;
	for my $value ('nan', 'NaN', $nan) {
		error_like(sub { App::FileSync::Merge::check_delete_limit(deletions => 1000, base_size => 1000, max_delete_percent => $value) },
			qr/\AMerge::check_delete_limit: 'max_delete_percent' must be a number, not '/, "NaN ('$value') is refused");
	}
	error_like(sub { App::FileSync::Trash::prune(root => scratch(), now => 'nan') }, qr/\ATrash::prune: 'now' must be a number/, 'NaN as a time');
};

subtest 'Args::named: $_ and $@ are left alone' => sub {
	# Strategy: a validator that clobbers $_ breaks a caller's map or for
	# loop; one that clears $@ hides the caller's error.
	local $_ = $CONFIG{sentinel};
	local $@ = $CONFIG{sentinel};
	App::FileSync::Merge::check_delete_limit(deletions => 0);
	eval { App::FileSync::Merge::check_delete_limit(bogus => 1) };
	is($_, $CONFIG{sentinel}, '$_ is untouched');
	my @mapped = map { App::FileSync::Merge::check_delete_limit(deletions => $_) // 'ok' } 1 .. 3;
	is_deeply(\@mapped, [ ('ok') x 3 ], 'named() inside map sees the right $_');
};

# ===========================================================================
# App::FileSync::I18N
# ===========================================================================

subtest 'I18N::message: format injection and odd arguments' => sub {
	# Strategy: argument values come from users and peers; a value holding
	# a placeholder or a printf directive must be printed, not expanded.
	is(message('when.bad', { option => '%{value}s', value => '%{option}s' }), "Bad %{value}s '%{option}s' (use YYYY-MM-DD or an epoch)",
		'placeholders inside values are not expanded');
	is(message('when.bad', { option => '%n%s%x', value => '%%' }), "Bad %n%s%x '%%' (use YYYY-MM-DD or an epoch)", 'printf directives inside values are inert');
	like(message('no.such.key', { a => 1 }), qr/\Ano\.such\.key/, 'an unknown key still shows the key');
	like(message('when.bad', undef), qr/\ABad /, 'undef arguments');
	like(message('when.bad', [ 'not', 'a', 'hash' ]), qr/\ABad /, 'an array instead of a hash');
	my $cycle = {};
	$cycle->{self} = $cycle;
	my (undef, $text, $error) = timed(sub { message('when.bad', { option => $cycle, value => 'x' }) });
	ok(!defined $error, 'a cyclic argument does not loop or die');
	verbose("cyclic argument rendered as: " . ($text // 'undef'));
	for my $count (undef, '', 'many', 'NaN', -1, 1e300) {
		lives_ok { message('merge.too_many', { count => $count, max => 1 }) } 'a plural with count ' . ($count // 'undef');
	}
};

subtest 'I18N::parse_locale: hostile locale strings' => sub {
	# Strategy: LANG comes from the environment; nothing in it may become a
	# language or country code unless it has the documented shape.
	for my $bad (undef, '', 'C', 'POSIX', 'C.UTF-8', '../../etc/passwd', "en\n", 'english', 'e', 'en_USA', '12_34', 'x' x 10_000, "\x{263a}") {
		my $parts = App::FileSync::I18N::parse_locale($bad);
		returns_ok($parts, { type => 'hashref' }, 'a hash for ' . (defined $bad ? substr($bad, 0, 12) : 'undef'));
		ok(!defined $parts->{language} || $parts->{language} =~ /\A[a-z]{2,3}\z/, '... and no malformed language');
	}
	is_deeply(App::FileSync::I18N::parse_locale('en_GB.UTF-8@euro'), { language => 'en', country => 'GB' }, 'a full POSIX locale still parses');
};

subtest 'I18N::strip_location: hostile and repetitive text' => sub {
	# Strategy: strip_location runs on every error shown, including ones a
	# peer wrote; a regex that backtracks would let a peer stall the server.
	my @inputs = (
		'boom' . (' at x line 1.' x 100_000),
		("\n at a" x 50_000) . " line 1.\n",
		"boom\n at x line 1.\n" . ("\t\t" x 50_000) . "x\n" . 'y',
		('at ' x 100_000) . 'line',
		"x\n" x 100_000,
	);
	for my $index (0 .. $#inputs) {
		my ($seconds, $result, $error) = timed(sub { strip_location($inputs[$index]) });
		ok(!defined $error, "input $index is handled");
		cmp_ok($seconds, '<', $CONFIG{time_budget}, "... in under a second (${\ sprintf '%.3f', $seconds}s)");
	}
	is(strip_location(undef), '', 'undef becomes empty text');
	is(strip_location("path /tmp/at x line 1/f\n at lib/X.pm line 9.\n"), 'path /tmp/at x line 1/f', 'a path that looks like a location survives');
};

# ===========================================================================
# App::FileSync::IO
# ===========================================================================

subtest 'IO::open_file: only the documented modes' => sub {
	# Old: open_file passed any mode to open().  A pipe mode ran the "path"
	# as a shell command: open_file('touch /tmp/x', '-|') created /tmp/x.
	my $dir = scratch();
	my $marker = File::Spec->catfile($dir, 'pwned');
	for my $mode ('-|', '|-', '+<', '+>', '<&', '>&', '<:raw|', 'zz', '') {
		error_is(sub { App::FileSync::IO::open_file("echo hi > $marker", $mode) }, "Cannot read echo hi > $marker: Unknown open() mode '$mode'", "mode '$mode' is refused");
	}
	error_is(sub { App::FileSync::IO::open_file($marker, undef) }, "Cannot read $marker: Unknown open() mode ''", 'an undefined mode');
	ok(!-e $marker, 'no command ran');

	my $file = put_file(File::Spec->catfile($dir, 'f'), 'data');
	my $fh = App::FileSync::IO::open_file($file, '<:raw');
	returns_ok($fh, { type => 'handle' }, 'a mode with a layer is still accepted');
	error_is(sub { App::FileSync::IO::open_file(File::Spec->catfile($dir, 'missing'), '<') },
		"Cannot read ${\ File::Spec->catfile($dir, 'missing')}: ${\ errno_text(ENOENT) }", 'a missing file names the reason');
};

subtest 'IO::read_text: directories, devices, empty and odd files' => sub {
	my $dir = scratch();

	# Old: on Unix a directory opens for reading, and read_text died with
	# autodie's "Can't close(GLOB(0x...)) filehandle: 'Is a directory'",
	# which is not a catalogued message and leaks a Perl address.
	SKIP: {
		skip 'Windows cannot open a directory as a file', 1 if $IS_WIN32;
		error_is(sub { App::FileSync::IO::read_text($dir) }, "Cannot read $dir: ${\ errno_text(EISDIR) }", 'a directory is io.read');
	}
	error_like(sub { App::FileSync::IO::read_text($dir) }, qr/\ACannot read \Q$dir\E: /, 'a directory is io.read on every platform');

	is(App::FileSync::IO::read_text(File::Spec->devnull()), '', 'the null device reads as empty');
	is(App::FileSync::IO::read_text(put_file(File::Spec->catfile($dir, 'empty'), '')), '', 'a 0-byte file is an empty string, not undef');
	is(App::FileSync::IO::read_text(put_file(File::Spec->catfile($dir, 'blank'), " \t\n")), " \t\n", 'whitespace is kept');
	is(App::FileSync::IO::read_text(put_file(File::Spec->catfile($dir, 'raw'), "a\r\nb\0$CONFIG{invalid_utf8}")), "a\r\nb\0$CONFIG{invalid_utf8}", 'bytes come back unchanged');

	for my $name ('with space', 'semi;colon', 'dollar$(x)', "quote'", ($IS_WIN32 ? () : ("new\nline", 'star*', 'pipe|', 'dq"'))) {
		my $path = put_file(File::Spec->catfile($dir, $name), $name);
		is(App::FileSync::IO::read_text($path), $name, 'a name with shell characters: ' . ($name =~ s/\n/\\n/r));
	}

	SKIP: {
		skip 'cannot make symbolic links here', 1 unless can_symlink($dir);
		my $dangling = File::Spec->catfile($dir, 'dangling');
		symlink(File::Spec->catfile($dir, 'nowhere'), $dangling);
		error_is(sub { App::FileSync::IO::read_text($dangling) }, "Cannot read $dangling: ${\ errno_text(ENOENT) }", 'a dangling symlink');
	}

	SKIP: {
		skip_unless_can_revoke('read', 1, $dir);
		my $secret = put_file(File::Spec->catfile($dir, 'secret'), 'x');
		with_revoked(read => $secret, sub {
			error_like(sub { App::FileSync::IO::read_text($secret) }, qr/\ACannot read \Q$secret\E: \S/, 'an unreadable file');
		});
	}
};

subtest 'IO::write_atomic: disk full, a directory in the way, no permission' => sub {
	my $dir = scratch();
	my $target = put_file(File::Spec->catfile($dir, 'state.json'), 'old');

	# Disk full mid-write: the temporary file is a handle on /dev/full, so
	# the print or the close fails with a real ENOSPC.
	SKIP: {
		my $full = full_device() or skip 'no /dev/full', 3;
		my $temp = put_file(File::Spec->catfile($dir, '.filesync-tmp-full'), '');
		my $guard = mock_scoped 'App::FileSync::IO::temp_file' => sub {
			open my $fh, '>', $full or die "Cannot open $full: $!";
			return [ $fh, $temp ];
		};
		error_is(sub { App::FileSync::IO::write_atomic($target, 'x' x 65_536) }, "Cannot write $temp: ${\ errno_text(ENOSPC) }", 'ENOSPC is io.write');
		is(App::FileSync::IO::read_text($target), 'old', 'the old contents survive');
		ok(!-e $temp, 'the temporary file is removed');
	}

	# A directory where the file should go: the rename fails and leaves
	# neither the temporary file nor a changed directory behind.
	my $in_the_way = File::Spec->catdir($dir, 'occupied');
	make_path(File::Spec->catdir($in_the_way, 'child'));
	error_like(sub { App::FileSync::IO::write_atomic($in_the_way, 'x') }, qr/\ACannot move .+ to \Q$in_the_way\E: /, 'a non-empty directory in the way');
	is_deeply([ grep { /filesync-tmp/ } @{ App::FileSync::IO::list_dir($dir) } ], [], 'no temporary file is left');

	# A temp_file collaborator that fails upstream: the error is its own.
	{
		my $guard = mock_scoped 'App::FileSync::IO::temp_file' => sub { App::FileSync::I18N::throw('io.temp', { path => $dir, error => errno_text(ENOSPC) }) };
		error_is(sub { App::FileSync::IO::write_atomic($target, 'x') }, "Cannot create a temporary file in $dir: ${\ errno_text(ENOSPC) }", 'a failed temp_file propagates');
	}

	SKIP: {
		skip_unless_can_revoke('create', 2, $dir);
		my $locked = File::Spec->catdir($dir, 'readonly');
		make_path($locked);
		with_revoked(create => $locked, sub {
			error_like(sub { App::FileSync::IO::write_atomic(File::Spec->catfile($locked, 'f'), 'x') }, qr/\ACannot create a temporary file in \Q$locked\E: /, 'an unwritable directory');
			is_deeply(App::FileSync::IO::list_dir($locked), [], 'nothing was created');
		});
	}
};

subtest 'IO: hashing, listing and clearing hostile paths' => sub {
	my $dir = scratch();
	is(App::FileSync::IO::sha256_file($dir), undef, 'sha256_file of a directory is undef');
	is(App::FileSync::IO::sha256_file(File::Spec->catfile($dir, 'missing')), undef, '... of a missing file');
	is(App::FileSync::IO::sha256_file(File::Spec->devnull()), undef, '... of a device');
	is(App::FileSync::IO::list_dir(File::Spec->catdir($dir, 'missing')), undef, 'list_dir of a missing directory is undef');
	is(App::FileSync::IO::list_dir(put_file(File::Spec->catfile($dir, 'plain'), '')), undef, '... of a file');

	my $file = File::Spec->catfile($dir, 'plain');
	error_like(sub { App::FileSync::IO::ensure_dir(File::Spec->catdir($file, 'sub')) }, qr/\ACannot create directory /, 'ensure_dir under a file');

	SKIP: {
		skip 'cannot make symbolic links here', 2 unless can_symlink($dir);
		my $real = File::Spec->catdir($dir, 'real');
		make_path($real);
		put_file(File::Spec->catfile($real, 'keep'), 'precious');
		my $link = File::Spec->catfile($dir, 'link');
		symlink($real, $link);
		App::FileSync::IO::clear_target($link);
		ok(!-l $link, 'clear_target removes a symlink to a directory');
		is(App::FileSync::IO::read_text(File::Spec->catfile($real, 'keep')), 'precious', '... without touching what it pointed at');
	}
};

# ===========================================================================
# App::FileSync::Ignore
# ===========================================================================

subtest 'Ignore: catastrophic-backtracking patterns' => sub {
	# Strategy: the patterns come from the repo config, which the server
	# sends to every client.  A glob of many stars against a path that nearly
	# matches is the classic exponential case for a backtracking engine.
	my @cases = (
		[ ('*a' x $CONFIG{repeat}) . '*c',  ('a' x ($CONFIG{repeat} - 1)) . ('b' x 50) . 'c' ],
		[ ('**a' x $CONFIG{repeat}) . '**c', ('ab/' x 50) . 'c' ],
		[ ('*' x 200) . 'z',                 'a' x 5_000 ],
		[ ('?' x 300) . '*z',                'a' x 5_000 ],
		[ ('**/' x 50) . 'z',                ('a/' x 2_000) . 'y' ],
		[ '*a*a*a*a*a*a*a*a*a*b',            ('a/' x 1_000) . ('a' x 60) ],
	);
	for my $case (@cases) {
		my ($pattern, $path) = @{$case};
		my $ignore = App::FileSync::Ignore->new(patterns => [ $pattern ]);
		my ($seconds, undef, $error) = timed(sub { $ignore->match($path) });
		ok(!defined $error, 'pattern ' . substr($pattern, 0, 16) . '... completes');
		cmp_ok($seconds, '<', $CONFIG{time_budget}, sprintf('... in %.3fs', $seconds));
	}

	my $many = App::FileSync::Ignore->new(patterns => [ map { "dir$_/**/*.tmp" } 1 .. $CONFIG{many_patterns} ]);
	my ($seconds) = timed(sub { $many->match(('deep/' x 100) . 'file.txt') });
	cmp_ok($seconds, '<', $CONFIG{time_budget}, "$CONFIG{many_patterns} patterns against a deep path");
};

subtest 'Ignore: hostile patterns are literal globs' => sub {
	# Strategy: regex metacharacters in a pattern must match themselves; a
	# pattern must never be compiled as a regex the config author wrote.
	my $ignore = App::FileSync::Ignore->new(patterns => [ 'a.*(b', '[x]', '$(rm -rf)', '\\d+', '(?{ die })', undef, '', '   ', '!', '# comment' ]);
	is($ignore->match('a.*(b'), 1, 'regex characters match literally');
	is($ignore->match('aXXXb'), 0, '... and do not act as a regex');
	is($ignore->match('[x]'), 1, 'brackets are literal');
	is($ignore->match('x'), 0, '... not a class');
	is($ignore->match('(?{ die })'), 1, 'a code block is just text');
	is($ignore->match('$(rm -rf)'), 1, 'shell syntax is just text');
	is($ignore->match(undef), 0, 'an undef path is not ignored');
	is($ignore->match(''), 0, 'nor an empty one');
	error_like(sub { App::FileSync::Ignore->new(patterns => 'not-a-list') }, qr/\AIgnore->new: /, 'patterns must be a list');
	error_like(sub { App::FileSync::Ignore->new(patterns => { a => 1 }) }, qr/\AIgnore->new: /, '... not a hash');

	my $negated = App::FileSync::Ignore->new(patterns => [ '*.log', '!keep.log' ]);
	is($negated->match('keep.log'), 0, 'a negation re-includes');
	is($negated->match('dir/other.log'), 1, '... only what it names');
};

# ===========================================================================
# App::FileSync::Delta
# ===========================================================================

subtest 'Delta::decode_signature: hostile counts and lengths' => sub {
	# Strategy: a signature comes from the peer; the count must be checked
	# before any allocation, and the bytes must match it exactly.
	error_is(sub { App::FileSync::Delta::decode_signature('', -1) }, 'Bad signature block count', 'a negative count');
	error_is(sub { App::FileSync::Delta::decode_signature('', 'many') }, 'Bad signature block count', 'a word');
	error_is(sub { App::FileSync::Delta::decode_signature('', '1e3') }, 'Bad signature block count', 'an exponent');
	# Old: \d accepted "\x{663}", which numified to 0 and decoded as empty.
	error_is(sub { App::FileSync::Delta::decode_signature('', $CONFIG{arabic_three}) }, 'Bad signature block count', 'a non-ASCII digit');
	my ($seconds) = timed(sub { eval { App::FileSync::Delta::decode_signature('', 1_000_000_000) } });
	cmp_ok($seconds, '<', $CONFIG{time_budget}, 'a billion-block claim is refused without building a billion blocks');
	error_is(sub { App::FileSync::Delta::decode_signature('x' x 35, 1) }, 'Signature is 35 bytes, expected 36', 'one byte short');
	error_is(sub { App::FileSync::Delta::decode_signature(undef, 1) }, 'Signature is 0 bytes, expected 36', 'no bytes');
	is_deeply(App::FileSync::Delta::decode_signature(undef, undef), [], 'nothing and no count is an empty signature');
	returns_ok(App::FileSync::Delta::decode_signature("\0" x 36, 1), { type => 'arrayref', min => 1, max => 1 }, 'one record');
};

subtest 'Delta::read_op / apply: corrupt and truncated streams' => sub {
	# Strategy: the delta stream comes from the peer; every truncation and
	# every unknown record must raise, and a copy must not reach outside the
	# old file.
	error_is(sub { App::FileSync::Delta::read_op(string_handle('X')) }, "Bad delta record 'X'", 'an unknown record type');
	error_is(sub { App::FileSync::Delta::read_op(string_handle("\0")) }, "Bad delta record '\0'", 'a NUL record type');
	error_is(sub { App::FileSync::Delta::read_op(string_handle('C' . "\0" x 3)) }, 'Unexpected end of delta', 'a truncated copy header');
	error_is(sub { App::FileSync::Delta::read_op(string_handle('L' . "\0")) }, 'Unexpected end of delta', 'a truncated literal header');
	error_is(sub { App::FileSync::Delta::read_op(string_handle('L' . pack('N', 0xffffffff) . 'abc')) }, 'Unexpected end of delta', 'a literal that claims 4 GiB');
	is_deeply([ App::FileSync::Delta::read_op(string_handle('')) ], [], 'end of stream is an empty list');
	is_deeply([ App::FileSync::Delta::read_op(string_handle('L' . pack('N', 0))) ], [ 'literal', '' ], 'an empty literal');

	my $dir = scratch();
	my $old = put_file(File::Spec->catfile($dir, 'old'), 'abcdef');
	open my $out, '>', File::Spec->catfile($dir, 'new') or die $!;
	binmode $out;
	error_is(sub { App::FileSync::Delta::apply($old, string_handle('C' . pack('NN', 4, 100)), $out) }, "Unexpected end of $old", 'a copy past the end of the old file');
	error_is(sub { App::FileSync::Delta::apply($old, string_handle('C' . pack('NN', 0xfffffff0, 1)), $out) }, "Unexpected end of $old", 'a copy at a huge offset');
	error_is(sub { App::FileSync::Delta::apply(File::Spec->catfile($dir, 'missing'), string_handle(''), $out) }, "Cannot read ${\ File::Spec->catfile($dir, 'missing')}: ${\ errno_text(ENOENT) }", 'a missing old file');

	SKIP: {
		my $full = full_device() or skip 'no /dev/full', 1;
		open my $disk, '>', $full or die $!;
		$disk->autoflush(1);
		error_is(sub { App::FileSync::Delta::apply($old, string_handle('L' . pack('N', 3) . 'xyz'), $disk) }, "Cannot write the restored file: ${\ errno_text(ENOSPC) }", 'disk full while restoring');
	}
};

subtest 'Delta::diff / signature / block_size: hostile parameters' => sub {
	my $dir = scratch();
	my $file = put_file(File::Spec->catfile($dir, 'f'), 'x' x 100);
	error_is(sub { App::FileSync::Delta::diff($file, { blocklen => 16, blocks => [] }, undef) }, 'Delta: no output handle', 'no output handle');
	open my $out, '>', File::Spec->devnull() or die $!;
	error_is(sub { App::FileSync::Delta::diff($file, {}, $out) }, 'Delta: signature has no block length', 'no block length');
	error_is(sub { App::FileSync::Delta::diff($file, { blocklen => 0 }, $out) }, 'Delta: signature has no block length', 'a zero block length');
	for my $bad ('-1', 'abc', '1.5', '016', "16\n", $CONFIG{arabic_three}) {
		error_is(sub { App::FileSync::Delta::diff($file, { blocklen => $bad }, $out) }, "Delta: bad block length '$bad'", 'block length ' . ($bad =~ s/\n/\\n/r));
	}

	is(App::FileSync::Delta::signature(undef), undef, 'signature of undef');
	is(App::FileSync::Delta::signature(''), undef, '... of an empty path');
	is(App::FileSync::Delta::signature($dir), undef, '... of a directory');
	is(App::FileSync::Delta::signature($file), undef, '... of a file too small to be worth it');
	is(App::FileSync::Delta::signature(File::Spec->devnull()), undef, '... of a device');

	for my $size (undef, 0, -1, 'abc', 1e15, 9**9**9) {
		my $block = do { no warnings 'numeric'; App::FileSync::Delta::block_size($size) };
		returns_ok($block, { type => 'integer', min => 1, max => $MAX_DELTA_BLOCK }, 'block_size(' . ($size // 'undef') . ') stays in range');
	}
};

# ===========================================================================
# App::FileSync::Protocol
# ===========================================================================

subtest 'Protocol::recv: malformed frames from the peer' => sub {
	# Strategy: everything a misbehaving peer can put on one line.
	my @cases = (
		[ "{\n",        qr/\AProtocol: malformed message from the peer: / ],
		[ "[1,2]\n",    qr/\AProtocol: message is not an object\z/ ],
		[ "\"text\"\n", qr/\AProtocol: message is not an object\z/ ],
		[ "42\n",       qr/\AProtocol: message is not an object\z/ ],
		[ "null\n",     qr/\AProtocol: message is not an object\z/ ],
		[ "\n",         qr/\AProtocol: malformed message from the peer: / ],
		[ "{\"a\":1}",  qr/\AProtocol: connection closed by the peer\z/ ],
		[ '',           qr/\AProtocol: connection closed by the peer\z/ ],
		[ ('[' x $CONFIG{nesting}) . "\n", qr/\AProtocol: malformed message from the peer: .*nesting/ ],
	);
	for my $case (@cases) {
		my ($bytes, $pattern) = @{$case};
		my $connection = protocol_from($bytes);
		error_like(sub { $connection->recv() }, $pattern, 'refused: ' . substr($bytes =~ s/\n/\\n/gr, 0, 12));
	}
	my $eof = protocol_from('');
	eval { $eof->recv() };
	is($eof->transport_failed(), 1, 'end of file marks the transport as failed');
	error_is(sub { $eof->send({ cmd => 'x' }) }, 'Protocol: connection is closed', 'and nothing more can be sent');

	my $good = protocol_from(qq({"cmd":"hello","p":"$CONFIG{invalid_utf8}"}\n));
	is($good->recv()->{p}, $CONFIG{invalid_utf8}, 'invalid UTF-8 inside a string arrives as bytes');
	error_like(sub { App::FileSync::Protocol->new(in => 'not a handle', out => \*STDOUT) }, qr/\AProtocol->new: /, 'new refuses a string for a handle');
};

subtest 'Protocol: size limits hold before memory is spent' => sub {
	# Strategy: shrink each limit, then send just past it.  The real limits
	# are 64-256 MiB; the code paths are the same.
	{
		local $App::FileSync::Protocol::MAX_LINE = $CONFIG{small_limit};
		my $connection = protocol_from('x' x ($CONFIG{small_limit} * 100));
		error_is(sub { $connection->read_line() }, "Protocol: a message from the peer is longer than $CONFIG{small_limit} bytes", 'a line with no newline');
	}
	{
		local $App::FileSync::Protocol::MAX_WIRE = $CONFIG{small_limit};
		for my $length ($CONFIG{small_limit} + 1, -1, 'abc', '1e3', '0x10', $CONFIG{arabic_three}, "5\n", 9**9**9) {
			my $connection = protocol_from('x' x 10);
			error_is(sub { $connection->read_data({ len => $length }) }, 'Protocol: bad payload length', "length '$length'");
		}
		my $exact = protocol_from('y' x $CONFIG{small_limit});
		is(length($exact->read_data({ len => $CONFIG{small_limit} })), $CONFIG{small_limit}, 'a payload of exactly the limit');
	}
	{
		# A deflate bomb: a few KiB that would inflate to megabytes.
		local $App::FileSync::Protocol::MAX_INFLATED = $CONFIG{small_limit};
		my $bomb = deflate_raw("\0" x $CONFIG{bomb_bytes});
		verbose(sprintf 'bomb: %d bytes inflate to %d', length $bomb, $CONFIG{bomb_bytes});
		my $connection = protocol_from($bomb);
		error_is(sub { $connection->read_data({ len => length $bomb, z => 1 }) }, 'Protocol: compressed payload expands beyond the limit', 'a deflate bomb');
	}
	my $corrupt = protocol_from("\xff" x 64);
	error_like(sub { $corrupt->read_data({ len => 64, z => 1 }) }, qr/\AProtocol: (?:corrupt compressed payload|cannot decompress the payload)\z/, 'garbage marked as compressed');
	my $short = protocol_from('abc');
	error_is(sub { $short->read_data({ len => 10 }) }, 'Protocol: connection closed by the peer', 'a payload cut short');
};

subtest 'Protocol: a dropped connection and a broken handle' => sub {
	# Strategy: the peer goes away while we write, and the read end is a
	# handle that cannot be read at all.  Both must be catalogued errors that
	# mark the transport as failed.
	local $SIG{PIPE} = 'IGNORE';
	pipe(my $reader, my $writer) or die "pipe: $!";
	close $reader;
	open my $in, '<', File::Spec->devnull() or die $!;
	my $connection = App::FileSync::Protocol->new(in => $in, out => $writer);
	error_like(sub { $connection->send({ cmd => 'x' }) }, qr/\AProtocol: cannot write to the connection: \S/, 'writing to a peer that hung up');
	is($connection->transport_failed(), 1, '... marks the transport as failed');

	SKIP: {
		skip 'reading a write-only handle is not an error on Windows', 2 if $IS_WIN32;
		open my $write_only, '>', File::Spec->devnull() or die $!;
		open my $sink, '>', File::Spec->devnull() or die $!;
		my $broken = App::FileSync::Protocol->new(in => $write_only, out => $sink);
		error_like(sub { $broken->recv() }, qr/\AProtocol: read error: \S/, 'a handle that cannot be read');
		is($broken->transport_failed(), 1, '... marks the transport as failed');
	}
};

# ===========================================================================
# App::FileSync::Config
# ===========================================================================

subtest 'Config: upstream read and parse failures' => sub {
	# Strategy: read_text and json_decode stand in for the disk; make each
	# return the failures a real disk or a half-written file can give.
	my $dir = scratch();
	my $path = put_file(File::Spec->catfile($dir, 'config.json'), '{}');
	for my $case ([ '', 'empty' ], [ undef, 'undef' ], [ '{', 'truncated' ], [ "\0\0\0", 'binary' ], [ '{"repos":', 'cut mid-key' ]) {
		my ($text, $what) = @{$case};
		my $guard = mock_scoped 'App::FileSync::Config::read_text' => sub { $text };
		error_like(sub { App::FileSync::Config::load_client($path) }, qr/\ACannot parse \Q$path\E: /, "read_text returns $what");
	}
	for my $case ([ '[]', 'a list' ], [ '"x"', 'a string' ], [ '0', 'zero' ], [ 'null', 'null' ]) {
		my ($text, $what) = @{$case};
		my $guard = mock_scoped 'App::FileSync::Config::read_text' => sub { $text };
		error_is(sub { App::FileSync::Config::load_client($path) }, "$path is not a JSON object", "the document is $what");
	}
	{
		my $guard = mock_scoped 'App::FileSync::Config::json_decode' => sub { undef };
		error_is(sub { App::FileSync::Config::load_client($path) }, "$path is not a JSON object", 'json_decode returns undef');
	}
	{
		my $guard = mock_scoped 'App::FileSync::Config::read_text' => sub { '{"repos":[1],"ssh":"x"}' };
		my $config = App::FileSync::Config::load_client($path);
		is_deeply([ ref $config->{repos}, ref $config->{ssh} ], [ 'HASH', 'HASH' ], 'repos and ssh of the wrong type are replaced, not trusted');
	}

	SKIP: {
		skip 'Windows cannot open a directory as a file', 1 if $IS_WIN32;
		my $as_dir = File::Spec->catdir($dir, 'dir.json');
		make_path($as_dir);
		error_like(sub { App::FileSync::Config::load_client($as_dir) }, qr/\ACannot read \Q$as_dir\E: /, 'a directory named like the config file');
	}
};

subtest 'Config: hostile repo names and a missing home' => sub {
	my $root = scratch();
	for my $repo ('../etc', '..', '.', 'a/b', '', "x\n", '-x') {
		error_like(sub { App::FileSync::Config::load_repo($root, $repo) }, qr/\A(?:Bad repo name: |load_repo: )/, "load_repo refuses '" . ($repo =~ s/\n/\\n/r) . "'");
		error_like(sub { App::FileSync::Config::save_repo($root, $repo, {}) }, qr/\A(?:Bad repo name: |save_repo: )/, '... as does save_repo');
	}
	ok(!-e File::Spec->catdir($root, 'etc'), 'nothing was written outside the repo tree');
	error_is(sub { App::FileSync::Config::load_repo($root, 'absent') }, "No such repo 'absent' under $root (run filesync-admin repo create)", 'a repo that does not exist');

	local @ENV{qw(FILESYNC_HOME HOME USERPROFILE)} = ('', undef, '');
	error_is(sub { App::FileSync::Config::home_dir() }, 'Cannot determine your home directory; set FILESYNC_HOME', 'no home at all');
};

# ===========================================================================
# App::FileSync::Store
# ===========================================================================

subtest 'Store: traversal through repo, client and path names' => sub {
	my $root = scratch();
	my %config = (ignore => [], clients => {});
	for my $repo ('../x', '', 'a/b') {
		error_like(sub { App::FileSync::Store->new(root => $root, repo => $repo, config => {%config}) }, qr/\A(?:Store: |Store->new: )/, "repo '$repo' is refused");
	}
	my $store = App::FileSync::Store->new(root => $root, repo => 'docs', config => {%config});
	for my $client ('../../x', 'a/b', '', undef, "x\0") {
		error_like(sub { $store->base_path($client) }, qr/\AStore: /, 'client ' . (defined $client ? "'" . ($client =~ s/\0/\\0/r) . "'" : 'undef') . ' is refused');
	}
	for my $rel ('../escape', '/etc/passwd', 'a/../../b', "a\0b", 'C:x', '') {
		error_like(sub { $store->abs_path($rel) }, qr/\AUnsafe path '/, 'abs_path refuses ' . ($rel =~ s/\0/\\0/r));
	}

	SKIP: {
		skip 'cannot make symbolic links here', 1 unless can_symlink($root);
		my $master = $store->master_dir();
		make_path($master);
		my $outside = scratch();
		symlink($outside, File::Spec->catfile($master, 'link'));
		error_is(sub { $store->abs_path('link/file.txt') }, "Refusing to write through symlinked directory ${\ File::Spec->catfile($master, 'link') }", 'a symlinked parent directory');
	}
};

subtest 'Store: a corrupt index or base' => sub {
	# Strategy: the index is rewritten atomically, but a disk can still
	# return garbage; garbage must be an error, and a document of the wrong
	# shape must read as "no entries", never as entries.
	my $root = scratch();
	my $store = App::FileSync::Store->new(root => $root, repo => 'docs', config => { ignore => [], clients => {} });
	my $index = put_file($store->index_path(), '{"entries":');
	error_like(sub { $store->load_index() }, qr/\ACannot parse \Q$index\E: /, 'a truncated index');
	for my $shape ('[]', '{"entries":[1,2]}', '{"entries":"x"}', '{}', 'null') {
		put_file($index, $shape);
		is_deeply($store->load_index(), {}, "index $shape reads as empty");
	}
	put_file($index, '');
	error_like(sub { $store->load_index() }, qr/\ACannot parse /, 'a 0-byte index');
};

# ===========================================================================
# App::FileSync::Lock and App::FileSync::Scan
# ===========================================================================

subtest 'Lock::acquire: contention and impossible paths' => sub {
	my $dir = scratch();
	my $path = File::Spec->catfile($dir, 'locks', 'repo.lock');
	my $first = App::FileSync::Lock::acquire(path => $path, nonblock => 1);
	ok($first, 'the first lock is held');
	is(App::FileSync::Lock::acquire(path => $path, nonblock => 1), undef, 'a second one is refused, not blocked');
	close $first;
	ok(App::FileSync::Lock::acquire(path => $path, nonblock => 1), 'and granted once the first is released');

	my $file = put_file(File::Spec->catfile($dir, 'plain'), '');
	error_like(sub { App::FileSync::Lock::acquire(path => File::Spec->catfile($file, 'x.lock')) }, qr/\ACannot create directory /, 'a lock under a file');
	SKIP: {
		skip 'Windows lets a directory be opened for append', 1 if $IS_WIN32;
		my $as_dir = File::Spec->catdir($dir, 'dir.lock');
		make_path($as_dir);
		error_like(sub { App::FileSync::Lock::acquire(path => $as_dir) }, qr/\ACannot append to \Q$as_dir\E: /, 'a directory named like the lock');
	}
};

subtest 'Scan: links, devices, unreadable files and hostile names' => sub {
	my $root = scratch();
	put_file(File::Spec->catfile($root, 'ok.txt'), 'fine');
	my @names = ('with space', 'semi;colon', 'dollar$(x)', ($IS_WIN32 ? () : ("new\nline", "tab\tname")));
	put_file(File::Spec->catfile($root, $_), $_) for @names;
	SKIP: {
		skip 'cannot make symbolic links here', 2 unless can_symlink($root);
		symlink('/etc/passwd', File::Spec->catfile($root, 'escape'));
		symlink(File::Spec->catfile($root, 'nowhere'), File::Spec->catfile($root, 'dangling'));
		my $scan = App::FileSync::Scan::scan(root => $root);
		is($scan->{skipped}{escape}, 'symbolic link', 'a symlink out of the tree is skipped, not followed');
		is($scan->{skipped}{dangling}, 'symbolic link', 'a dangling symlink is skipped');
	}
	SKIP: {
		skip 'no mkfifo here', 1 if $IS_WIN32 || !eval { require POSIX; POSIX::mkfifo(File::Spec->catfile($root, 'fifo'), oct(600)) };
		my $scan = App::FileSync::Scan::scan(root => $root);
		is($scan->{skipped}{fifo}, 'not a regular file', 'a fifo is skipped (reading it would block)');
	}
	my $scan = App::FileSync::Scan::scan(root => $root);
	ok(exists $scan->{manifest}{$_}, 'a name with shell characters is scanned: ' . ($_ =~ s/\n/\\n/r)) for @names;
	returns_ok($scan, { type => 'hashref', schema => {
		manifest => { type => 'hashref' }, stats => { type => 'hashref' },
		skipped => { type => 'hashref' }, unreadable => { type => 'hashref' },
	} }, 'the documented shape');

	my $missing = App::FileSync::Scan::scan(root => File::Spec->catdir($root, 'missing'));
	is_deeply([ keys %{ $missing->{unreadable} } ], [ '.' ], 'a missing root is unreadable, not empty');
	error_like(sub { App::FileSync::Scan::scan() }, qr/\AScan::scan: /, 'no root');
	error_like(sub { App::FileSync::Scan::scan(root => $root, cache => [ 1 ]) }, qr/\AScan::scan: /, 'a cache of the wrong type');

	SKIP: {
		skip_unless_can_revoke('read', 2, $root);
		my $secret = put_file(File::Spec->catfile($root, 'secret'), 'x');
		with_revoked(read => $secret, sub {
			my $result = App::FileSync::Scan::scan(root => $root);
			ok(!exists $result->{manifest}{secret}, 'an unreadable file is not in the manifest');
			ok($result->{unreadable}{secret}, '... and is reported as unreadable, so it is never taken for a deletion');
		});
	}
};

subtest 'File descriptor exhaustion: fail safely, leak nothing' => sub {
	# Strategy: a child with "ulimit -n 64" opens descriptors until EMFILE,
	# then asks Scan, Lock and write_atomic to work.  Each must report the
	# error (or mark the tree unreadable) instead of dying or deleting, and
	# once a few descriptors are freed everything must work again, which shows
	# the failed calls did not keep what they had opened.
	plan skip_all => 'needs a POSIX shell with ulimit' if $IS_WIN32 || !-x '/bin/sh';
	my $dir = scratch();
	put_file(File::Spec->catfile($dir, 'tree', "f$_"), $_) for 1 .. $CONFIG{fd_files};
	my $script = put_file(File::Spec->catfile($dir, 'child.pl'), <<'PERL');
use strict;
use warnings;
use App::FileSync::Scan;
use App::FileSync::Lock;
use App::FileSync::IO;
use App::FileSync::I18N qw(strip_location);
my ($dir, $files) = @ARGV;
my @hoard;
while (open my $fh, '<', $0) { push @hoard, $fh }
my $why = "$!";
my $scan = App::FileSync::Scan::scan(root => "$dir/tree");
print "hoard=", scalar(@hoard), "\nwhy=$why\n";
print 'scan_unreadable=', join(',', sort keys %{ $scan->{unreadable} }), "\n";
print 'scan_files=', scalar(keys %{ $scan->{manifest} }), "\n";
eval { App::FileSync::Lock::acquire(path => "$dir/x.lock") };
print 'lock=', strip_location($@), "\n";
eval { App::FileSync::IO::write_atomic("$dir/out", 'x') };
print 'write=', strip_location($@), "\n";
splice @hoard, 0, 10;
my $again = App::FileSync::Scan::scan(root => "$dir/tree");
print 'again_files=', scalar(keys %{ $again->{manifest} }), "\n";
print 'again_lock=', (App::FileSync::Lock::acquire(path => "$dir/x.lock") ? 1 : 0), "\n";
PERL
	my $lib = File::Spec->rel2abs('lib');
	my $output = `/bin/sh -c 'ulimit -n $CONFIG{fd_limit} && exec "\$0" -I"\$1" "\$2" "\$3" "\$4"' "$^X" "$lib" "$script" "$dir" $CONFIG{fd_files} 2>&1`;
	verbose("child output:\n$output");
	my %got = $output =~ /^(\w+)=(.*)$/mg;
	my $emfile = errno_text(EMFILE);
	plan skip_all => "the child could not exhaust descriptors: $output" unless ($got{why} // '') eq $emfile;
	is($got{scan_unreadable}, '.', 'Scan marks the root unreadable instead of reporting an empty tree');
	is($got{scan_files}, 0, '... and lists no files that could be taken as deleted');
	is($got{lock}, "Cannot append to $dir/x.lock: $emfile", 'Lock::acquire reports EMFILE');
	is($got{write}, "Cannot create a temporary file in $dir: $emfile", 'write_atomic reports EMFILE');
	is($got{again_files}, $CONFIG{fd_files}, 'with descriptors free again, the scan sees every file');
	is($got{again_lock}, 1, '... and the lock is granted: nothing leaked');
};

# ===========================================================================
# App::FileSync::Trash, App::FileSync::Snapshot
# ===========================================================================

subtest 'Trash::prune: time travel across the retention boundary' => sub {
	# Strategy: freeze the clock, trash a file, then jump forward.  The
	# bucket must survive until its day is older than trash_days, and a
	# clock that runs backwards must never prune anything.
	my $dir = scratch();
	my $trash = File::Spec->catdir($dir, 'trash');
	freeze_time($CONFIG{now});
	my $source = put_file(File::Spec->catfile($dir, 'doomed.txt'), 'x');
	App::FileSync::Trash::move_to_trash(src => $source, rel => 'doomed.txt', root => $trash, epoch => now());

	advance_time($CONFIG{trash_days} - 1 => 'days');
	is_deeply(App::FileSync::Trash::prune(root => $trash, days => $CONFIG{trash_days}, now => now()), [], 'kept inside the retention window');
	advance_time(2 => 'days');
	my $removed = App::FileSync::Trash::prune(root => $trash, days => $CONFIG{trash_days}, now => now(), dry_run => 1);
	is(scalar @{$removed}, 1, 'a dry run past the window names the bucket');
	is(scalar @{ App::FileSync::Trash::versions(root => $trash, rel => 'doomed.txt') }, 1, '... and removes nothing');

	is_deeply(App::FileSync::Trash::prune(root => $trash, days => $CONFIG{trash_days}, now => 0), [], 'a clock reset to 1970 prunes nothing');
	is_deeply(App::FileSync::Trash::prune(root => $trash, days => 0, now => now()), [], 'days 0 means keep forever');
	is_deeply(App::FileSync::Trash::prune(root => $trash, days => -1, now => now()), [], '... as does a negative number');
	is(scalar @{ App::FileSync::Trash::prune(root => $trash, days => $CONFIG{trash_days}, now => now()) }, 1, 'a real prune removes it');
	is_deeply(App::FileSync::Trash::prune(root => File::Spec->catdir($dir, 'missing')), [], 'a missing trash directory is nothing to prune');
	Test::Mockingbird::TimeTravel::restore_all();

	error_like(sub { App::FileSync::Trash::move_to_trash(src => $source, rel => '../escape', root => $trash) }, qr/\AUnsafe path '\.\.\/escape': /, 'a rel that climbs out of the trash');
};

subtest 'Trash::date_of / Snapshot::is_date: dates from other scripts' => sub {
	# Old: both used \d, which matches Arabic-Indic and other digits, so a
	# directory named with them was taken for a dated bucket or snapshot.
	my $arabic = "\x{662}\x{660}\x{662}\x{666}";
	my $two = "\x{660}\x{661}";
	is(App::FileSync::Trash::date_of("/t/$arabic/$two/$two/x"), undef, 'date_of ignores non-ASCII digits');
	is(App::FileSync::Trash::date_of('/t/2026/01/02/x'), '2026-01-02', '... and still reads ASCII ones');
	is(App::FileSync::Trash::date_of('C:\\t\\2026\\01\\02\\x'), '2026-01-02', '... with backslashes too');
	is(App::FileSync::Trash::date_of(undef), undef, 'undef');
	is(App::FileSync::Trash::date_of('2026/01/02'), undef, 'a date with nothing around it is not a bucket');

	is(App::FileSync::Snapshot::is_date("$arabic-$two-$two"), 0, 'is_date refuses non-ASCII digits');
	for my $bad (undef, '', "2026-01-01\n", ' 2026-01-01', '2026-1-01', '20260101', \'2026-01-01', '2026-01-01/../x') {
		is(App::FileSync::Snapshot::is_date($bad), 0, 'is_date refuses ' . (defined $bad ? (ref $bad || ($bad =~ s/\n/\\n/r)) : 'undef'));
	}
	is(App::FileSync::Snapshot::is_date('2026-01-01'), 1, 'a real date');
};

# ===========================================================================
# App::FileSync::Merge
# ===========================================================================

subtest 'Merge::check_delete_limit: boundaries of the mass-deletion guard' => sub {
	# Strategy: the guard is what stops an emptied client tree from emptying
	# the master; every edge of it is tried.
	is(App::FileSync::Merge::check_delete_limit(deletions => $MAX_DELETES, base_size => $MAX_DELETES * 100), undef, 'exactly max_deletes is allowed');
	like(App::FileSync::Merge::check_delete_limit(deletions => $MAX_DELETES + 1, base_size => $MAX_DELETES * 100), qr/\Arefusing to delete /, 'one more is refused');
	like(App::FileSync::Merge::check_delete_limit(deletions => 10, base_size => 10), qr/\Arefusing to delete 10 of 10 known files/, 'emptying a small tree is refused');
	is(App::FileSync::Merge::check_delete_limit(deletions => 1, base_size => 1), undef, 'a single deletion is never blocked by the percentage');
	is(App::FileSync::Merge::check_delete_limit(deletions => 10, base_size => 10, force => 1), undef, 'force overrides');
	is(App::FileSync::Merge::check_delete_limit(), undef, 'no deletions, no refusal');
	like(App::FileSync::Merge::check_delete_limit(deletions => 1e15, base_size => 1e15), qr/\Arefusing/, 'astronomical counts are still refused');
	is(App::FileSync::Merge::check_delete_limit(deletions => 5, base_size => 0, max_deletes => 0, max_delete_percent => 0), undef, 'both limits off is documented as allowed');
	error_like(sub { App::FileSync::Merge::check_delete_limit(deletions => 'all') }, qr/\AMerge::check_delete_limit: 'deletions' must be a whole number/, 'a word for a count');
	error_like(sub { App::FileSync::Merge::check_delete_limit(force => 'yes please') }, qr/\AMerge::check_delete_limit: /, 'a string for a boolean');
};

# ===========================================================================
# App::FileSync::Transport::SSH and App::FileSync::Server
# ===========================================================================

subtest 'SSH::valid_server / valid_program: option and shell injection' => sub {
	# Strategy: the server and program end up on ssh's command line; a value
	# that starts with "-" becomes an ssh option (-oProxyCommand runs a
	# command), and shell syntax would run on the remote side.
	for my $bad (undef, '', '-oProxyCommand=id', 'user@-oProxyCommand=id', 'host;id', 'host id', "host\n", 'host`id`', 'a@b@c', '@host', 'user@', '[::1', 'host-', '$(id)', 'host|id', \'host') {
		is(App::FileSync::Transport::SSH::valid_server($bad), 0, 'server refused: ' . (defined $bad ? (ref $bad || ($bad =~ s/\n/\\n/r)) : 'undef'));
	}
	for my $good ('host', 'user@host', 'h.example.com', 'user.name@10.0.0.1', '[::1]', '0') {
		is(App::FileSync::Transport::SSH::valid_server($good), 1, "server allowed: $good");
	}
	for my $bad (undef, '', '-x', '--help', 'a;b', 'a b', '$(id)', '`id`', 'a|b', 'a&b', "a\nb", 'a>b', '~/bin/x', "a'b") {
		is(App::FileSync::Transport::SSH::valid_program($bad), 0, 'program refused: ' . (defined $bad ? ($bad =~ s/\n/\\n/r) : 'undef'));
	}
	is(App::FileSync::Transport::SSH::valid_program('/usr/local/bin/filesync-server'), 1, 'a plain path is allowed');
	error_like(sub { App::FileSync::Transport::SSH->new(server => 'host', repo => 'docs', client => 'pc', port => $CONFIG{arabic_three}) },
		qr/\ASSH transport: bad port '/, 'a port of non-ASCII digits is refused');
	error_like(sub { App::FileSync::Transport::SSH->new(server => 'host', repo => 'docs', client => 'pc', port => '65536') },
		qr/\ASSH transport: bad port '65536'/, 'a port past 65535');
};

subtest 'Server::validate_forced_command: a pinned key cannot be widened' => sub {
	# Strategy: the forced command pins a key to one repo and client; every
	# way of naming a different one, or smuggling another program, must fail.
	my %pinned = (repo => 'docs', client => 'pc', role => 'client');
	my @refused = (
		'rm -rf /',
		'evil-filesync-server',
		'filesync-server; rm -rf /',
		'filesync-server --repo other',
		'filesync-server --repo=other',
		'filesync-server --repo=docs --repo=other',
		'filesync-server --client pc2',
		'filesync-server --role replica',
		'filesync-server --root /',
		'filesync-server --repo',
		'filesync-server --proto=1',
		'filesync-server -x',
		"filesync-server --repo=docs\n--repo=other",
		'filesync-server --REPO=other',
	);
	for my $command (@refused) {
		my ($ok, $why) = App::FileSync::Server::validate_forced_command($command, \%pinned);
		is($ok, 0, 'refused: ' . ($command =~ s/\n/\\n/r));
		like($why, qr/\Athe remote command |\Aunexpected /, '... with a reason');
	}
	for my $command (undef, '', '   ', 'filesync-server', '/usr/bin/filesync-server --repo docs --client=pc --role client --proto 2') {
		my ($ok) = App::FileSync::Server::validate_forced_command($command, \%pinned);
		is($ok, 1, 'allowed: ' . ($command // 'undef'));
	}
	my ($ok) = App::FileSync::Server::validate_forced_command('filesync-server --repo docs', {});
	is($ok, 0, 'a key pinned to nothing cannot name a repo');
};

done_testing();
