#!/usr/bin/env perl

# White-box tests: one subtest per function, including the private helpers,
# for every module under lib/.  Modules appear in dependency order, so a
# failure in an early section explains failures further down.
#
# Strategy: each function is first shown to work on an ordinary input, then
# attacked: wrong types, hostile strings, boundary values, and its
# collaborators made to fail part-way (through Test::Mockingbird), so every
# guard clause and error message is forced at least once.  Errors are
# compared as whole strings after strip_location(), because the catalogue
# text is what a person sees.
#
# Private subs are callable here because Sub::Private and Sub::Protected
# allow it under HARNESS_ACTIVE; run this file with prove, not perl.

use strict;
use warnings;

use Cwd ();
use Digest::SHA ();
use Encode ();
use Errno qw(ENOENT EACCES EXDEV);
use File::Basename ();
use FindBin qw($Bin);
use lib "$Bin/lib";
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use Readonly;
use Scalar::Util qw(blessed);
use Test::Memory::Cycle;
use Test::Mockingbird;
use Test::Most;
use Test::Returns;
use Time::HiRes ();
use Time::Local ();

use App::FileSync::Platform;
use App::FileSync;
use App::FileSync::Args;
use App::FileSync::Base;
use App::FileSync::Config;
use App::FileSync::Delta;
use App::FileSync::Constants;
use App::FileSync::IO;
use App::FileSync::Ignore;
use App::FileSync::Lock;
use App::FileSync::Merge;
use App::FileSync::Process;
use App::FileSync::Protocol;
use App::FileSync::Scan;
use App::FileSync::Settings;
use App::FileSync::Snapshot;
use App::FileSync::Store;
use App::FileSync::Admin;
use App::FileSync::Server;
use App::FileSync::Client;
use App::FileSync::CLI;
use TestSync;
use App::FileSync::Trash;
use App::FileSync::Transport::Local;
use App::FileSync::Transport::SSH;
use App::FileSync::Verify;
use App::FileSync::I18N qw(strip_location);

BEGIN {
	# Without the harness the private subs refuse to run and every subtest
	# would fail for a reason that has nothing to do with the code.
	plan skip_all => 'run under prove: private subs need HARNESS_ACTIVE' unless $ENV{HARNESS_ACTIVE};
}

# Values shared by many subtests.  Named so a reader sees what each one is
# for, not just its value.
Readonly my %CONFIG => (
	sentinel     => 'sentinel: must survive the call',
	routine      => 'Test::routine',
	huge_length  => 100_000,
	nasty_string => "a\x00b\nc\td%{x}s%%%s",
	win32        => 'MSWin32',
	linux        => 'linux',
	v5_42        => '5.042000',
	v5_43        => '5.043000',
	v5_41        => '5.041999',
);

# --- helpers ----------------------------------------------------------------

# Purpose: show internal state when the run is verbose, and only then, so a
# normal prove run stays quiet.
sub verbose {
	my (@lines) = @_;
	diag(@lines) if $ENV{TEST_VERBOSE};
	return;
}

# Purpose: run $code, insist it dies, and compare the person-visible text of
# the error exactly.  Returns the raw error for further checks.
sub error_is {
	my ($code, $expected, $name) = @_;

	my $ok = eval { $code->(); 1 };
	my $error = $@;
	if ($ok) {
		fail("$name (it did not die)");
		return;
	}
	is(strip_location($error), $expected, $name);
	verbose("raw error for '$name': $error");
	return $error;
}

# Purpose: prove a call leaves the punctuation globals as it found them.  A
# helper that assigns to $_ without local() corrupts its caller's loop
# variable, which is a bug that tests of the return value never see.
sub preserves_globals {
	my ($code, $name) = @_;

	local $_ = $CONFIG{sentinel};
	local $/ = "\n";
	local $, = undef;
	local $\ = undef;
	local $@ = $CONFIG{sentinel};
	eval { $code->(); 1 };
	# $@ is ours to clobber with the eval above; check the rest.
	is($_, $CONFIG{sentinel}, "$name leaves \$_ alone");
	is($/, "\n", "$name leaves \$/ alone");
	ok(!defined $, && !defined $\, "$name leaves \$, and \$\\ alone");
	return;
}

# Purpose: prove an object is freed once its last reference goes.
# Test::Memory::Cycle cannot walk compiled regexes, so objects holding them
# are checked this way instead: a cycle would keep the weak copy alive.
sub freed_ok {
	my ($build, $name) = @_;

	my $object = $build->();
	Scalar::Util::weaken(my $weak = $object);
	undef $object;
	ok(!defined $weak, "$name is freed when released");
	return;
}

# Purpose: a fresh directory for one subtest, removed at exit.
sub scratch { return tempdir(CLEANUP => 1) }

# Purpose: write a file in one call, creating its directory.
sub put_file {
	my ($path, $content, $mtime) = @_;

	make_path(File::Basename::dirname($path));
	open my $fh, '>', $path or die "Cannot write $path: $!";
	binmode $fh;
	print {$fh} $content;
	close $fh;
	utime($mtime, $mtime, $path) if defined $mtime;
	return $path;
}

# Purpose: remove a tree, ignoring what cannot be removed.
sub remove_tree_quiet {
	my ($path) = @_;
	File::Path::remove_tree($path, { error => \my $ignored });
	return;
}

# Purpose: read a whole file as bytes.
sub slurp {
	my ($path) = @_;

	open my $fh, '<', $path or die "Cannot read $path: $!";
	binmode $fh;
	local $/;
	my $content = <$fh>;
	close $fh;
	return $content;
}

# Purpose: the spelling the environment gives a variable back.  Windows
# environment variables are case-insensitive and %ENV hands them back in upper
# case, so a test that names one must not assume it kept its case.
sub env_name {
	my ($name) = @_;
	return $^O eq $CONFIG{win32} ? uc $name : $name;
}

require File::Basename;

# ============================================================================
# App::FileSync::Platform
# ============================================================================

subtest 'Platform::wants_plain_end_of_scope_hook' => sub {
	# Strategy: only Windows on 5.42.x needs the pure-Perl hook.  The
	# interesting cases are the edges of that range and inputs that are
	# not version numbers at all, which must answer 0, not warn or die.
	my $wants = \&App::FileSync::Platform::wants_plain_end_of_scope_hook;

	returns_ok($wants->($CONFIG{win32}, $CONFIG{v5_42}), { type => 'integer', min => 0, max => 1 }, 'answers 0 or 1');
	is($wants->($CONFIG{win32}, $CONFIG{v5_42}), 1, 'Windows on 5.42.0 wants it');
	is($wants->($CONFIG{win32}, '5.042999'), 1, 'and the last 5.42 release');
	is($wants->($CONFIG{win32}, $CONFIG{v5_41}), 0, 'not 5.41 (lower edge)');
	is($wants->($CONFIG{win32}, $CONFIG{v5_43}), 0, 'not 5.43 (upper edge, exclusive)');
	is($wants->($CONFIG{linux}, $CONFIG{v5_42}), 0, 'not another OS on 5.42');

	# Hostile and malformed input: every one must be a plain no.
	my @bad = (
		[ undef, $CONFIG{v5_42}, 'an undefined OS' ],
		[ $CONFIG{win32}, undef, 'an undefined version' ],
		[ $CONFIG{win32}, '', 'an empty version' ],
		[ $CONFIG{win32}, 'v5.42.0', 'a v-string spelling' ],
		[ $CONFIG{win32}, '5.042abc', 'trailing junk after the number' ],
		[ $CONFIG{win32}, "5.042\n", 'a trailing newline' ],
		[ $CONFIG{win32}, '-5.042', 'a negative number' ],
		[ 'mswin32', $CONFIG{v5_42}, 'the OS name in the wrong case' ],
		[ "MSWin32\0", $CONFIG{v5_42}, 'an OS name with a NUL' ],
		[ $CONFIG{win32}, [], 'a reference for the version' ],
	);
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	is($wants->(@{$_}[0, 1]), 0, "no for $_->[2]") for @bad;
	is_deeply(\@warnings, [], 'and none of them warns');
	preserves_globals(sub { $wants->($CONFIG{win32}, $CONFIG{v5_42}) }, 'wants_plain_end_of_scope_hook');
};

subtest 'Platform::use_plain_end_of_scope_hook' => sub {
	# Strategy: it must set the variable only when asked to and only when
	# nobody has chosen an implementation already; a user's explicit choice
	# always wins.  The decision itself is mocked to prove it is delegated.
	my $use = \&App::FileSync::Platform::use_plain_end_of_scope_hook;
	local %ENV = %ENV;

	delete $ENV{B_HOOKS_ENDOFSCOPE_IMPLEMENTATION};
	is($use->($CONFIG{win32}, $CONFIG{v5_42}), 1, 'sets it for Windows 5.42');
	is($ENV{B_HOOKS_ENDOFSCOPE_IMPLEMENTATION}, 'PP', 'to the pure-Perl implementation');

	$ENV{B_HOOKS_ENDOFSCOPE_IMPLEMENTATION} = 'XS';
	is($use->($CONFIG{win32}, $CONFIG{v5_42}), 0, 'an existing choice is not overridden');
	is($ENV{B_HOOKS_ENDOFSCOPE_IMPLEMENTATION}, 'XS', 'and stays as the user set it');

	# An empty value is still a choice someone made.
	$ENV{B_HOOKS_ENDOFSCOPE_IMPLEMENTATION} = '';
	is($use->($CONFIG{win32}, $CONFIG{v5_42}), 0, 'an empty choice is kept too');

	delete $ENV{B_HOOKS_ENDOFSCOPE_IMPLEMENTATION};
	is($use->($CONFIG{linux}, $CONFIG{v5_42}), 0, 'other platforms are left alone');
	ok(!exists $ENV{B_HOOKS_ENDOFSCOPE_IMPLEMENTATION}, 'without creating the variable');

	my @asked;
	mock 'App::FileSync::Platform::wants_plain_end_of_scope_hook' => sub { push @asked, [@_]; 0 };
	$use->('X', 'Y');
	is_deeply(\@asked, [ [ 'X', 'Y' ] ], 'the decision is delegated with both arguments');
	restore_all();
	ok(!exists $ENV{B_HOOKS_ENDOFSCOPE_IMPLEMENTATION}, 'a "no" from the decision sets nothing');
};

# ============================================================================
# App::FileSync::I18N
# ============================================================================

subtest 'I18N::register and unregister' => sub {
	# Strategy: a catalogue is global state, so every registration is undone.
	# The guards must refuse anything that is not a short lower-case code or
	# not a hash, because a bad code would later be matched by language().
	my $catalogue = { 'test.hello' => 'Hallo %{name}s' };
	is(App::FileSync::I18N::register('xx', $catalogue), 'xx', 'returns the language');
	is(App::FileSync::I18N::message('test.hello', { name => 'Welt' }, 'xx'), 'Hallo Welt', 'and its entries are used');
	is(App::FileSync::I18N::unregister('xx'), 1, 'unregister reports a removal');
	is(App::FileSync::I18N::unregister('xx'), 0, 'and a second one finds nothing');

	for my $bad (undef, '', 'X', 'EN', 'e', 'engl', 'e1', "en\n", 'en_GB', "../en") {
		my $shown = defined $bad ? $bad : '';
		error_is(sub { App::FileSync::I18N::register($bad, {}) },
			"Bad language code '$shown' (want two or three lower-case letters)",
			'register refuses ' . (defined $bad ? "'\Q$bad\E'" : 'undef'));
	}
	for my $bad (undef, [], 'string', \'ref', sub { 1 }) {
		error_is(sub { App::FileSync::I18N::register('yy', $bad) },
			"The catalogue for 'yy' is not a hash", 'register refuses a catalogue of ' . (ref $bad || 'plain value'));
	}
	is(App::FileSync::I18N::unregister('yy'), 0, 'nothing was registered by the refusals');

	# English is the fallback and must never go.
	is(App::FileSync::I18N::unregister('en'), 0, 'English cannot be unregistered');
	is(App::FileSync::I18N::unregister(undef), 0, 'undef is not a language');
	like(App::FileSync::I18N::message('args.missing', { what => 'x' }, 'en'), qr/required/, 'English still works');
};

subtest 'I18N::parse_locale' => sub {
	# Strategy: the locale comes from the environment, which anyone can set.
	# Every hostile spelling must produce a clean "no language" rather than a
	# half-parsed one.
	my $parse = \&App::FileSync::I18N::parse_locale;

	is_deeply($parse->('en_GB.UTF-8'), { language => 'en', country => 'GB' }, 'language, country and charset');
	is_deeply($parse->('de-at'), { language => 'de', country => 'AT' }, 'a hyphen and lower-case country');
	is_deeply($parse->('fr@euro'), { language => 'fr', country => undef }, 'a modifier without a country');
	is_deeply($parse->('DE'), { language => undef, country => 'DE' }, 'a bare upper-case pair is a country');
	is_deeply($parse->('De'), { language => 'de', country => undef }, 'mixed case is a language');
	is_deeply($parse->('ast'), { language => 'ast', country => undef }, 'a three-letter language');
	returns_ok($parse->('en'), { type => 'hashref' }, 'always a hashref');
	memory_cycle_ok($parse->('en_GB'), 'with no cycles');

	my $none = { language => undef, country => undef };
	for my $bad (undef, '', 'C', 'POSIX', 'c.UTF-8', 'posix', 'e', 'engl_GB', 'en_GBR', '12', 'en_G1',
		"en\nGB", "en_GB\0", '../../etc/passwd', 'en GB', 'x' x $CONFIG{huge_length}) {
		my $label = defined $bad ? substr($bad, 0, 20) : 'undef';
		is_deeply($parse->($bad), $none, "no language from '\Q$label\E'");
	}
	preserves_globals(sub { $parse->('en_GB') }, 'parse_locale');
};

subtest 'I18N::country_language' => sub {
	my $country = \&App::FileSync::I18N::country_language;

	is($country->('DE'), 'de', 'a known country');
	is($country->('gb'), 'en', 'in any case');
	is($country->(undef), undef, 'undef gives undef');
	is($country->('ZZ'), undef, 'an unknown country gives undef');
	is($country->(''), undef, 'so does an empty one');
	# A hash lookup must not autovivify or accept a stringified reference.
	is($country->([]), undef, 'a reference is not a country');
};

subtest 'I18N::language' => sub {
	# Strategy: the precedence is argument, then config, then each locale
	# variable in turn.  Each level is shown to win over the next, and a
	# language without a catalogue falls through to the country, then English.
	local %ENV = %ENV;
	delete @ENV{qw(FILESYNC_LANG LC_ALL LC_MESSAGES LANG)};
	local $App::FileSync::I18N::config{language};
	App::FileSync::I18N::register('de', { 'test.k' => 'de' });

	is(App::FileSync::I18N::language(), 'en', 'English with nothing set');
	is(App::FileSync::I18N::language('de'), 'de', 'an argument with a catalogue');
	is(App::FileSync::I18N::language('xx'), 'en', 'an argument without one falls back');
	is(App::FileSync::I18N::language('xx_AT'), 'de', 'but its country can still choose');
	is(App::FileSync::I18N::language('fr_DE'), 'de', 'the country is a hint for a language without a catalogue');

	$ENV{LANG} = 'de_DE.UTF-8';
	is(App::FileSync::I18N::language(), 'de', 'LANG is read');
	$ENV{LC_ALL} = 'C';
	is(App::FileSync::I18N::language(), 'en', 'LC_ALL beats LANG, even when it is C');
	$ENV{FILESYNC_LANG} = 'de';
	$ENV{LC_ALL} = 'en_US';
	is(App::FileSync::I18N::language(), 'de', 'FILESYNC_LANG beats LC_ALL');
	$App::FileSync::I18N::config{language} = 'en';
	is(App::FileSync::I18N::language(), 'en', 'the configured language beats the environment');
	is(App::FileSync::I18N::language('de'), 'de', 'and the argument beats the configuration');
	is(App::FileSync::I18N::language(''), 'en', 'an empty argument is no argument');

	# A hostile environment must not reach a catalogue that is not there.
	$App::FileSync::I18N::config{language} = undef;
	$ENV{FILESYNC_LANG} = "de\n; rm -rf /";
	is(App::FileSync::I18N::language(), 'en', 'garbage in FILESYNC_LANG means English');

	App::FileSync::I18N::unregister('de');
};

subtest 'I18N::message' => sub {
	# Strategy: message() must always return text, never die, whatever it is
	# given: an unknown key still shows its arguments, a non-hash argument is
	# ignored, and placeholder syntax inside an argument is not expanded a
	# second time (which would let a file name inject a format).
	is(App::FileSync::I18N::message('args.missing', { what => 'x' }), 'x is required', 'a plain entry');
	is(App::FileSync::I18N::message('args.too_few', { what => 'x', count => 1 }), 'x must have at least 1 entry', 'singular');
	is(App::FileSync::I18N::message('args.too_few', { what => 'x', count => 3 }), 'x must have at least 3 entries', 'plural');
	is(App::FileSync::I18N::message('no.such.key', { b => 2, a => undef }), 'no.such.key (a=, b=2)', 'an unknown key lists its arguments, sorted');
	is(App::FileSync::I18N::message('no.such.key'), 'no.such.key', 'and with none, just the key');
	is(App::FileSync::I18N::message('args.missing', 'not a hash'), ' is required', 'a non-hash argument is treated as none');
	is(App::FileSync::I18N::message('args.missing', { what => '%{what}s %s %%' }), '%{what}s %s %% is required',
		'placeholders inside a value are not expanded again');
	is(App::FileSync::I18N::message('args.missing', { what => $CONFIG{nasty_string} }), "$CONFIG{nasty_string} is required",
		'control characters pass through unchanged');

	# A registered language without the key falls back to English.
	App::FileSync::I18N::register('zz', {});
	is(App::FileSync::I18N::message('args.missing', { what => 'x' }, 'zz'), 'x is required', 'missing entries fall back to English');
	App::FileSync::I18N::unregister('zz');

	my $long = 'y' x $CONFIG{huge_length};
	is(length App::FileSync::I18N::message('args.missing', { what => $long }), $CONFIG{huge_length} + length(' is required'), 'a huge value is not truncated');
	returns_ok(App::FileSync::I18N::message('args.missing', {}), { type => 'string' }, 'always a string');
	preserves_globals(sub { App::FileSync::I18N::message('args.too_few', { count => 2 }) }, 'message');
};

subtest 'I18N::throw' => sub {
	# Strategy: the error must carry the catalogue text on its own first line
	# (so strip_location can remove croak's location without touching it),
	# and trace mode must add a stack trace that strip_location also removes.
	my $line = __LINE__ + 1;
	my $error = do { eval { App::FileSync::I18N::throw('args.missing', { what => 'x' }) }; $@ };
	like($error, qr/\Ax is required\n at \Q${\ __FILE__}\E line $line\.\n\z/, 'text, newline, then the caller\'s location');
	is(strip_location($error), 'x is required', 'which strip_location removes');

	{
		local $App::FileSync::I18N::config{trace} = 1;
		my $traced = do { eval { App::FileSync::I18N::throw('args.missing', { what => 'x' }) }; $@ };
		like($traced, qr/\Ax is required\n.*line \d+/s, 'trace mode keeps the text first');
		is(strip_location($traced), 'x is required', 'and its trace is removed too');
	}

	error_is(sub { App::FileSync::I18N::throw('no.such.key', { a => 1 }) }, 'no.such.key (a=1)', 'an unknown key still raises');
	{
		# An undefined key is a caller bug; Perl's own warning about it is
		# expected, and the point is that throw still raises.
		local $SIG{__WARN__} = sub { };
		error_is(sub { App::FileSync::I18N::throw(undef) }, '', 'even an undefined key raises rather than returning');
	}
};

subtest 'I18N::warning' => sub {
	# Strategy: a warning goes through carp, so it can be caught with
	# __WARN__; it must not die and must return true for "or" chains.
	my @seen;
	local $SIG{__WARN__} = sub { push @seen, @_ };
	is(App::FileSync::I18N::warning('args.missing', { what => 'x' }), 1, 'returns 1');
	is(scalar @seen, 1, 'one warning');
	is(strip_location($seen[0]), 'x is required', 'with the catalogue text');
	App::FileSync::I18N::warning('no.such.key');
	is(strip_location($seen[1]), 'no.such.key', 'an unknown key warns too');
};

subtest 'I18N::os_error' => sub {
	# Strategy: it reads $! unless given an exception that knows its errno,
	# and must never return undef (the caller interpolates it).
	{
		local $! = ENOENT;
		my $expected = "$!";
		is(App::FileSync::I18N::os_error(), $expected, 'the current $!');
		is(App::FileSync::I18N::os_error('plain string'), $expected, 'a plain string is not an exception');
		is(App::FileSync::I18N::os_error({ errno => 'x' }), $expected, 'nor is an unblessed hash');
	}
	{
		package Local::Errno;
		sub new { return bless { e => $_[1] }, $_[0] }
		sub errno { return $_[0]{e} }
	}
	is(App::FileSync::I18N::os_error(Local::Errno->new('Disk on fire')), 'Disk on fire', 'an exception with errno');
	is(App::FileSync::I18N::os_error(Local::Errno->new(undef)), '', 'an undefined errno is an empty string');
	{
		package Local::NoErrno;
		sub new { return bless {}, $_[0] }
	}
	local $! = EACCES;
	my $denied = "$!";
	is(App::FileSync::I18N::os_error(Local::NoErrno->new()), $denied, 'an object without errno falls back to $!');
	local $! = 0;
	returns_ok(App::FileSync::I18N::os_error(), { type => 'string' }, 'a string even with no error');
};

subtest 'I18N::strip_location' => sub {
	# Strategy: strip only a real trailing location.  A path that merely
	# contains "at ... line" inside the message must survive, or an error
	# about such a file would be mangled.
	my $strip = \&App::FileSync::I18N::strip_location;

	is($strip->("msg\n at lib/X.pm line 3.\n"), 'msg', 'a croak location');
	is($strip->("msg\n at lib/X.pm line 3.\n\tmain::f() called at t/x.t line 9\n"), 'msg', 'a confess trace');
	is($strip->("msg at lib/X.pm line 3.\n"), 'msg', 'a die location on the same line');
	is($strip->("Can't open 'x': No such file at (eval 12) line 2.\n"), "Can't open 'x': No such file", 'a string-eval location is removed too');
	is($strip->("Unknown open() mode 'zz' at (eval 284)[/perl/lib/Fatal.pm:1712] line 146.\n"), "Unknown open() mode 'zz'",
		'and one naming where the eval was compiled (autodie on Perl 5.40)');
	is($strip->("x at (eval 1)[unclosed line 2."), "x at (eval 1)[unclosed line 2.", 'an unclosed bracket is not a location');
	is($strip->("file at home line 5.txt\n at lib/X.pm line 3.\n"), 'file at home line 5.txt', 'a path that looks like a location is kept');
	is($strip->(undef), '', 'undef is an empty string');
	is($strip->("trailing   \n\n"), 'trailing', 'trailing whitespace goes');
	is($strip->(''), '', 'an empty string stays empty');

	{
		package Local::Stringy;
		use overload '""' => sub { "object text\n at Foo.pm line 1.\n" }, fallback => 1;
	}
	is($strip->(bless {}, 'Local::Stringy'), 'object text', 'an object is stringified first');
	preserves_globals(sub { $strip->("x at y line 1.") }, 'strip_location');
};

subtest 'I18N::_select' => sub {
	# Strategy: selectors nest and may be malformed; a missing form falls
	# back to "other", and a selector with neither yields an empty string
	# rather than undef or a loop.
	my $select = \&App::FileSync::I18N::_select;
	my $plural = { _by => 'count', one => 'one', other => 'many' };

	is($select->('plain', {}, 'en'), 'plain', 'a plain string is returned as is');
	is($select->($plural, { count => 1 }, 'en'), 'one', 'English singular');
	is($select->($plural, { count => 0 }, 'en'), 'many', 'English zero is plural');
	is($select->($plural, { count => 0 }, 'fr'), 'one', 'French zero is singular');
	is($select->($plural, { count => 1 }, 'ja'), 'many', 'Japanese has no singular');
	is($select->($plural, { count => 1 }, 'qq'), 'one', 'an unknown language uses the English rule');
	is($select->({ one => 'one', other => 'many' }, { count => 1 }, 'en'), 'one', 'count is the default selector');

	# Hostile counts all become 0, which is plural in English.
	for my $bad (undef, '', 'abc', '1e3', '1 ', "1\n", [], '0x1') {
		my $label = defined $bad ? (ref $bad || "'\Q$bad\E'") : 'undef';
		is($select->($plural, { count => $bad }, 'en'), 'many', "count $label is treated as 0");
	}
	is($select->($plural, { count => '1.0' }, 'en'), 'one', 'a decimal one is still one');
	is($select->($plural, { count => -1 }, 'en'), 'many', 'minus one is plural');

	my $gendered = { _by => 'gender', female => 'she', other => 'they' };
	is($select->($gendered, { gender => 'female' }, 'en'), 'she', 'gender selects');
	is($select->($gendered, { gender => 'unknown' }, 'en'), 'they', 'an unknown gender is other');
	is($select->($gendered, {}, 'en'), 'they', 'no gender is other');

	my $nested = { _by => 'gender', other => $plural };
	is($select->($nested, { count => 2 }, 'en'), 'many', 'selectors nest');
	is($select->({ _by => 'count', one => 'x' }, { count => 5 }, 'en'), '', 'no matching form and no other: empty');
	is($select->(undef, {}, 'en'), '', 'undef: empty');
};

subtest 'I18N::_interpolate and _format' => sub {
	# Strategy: only %{name}FMT and %% are special.  A lone % or a malformed
	# placeholder must be left as text, and a value of the wrong type must
	# render without a warning.
	my $interpolate = \&App::FileSync::I18N::_interpolate;
	my $format = \&App::FileSync::I18N::_format;

	is($interpolate->('%{a}s and %{b}d', { a => 'x', b => 7 }), 'x and 7', 'string and number');
	is($interpolate->('100%%', {}), '100%', '%% is a percent sign');
	is($interpolate->('50% off %s', {}), '50% off %s', 'a lone % and a bare %s are text');
	is($interpolate->('%{a}', { a => 'x' }), '%{a}', 'a placeholder without a conversion is text');
	is($interpolate->('%{a-b}s', { 'a-b' => 'x' }), '%{a-b}s', 'a name that is not \w is text');
	is($interpolate->('%{n}05.1f', { n => 3.14159 }), '003.1', 'flags, width and precision');
	is($interpolate->('%{missing}s|%{missing}d', {}), '|0', 'missing values are empty or 0');

	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	is($format->('d', 'not a number'), '0', 'a non-number renders as 0');
	is($format->('s', undef), '', 'undef as a string is empty');
	is($format->('x', undef), '0', 'undef as hex is 0');
	is($format->('s', $CONFIG{nasty_string}), $CONFIG{nasty_string}, 'a value is not reinterpreted');
	is_deeply(\@warnings, [], 'no warnings for wrong types');
	preserves_globals(sub { $interpolate->('%{a}s', { a => 1 }) }, '_interpolate');
};

subtest 'I18N::_describe' => sub {
	my $describe = \&App::FileSync::I18N::_describe;

	is($describe->({}), '', 'nothing for no arguments');
	is($describe->({ z => 1, a => 2 }), ' (a=2, z=1)', 'sorted pairs');
	is($describe->({ a => undef }), ' (a=)', 'undef as empty');
};

# ============================================================================
# App::FileSync::Base
# ============================================================================

{
	# A minimal subclass: Base is a mixin, so it is tested through an object
	# the way Admin, Client and Server use it.
	package Local::BaseUser;
	our @ISA = ('App::FileSync::Base');
	sub new { my ($class, %args) = @_; return bless {%args}, $class }
	sub raise { my ($self, @args) = @_; return $self->_throw(@args) }
}

subtest 'Base::i18n, language and _throw' => sub {
	# Strategy: the object's language must reach the catalogue; an object
	# with no language uses the global choice.  _throw is protected, so a
	# subclass may call it and its error has the catalogue text.
	App::FileSync::I18N::register('qq', { 'args.missing' => '%{what}s fehlt' });
	my $german = Local::BaseUser->new(language => 'qq');
	my $plain = Local::BaseUser->new();

	is($german->language(), 'qq', 'language returns the stored code');
	is($plain->language(), undef, 'and undef when none was set');
	is($german->i18n('args.missing', { what => 'x' }), 'x fehlt', 'i18n uses the object language');
	is($plain->i18n('args.missing', { what => 'x' }), 'x is required', 'and falls back without one');
	is($plain->i18n('args.missing'), ' is required', 'arguments are optional');

	my @passed;
	mock 'App::FileSync::I18N::message' => sub { @passed = @_; 'mocked' };
	is($german->i18n('k', { a => 1 }), 'mocked', 'i18n returns what message renders');
	is_deeply(\@passed, [ 'k', { a => 1 }, 'qq' ], 'passing key, arguments and the object language');
	restore_all();

	error_is(sub { $german->raise('args.missing', { what => 'x' }) }, 'x fehlt', '_throw raises in the object language');
	error_is(sub { $plain->raise('no.key') }, 'no.key', 'and raises for an unknown key');
	memory_cycle_ok($german, 'the object holds no cycles');
	App::FileSync::I18N::unregister('qq');
};

# ============================================================================
# App::FileSync::Args
# ============================================================================

subtest 'Args::named' => sub {
	# Strategy: named() accepts pairs or one hashref and returns a validated
	# hashref.  An empty @_ must not reach get_params (which refuses it);
	# everything else is the validator's job, tested through _explain.
	my $schema = { name => { type => 'string', min => 1 }, size => { type => 'integer', optional => 1 } };

	is_deeply(App::FileSync::Args::named([ name => 'a' ], $schema, $CONFIG{routine}), { name => 'a' }, 'pairs');
	is_deeply(App::FileSync::Args::named([ { name => 'a', size => 2 } ], $schema, $CONFIG{routine}), { name => 'a', size => 2 }, 'a hashref');
	returns_ok(App::FileSync::Args::named([ name => 'a' ], $schema, $CONFIG{routine}), { type => 'hashref' }, 'a hashref back');

	my $called = 0;
	mock 'App::FileSync::Args::get_params' => sub { $called++; return {} };
	is_deeply(App::FileSync::Args::named([], { x => { type => 'string', optional => 1 } }, $CONFIG{routine}), {}, 'no arguments at all');
	is($called, 0, 'and get_params is not asked about an empty list');
	restore_all();

	error_is(sub { App::FileSync::Args::named([], $schema, $CONFIG{routine}) },
		"$CONFIG{routine}: 'name' is required", 'a missing argument');
	error_is(sub { App::FileSync::Args::named([ name => 'a', evil => 1 ], $schema, $CONFIG{routine}) },
		"$CONFIG{routine}: 'evil' is not a known argument", 'an unknown argument is refused, not ignored');
	error_is(sub { App::FileSync::Args::named([ name => 'a', size => '1; drop' ], $schema, $CONFIG{routine}) },
		"$CONFIG{routine}: 'size' must be a whole number, not '1; drop'", 'an injected integer');
	error_is(sub { App::FileSync::Args::named([ name => '' ], $schema, $CONFIG{routine}) },
		"$CONFIG{routine}: 'name' must be at least 1 character long", 'an empty string');
	dies_ok { App::FileSync::Args::named([ 'odd' ], $schema, $CONFIG{routine}) } 'an odd list of pairs dies';
};

subtest 'Args::positional' => sub {
	# Strategy: positions map to names; undef means "not given", so an
	# optional argument can be skipped but a required one cannot.  A lone
	# hashref must be one argument, not a list of pairs.
	my $names = [qw(path count)];
	my $schema = { path => { type => 'string' }, count => { type => 'integer', optional => 1 } };

	is_deeply(App::FileSync::Args::positional([ 'a', 2 ], $names, $schema, $CONFIG{routine}), { path => 'a', count => 2 }, 'both');
	is_deeply(App::FileSync::Args::positional([ 'a', undef ], $names, $schema, $CONFIG{routine}), { path => 'a' }, 'undef is omitted');
	is_deeply(App::FileSync::Args::positional([ 'a' ], $names, $schema, $CONFIG{routine}), { path => 'a' }, 'a short list');

	my $hash_schema = { opts => { type => 'hashref' } };
	is_deeply(App::FileSync::Args::positional([ { a => 1 } ], ['opts'], $hash_schema, $CONFIG{routine}), { opts => { a => 1 } },
		'a lone hashref stays one argument');

	error_is(sub { App::FileSync::Args::positional([ undef, 1 ], $names, $schema, $CONFIG{routine}) },
		"$CONFIG{routine}: 'path' is required", 'an undef required argument');
	error_is(sub { App::FileSync::Args::positional([ 'a', 'many' ], $names, $schema, $CONFIG{routine}) },
		"$CONFIG{routine}: 'count' must be a whole number, not 'many'", 'a bad optional argument');

	# Extra arguments beyond the names break the precondition #a <= #n and
	# must be refused, not silently dropped.
	error_is(sub { App::FileSync::Args::positional([ 'a', 1, 'extra' ], $names, $schema, $CONFIG{routine}) },
		"$CONFIG{routine}: takes at most 2 arguments, not 3", 'extra arguments are refused');
	error_is(sub { App::FileSync::Args::positional([ 'a', 'b' ], ['only'], { only => { type => 'string' } }, $CONFIG{routine}) },
		"$CONFIG{routine}: takes at most 1 argument, not 2", 'in the singular too');
	my $validated = 0;
	mock 'App::FileSync::Args::_validate' => sub { $validated++; return {} };
	eval { App::FileSync::Args::positional([ 1, 2, 3 ], $names, $schema, $CONFIG{routine}) };
	is($validated, 0, 'the refusal comes before validation');
	restore_all();
};

subtest 'Args::with_options' => sub {
	# Strategy: the option map must be visible inside the block, nest, and be
	# restored afterwards even when the block dies.
	my $schema = { trash_days => { type => 'integer', min => 0 } };

	error_is(sub {
		App::FileSync::Args::with_options({ trash_days => '--trash-days' }, sub {
			App::FileSync::Args::named([ trash_days => -1 ], $schema, $CONFIG{routine});
		});
	}, '--trash-days must be at least 0, not -1', 'the option name replaces the parameter');
	is_deeply(\%App::FileSync::Args::OPTION, {}, 'and is gone after a die');

	my @seen = App::FileSync::Args::with_options({ a => '--a' }, sub {
		App::FileSync::Args::with_options({ b => '--b' }, sub { return (sort keys %App::FileSync::Args::OPTION) });
	});
	is_deeply(\@seen, [qw(a b)], 'nested maps combine');
	is(App::FileSync::Args::with_options({}, sub { 'value' }), 'value', 'the block\'s value is returned');
	is_deeply([ App::FileSync::Args::with_options({}, sub { (1, 2) }) ], [ 1, 2 ], 'in list context too');
	dies_ok { App::FileSync::Args::with_options({}, 'not code') } 'a non-code block dies';
	dies_ok { App::FileSync::Args::with_options('not a hash', sub { 1 }) } 'a non-hash map dies';
	is_deeply(\%App::FileSync::Args::OPTION, {}, 'and leaves nothing behind');
};

subtest 'Args::_validate' => sub {
	# Strategy: when the validator refuses something _explain cannot name,
	# its text is passed on with its own prefix and location removed.  The
	# validator is mocked so the translation is tested exactly.
	my $schema = { a => { type => 'string', optional => 1 } };

	mock 'App::FileSync::Args::validate_strict' => sub { die "Params::Validate::Strict line 12: validate_strict: something odd at /x/Strict.pm line 99.\n" };
	error_is(sub { App::FileSync::Args::_validate({}, $schema, $CONFIG{routine}) },
		"$CONFIG{routine}: something odd", 'prefix and location are removed');
	restore_all();

	mock 'App::FileSync::Args::validate_strict' => sub { return };
	error_is(sub { App::FileSync::Args::_validate({}, $schema, $CONFIG{routine}) },
		"$CONFIG{routine}:", 'a false result without an error is still a refusal');
	restore_all();

	my $explained = 0;
	mock 'App::FileSync::Args::validate_strict' => sub { die "nope\n" };
	mock 'App::FileSync::Args::_explain' => sub { $explained++; return };
	error_is(sub { App::FileSync::Args::_validate({}, $schema, $CONFIG{routine}) }, "$CONFIG{routine}: nope", 'the raw reason when _explain returns');
	is($explained, 1, '_explain is asked first');
	restore_all();

	my $valid = App::FileSync::Args::_validate({ a => 'x' }, $schema, $CONFIG{routine});
	is_deeply($valid, { a => 'x' }, 'a valid input is returned');
	memory_cycle_ok($valid, 'without cycles');
};

subtest 'Args::_explain' => sub {
	# Strategy: one case per catalogue key, each with a hostile value, and
	# the boundary on both sides of every min and max.  The cases call
	# _explain directly, so they test the explanation and not the validator.
	my $explain = sub { App::FileSync::Args::_explain($_[0], $_[1], $CONFIG{routine}) };
	my $p = sub { "$CONFIG{routine}: '$_[0]'" };

	my @cases = (
		[ { x => 1 }, {}, "${\ $p->('x')} is not a known argument", 'unknown' ],
		[ {}, { x => { type => 'string' } }, "${\ $p->('x')} is required", 'missing' ],
		[ { x => 'abc' }, { x => { type => 'number' } }, "${\ $p->('x')} must be a number, not 'abc'", 'not a number' ],
		[ { x => [] }, { x => { type => 'number' } }, "${\ $p->('x')} must be a number, not 'ARRAY'", 'a reference as a number' ],
		[ { x => '1.5' }, { x => { type => 'integer' } }, "${\ $p->('x')} must be a whole number, not '1.5'", 'not an integer' ],
		[ { x => '1e3' }, { x => { type => 'integer' } }, "${\ $p->('x')} must be a whole number, not '1e3'", 'exponent notation is not an integer' ],
		[ { x => "1\n" }, { x => { type => 'integer' } }, "${\ $p->('x')} must be a whole number, not '1\n'", 'a trailing newline' ],
		[ { x => -1 }, { x => { type => 'integer', min => 0 } }, "${\ $p->('x')} must be at least 0, not -1", 'below min' ],
		[ { x => 101 }, { x => { type => 'number', max => 100 } }, "${\ $p->('x')} must be no more than 100, not 101", 'above max' ],
		[ { x => '' }, { x => { type => 'string', min => 1 } }, "${\ $p->('x')} must be at least 1 character long", 'too short (singular)' ],
		[ { x => 'abcd' }, { x => { type => 'string', max => 3 } }, "${\ $p->('x')} must be at most 3 characters long", 'too long' ],
		[ { x => [] }, { x => { type => 'arrayref', min => 2 } }, "${\ $p->('x')} must have at least 2 entries", 'too few' ],
		[ { x => { a => 1, b => 2 } }, { x => { type => 'hashref', max => 1 } }, "${\ $p->('x')} must have at most 1 entry", 'too many' ],
		[ { x => 'c' }, { x => { type => 'string', memberof => [qw(a b)] } }, "${\ $p->('x')} must be one of a, b, not 'c'", 'not one of' ],
		[ { x => 'a b' }, { x => { type => 'string', matches => qr/\A\w+\z/ } }, "${\ $p->('x')} is not in the expected form: 'a b'", 'bad form' ],
	);
	for my $case (@cases) {
		my ($input, $schema, $expected, $name) = @{$case};
		error_is(sub { $explain->($input, $schema) }, $expected, $name);
	}

	# The boundaries themselves are allowed.
	lives_ok { $explain->({ x => 0 }, { x => { type => 'integer', min => 0, max => 0 } }) } 'min and max are inclusive';
	lives_ok { $explain->({ x => 'a' }, { x => { type => 'string', min => 1, max => 1 } }) } 'and so are lengths';
	lives_ok { $explain->({ x => undef }, { x => { type => 'integer', min => 5 } }) } 'an undefined value is the validator\'s concern';
	lives_ok { $explain->({}, { x => 'not a hash rule' }) } 'a non-hash rule is skipped';
	lives_ok { $explain->({ x => 'b' }, { x => { type => 'string', memberof => 'not a list' } }) } 'a memberof that is not a list is ignored';
	is($explain->({ x => 'ok' }, { x => { type => 'string', isa => 'Foo' } }), undef, 'a rule it does not check: returns');

	# A string is measured as a string even when it is long.
	my $long = 'z' x $CONFIG{huge_length};
	error_is(sub { $explain->({ x => $long }, { x => { type => 'string', max => 10 } }) },
		"${\ $p->('x')} must be at most 10 characters long", 'a huge string is measured, not echoed');

	# Unknown arguments are reported before missing ones, in sorted order,
	# so the message is stable from run to run.
	error_is(sub { $explain->({ b => 1, a => 1 }, { c => { type => 'string' } }) }, "${\ $p->('a')} is not a known argument", 'first unknown, sorted');

	# The option map renames the argument in every message.
	local %App::FileSync::Args::OPTION = (x => '--ex');
	error_is(sub { $explain->({}, { x => { type => 'string' } }) }, '--ex is required', 'the option name is used');
	preserves_globals(sub { $explain->({ x => 1 }, { x => { type => 'integer' } }) }, '_explain');
};

# ============================================================================
# App::FileSync::IO
# ============================================================================

# Purpose: a write handle whose flush fails, standing in for a full disk.
# /dev/full accepts the print into the buffer and fails at close, which is
# exactly the late failure write_atomic and append_line must catch.
sub full_disk_handle {
	open my $fh, '>', '/dev/full' or return;
	return $fh;
}

# Purpose: close a handle that was made to fail, without Perl's "unable to
# close filehandle properly" warning, which is the expected outcome here.
sub discard_handle {
	my ($fh) = @_;
	local $SIG{__WARN__} = sub { };
	no warnings 'io';
	eval { close $fh };
	return;
}

subtest 'IO::open_file' => sub {
	# Strategy: each mode is named in its error, an unknown mode still raises
	# with a reason, and the handle is binary (no CRLF or encoding layers).
	my $dir = scratch();
	my $path = put_file(File::Spec->catfile($dir, 'a'), "x\r\n");
	my $missing = File::Spec->catfile($dir, 'missing');
	my $enoent = do { local $! = ENOENT; "$!" };

	my $fh = App::FileSync::IO::open_file($path, '<');
	ok(defined fileno($fh), 'a readable handle');
	is(do { local $/; <$fh> }, "x\r\n", 'read in binary mode');
	close $fh;

	error_is(sub { App::FileSync::IO::open_file($missing, '<') }, "Cannot read $missing: $enoent", 'reading a missing file');
	my $nodir = File::Spec->catfile($dir, 'no', 'such', 'f');
	error_is(sub { App::FileSync::IO::open_file($nodir, '>') }, "Cannot write $nodir: $enoent", 'writing into a missing directory');
	error_is(sub { App::FileSync::IO::open_file($nodir, '>>') }, "Cannot append to $nodir: $enoent", 'appending likewise');

	error_is(sub { App::FileSync::IO::open_file($path, 'zz') }, "Cannot read $path: Unknown open() mode 'zz'",
		'an unknown mode still says why (old: an empty reason)');
	# Windows refuses a directory with EACCES rather than EISDIR.
	my $is_dir = do { local $! = $^O eq 'MSWin32' ? Errno::EACCES() : Errno::EISDIR(); "$!" };
	error_is(sub { App::FileSync::IO::open_file($dir, '>') }, "Cannot write $dir: $is_dir", 'a directory cannot be written');
};

subtest 'IO::read_text' => sub {
	# Strategy: whole-file reads must not depend on the caller's $/, must
	# keep every byte, and must say which file could not be read.
	my $dir = scratch();
	my $bytes = join '', map { chr } 0 .. 255;
	my $path = put_file(File::Spec->catfile($dir, 'bin'), $bytes);

	{
		local $/ = \1;	# a caller in record mode must not get one byte
		is(App::FileSync::IO::read_text($path), $bytes, 'every byte, whatever $/ is');
	}
	is(App::FileSync::IO::read_text(put_file(File::Spec->catfile($dir, 'empty'), '')), '', 'an empty file is an empty string');
	returns_ok(App::FileSync::IO::read_text($path), { type => 'string' }, 'a string');

	my $missing = File::Spec->catfile($dir, 'missing');
	error_is(sub { App::FileSync::IO::read_text($missing) }, "Cannot read $missing: ${\ do { local $! = ENOENT; qq{$!} }}", 'a missing file');
	preserves_globals(sub { App::FileSync::IO::read_text($path) }, 'read_text');
};

subtest 'IO::temp_file' => sub {
	# Strategy: the temp must be exclusive, named with the prefix the scanner
	# skips, created with the umask's mode rather than File::Temp's 0600, and
	# its directory created on demand.  A failing File::Temp is reported.
	my $dir = File::Spec->catdir(scratch(), 'new', 'dir');
	my $made = App::FileSync::IO::temp_file($dir);
	returns_ok($made, { type => 'arrayref', min => 2, max => 2 }, 'a [handle, path] pair');
	my ($fh, $path) = @{$made};
	ok(-d $dir, 'the directory was created');
	like(File::Basename::basename($path), qr/\A\Q$App::FileSync::Constants::TEMP_PREFIX\E\w{10}\z/, 'named with the temp prefix');
	SKIP: {
		skip 'no POSIX modes on Windows', 1 if $^O eq 'MSWin32';
		is((stat $path)[2] & oct(777), oct(666) & ~umask, 'mode follows the umask, not 0600');
	}
	close $fh;
	my (undef, $second) = @{ App::FileSync::IO::temp_file($dir) };
	isnt($second, $path, 'a second temp in the same directory is distinct');

	mock 'File::Temp::tempfile' => sub { die "Error in tempfile() using template: Too many open files
" };
	my $error = do { eval { App::FileSync::IO::temp_file($dir) }; $@ };
	like(strip_location($error), qr/\ACannot create a temporary file in \Q$dir\E: /, 'a failing File::Temp is io.temp');
	restore_all();

	my $file = put_file(File::Spec->catfile(scratch(), 'file'), 'x');
	my $under = File::Spec->catdir($file, 'sub');
	like(strip_location(do { eval { App::FileSync::IO::temp_file($under) }; $@ }), qr/\ACannot create directory \Q$under\E: /,
		'a file where the directory should be is io.mkdir');
};

subtest 'IO::write_atomic' => sub {
	# Strategy: a reader must see the old content or the new, never a mix,
	# and no temp may be left behind by a failed write, whether it fails at
	# the write, at close (a full disk) or at the rename.
	my $dir = scratch();
	my $path = File::Spec->catfile($dir, 'f');
	is(App::FileSync::IO::write_atomic($path, "one\n"), 1, 'returns 1');
	is(slurp($path), "one\n", 'writes the content');
	App::FileSync::IO::write_atomic($path, "two\n");
	is(slurp($path), "two\n", 'replaces it');
	App::FileSync::IO::write_atomic($path, '');
	is(slurp($path), '', 'an empty write is a real write');

	my $temps = sub { scalar grep { /\A\Q$App::FileSync::Constants::TEMP_PREFIX\E/ } @{ App::FileSync::IO::list_dir($dir) } };
	is($temps->(), 0, 'no temps after success');

	SKIP: {
		my $full = full_disk_handle();
		skip 'no /dev/full here', 3 unless $full;
		my $temp = put_file(File::Spec->catfile($dir, "$App::FileSync::Constants::TEMP_PREFIX" . 'fake'), '');
		mock 'App::FileSync::IO::temp_file' => sub { return [ $full, $temp ] };
		my $error = do { eval { App::FileSync::IO::write_atomic($path, 'x' x 65536) }; $@ };
		restore_all();
		discard_handle($full);
		is(strip_location($error), "Cannot write $temp: ${\ do { local $! = Errno::ENOSPC(); qq{$!} }}", 'a full disk is io.write');
		ok(!-e $temp, 'and the temp is removed');
		is(slurp($path), '', 'and the old content is untouched');
	}

	# A non-empty directory in the way makes the rename fail.
	my $blocked = File::Spec->catdir($dir, 'blocked');
	put_file(File::Spec->catfile($blocked, 'inside'), 'x');
	my $error = do { eval { App::FileSync::IO::write_atomic($blocked, 'data') }; $@ };
	like(strip_location($error), qr/\ACannot move \S+ to \Q$blocked\E: \S/, 'a failed rename is io.rename');
	is($temps->(), 0, 'and leaves no temp behind');
	is(slurp(File::Spec->catfile($blocked, 'inside')), 'x', 'and does not touch the directory');
};

subtest 'IO::install_file' => sub {
	# Strategy: mode and mtime go on before the rename, so the file appears
	# complete; whatever was at the target (file, symlink, empty directory)
	# is replaced, a non-empty directory is refused and left alone.
	my $dir = scratch();
	my $target = File::Spec->catfile($dir, 't');
	my $mtime = 1_700_000_000.5;
	my $temp = put_file(File::Spec->catfile($dir, 'tmp1'), 'new');

	is(App::FileSync::IO::install_file($temp, $target, $mtime, oct(640)), $target, 'returns the target');
	is(slurp($target), 'new', 'the content is in place');
	ok(!-e $temp, 'the temp is gone');
	cmp_ok(abs((stat $target)[9] - $mtime), '<', 1, 'the mtime was set');
	SKIP: {
		skip 'no POSIX modes on Windows', 1 if $^O eq 'MSWin32';
		is((stat $target)[2] & oct(777), oct(640), 'the mode was set');
	}

	# The mode is masked to permission bits: a full st_mode, with its
	# file-type bits, must not reach chmod as garbage.
	SKIP: {
		skip 'no POSIX modes on Windows', 1 if $^O eq 'MSWin32';
		my $t = put_file(File::Spec->catfile($dir, 'tmp2'), 'x');
		App::FileSync::IO::install_file($t, $target, undef, oct(100604));
		is((stat $target)[2] & oct(7777), oct(604), 'file-type bits are masked off');
	}

	SKIP: {
		my $link = File::Spec->catfile($dir, 'link');
		skip 'no symlinks', 2 unless eval { symlink $dir, $link };
		my $t = put_file(File::Spec->catfile($dir, 'tmp3'), 'over link');
		App::FileSync::IO::install_file($t, $link);
		ok(!-l $link, 'a symlink is replaced, not followed');
		ok(-d $dir, 'and its target directory survives');
	}

	my $empty = File::Spec->catdir($dir, 'empty');
	mkdir $empty;
	App::FileSync::IO::install_file(put_file(File::Spec->catfile($dir, 'tmp4'), 'x'), $empty);
	ok(-f $empty, 'an empty directory is replaced');

	my $full = File::Spec->catdir($dir, 'full');
	put_file(File::Spec->catfile($full, 'keep'), 'keep');
	error_is(sub { App::FileSync::IO::install_file(put_file(File::Spec->catfile($dir, 'tmp5'), 'x'), $full) },
		"Cannot replace non-empty directory $full", 'a non-empty directory is refused');
	is(slurp(File::Spec->catfile($full, 'keep')), 'keep', 'and its contents survive');

	my $gone = File::Spec->catfile($dir, 'never-there');
	my $error = do { eval { App::FileSync::IO::install_file($gone, $target, 1) }; $@ };
	like(strip_location($error), qr/\ACannot read \Q$gone\E: /, 'a missing temp is refused before anything is removed');
	ok(-e $target, 'and the target survives');
};

subtest 'IO::clear_target' => sub {
	# Strategy: clear exactly one entry and never follow a link into a
	# directory; nothing there is not an error.
	my $dir = scratch();
	is(App::FileSync::IO::clear_target(File::Spec->catfile($dir, 'none')), 1, 'nothing there is fine');
	my $file = put_file(File::Spec->catfile($dir, 'f'), 'x');
	App::FileSync::IO::clear_target($file);
	ok(!-e $file, 'a file is removed');

	SKIP: {
		my $target = File::Spec->catdir($dir, 'target');
		put_file(File::Spec->catfile($target, 'keep'), 'keep');
		my $link = File::Spec->catfile($dir, 'link');
		skip 'no symlinks', 3 unless eval { symlink $target, $link };
		App::FileSync::IO::clear_target($link);
		ok(!-l $link, 'a link to a directory is unlinked');
		ok(-f File::Spec->catfile($target, 'keep'), 'and the directory it pointed at is untouched');
		my $dangling = File::Spec->catfile($dir, 'dangling');
		symlink File::Spec->catfile($dir, 'nowhere'), $dangling;
		App::FileSync::IO::clear_target($dangling);
		ok(!-l $dangling, 'a dangling link is removed too');
	}

	my $nonempty = File::Spec->catdir($dir, 'target');
	error_is(sub { App::FileSync::IO::clear_target($nonempty) }, "Cannot replace non-empty directory $nonempty", 'a non-empty directory');

	SKIP: {
		skip 'root ignores permissions', 1 if $> == 0 || $^O eq 'MSWin32';
		my $locked = File::Spec->catdir($dir, 'locked');
		my $inside = put_file(File::Spec->catfile($locked, 'f'), 'x');
		chmod oct(500), $locked;
		error_is(sub { App::FileSync::IO::clear_target($inside) }, "Cannot remove $inside: ${\ do { local $! = EACCES; qq{$!} }}",
			'a file in a read-only directory is io.remove');
		chmod oct(700), $locked;
	}
};

subtest 'IO::set_mtime' => sub {
	# Strategy: undef means "leave it", a fractional time is kept where the
	# platform allows, the whole-second fallback is used only for the
	# "unimplemented" croak, and a file that cannot be touched is an error
	# (old: a missing file silently "succeeded").
	my $dir = scratch();
	my $path = put_file(File::Spec->catfile($dir, 'f'), 'x', 1000);

	is(App::FileSync::IO::set_mtime($path, undef), 1, 'undef: nothing to do');
	is((stat $path)[9], 1000, 'and the file is unchanged');
	App::FileSync::IO::set_mtime($path, 2000.75);
	cmp_ok(abs((Time::HiRes::stat($path))[9] - 2000.75), '<', 1, 'a fractional time');

	my $missing = File::Spec->catfile($dir, 'missing');
	error_is(sub { App::FileSync::IO::set_mtime($missing, 5) },
		"Cannot set the modification time of $missing: ${\ do { local $! = ENOENT; qq{$!} }}", 'a missing file is io.utime');

	my @fallback;
	mock 'Time::HiRes::utime' => sub { die "Time::HiRes::utime(): unimplemented in this platform\n" };
	App::FileSync::IO::set_mtime($path, 3000.9);
	is((stat $path)[9], 3000, 'the fallback stores whole seconds');
	error_is(sub { App::FileSync::IO::set_mtime($missing, 5) },
		"Cannot set the modification time of $missing: ${\ do { local $! = ENOENT; qq{$!} }}", 'and reports its own failure');
	restore_all();

	mock 'Time::HiRes::utime' => sub { die "something else broke\n" };
	error_is(sub { App::FileSync::IO::set_mtime($path, 5) }, "Cannot set the modification time of $path: something else broke",
		'any other croak is not retried');
	restore_all();
};

subtest 'IO::sha256_file' => sub {
	# Strategy: known digests, and undef (never a digest of nothing) for
	# anything that is not a readable regular file.
	my $dir = scratch();
	is(App::FileSync::IO::sha256_file(put_file(File::Spec->catfile($dir, 'abc'), 'abc')),
		'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad', 'the digest of "abc"');
	is(App::FileSync::IO::sha256_file(put_file(File::Spec->catfile($dir, 'e'), '')),
		'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855', 'the digest of an empty file');
	is(App::FileSync::IO::sha256_file($dir), undef, 'a directory has none');
	is(App::FileSync::IO::sha256_file(File::Spec->catfile($dir, 'missing')), undef, 'a missing file has none');
	mock 'Digest::SHA::addfile' => sub { die "read error\n" };
	is(App::FileSync::IO::sha256_file(File::Spec->catfile($dir, 'abc')), undef, 'a read failure part-way has none');
	restore_all();
};

subtest 'IO::list_dir' => sub {
	# Strategy: sorted, without . and .., hidden names kept, and undef with
	# $! set for a directory that cannot be opened.
	my $dir = scratch();
	put_file(File::Spec->catfile($dir, $_), '') for qw(b a .hidden);
	is_deeply(App::FileSync::IO::list_dir($dir), [qw(.hidden a b)], 'sorted names');
	is_deeply(App::FileSync::IO::list_dir(scratch()), [], 'an empty directory');
	my $missing = File::Spec->catdir($dir, 'missing');
	is(App::FileSync::IO::list_dir($missing), undef, 'a missing directory');
	is($! + 0, ENOENT, 'with $! saying why');
	is(App::FileSync::IO::list_dir(File::Spec->catfile($dir, 'a')), undef, 'a file is not a directory');
};

subtest 'IO::copy_preserving' => sub {
	# Strategy: content, mode and mtime all survive; the destination's
	# directory is made; a given stat is used instead of a fresh one.
	my $dir = scratch();
	my $src = put_file(File::Spec->catfile($dir, 's'), 'data', 1234);
	chmod oct(640), $src;
	my $dst = File::Spec->catfile($dir, 'deep', 'er', 'd');
	is(App::FileSync::IO::copy_preserving($src, $dst), 1, 'returns 1');
	is(slurp($dst), 'data', 'the content');
	is((stat $dst)[9], 1234, 'the mtime');
	SKIP: {
		skip 'no POSIX modes on Windows', 2 if $^O eq 'MSWin32';
		is((stat $dst)[2] & oct(777), oct(640), 'the mode');
		my @stat = stat $src;
		$stat[2] = oct(100600);
		$stat[9] = 99;
		App::FileSync::IO::copy_preserving($src, $dst, \@stat);
		is((stat $dst)[2] & oct(777), oct(600), 'a supplied stat is used');
	}
	App::FileSync::IO::copy_preserving($src, $dst, []);
	is((stat $dst)[9], 1234, 'an empty stat is ignored');

	my $missing = File::Spec->catfile($dir, 'missing');
	error_is(sub { App::FileSync::IO::copy_preserving($missing, $dst) },
		"Cannot copy $missing to $dst: ${\ do { local $! = ENOENT; qq{$!} }}", 'a missing source is io.copy');
	is(slurp($dst), 'data', 'and the destination survives');
};

subtest 'IO::append_line' => sub {
	# Strategy: lines accumulate, a torn last line from a killed run gets a
	# newline first so entries never merge, and a failed write is reported.
	my $dir = scratch();
	my $log = File::Spec->catfile($dir, 'sub', 'log');
	is(App::FileSync::IO::append_line($log, 'one'), 1, 'returns 1');
	App::FileSync::IO::append_line($log, 'two');
	is(slurp($log), "one\ntwo\n", 'lines accumulate');

	put_file($log, '{"torn');
	App::FileSync::IO::append_line($log, 'next');
	is(slurp($log), qq({"torn\nnext\n), 'a torn line is ended first');

	SKIP: {
		my $full = full_disk_handle();
		skip 'no /dev/full here', 1 unless $full;
		# Only the append is sabotaged; the torn-line check still reads.
		my $real = \&App::FileSync::IO::open_file;
		mock 'App::FileSync::IO::open_file' => sub { return $_[1] eq '>>' ? $full : $real->(@_) };
		error_is(sub { App::FileSync::IO::append_line($log, 'x' x 65536) },
			"Cannot append to $log: ${\ do { local $! = Errno::ENOSPC(); qq{$!} }}", 'a full disk is io.append');
		restore_all();
		discard_handle($full);
	}
};

subtest 'IO::ensure_dir' => sub {
	my $dir = scratch();
	my $deep = File::Spec->catdir($dir, qw(a b c));
	is(App::FileSync::IO::ensure_dir($deep), $deep, 'returns the directory');
	ok(-d $deep, 'and makes every level');
	is(App::FileSync::IO::ensure_dir($deep), $deep, 'an existing directory is fine');

	my $file = put_file(File::Spec->catfile($dir, 'f'), '');
	my $under = File::Spec->catdir($file, 'x');
	# File::Path adds the Windows error text after the errno text there:
	# "File exists; Cannot create a file when that file already exists".
	my $exists = do { local $! = Errno::EEXIST(); "$!" };
	my $error = do { eval { App::FileSync::IO::ensure_dir($under) }; strip_location($@) };
	like($error, $^O eq 'MSWin32' ? qr/\ACannot create directory \Q$under\E: \Q$exists\E; \S/ : qr/\ACannot create directory \Q$under\E: \Q$exists\E\z/,
		'a file in the way');
};

subtest 'IO::_rename_or_discard and _discard' => sub {
	# Strategy: the temp vanishes whether the rename works or not, and the
	# rename's error (not the cleanup's) is the one reported.
	my $dir = scratch();
	my $temp = put_file(File::Spec->catfile($dir, 't'), 'x');
	is(App::FileSync::IO::_rename_or_discard($temp, File::Spec->catfile($dir, 'u')), 1, 'a rename');
	ok(!-e $temp, 'the temp has moved');

	$temp = put_file(File::Spec->catfile($dir, 't'), 'x');
	my $target = File::Spec->catfile($dir, 'no', 'dir', 'u');
	error_is(sub { App::FileSync::IO::_rename_or_discard($temp, $target) },
		"Cannot move $temp to $target: ${\ do { local $! = ENOENT; qq{$!} }}", 'a failed rename is io.rename');
	ok(!-e $temp, 'and the temp is discarded');

	is(App::FileSync::IO::_discard(File::Spec->catfile($dir, 'never')), 1, '_discard of nothing returns 1');
	lives_ok { App::FileSync::IO::_discard($dir) } 'and never raises, even for a directory';
	ok(-d $dir, 'which it does not remove');
};

subtest 'IO::_ends_mid_line' => sub {
	my $dir = scratch();
	my $case = sub { App::FileSync::IO::_ends_mid_line(put_file(File::Spec->catfile($dir, 'f'), $_[0])) };
	is(App::FileSync::IO::_ends_mid_line(File::Spec->catfile($dir, 'missing')), 0, 'a missing file');
	is($case->(''), 0, 'an empty file');
	is($case->("a\n"), 0, 'a complete line');
	is($case->("\n"), 0, 'a lone newline');
	is($case->('a'), 1, 'a torn line');
	is($case->("a\nb"), 1, 'a torn second line');
	is($case->("a\r"), 1, 'a carriage return is not a newline');
};

subtest 'IO::_path_error' => sub {
	local $! = ENOENT;
	my $enoent = "$!";
	is(App::FileSync::IO::_path_error(undef), $enoent, 'no list: $!');
	is(App::FileSync::IO::_path_error([]), $enoent, 'an empty list: $!');
	is(App::FileSync::IO::_path_error([ { '/x' => 'mkdir /x: Permission denied' } ]), 'mkdir /x: Permission denied', 'the first reason');
	is(App::FileSync::IO::_path_error([ { '' => '' } ]), $enoent, 'an empty reason: $!');
};

# ============================================================================
# App::FileSync::Lock
# ============================================================================

subtest 'Lock::acquire' => sub {
	# Strategy: the lock must exclude a second holder in another process
	# (flock locks are per open file, so a child is the honest test), must
	# not truncate the file, and must refuse bad arguments.
	my $dir = scratch();
	my $path = File::Spec->catfile($dir, 'locks', 'repo.lock');
	my $fh = App::FileSync::Lock::acquire(path => $path);
	ok($fh, 'the first holder gets a handle');
	ok(-f $path, 'the lock file and its directory exist');

	SKIP: {
		skip 'fork is emulated on Windows', 2 if $^O eq 'MSWin32';
		my $child = sub {
			my $pid = open my $kid, '-|';
			die "fork: $!" unless defined $pid;
			if (!$pid) {
				my $got = App::FileSync::Lock::acquire(path => $path, nonblock => 1);
				print $got ? 'held' : 'busy';
				exit 0;
			}
			local $/;
			my $answer = <$kid>;
			close $kid;
			return $answer;
		};
		is($child->(), 'busy', 'another process cannot take it without blocking');
		close $fh;
		is($child->(), 'held', 'and can once it is released');
	}
	# The block above releases the lock where it runs; on Windows it is
	# skipped, and the lock would still be held for the checks below.
	close $fh if Scalar::Util::openhandle($fh);

	put_file($path, "note\n");
	my $again = App::FileSync::Lock::acquire(path => $path, nonblock => 1);
	ok($again, 'a released lock can be taken again');
	# Read after releasing it: Windows locks are mandatory, so another handle
	# cannot read the file while the lock is held.  Truncation would have
	# happened when acquire opened it, so the content still tells.
	close $again;
	is(slurp($path), "note\n", 'taking the lock does not truncate the file');

	error_is(sub { App::FileSync::Lock::acquire() }, "Lock::acquire: 'path' is required", 'no path');
	error_is(sub { App::FileSync::Lock::acquire(path => '') }, "Lock::acquire: 'path' must be at least 1 character long", 'an empty path');
	error_is(sub { App::FileSync::Lock::acquire(path => $path, force => 1) }, "Lock::acquire: 'force' is not a known argument", 'an unknown option');
	my $file = put_file(File::Spec->catfile($dir, 'plain'), '');
	my $under = File::Spec->catfile($file, 'x.lock');
	my $refused = eval { App::FileSync::Lock::acquire(path => $under); 1 };
	my $clash = $@;
	ok(!$refused, 'a file where the lock directory should be is refused');
	# Windows adds its own text after the errno's ("File exists; Cannot create a
	# file when that file already exists"), so only the start is the same on
	# every platform.
	like(strip_location($clash), qr{\ACannot create directory \Q$file\E: \Q${\ do { local $! = Errno::EEXIST(); qq{$!} }}\E},
		'... naming the directory and the reason');

	# flock locks belong to an open file, so a second open in this same
	# process is refused too: the guard holds even within one run.
	SKIP: {
		skip 'flock semantics differ on Windows', 1 if $^O eq 'MSWin32';
		my $held = App::FileSync::Lock::acquire(path => $path);
		is(App::FileSync::Lock::acquire(path => $path, nonblock => 1), undef, 'a busy lock is undef, not a handle');
		close $held;
	}
};

# ============================================================================
# App::FileSync::Ignore
# ============================================================================

subtest 'Ignore::new' => sub {
	# Strategy: comments and blanks are skipped, the caller's list is never
	# modified, regex metacharacters are literal, and bad arguments are
	# refused with the catalogue text.
	my @patterns = ('# comment', '#', '', '   ', '!', ' *.o ', '!keep.o', 'a(b', '#*#', undef);
	my @copy = @patterns;
	my $ignore = App::FileSync::Ignore->new(patterns => \@patterns);
	isa_ok($ignore, 'App::FileSync::Ignore');
	is_deeply(\@patterns, \@copy, 'the caller\'s patterns are not modified');
	is(scalar @{ $ignore->{compiled} }, 4, 'comments, blanks and a lone ! are dropped');
	freed_ok(sub { App::FileSync::Ignore->new(patterns => \@patterns) }, 'the object');

	ok($ignore->match('x.o'), 'surrounding blanks are trimmed');
	ok(!$ignore->match('keep.o'), 'a negation re-includes');
	ok($ignore->match('a(b'), 'metacharacters are literal');
	ok(!$ignore->match('ab'), 'and do not act as regex syntax');
	ok($ignore->match('#x#'), '#*# is a pattern, not a comment');

	is(scalar @{ App::FileSync::Ignore->new()->{compiled} }, 0, 'no patterns at all');
	dies_ok { App::FileSync::Ignore->new(patterns => 'not a list') } 'a string for the list';
	error_is(sub { App::FileSync::Ignore->new(nope => 1) }, "Ignore->new: 'nope' is not a known argument", 'an unknown argument');

	my $ci = App::FileSync::Ignore->new(patterns => ['*.JPG'], case_insensitive => 1);
	ok($ci->match('a.jpg'), 'case-insensitive when asked');
	ok(!App::FileSync::Ignore->new(patterns => ['*.JPG'])->match('a.jpg'), 'case-sensitive by default');
};

subtest 'Ignore::match' => sub {
	# Strategy: .gitignore semantics, including the rule that a file inside
	# an ignored directory cannot be re-included, and hostile paths that
	# must not crash or match by accident.
	my $ignore = App::FileSync::Ignore->new(patterns => [ 'build/', '!build/keep', '/top', 'docs/*.tmp', '**/cache/**', '?.x' ]);

	ok($ignore->match('build'), 'a directory pattern matches the directory');
	ok($ignore->match('src/build'), 'at any depth');
	ok($ignore->match('build/keep'), 'a file under an ignored directory stays ignored');
	ok($ignore->match('top'), 'an anchored pattern at the root');
	ok(!$ignore->match('sub/top'), 'but not below it');
	ok($ignore->match('docs/a.tmp'), 'a pattern with a slash is relative to the root');
	ok(!$ignore->match('x/docs/a.tmp'), 'and not at depth');
	ok(!$ignore->match('docs/sub/a.tmp'), '* does not cross a slash');
	ok($ignore->match('a/b/cache/c/d'), '** crosses any number of directories');
	ok($ignore->match('a.x'), '? is one character');
	ok(!$ignore->match('ab.x'), 'and only one');

	is($ignore->match(undef), 0, 'undef is never ignored');
	is($ignore->match(''), 0, 'nor is an empty path');
	ok(!$ignore->match("top\n"), 'a trailing newline does not match an anchored name');
	ok(!$ignore->match("t\x00op"), 'nor does an embedded NUL');
	returns_ok($ignore->match('build'), { type => 'integer', min => 0, max => 1 }, 'answers 0 or 1');

	# Resource exhaustion: a pathological glob against a long path must
	# finish quickly instead of backtracking for minutes.
	my $hostile = App::FileSync::Ignore->new(patterns => [ ('*a' x 30) . 'b', ('**/' x 30) . 'z' ]);
	my $answer;
	lives_ok {
		local $SIG{ALRM} = sub { die "timeout\n" };
		alarm 5;
		$answer = $hostile->match(('a' x 200) . 'c') + $hostile->match(join('/', ('d') x 200));
		alarm 0;
	} 'a pathological glob finishes';
	is($answer, 0, 'and matches nothing it should not');
	preserves_globals(sub { $ignore->match('a/b/c') }, 'match');
};

subtest 'Ignore::_glob_to_re' => sub {
	my $re = \&App::FileSync::Ignore::_glob_to_re;
	is($re->('a'), '(?:.*/)?a', 'no slash: any depth');
	is($re->('/a'), 'a', 'a leading slash anchors');
	is($re->('a/'), '(?:.*/)?a', 'a trailing slash is dropped and does not anchor');
	is($re->('a/b'), 'a\/b', 'an inner slash anchors');
	is($re->('**/a'), '(?:.*/)?a', '**/ is any directories');
	is($re->('a/**'), 'a\/.*', '** is anything');
	is($re->('*?'), '(?:.*/)?[^/]*[^/]', '* and ?');
	is($re->('.+'), '(?:.*/)?\.\+', 'metacharacters are quoted');
	is($re->(''), '(?:.*/)?', 'an empty pattern');
	preserves_globals(sub { $re->('a/**/b') }, '_glob_to_re');
};

# ============================================================================
# App::FileSync::Scan
# ============================================================================

Readonly my $SHA_ABC => 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';

subtest 'Scan::scan' => sub {
	# Strategy: the manifest holds files and only empty directories; every
	# entry that is left out is listed in skipped with a reason; the cache is
	# trusted only when size and mtime both still match; and nothing leaks a
	# Perl location into a reason a person will read.
	my $root = scratch();
	put_file(File::Spec->catfile($root, 'abc'), 'abc', 1000);
	put_file(File::Spec->catfile($root, 'sub', 'deep', 'f'), 'x', 1000);
	make_path(File::Spec->catdir($root, 'empty'));
	make_path(File::Spec->catdir($root, 'ignored_only'));
	put_file(File::Spec->catfile($root, 'ignored_only', 'x.o'), 'o');

	my $ignore = App::FileSync::Ignore->new(patterns => ['*.o']);
	my $scan = App::FileSync::Scan::scan(root => $root, ignore => $ignore);
	returns_ok($scan, { type => 'hashref' }, 'a hashref');
	memory_cycle_ok($scan, 'with no cycles');
	verbose(explain($scan));

	is_deeply([ sort keys %{ $scan->{manifest} } ], [qw(abc empty ignored_only sub/deep/f)], 'files and empty directories only');
	is_deeply($scan->{manifest}{empty}, { t => 'd' }, 'an empty directory entry');
	is_deeply($scan->{manifest}{ignored_only}, { t => 'd' }, 'a directory holding only ignored files is empty');
	my $abc = $scan->{manifest}{abc};
	is($abc->{h}, $SHA_ABC, 'the file is hashed');
	is($abc->{s}, 3, 'its size');
	is(int $abc->{m}, 1000, 'its mtime');
	is_deeply($scan->{stats}, { files => 2, dirs => 2, bytes => 4, hashed => 2, cached => 0, skipped => 0 }, 'the stats');

	# The cache: a matching entry is reused, even with a wrong hash, because
	# that is the point of a cache; any mismatch forces a rehash.
	my %cache = (abc => { %{$abc}, h => 'cached-hash' });
	my $cached = App::FileSync::Scan::scan(root => $root, cache => \%cache);
	is($cached->{manifest}{abc}{h}, 'cached-hash', 'a matching cache entry is trusted');
	is($cached->{stats}{cached}, 1, 'and counted');
	for my $bad (
		[ { %{$abc}, h => 'x', s => 4 }, 'a different size' ],
		[ { %{$abc}, h => 'x', m => $abc->{m} + 0.01 }, 'a different mtime' ],
		[ { %{$abc}, h => 'x', t => 'd' }, 'a directory entry' ],
		[ { %{$abc}, h => undef }, 'no hash' ],
		[ { %{$abc}, h => 'x', m => undef }, 'no mtime' ],
		[ { %{$abc}, h => 'x', s => undef }, 'no size' ],
		[ { h => 'x' }, 'an entry with nothing else' ],
	) {
		my $again = App::FileSync::Scan::scan(root => $root, cache => { abc => $bad->[0] });
		is($again->{manifest}{abc}{h}, $SHA_ABC, "the cache is ignored for $bad->[1]");
	}
	my $noise = App::FileSync::Scan::scan(root => $root, cache => { abc => { %{$abc}, h => 'noisy', m => $abc->{m} + 0.0001 } });
	is($noise->{manifest}{abc}{h}, 'noisy', 'float noise from JSON is within tolerance');

	# What is left out, and why.
	SKIP: {
		skip 'no symlinks', 1 unless eval { symlink 'abc', File::Spec->catfile($root, 'link') };
		my $with_link = App::FileSync::Scan::scan(root => $root);
		is($with_link->{skipped}{link}, 'symbolic link', 'a symlink is skipped, not followed');
	}
	SKIP: {
		skip 'no FIFOs', 1 unless eval { require POSIX; POSIX::mkfifo(File::Spec->catfile($root, 'fifo'), oct 600) };
		is(App::FileSync::Scan::scan(root => $root)->{skipped}{fifo}, 'not a regular file', 'a FIFO is skipped');
	}
	SKIP: {
		skip 'root reads everything', 3 if $> == 0 || $^O eq 'MSWin32';
		my $secret = put_file(File::Spec->catfile($root, 'secret'), 's');
		chmod 0, $secret;
		my $locked = File::Spec->catdir($root, 'locked');
		put_file(File::Spec->catfile($locked, 'inner'), 'i');
		chmod 0, $locked;
		my $denied = do { local $! = EACCES; "$!" };
		my $result = App::FileSync::Scan::scan(root => $root);
		chmod oct(600), $secret;
		chmod oct(700), $locked;
		is($result->{skipped}{secret}, "cannot read: Open failed: $denied",
			'an unreadable file is skipped with no Perl location (old: "at lib/App/FileSync/Scan.pm line 56.")');
		is($result->{skipped}{locked}, "cannot read directory: $denied", 'an unreadable directory');
		ok(!exists $result->{manifest}{locked}, 'and is not mistaken for an empty directory (old: recorded as { t => "d" })');
	}

	# A missing root is not an empty tree that silently matches nothing: it
	# is reported, so the deletion guard and the person can see it.
	my $gone = App::FileSync::Scan::scan(root => File::Spec->catdir($root, 'no-such'));
	is_deeply($gone->{manifest}, {}, 'a missing root has no entries');
	is($gone->{skipped}{'.'}, "cannot read directory: ${\ do { local $! = ENOENT; qq{$!} }}", 'and says so');

	error_is(sub { App::FileSync::Scan::scan() }, "Scan::scan: 'root' is required", 'no root');
	dies_ok { App::FileSync::Scan::scan(root => $root, cache => []) } 'a cache that is not a hash';
	dies_ok { App::FileSync::Scan::scan(root => $root, ignore => 'not an object') } 'an ignore that is not an object';
	preserves_globals(sub { App::FileSync::Scan::scan(root => $root) }, 'scan');
};

subtest 'Scan::_walk and _skip' => sub {
	# Strategy: _walk's return is how many entries a directory holds, which
	# decides whether it is recorded as empty; _skip records one reason.
	my $root = scratch();
	put_file(File::Spec->catfile($root, 'a'), 'a');
	make_path(File::Spec->catdir($root, 'e'));
	my $context = { manifest => {}, skipped => {}, stats => { map { $_ => 0 } qw(files dirs bytes hashed cached skipped) }, cache => {} };
	is(App::FileSync::Scan::_walk($context, $root, ''), 2, 'two entries at the top');
	is(App::FileSync::Scan::_walk({ %{$context}, manifest => {} }, File::Spec->catdir($root, 'e'), 'e'), 0, 'an empty directory has none');
	is(App::FileSync::Scan::_walk({ %{$context}, manifest => {} }, File::Spec->catdir($root, 'none'), 'none'), undef,
		'a directory that cannot be listed is undef, not empty');

	my $skip = { skipped => {}, stats => { skipped => 0 } };
	is(App::FileSync::Scan::_skip($skip, 'p', 'scan.cannot_stat', 'boom'), 1, '_skip returns 1');
	is_deeply($skip, { skipped => { p => 'cannot stat: boom' }, unreadable => { p => 1 }, stats => { skipped => 1 } },
		'and records the reason, and that the path exists but could not be read');
	App::FileSync::Scan::_skip($skip, 'q', 'scan.symlink');
	is($skip->{skipped}{q}, 'symbolic link', 'a reason without an OS error');
	ok(!exists $skip->{unreadable}{q}, 'a symlink is skipped on purpose, not unreadable');
	is($skip->{stats}{skipped}, 2, 'counted');

	# A file that vanishes between readdir and lstat is skipped, not fatal.
	my $real_list = \&App::FileSync::IO::list_dir;
	mock 'App::FileSync::Scan::list_dir' => sub { return [ 'ghost', @{ $real_list->(@_) || [] } ] };
	my $result = App::FileSync::Scan::scan(root => $root);
	restore_all();
	is($result->{skipped}{ghost}, "cannot stat: ${\ do { local $! = ENOENT; qq{$!} }}", 'a vanished file is skipped');
	ok($result->{manifest}{a}, 'and the rest of the tree is still scanned');
};

subtest 'Scan::clean_stale_temps' => sub {
	# Strategy: only old files with the temp prefix go.  A fresh temp may be
	# an upload in progress; a directory or a symlinked directory named like
	# a temp is never entered or removed.
	my $root = scratch();
	my $old = time - 2 * $App::FileSync::Constants::STALE_TEMP_SECONDS;
	my $prefix = $App::FileSync::Constants::TEMP_PREFIX;
	put_file(File::Spec->catfile($root, "${prefix}old"), 'x', $old);
	put_file(File::Spec->catfile($root, 'sub', "${prefix}old2"), 'x', $old);
	put_file(File::Spec->catfile($root, "${prefix}fresh"), 'x');
	put_file(File::Spec->catfile($root, 'keep'), 'x', $old);
	put_file(File::Spec->catfile($root, "not${prefix}x"), 'x', $old);
	my $outside = scratch();
	put_file(File::Spec->catfile($outside, "${prefix}victim"), 'x', $old);
	my $linked = eval { symlink $outside, File::Spec->catfile($root, 'link') };

	is(App::FileSync::Scan::clean_stale_temps(root => $root), 2, 'two stale temps removed');
	ok(-e File::Spec->catfile($root, "${prefix}fresh"), 'a fresh temp is kept');
	ok(-e File::Spec->catfile($root, 'keep'), 'an ordinary old file is kept');
	ok(-e File::Spec->catfile($root, "not${prefix}x"), 'the prefix must start the name');
	ok(-e File::Spec->catfile($outside, "${prefix}victim"), 'a symlinked directory is not followed') if $linked;

	is(App::FileSync::Scan::clean_stale_temps(root => $root, max_age => 0), 1, 'max_age 0 removes every temp, even one made this second');
	is(App::FileSync::Scan::clean_stale_temps(root => File::Spec->catdir($root, 'none')), 0, 'a missing root removes nothing');
	is(App::FileSync::Scan::clean_stale_temps(), 0, 'no root removes nothing');
	is(App::FileSync::Scan::clean_stale_temps(root => ''), 0, 'an empty root removes nothing');
	error_is(sub { App::FileSync::Scan::clean_stale_temps(root => $root, max_age => -1) },
		"Scan::clean_stale_temps: 'max_age' must be at least 0, not -1", 'a negative age is refused');
	error_is(sub { App::FileSync::Scan::clean_stale_temps(root => $root, max_age => '1h') },
		"Scan::clean_stale_temps: 'max_age' must be a whole number, not '1h'", 'a non-number age is refused');
};

# ============================================================================
# App::FileSync::Verify
# ============================================================================

subtest 'Verify::verify' => sub {
	# Strategy: build a record that disagrees with the tree in each possible
	# way and check each is reported exactly once, sorted; a quick verify
	# trusts the cache, a deep one does not, and a sample catches a change
	# the cache would have hidden.
	my $root = scratch();
	put_file(File::Spec->catfile($root, 'same'), 'abc', 1000);
	put_file(File::Spec->catfile($root, 'changed'), 'new', 1000);
	put_file(File::Spec->catfile($root, 'extra'), 'e', 1000);
	put_file(File::Spec->catfile($root, 'was_dir'), 'f', 1000);
	make_path(File::Spec->catdir($root, 'filled'));
	put_file(File::Spec->catfile($root, 'filled', 'inside'), 'i', 1000);
	my $truth = App::FileSync::Scan::scan(root => $root)->{manifest};

	my %record = (
		same    => $truth->{same},
		changed => { %{ $truth->{changed} }, h => 'f' x 64, m => 1 },
		missing => { t => 'f', h => 'a' x 64, s => 1, m => 1 },
		was_dir => { t => 'd' },
		filled  => { t => 'd' },
		'filled/inside' => $truth->{'filled/inside'},
		junk    => 'not a hash',
	);
	my $result = App::FileSync::Verify::verify(root => $root, entries => \%record);
	verbose(explain($result));
	memory_cycle_ok($result, 'the report has no cycles');
	is($result->{ok}, 0, 'not ok');
	is_deeply([ map { $_->{p} } @{ $result->{missing} } ], ['missing'], 'missing');
	is_deeply([ map { $_->{p} } @{ $result->{modified} } ], [qw(changed was_dir)], 'modified, sorted');
	is($result->{modified}[1]{reason}, 'type changed', 'a type change says so');
	is_deeply([ map { $_->{p} } @{ $result->{extra} } ], ['extra'], 'extra');
	is($result->{known}, 7, 'every record entry is counted');
	ok(!grep({ $_->{p} eq 'filled' } @{ $result->{missing} }), 'an empty directory that gained a file is not missing');

	# The quick verify trusts the cache: a file altered behind its back with
	# the same size and mtime is invisible.  The sample and deep modes are
	# what catch it.
	my %clean = %{$truth};
	put_file(File::Spec->catfile($root, 'same'), 'xyz', 1000);
	utime $truth->{same}{m}, $truth->{same}{m}, File::Spec->catfile($root, 'same');
	my $quick = App::FileSync::Verify::verify(root => $root, entries => \%clean);
	ok(!grep({ $_->{p} eq 'same' } @{ $quick->{modified} }), 'a quick verify trusts size and mtime');
	my $sampled = App::FileSync::Verify::verify(root => $root, entries => \%clean, sample => 1000);
	my ($caught) = grep { $_->{p} eq 'same' } @{ $sampled->{modified} };
	ok($caught && $caught->{sampled}, 'a sample rehashes and catches it');
	is($sampled->{sampled}, 5, 'every file on both sides is sampled when the sample is larger');
	my $deep = App::FileSync::Verify::verify(root => $root, entries => \%clean, deep => 1);
	ok(grep({ $_->{p} eq 'same' } @{ $deep->{modified} }), 'a deep verify catches it too');
	is($deep->{sampled}, 0, 'and samples nothing');
	is($deep->{trusted}, 0, 'and trusts nothing');

	my $empty = App::FileSync::Verify::verify(root => scratch());
	is($empty->{ok}, 1, 'an empty tree against an empty record is ok');
	returns_ok($empty->{ok}, { type => 'integer', min => 0, max => 1 }, 'ok is 0 or 1');

	my $nowhere = File::Spec->catdir($root, 'nowhere');
	error_is(sub { App::FileSync::Verify::verify(root => $nowhere) }, "Verify: $nowhere is not a directory", 'a missing root');
	my $file = File::Spec->catfile($root, 'extra');
	error_is(sub { App::FileSync::Verify::verify(root => $file) }, "Verify: $file is not a directory", 'a file as the root');
	error_is(sub { App::FileSync::Verify::verify(root => $root, sample => -1) },
		"Verify::verify: 'sample' must be at least 0, not -1", 'a negative sample');
	error_is(sub { App::FileSync::Verify::verify(root => $root, colour => 1) },
		"Verify::verify: 'colour' is not a known argument", 'an unknown option');
};

subtest 'Verify::_compare' => sub {
	# Strategy: called directly so each outcome can be forced without a tree.
	my $root = scratch();
	my $file = sub { { t => 'f', h => $_[0] } };
	my $found = App::FileSync::Verify::_compare($root,
		{ a => $file->('1'), b => $file->('2'), c => $file->('3'), d => { t => 'd' }, legacy => { h => '5' }, n => { t => 'f' } },
		{ a => $file->('1'), b => $file->('X'), d => $file->('4'), e => $file->('6'), legacy => $file->('5'), n => $file->('7') });
	is_deeply([ map { $_->{p} } @{ $found->{modified} } ], [qw(b d)], 'hash and type changes');
	is_deeply($found->{missing}, [ { p => 'c', t => 'f' } ], 'missing with its type');
	is_deeply($found->{extra}, [ { p => 'e', t => 'f' } ], 'extra with its type');
	is_deeply($found->{seen}, { b => 1, c => 1, d => 1 }, 'seen lists what was reported');
	ok(!grep({ $_->{p} eq 'legacy' } @{ $found->{modified} }), 'an entry without "t" is a file');
	ok(!grep({ $_->{p} eq 'n' } @{ $found->{modified} }), 'a record without a hash cannot be called modified');
};

subtest 'Verify::_sample_check' => sub {
	# Strategy: List::Util::sample is mocked so the choice is known; a file
	# that cannot be read is not counted, and one already reported is not
	# reported twice.
	my $root = scratch();
	put_file(File::Spec->catfile($root, 'a'), 'abc');
	put_file(File::Spec->catfile($root, 'b'), 'abc');
	my $entries = { a => { t => 'f', h => 'wrong' }, b => { t => 'f', h => $SHA_ABC }, gone => { t => 'f', h => 'x' }, d => { t => 'd' } };
	my $manifest = { a => { t => 'f' }, b => { t => 'f' }, gone => { t => 'f' }, d => { t => 'd' } };

	my @offered;
	mock 'App::FileSync::Verify::sample' => sub { my $n = shift; @offered = @_; return @_ };
	my $found = { modified => [], seen => {} };
	is(App::FileSync::Verify::_sample_check($root, $entries, $manifest, 10, $found), 2, 'two files were rehashed');
	is_deeply(\@offered, [qw(a b gone)], 'only files present on both sides are candidates');
	is_deeply($found->{modified}, [ { p => 'a', expected => 'wrong', got => $SHA_ABC, sampled => 1 } ], 'the changed one is reported');

	is(App::FileSync::Verify::_sample_check($root, $entries, $manifest, 10, $found), 2, 'a second pass rehashes again');
	is(scalar @{ $found->{modified} }, 1, 'but does not report the same path twice');
	restore_all();
};

# ============================================================================
# App::FileSync::Merge
# ============================================================================

# Manifest entries for the merge tests: a file with a given hash and mtime.
sub file_entry { my ($hash, $mtime) = @_; return { t => 'f', h => $hash, m => $mtime // 0 } }
Readonly my $NOW => 1_700_000_000;

subtest 'Merge::plan (client)' => sub {
	# Strategy: walk the whole three-way truth table, one path per row, so a
	# single plan proves every rule and the deletions-first ordering.
	my $f = \&file_entry;
	my %base = (
		same => $f->('1'), pull => $f->('1'), push => $f->('1'), both_same => $f->('1'),
		del_local_clean => $f->('1'), del_remote_clean => $f->('1'),
		del_local_changed => $f->('1'), del_remote_changed => $f->('1'),
		gone_both => $f->('1'), conflict => $f->('1'),
	);
	my %client = (
		same => $f->('1'), pull => $f->('1'), push => $f->('2'), both_same => $f->('9'),
		del_remote_clean => $f->('1'), del_local_changed => $f->('2'),
		new_client => $f->('n'), conflict => $f->('c', $NOW + 10),
	);
	my %master = (
		same => $f->('1'), pull => $f->('2'), push => $f->('1'), both_same => $f->('9'),
		del_local_clean => $f->('1'), del_remote_changed => $f->('2'),
		new_master => $f->('m'), conflict => $f->('m', $NOW),
	);
	mock 'App::FileSync::Merge::conflict_name' => sub { "$_[0].conflict-$_[1]-$_[2]" };
	my $plan = App::FileSync::Merge::plan(base => \%base, client => \%client, master => \%master, client_id => 'laptop', now => $NOW);
	restore_all();
	verbose(explain($plan));
	memory_cycle_ok($plan, 'the plan has no cycles');

	my %by = map { $_->{p} => $_ } @{ $plan->{actions} };
	ok(!$by{same} && !$by{both_same} && !$by{gone_both}, 'converged and doubly-deleted paths need nothing');
	is($by{pull}{a}, 'pull', 'master changed: pull');
	is($by{pull}{h}, '2', 'with the hash to verify');
	is($by{push}{a}, 'push', 'client changed: push');
	is($by{new_client}{a}, 'push', 'new on the client: push');
	is($by{new_master}{a}, 'pull', 'new on the master: pull');
	is_deeply($by{del_remote_clean}, { a => 'delete_local', p => 'del_remote_clean', t => 'f' }, 'deleted on the master, unchanged here: delete here');
	is_deeply($by{del_local_clean}, { a => 'delete_remote', p => 'del_local_clean' }, 'deleted here, unchanged there: delete there');
	is($by{del_local_changed}{a}, 'push', 'changed here but deleted there: restored to the master');
	is($by{del_remote_changed}{a}, 'pull', 'deleted here but changed there: restored from the master');
	is($by{conflict}{a}, 'conflict', 'both changed: a conflict');
	is($by{conflict}{winner}, 'client', 'the clearly newer client wins');
	is($by{conflict}{loser_name}, "conflict.conflict-laptop-$NOW", 'and the loser gets a conflict name');

	is($plan->{deletions}, 2, 'two deletions');
	is($plan->{conflicts}, 1, 'one conflict');
	my @verbs = map { $_->{a} } @{ $plan->{actions} };
	my ($last_delete) = grep { $verbs[$_] =~ /\Adelete_/ } reverse 0 .. $#verbs;
	my ($first_other) = grep { $verbs[$_] !~ /\Adelete_/ } 0 .. $#verbs;
	cmp_ok($last_delete, '<', $first_other, 'deletions come first');
	is_deeply([ sort @{ $plan->{warnings} } ], [ sort
		'conflict: changed on both laptop and the master; laptop version kept, master version saved as conflict.conflict-laptop-1700000000',
		'del_local_changed: changed on laptop but deleted on the master; restored to the master',
		'del_remote_changed: deleted on laptop but changed on the master; restored from the master',
	], 'each surprising outcome is explained');

	# No base at all: everything is new; nothing may be deleted.
	my $first = App::FileSync::Merge::plan(client => { a => $f->('1') }, master => { b => $f->('2') });
	is_deeply([ sort map { "$_->{a}:$_->{p}" } @{ $first->{actions} } ], [ 'pull:b', 'push:a' ], 'a first sync only adds');
	is($first->{deletions}, 0, 'and never deletes');
	is_deeply(App::FileSync::Merge::plan(), { actions => [], warnings => [], deletions => 0, conflicts => 0 }, 'nothing at all: an empty plan');

	error_is(sub { App::FileSync::Merge::plan(role => 'admin') }, "Merge::plan: 'role' must be one of client, replica, not 'admin'", 'an unknown role');
	dies_ok { App::FileSync::Merge::plan(base => []) } 'a base that is not a hash';
	error_is(sub { App::FileSync::Merge::plan(now => 'today') }, "Merge::plan: 'now' must be a number, not 'today'", 'a bad clock');
	preserves_globals(sub { App::FileSync::Merge::plan(client => { a => $f->('1') }) }, 'plan');
};

subtest 'Merge::plan (replica)' => sub {
	# Strategy: a replica mirrors; it never pushes, whatever it holds.
	my $f = \&file_entry;
	my $plan = App::FileSync::Merge::plan(role => 'replica',
		base   => { edited => $f->('1') },
		client => { edited => $f->('2'), local_only => $f->('3'), same => $f->('4') },
		master => { edited => $f->('1'), same => $f->('4'), new => $f->('5') });
	my %by = map { $_->{p} => $_->{a} } @{ $plan->{actions} };
	is_deeply(\%by, { edited => 'pull', local_only => 'delete_local', new => 'pull' }, 'pull, delete and leave alone');
	ok(!grep({ $_->{a} =~ /push|remote/ } @{ $plan->{actions} }), 'never a push or a remote deletion');
	is_deeply($plan->{warnings}, [
		'edited: changed on the replica; overwritten from the master',
		'local_only: removed on the replica; not in the master',
	], 'local changes are reported before they are overwritten');
	is($plan->{deletions}, 1, 'one deletion');
};

subtest 'Merge::check_delete_limit' => sub {
	# Strategy: both limits on either side of their boundary; zero disables
	# a limit; a tiny repo can always delete one file; force overrides all.
	my $check = sub { App::FileSync::Merge::check_delete_limit(@_) };

	is($check->(deletions => 200, base_size => 100_000), undef, 'at the count limit');
	is($check->(deletions => 201, base_size => 100_000),
		'refusing to delete 201 files (limit is 200); rerun with --force if this is intended', 'one over the count limit');
	is($check->(deletions => 100, base_size => 1000), undef, 'at the percentage limit');
	is($check->(deletions => 101, base_size => 1000),
		'refusing to delete 101 of 1000 known files (limit is 10%); rerun with --force if this is intended', 'one over it');
	is($check->(deletions => 1, base_size => 5), undef, 'a small repo can still lose one file');
	is($check->(deletions => 2, base_size => 5),
		'refusing to delete 2 of 5 known files (limit is 10%); rerun with --force if this is intended', 'but not two');
	is($check->(deletions => 5, base_size => 0), undef, 'with nothing known there is no percentage to apply');
	is($check->(deletions => 10_000, base_size => 10_000, max_deletes => 0, max_delete_percent => 0), undef, 'zero turns both limits off');
	is($check->(deletions => 10_000, base_size => 10, force => 1), undef, 'force overrides');
	is($check->(), undef, 'no deletions are always allowed');
	is($check->(deletions => 1, base_size => 8, max_delete_percent => 12.5), undef, 'a fractional percentage allows its whole part');
	like($check->(deletions => 2, base_size => 8, max_delete_percent => 12.5), qr/limit is 12\.5%/, 'and is shown as given');

	error_is(sub { $check->(deletions => -1) }, "Merge::check_delete_limit: 'deletions' must be at least 0, not -1", 'negative deletions');
	error_is(sub { $check->(max_delete_percent => 101) }, "Merge::check_delete_limit: 'max_delete_percent' must be no more than 100, not 101", 'over 100%');
	error_is(sub { $check->(deletions => '1.5') }, "Merge::check_delete_limit: 'deletions' must be a whole number, not '1.5'", 'a fraction of a file');
	error_is(sub { $check->(deletions => 1, limit => 1) }, "Merge::check_delete_limit: 'limit' is not a known argument", 'an unknown option');
};

subtest 'Merge::_conflict and _conflict_warning' => sub {
	# Strategy: the winner rules, including the tolerance edge where the
	# master must win deterministically, and the two warning forms.
	my $f = \&file_entry;
	mock 'App::FileSync::Merge::conflict_name' => sub { 'COPY' };
	my $tol = $App::FileSync::Constants::MTIME_TOLERANCE;

	my $r = App::FileSync::Merge::_conflict('p', $f->('c', 100 + $tol), $f->('m', 100), 'id', $NOW);
	is($r->{winner}, 'remote', 'a client exactly at the tolerance does not win');
	$r = App::FileSync::Merge::_conflict('p', $f->('c', 100 + $tol + 0.001), $f->('m', 100), 'id', $NOW);
	is($r->{winner}, 'client', 'just past it, the client wins');
	is_deeply($r, { a => 'conflict', p => 'p', winner => 'client', winner_type => 'f', h => 'c', loser_name => 'COPY', loser_type => 'f' }, 'the whole action');
	$r = App::FileSync::Merge::_conflict('p', { t => 'd' }, $f->('m'), 'id', $NOW);
	is($r->{winner}, 'remote', 'a file beats a client directory');
	ok(!exists $r->{loser_name}, 'and a losing directory gets no copy');
	$r = App::FileSync::Merge::_conflict('p', $f->('c'), { t => 'd' }, 'id', $NOW);
	is($r->{winner}, 'client', 'a file beats a master directory');
	ok(!exists $r->{h} || defined $r->{h}, 'no undefined hash is sent');
	$r = App::FileSync::Merge::_conflict('p', { t => 'f' }, { t => 'f' }, 'id', $NOW);
	is($r->{winner}, 'remote', 'without mtimes the master wins');
	ok(!exists $r->{h}, 'and a winner without a hash sends none');
	restore_all();

	is(App::FileSync::Merge::_conflict_warning({ winner => 'remote', loser_name => 'C' }, { path => 'p', client => 'pc' }),
		'p: changed on both pc and the master; master version kept, pc version saved as C', 'the master kept');
	is(App::FileSync::Merge::_conflict_warning({ winner => 'client' }, { path => 'p', client => 'pc' }),
		'p: changed on both pc and the master; pc version kept, the empty directory on the other side was discarded', 'a directory discarded');
};

subtest 'Merge::_replica_plan and _ordered' => sub {
	my $ordered = App::FileSync::Merge::_ordered(
		[ { a => 'pull', p => 1 }, { a => 'delete_local', p => 2 }, { a => 'conflict', p => 3 }, { a => 'delete_remote', p => 4 } ], ['w']);
	is_deeply([ map { $_->{p} } @{ $ordered->{actions} } ], [ 2, 4, 1, 3 ], 'deletions first, order otherwise kept');
	is($ordered->{deletions}, 2, 'deletions counted');
	is($ordered->{conflicts}, 1, 'conflicts counted');
	is_deeply($ordered->{warnings}, ['w'], 'warnings passed through');
	is_deeply(App::FileSync::Merge::_replica_plan({}, {}, {}), { actions => [], warnings => [], deletions => 0, conflicts => 0 }, 'an empty replica plan');
};

# ============================================================================
# App::FileSync::Delta
# ============================================================================

# Small tunables so a round trip needs kilobytes, not megabytes.  The code
# reads these package variables at call time, so local() is enough.
Readonly my %DELTA => (block => 64, min_size => 128, literal => 100);

# Purpose: rsync's weak checksum written straight from the formal
# specification, as an independent oracle for the optimised one.
sub reference_weak {
	my ($data) = @_;
	my @bytes = unpack 'C*', $data;
	my ($s1, $s2) = (0, 0);
	for my $i (0 .. $#bytes) {
		$s1 += $bytes[$i];
		$s2 += (@bytes - $i) * $bytes[$i];
	}
	return (($s2 % 65_536) << 16) | ($s1 % 65_536);
}

# Purpose: pseudo-random but repeatable bytes, so blocks are distinct.
sub noise {
	my ($length, $seed) = @_;
	srand($seed);
	return TestSync->bytes($length, sub { int rand 256 });
}

# Purpose: diff $new against a signature of $old, apply the delta to $old,
# and return what came out plus the diff's stats.
sub delta_round_trip {
	my ($old, $new, $block) = @_;

	my $dir = scratch();
	my $old_path = put_file(File::Spec->catfile($dir, 'old'), $old);
	my $new_path = put_file(File::Spec->catfile($dir, 'new'), $new);
	my $signature = App::FileSync::Delta::signature($old_path, $block)
		// { size => length $old, blocklen => $block // $DELTA{block}, blocks => [] };
	open my $spool, '+>', \my $delta or die $!;
	my $stats = App::FileSync::Delta::diff($new_path, $signature, $spool);
	seek $spool, 0, 0;
	open my $out, '>', \my $restored or die $!;
	my $applied = App::FileSync::Delta::apply($old_path, $spool, $out);
	close $out;
	return ($restored // '', $stats, $applied, $delta);
}

subtest 'Delta::block_size' => sub {
	# Strategy: the default up to BLOCK * MAX_BLOCKS, larger whole-KiB
	# blocks beyond it, and never a block the server would refuse
	# (old: 4 GiB and up gave blocks over 1 MiB, so every pull failed).
	my $bs = \&App::FileSync::Delta::block_size;
	my $edge = $App::FileSync::Delta::BLOCK * $App::FileSync::Delta::MAX_BLOCKS;
	my $cap = $App::FileSync::Constants::MAX_DELTA_BLOCK;

	is($bs->(undef), $App::FileSync::Delta::BLOCK, 'undef: the default');
	is($bs->(0), $App::FileSync::Delta::BLOCK, 'zero: the default');
	is($bs->($edge), $App::FileSync::Delta::BLOCK, 'at the edge: the default');
	cmp_ok($bs->($edge + 1), '>', $App::FileSync::Delta::BLOCK, 'one byte past it: larger');
	for my $gib (1, 3.99, 4, 5, 100, 10_000) {
		my $block = $bs->(int($gib * 2**30));
		is($block % 1024, 0, "$gib GiB: a whole number of KiB");
		cmp_ok($block, '<=', $cap, "$gib GiB: within what the server accepts");
	}
	is($bs->(2**40), $cap, 'a terabyte gets the largest block');
	is($bs->(-5), $App::FileSync::Delta::BLOCK, 'a negative size is treated as small');
};

subtest 'Delta::signature' => sub {
	# Strategy: one record per full block, weak sums equal to the reference
	# implementation, nothing for files too small to bother with, and no
	# block beyond the reach of a 32-bit copy record.
	local $App::FileSync::Delta::MIN_SIZE = $DELTA{min_size};
	my $dir = scratch();
	my $data = noise(10 * $DELTA{block} + 7, 1);
	my $path = put_file(File::Spec->catfile($dir, 'f'), $data);

	my $sig = App::FileSync::Delta::signature($path, $DELTA{block});
	memory_cycle_ok($sig, 'no cycles');
	is($sig->{size}, length $data, 'the size');
	is($sig->{blocklen}, $DELTA{block}, 'the block length asked for');
	is(scalar @{ $sig->{blocks} }, 10, 'full blocks only');
	my @bad = grep {
		my $chunk = substr($data, $_ * $DELTA{block}, $DELTA{block});
		$sig->{blocks}[$_][0] != reference_weak($chunk) || $sig->{blocks}[$_][1] ne Digest::SHA::sha256($chunk);
	} 0 .. 9;
	is_deeply(\@bad, [], 'every weak and strong sum matches the reference');

	# The weak sum must stay exact for a block longer than one unpack slice
	# (65536 bytes): the old per-byte product lost precision here.
	my $big = "\xff" x 200_000;
	my $big_path = put_file(File::Spec->catfile($dir, 'big'), $big);
	is(App::FileSync::Delta::signature($big_path, 200_000)->{blocks}[0][0], reference_weak($big), 'a 200 KB block of 0xff');

	is(App::FileSync::Delta::signature($path)->{blocklen}, App::FileSync::Delta::block_size(length $data), 'no block: the default');
	is(App::FileSync::Delta::signature($path, 0)->{blocklen}, App::FileSync::Delta::block_size(length $data), 'zero: the default');
	is(App::FileSync::Delta::signature($path, -64)->{blocklen}, App::FileSync::Delta::block_size(length $data), 'negative: the default');

	{
		local $App::FileSync::Delta::MAX_OFFSET = 3 * $DELTA{block} + 1;
		is(scalar @{ App::FileSync::Delta::signature($path, $DELTA{block})->{blocks} }, 3,
			'no block starts past the copy record\'s reach (old: offsets wrapped past 4 GiB)');
	}

	is(App::FileSync::Delta::signature(File::Spec->catfile($dir, 'missing')), undef, 'a missing file');
	is(App::FileSync::Delta::signature($dir), undef, 'a directory');
	is(App::FileSync::Delta::signature(undef), undef, 'undef');
	is(App::FileSync::Delta::signature(''), undef, 'an empty path');
	is(App::FileSync::Delta::signature(put_file(File::Spec->catfile($dir, 's'), 'x' x ($DELTA{min_size} - 1))), undef, 'one byte too small');
	ok(App::FileSync::Delta::signature(put_file(File::Spec->catfile($dir, 'm'), 'x' x $DELTA{min_size})), 'exactly the minimum');

	# The file shrinks between the size check and the read.
	my $real = \&App::FileSync::Delta::read_exact;
	mock 'App::FileSync::Delta::read_exact' => sub { App::FileSync::I18N::throw('io.short', { path => $_[2] }) };
	error_is(sub { App::FileSync::Delta::signature($path, $DELTA{block}) }, "Unexpected end of $path", 'a file truncated mid-read');
	restore_all();
};

subtest 'Delta::encode_signature and decode_signature' => sub {
	# Strategy: a round trip is lossless, and the decoder refuses any count
	# that is not a plain decimal and any length that does not match it,
	# because both come from the network.
	my $blocks = [ [ 1, 'a' x 32 ], [ 0xffffffff, 'b' x 32 ] ];
	my $bytes = App::FileSync::Delta::encode_signature({ blocks => $blocks });
	is(length $bytes, 72, 'two 36-byte records');
	is_deeply(App::FileSync::Delta::decode_signature($bytes, 2), $blocks, 'decodes to the same blocks');
	is(App::FileSync::Delta::encode_signature({}), '', 'no blocks encode to nothing');
	is_deeply(App::FileSync::Delta::decode_signature('', 0), [], 'and nothing decodes to none');
	is_deeply(App::FileSync::Delta::decode_signature(undef, undef), [], 'undef is nothing');

	for my $bad ('x', '-1', '1.5', "2\n", ' 2', '0x2', '2e0', []) {
		my $label = ref $bad ? 'a reference' : "'\Q$bad\E'";
		error_is(sub { App::FileSync::Delta::decode_signature($bytes, $bad) }, 'Bad signature block count', "count $label");
	}
	error_is(sub { App::FileSync::Delta::decode_signature($bytes, 3) }, 'Signature is 72 bytes, expected 108', 'too few bytes');
	error_is(sub { App::FileSync::Delta::decode_signature($bytes . 'x', 2) }, 'Signature is 73 bytes, expected 72', 'one byte too many');
	error_is(sub { App::FileSync::Delta::decode_signature(undef, 1) }, 'Signature is 0 bytes, expected 36', 'no bytes for one block');
	# A huge claimed count with no data must fail on the length, before any
	# allocation proportional to the count.
	error_is(sub { App::FileSync::Delta::decode_signature('', '99999999999') }, 'Signature is 0 bytes, expected 3599999999964', 'a huge count');
};

subtest 'Delta::diff and apply (round trips)' => sub {
	# Strategy: every kind of edit must rebuild the new file exactly, and
	# the stats must show the delta actually reused the old blocks.
	local $App::FileSync::Delta::MIN_SIZE = $DELTA{min_size};
	local $App::FileSync::Delta::LITERAL = $DELTA{literal};
	my $old = noise(20 * $DELTA{block}, 2);
	my $b = $DELTA{block};

	my %cases = (
		'identical'        => $old,
		'insert at start'  => 'NEW' . $old,
		'insert in middle' => substr($old, 0, 5 * $b + 3) . 'MIDDLE' . substr($old, 5 * $b + 3),
		'delete a block'   => substr($old, 0, 4 * $b) . substr($old, 5 * $b),
		'append'           => $old . 'tail',
		'truncate'         => substr($old, 0, 7 * $b + 5),
		'blocks swapped'   => substr($old, 2 * $b, 2 * $b) . substr($old, 0, 2 * $b) . substr($old, 4 * $b),
		'all different'    => noise(20 * $b, 3),
		'empty'            => '',
		'shorter than a block' => 'tiny',
		'a lone zero'      => '0',
	);
	for my $name (sort keys %cases) {
		my ($restored, $stats, $applied) = delta_round_trip($old, $cases{$name}, $b);
		ok($restored eq $cases{$name}, "$name: rebuilt exactly");
		is($applied->{size}, length $cases{$name}, "$name: apply reports the size");
		is($stats->{copy} + $stats->{literal}, length $cases{$name}, "$name: every byte is copied or literal");
		verbose("$name: " . explain($stats));
	}
	my (undef, $same) = delta_round_trip($old, $old, $b);
	is($same->{literal}, 0, 'an identical file is all copies');
	my (undef, $moved) = delta_round_trip($old, 'NEW' . $old, $b);
	is($moved->{literal}, 3, 'an insertion costs only its own bytes');

	# Past the scan limit, bytes go literally (still correct, just larger).
	{
		local $App::FileSync::Delta::SCAN_LIMIT = 2 * $b;
		my $new = 'X' . $old;
		my ($restored, $stats) = delta_round_trip($old, $new, $b);
		ok($restored eq $new, 'beyond the scan limit the file is still rebuilt');
		cmp_ok($stats->{literal}, '>', 3, 'but mostly literally');
	}
};

subtest 'Delta::diff (hostile signatures)' => sub {
	# Strategy: the signature comes from the peer, so every field is
	# attacked: missing, non-numeric, negative or fractional block lengths
	# are refused, and blocks claimed past the 32-bit reach are ignored
	# rather than producing wrapped offsets.
	local $App::FileSync::Delta::MIN_SIZE = $DELTA{min_size};
	my $dir = scratch();
	my $new = put_file(File::Spec->catfile($dir, 'new'), noise(4 * $DELTA{block}, 4));
	open my $out, '>', \my $buffer or die $!;

	error_is(sub { App::FileSync::Delta::diff($new, { blocklen => 64 }, undef) }, 'Delta: no output handle', 'no output handle');
	error_is(sub { App::FileSync::Delta::diff($new, {}, $out) }, 'Delta: signature has no block length', 'no block length');
	error_is(sub { App::FileSync::Delta::diff($new, { blocklen => 0 }, $out) }, 'Delta: signature has no block length', 'a zero block length');
	for my $bad ('abc', -64, '1.5', "64\n", '0x40', ' 64') {
		error_is(sub { App::FileSync::Delta::diff($new, { blocklen => $bad }, $out) }, "Delta: bad block length '$bad'",
			"block length '\Q$bad\E' is refused (old: used as a number)");
	}
	my $missing = File::Spec->catfile($dir, 'missing');
	error_is(sub { App::FileSync::Delta::diff($missing, { blocklen => 64 }, $out) },
		"Cannot read $missing: ${\ do { local $! = ENOENT; qq{$!} }}", 'a missing new file');

	# Every block is offered, but only the first two are within reach.
	my $sig = App::FileSync::Delta::signature($new, $DELTA{block});
	local $App::FileSync::Delta::MAX_OFFSET = 2 * $DELTA{block};
	my $stats = App::FileSync::Delta::diff($new, $sig, $out);
	is($stats->{copy}, 2 * $DELTA{block}, 'blocks beyond the reach are not copied');
	is($stats->{literal}, 2 * $DELTA{block}, 'they are sent literally instead');

	# A block whose weak sum collides but whose strong hash differs must not
	# be copied.
	my $forged = { blocklen => $DELTA{block}, blocks => [ map { [ $_->[0], 'x' x 32 ] } @{ $sig->{blocks} } ] };
	is(App::FileSync::Delta::diff($new, $forged, $out)->{copy}, 0, 'a weak match with the wrong strong hash is not a match');
};

subtest 'Delta::write_copy and write_literal' => sub {
	# Strategy: the exact wire bytes, nothing written for an empty literal,
	# and a failing output reported rather than ignored.
	open my $out, '>', \my $buffer or die $!;
	is(App::FileSync::Delta::write_copy($out, 1, 2), 1, 'write_copy returns 1');
	is(App::FileSync::Delta::write_literal($out, 'hi'), 1, 'write_literal returns 1');
	App::FileSync::Delta::write_literal($out, '');
	App::FileSync::Delta::write_literal($out, undef);
	close $out;
	is($buffer, "C\0\0\0\1\0\0\0\2L\0\0\0\2hi", 'the exact records, and nothing for empty literals');

	SKIP: {
		my $full = full_disk_handle();
		skip 'no /dev/full', 2 unless $full;
		$full->autoflush(1);
		my $enospc = do { local $! = Errno::ENOSPC(); "$!" };
		error_is(sub { App::FileSync::Delta::write_copy($full, 0, 1) }, "Cannot write the delta: $enospc", 'a failing copy write');
		error_is(sub { App::FileSync::Delta::write_literal($full, 'x') }, "Cannot write the delta: $enospc", 'a failing literal write');
		discard_handle($full);
	}
};

subtest 'Delta::read_op' => sub {
	# Strategy: each record type, a clean end of input, and every way a
	# hostile or truncated stream can be malformed.
	my $ops = sub { open my $in, '<', \$_[0] or die $!; return $in };
	my $in = $ops->("C\0\0\0\1\0\0\0\2L\0\0\0\2hiL\0\0\0\0");
	is_deeply([ App::FileSync::Delta::read_op($in) ], [ 'copy', 1, 2 ], 'a copy');
	is_deeply([ App::FileSync::Delta::read_op($in) ], [ 'literal', 'hi' ], 'a literal');
	is_deeply([ App::FileSync::Delta::read_op($in) ], [ 'literal', '' ], 'an empty literal');
	is_deeply([ App::FileSync::Delta::read_op($in) ], [], 'end of input');

	error_is(sub { App::FileSync::Delta::read_op($ops->('X')) }, "Bad delta record 'X'", 'an unknown record type');
	error_is(sub { App::FileSync::Delta::read_op($ops->("\0")) }, "Bad delta record '\0'", 'a NUL record type');
	error_is(sub { App::FileSync::Delta::read_op($ops->("C\0\0")) }, 'Unexpected end of delta', 'a truncated copy header');
	error_is(sub { App::FileSync::Delta::read_op($ops->("L\0\0\0\5ab")) }, 'Unexpected end of delta', 'a truncated literal');
	# A literal claiming 4 GiB with no bytes behind it must fail on the data,
	# not try to allocate the claimed length up front.
	error_is(sub { App::FileSync::Delta::read_op($ops->("L\xff\xff\xff\xff")) }, 'Unexpected end of delta', 'a huge claimed literal');
};

subtest 'Delta::apply (hostile deltas)' => sub {
	# Strategy: a delta that points outside the old file, or an output that
	# fails, must raise instead of writing a short or wrong file silently.
	my $dir = scratch();
	my $old = put_file(File::Spec->catfile($dir, 'old'), 'abcdef');
	my $run = sub {
		my ($delta, $out) = @_;
		open my $in, '<', \$delta or die $!;
		unless ($out) { open $out, '>', \my $sink or die $! }
		return App::FileSync::Delta::apply($old, $in, $out);
	};
	is($run->("C\0\0\0\2\0\0\0\3")->{size}, 3, 'a copy inside the file');
	is($run->('')->{size}, 0, 'an empty delta writes an empty file');
	is($run->("C\0\0\0\0\0\0\0\0")->{size}, 0, 'a zero-length copy');
	error_is(sub { $run->("C\0\0\0\4\0\0\0\5") }, "Unexpected end of $old", 'a copy past the end of the old file');
	error_is(sub { $run->("C\xff\xff\xff\xff\0\0\0\1") }, "Unexpected end of $old", 'a copy at a huge offset');
	error_is(sub { $run->('Z') }, "Bad delta record 'Z'", 'a bad record');
	my $missing = File::Spec->catfile($dir, 'missing');
	error_is(sub { open my $in, '<', \"" or die; App::FileSync::Delta::apply($missing, $in, \*STDOUT) },
		"Cannot read $missing: ${\ do { local $! = ENOENT; qq{$!} }}", 'a missing old file');
	SKIP: {
		my $full = full_disk_handle();
		skip 'no /dev/full', 1 unless $full;
		$full->autoflush(1);
		error_is(sub { $run->("L\0\0\0\1x", $full) }, "Cannot write the restored file: ${\ do { local $! = Errno::ENOSPC(); qq{$!} }}",
			'a failing output');
		discard_handle($full);
	}
};

subtest 'Delta::read_exact and _read_some' => sub {
	my $in = do { open my $fh, '<', \"abcdef" or die; $fh };
	is(App::FileSync::Delta::read_exact($in, 4, 'thing'), 'abcd', 'exactly the bytes asked for');
	is(App::FileSync::Delta::read_exact($in, 0, 'thing'), '', 'zero bytes');
	error_is(sub { App::FileSync::Delta::read_exact($in, 3, 'thing') }, 'Unexpected end of thing', 'too few bytes left');

	# A handle that cannot be read: open for writing only.
	my $dir = scratch();
	my $path = File::Spec->catfile($dir, 'w');
	open my $write_only, '>', $path or die $!;
	my $ebadf = do { local $! = Errno::EBADF(); "$!" };
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	error_is(sub { App::FileSync::Delta::_read_some($write_only, 1, 'what') }, "Cannot read what: $ebadf", 'a read error is io.read');
	error_is(sub { App::FileSync::Delta::_read_some($write_only, 1, 'what', 'delta.read') }, "Cannot read the delta: $ebadf", 'with the key asked for');
	is(App::FileSync::Delta::_read_some(do { open my $e, '<', \"" or die; $e }, 5, 'x'), '', 'end of file is an empty string');
	discard_handle($write_only);
};

subtest 'Delta::_copy_from' => sub {
	my $dir = scratch();
	my $old = put_file(File::Spec->catfile($dir, 'old'), 'abcdef');
	open my $fh, '<', $old or die $!;
	is(App::FileSync::Delta::_copy_from($fh, 2, 2, $old), 'cd', 'bytes at an offset');
	is(App::FileSync::Delta::_copy_from($fh, 0, 0, $old), '', 'zero length');
	is(App::FileSync::Delta::_copy_from($fh, 0, 1, $old), 'a', 'seeks back');
	close $fh;
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	my $error = do { eval { App::FileSync::Delta::_copy_from($fh, 0, 1, $old) }; $@ };
	like(strip_location($error), qr/\ACannot seek in \Q$old\E: /, 'a closed handle cannot seek');
};

subtest 'Delta::_match_prefix, _fill_window and _rolling_scan' => sub {
	# Strategy: drive the three scanning stages directly with a tiny block,
	# so the records each one writes can be read back and checked.
	my $block = 4;
	my $state = sub {
		open my $out, '>', \my $buffer or die $!;
		return ({ out => $out, path => 'p', block => $block, literal => '', stats => { literal => 0, copy => 0, ops => 0 } }, \$buffer);
	};
	my $blocks = [ map { [ reference_weak($_), Digest::SHA::sha256($_) ] } qw(aaaa bbbb cccc) ];

	my ($s, $buf) = $state->();
	open my $fh, '<', \"aaaabbbbXccc" or die $!;
	is(App::FileSync::Delta::_match_prefix($s, $fh, $blocks, 12), 'Xccc', 'the first unmatched block is returned');
	is($s->{stats}{copy}, 8, 'after copying the matched prefix');
	is(App::FileSync::Delta::_fill_window($fh, 'Xccc', 100, 'p'), 'Xccc', 'the window stops at end of file');

	open $fh, '<', \"0123456789" or die $!;
	is(App::FileSync::Delta::_fill_window($fh, 'ab', 5, 'p'), 'ab012', 'the window is topped up to its size');

	($s, $buf) = $state->();
	App::FileSync::Delta::_rolling_scan($s, 'xxccccyybbbb', $blocks);
	App::FileSync::Delta::_flush($s);
	is_deeply($s->{stats}, { copy => 8, literal => 4, ops => 4 }, 'a moved block is found at any byte offset');
	is($$buf, "L\0\0\0\2xxC\0\0\0\x08\0\0\0\4L\0\0\0\2yyC\0\0\0\4\0\0\0\4", 'literal, copy, literal, copy');

	($s, $buf) = $state->();
	App::FileSync::Delta::_rolling_scan($s, 'ab', $blocks);
	is($s->{literal}, 'ab', 'a buffer shorter than a block is queued as literal');

	is(App::FileSync::Delta::_strong_match([ [ 7, Digest::SHA::sha256('abcd') ] ], 'xabcd', 1, 4), 7, '_strong_match confirms a hit');
	is(App::FileSync::Delta::_strong_match([ [ 7, 'wrong' ] ], 'xabcd', 1, 4), undef, 'and refuses a weak-only hit');
};

subtest 'Delta::_add_copy, _add_literal and _flush' => sub {
	# Strategy: a long literal run is cut into LITERAL-sized records, the
	# remainder stays queued, and a copy flushes the queue first so the
	# records stay in file order.
	local $App::FileSync::Delta::LITERAL = 4;
	open my $out, '>', \my $buffer or die $!;
	my $s = { out => $out, literal => '', stats => { literal => 0, copy => 0, ops => 0 } };
	App::FileSync::Delta::_add_literal($s, 'abcdefghij');
	is($s->{literal}, 'ij', 'the remainder stays queued');
	is($s->{stats}{ops}, 2, 'two full records were written');
	App::FileSync::Delta::_add_literal($s, '');
	is($s->{literal}, 'ij', 'an empty run changes nothing');
	App::FileSync::Delta::_add_copy($s, 16, 4);
	is($s->{literal}, '', 'a copy flushes the queue first');
	is($buffer, "L\0\0\0\4abcdL\0\0\0\4efghL\0\0\0\2ijC\0\0\0\x10\0\0\0\4", 'records in file order');
	is_deeply($s->{stats}, { literal => 10, copy => 4, ops => 4 }, 'and counted');
	is(App::FileSync::Delta::_flush($s), 1, '_flush with nothing queued returns 1');
	is($s->{stats}{ops}, 4, 'and writes nothing');
};

# ============================================================================
# App::FileSync::Trash
# ============================================================================

# 2023-11-14 22:13:20 UTC: a fixed day so bucket paths are known in advance.
Readonly my $TRASH_DAY => 1_700_000_000;
Readonly my @TRASH_BUCKET => qw(2023 11 14);

subtest 'Trash::move_to_trash' => sub {
	# Strategy: files, directories and links land under today's bucket at
	# their relative path; same-day repeats are numbered; a path that would
	# leave the bucket is refused before anything moves.
	my $root = scratch();
	my $tree = scratch();
	my $bucket = File::Spec->catdir($root, @TRASH_BUCKET);

	my $file = put_file(File::Spec->catfile($tree, 'a.txt'), 'one', 1234);
	my $where = App::FileSync::Trash::move_to_trash(src => $file, rel => 'docs/a.txt', root => $root, epoch => $TRASH_DAY);
	is($where, File::Spec->catfile($bucket, 'docs', 'a.txt'), 'under the day bucket at its relative path');
	ok(!-e $file, 'the file has left the tree');
	is(slurp($where), 'one', 'with its content');
	is((stat $where)[9], 1234, 'and its mtime');

	put_file($file, 'two');
	is(App::FileSync::Trash::move_to_trash(src => $file, rel => 'docs/a.txt', root => $root, epoch => $TRASH_DAY), "$where.1", 'a repeat is .1');
	put_file($file, 'three');
	is(App::FileSync::Trash::move_to_trash(src => $file, rel => 'docs/a.txt', root => $root, epoch => $TRASH_DAY), "$where.2", 'then .2');

	SKIP: {
		my $link = File::Spec->catfile($tree, 'link');
		skip 'no symlinks', 2 unless eval { symlink 'nowhere', $link };
		my $moved = App::FileSync::Trash::move_to_trash(src => $link, rel => 'link', root => $root, epoch => $TRASH_DAY);
		ok(-l $moved, 'a dangling link is moved as a link');
		is(readlink $moved, 'nowhere', 'with its target unchanged');
	}

	# Paths that would escape the bucket: refused, and the source stays.
	my $victim = put_file(File::Spec->catfile($tree, 'victim'), 'v');
	my %unsafe = (
		'../../escape'  => 'parent path component',
		'/etc/passwd'   => 'absolute path',
		'a/./b'         => 'dot path component',
		'a//b'          => 'empty path component',
		"a\nb"          => 'control character in path',
		'C:/x'          => 'drive-relative path',
		'a\\b'          => 'backslash in path',
	);
	for my $rel (sort keys %unsafe) {
		error_is(sub { App::FileSync::Trash::move_to_trash(src => $victim, rel => $rel, root => $root, epoch => $TRASH_DAY) },
			"Unsafe path '$rel': $unsafe{$rel}", "rel '\Q$rel\E' is refused (old: joined to the bucket as given)");
	}
	ok(-e $victim, 'and nothing was moved');

	my $missing = File::Spec->catfile($tree, 'missing');
	my $error = do { eval { App::FileSync::Trash::move_to_trash(src => $missing, rel => 'missing', root => $root, epoch => $TRASH_DAY) }; $@ };
	like(strip_location($error), qr/\ACannot move \Q$missing\E to \S+: /, 'a missing source is trash.move');
	error_is(sub { App::FileSync::Trash::move_to_trash(src => $victim, rel => 'x', root => $root, epoch => 'today') },
		"Trash::move_to_trash: 'epoch' must be a number, not 'today'", 'a bad epoch');
	error_is(sub { App::FileSync::Trash::move_to_trash(rel => 'x', root => $root) }, "Trash::move_to_trash: 'src' is required", 'no source');
};

subtest 'Trash::_move_dir, _rename_dir and _copy_tree' => sub {
	# Strategy: the cross-filesystem path is forced by making the rename fail
	# with EXDEV; any other failure must not fall back to copying; a copy
	# that fails part-way is undone; the original is removed only after a
	# complete copy.
	my $tree = scratch();
	my $dest = scratch();
	my $src = File::Spec->catdir($tree, 'dir');
	put_file(File::Spec->catfile($src, 'f'), 'f', 500);
	put_file(File::Spec->catfile($src, 'sub', 'g'), 'g', 600);
	utime 700, 700, File::Spec->catdir($src, 'sub');
	my $has_link = eval { symlink 'f', File::Spec->catfile($src, 'link') };

	ok(!App::FileSync::Trash::_rename_dir(File::Spec->catdir($tree, 'nope'), File::Spec->catdir($dest, 'x')), '_rename_dir is false on failure');
	is($! + 0, ENOENT, 'with $! set');

	my $target = File::Spec->catdir($dest, 'copied');
	is(App::FileSync::Trash::_copy_tree($src, $target), 1, '_copy_tree returns 1');
	is(slurp(File::Spec->catfile($target, 'sub', 'g')), 'g', 'nested files are copied');
	is((stat File::Spec->catfile($target, 'f'))[9], 500, 'with their mtimes');
	is((stat File::Spec->catdir($target, 'sub'))[9], 700, 'directories keep theirs, set after filling');
	is(readlink(File::Spec->catfile($target, 'link')), 'f', 'a symlink stays a symlink') if $has_link;
	ok(-d $src, '_copy_tree leaves the source');

	{
		no warnings 'redefine';
		local *App::FileSync::Trash::_rename_dir = sub { $! = EXDEV; return 0 };
		my $final = File::Spec->catdir($dest, 'moved');
		is(App::FileSync::Trash::_move_dir($src, $final), 1, '_move_dir across filesystems');
		ok(!-e $src, 'removes the source after copying');
		ok(-f File::Spec->catfile($final, 'sub', 'g'), 'and the copy is complete');
	}
	{
		no warnings 'redefine';
		local *App::FileSync::Trash::_rename_dir = sub { $! = EACCES; return 0 };
		my $keep = File::Spec->catdir($tree, 'keep');
		make_path($keep);
		my $denied = do { local $! = EACCES; "$!" };
		my $final = File::Spec->catdir($dest, 'denied');
		error_is(sub { App::FileSync::Trash::_move_dir($keep, $final) }, "Cannot move $keep to $final: $denied", 'EACCES is reported, not copied');
		ok(!-e $final, 'and nothing is copied');
	}
	{
		no warnings 'redefine';
		local *App::FileSync::Trash::_rename_dir = sub { $! = EXDEV; return 0 };
		my $broken = File::Spec->catdir($tree, 'broken');
		put_file(File::Spec->catfile($broken, 'a'), 'a');
		put_file(File::Spec->catfile($broken, 'z'), 'z');
		my $real = \&App::FileSync::Trash::copy_preserving;
		mock 'App::FileSync::Trash::copy_preserving' => sub {
			App::FileSync::I18N::throw('io.copy', { from => $_[0], to => $_[1], error => 'disk full' }) if $_[0] =~ /z\z/;
			return $real->(@_);
		};
		my $final = File::Spec->catdir($dest, 'half');
		my $z = File::Spec->catfile($broken, 'z');
		error_is(sub { App::FileSync::Trash::_move_dir($broken, $final) },
			"Cannot move $broken to $final: Cannot copy $z to ${\ File::Spec->catfile($final, 'z') }: disk full", 'a copy failing part-way');
		restore_all();
		ok(!-e $final, 'leaves no partial copy');
		ok(-f File::Spec->catfile($broken, 'a') && -f $z, 'and the original whole');
	}
	{
		# File::Path fixes permissions it owns, so a read-only directory does
		# not stop it; the failure is injected through remove_tree instead.
		no warnings 'redefine';
		local *App::FileSync::Trash::_rename_dir = sub { $! = EXDEV; return 0 };
		my $sticky = File::Spec->catdir($tree, 'sticky');
		my $stuck = put_file(File::Spec->catfile($sticky, 'f'), 'f');
		my $final = File::Spec->catdir($dest, 'sticky');
		mock 'App::FileSync::Trash::remove_tree' => sub { ${ $_[1]{error} } = [ { $stuck => 'Device or resource busy' } ]; return 0 };
		error_is(sub { App::FileSync::Trash::_move_dir($sticky, $final) }, "Cannot move $stuck to $final: Device or resource busy",
			'an original that cannot be removed is reported, naming the stuck entry');
		restore_all();
		ok(-f File::Spec->catfile($final, 'f'), 'after the complete copy, which is kept');
	}
	SKIP: {
		skip 'root reads everything', 1 if $> == 0 || $^O eq 'MSWin32';
		my $closed = File::Spec->catdir($tree, 'closed');
		make_path($closed);
		chmod 0, $closed;
		my $error = do { eval { App::FileSync::Trash::_copy_tree($closed, File::Spec->catdir($dest, 'c')) }; $@ };
		chmod oct(700), $closed;
		is(strip_location($error), "Trash: cannot stat $closed: ${\ do { local $! = EACCES; qq{$!} }}", 'an unreadable directory is not copied as empty');
	}
	error_is(sub { App::FileSync::Trash::_copy_tree(File::Spec->catdir($tree, 'gone'), File::Spec->catdir($dest, 'g')) },
		"Trash: cannot stat ${\ File::Spec->catdir($tree, 'gone') }: ${\ do { local $! = ENOENT; qq{$!} }}", 'a vanished entry');
};

subtest 'Trash::prune' => sub {
	# Strategy: whole days only; zero or negative retention disables it; a
	# dry run touches nothing; a directory that is not a real date is left
	# alone (old: it made every prune die); a bucket it cannot remove is not
	# reported as removed (old: a partial removal was reported).
	my $root = scratch();
	my $now = Time::Local::timegm(0, 0, 12, 20, 0, 2026);	# 2026-01-20 noon
	make_path(File::Spec->catdir($root, @{$_})) for [qw(2026 01 19)], [qw(2026 01 10)], [qw(2026 01 09)], [qw(2025 12 01)];
	make_path(File::Spec->catdir($root, @{$_})) for [qw(2020 13 99)], [qw(2021 02 30)], [qw(abcd 01 01)], [qw(2020 1 1)];

	my $would = App::FileSync::Trash::prune(root => $root, days => 10, now => $now, dry_run => 1);
	is_deeply([ map { App::FileSync::Trash::date_of("$_/") } @{$would} ], [qw(2025-12-01 2026-01-09 2026-01-10)], 'a dry run lists what would go');
	ok(-d File::Spec->catdir($root, qw(2025 12 01)), 'and removes nothing');

	my $removed = App::FileSync::Trash::prune(root => $root, days => 10, now => $now);
	is(scalar @{$removed}, 3, 'buckets ten whole days old and older are removed');
	ok(-d File::Spec->catdir($root, qw(2026 01 19)), 'yesterday is kept');
	ok(-d File::Spec->catdir($root, qw(2020 13 99)), 'a non-date directory is left alone (old: "Month out of range" died)');
	ok(-d File::Spec->catdir($root, qw(2021 02 30)), 'and so is 30 February');

	is_deeply(App::FileSync::Trash::prune(root => $root, days => 0, now => $now), [], 'days 0 keeps forever');
	is_deeply(App::FileSync::Trash::prune(root => $root, days => -3, now => $now), [], 'negative days keep forever');
	is_deeply(App::FileSync::Trash::prune(root => File::Spec->catdir($root, 'no'), days => 1), [], 'a missing root');
	is_deeply(App::FileSync::Trash::prune(), [], 'no root');

	{
		# A partial removal: remove_tree deletes one file (so it returns a
		# true count) but the bucket stays.
		my $stuck = File::Spec->catdir($root, qw(2000 01 01));
		my $loose = put_file(File::Spec->catfile($stuck, 'loose'), 'l');
		put_file(File::Spec->catfile($stuck, 'held'), 'h');
		mock 'App::FileSync::Trash::remove_tree' => sub {
			unlink $loose;
			${ $_[1]{error} } = [ { File::Spec->catfile($stuck, 'held') => 'Device or resource busy' } ];
			return 1;
		};
		my $result = App::FileSync::Trash::prune(root => $root, days => 1, now => $now);
		restore_all();
		ok(-d $stuck, 'a bucket that cannot be fully removed stays');
		ok(!grep({ $_ eq $stuck } @{$result}), 'and is not reported as removed (old: a partial removal was)');
	}
	error_is(sub { App::FileSync::Trash::prune(root => $root, days => 'ten') }, "Trash::prune: 'days' must be a number, not 'ten'", 'a bad retention');
};

subtest 'Trash::versions' => sub {
	# Strategy: every stored copy of one path, newest day first and within a
	# day by numeric suffix; a similar name or a regex-like name must not
	# match by accident.
	my $root = scratch();
	for my $day ([qw(2026 01 01)], [qw(2026 01 02)]) {
		for my $name ('a.txt', 'a.txt.1', 'a.txt.10', 'a.txt.9', 'a.txtx', 'xa.txt', 'a.txt.x') {
			put_file(File::Spec->catfile($root, @{$day}, 'd', $name), $name);
		}
	}
	put_file(File::Spec->catfile($root, qw(2026 01 01), 'd', 'a+b'), 'p');
	put_file(File::Spec->catfile($root, qw(2026 01 01), 'd', 'aab'), 'q');

	my $list = App::FileSync::Trash::versions(root => $root, rel => 'd/a.txt');
	is_deeply([ map { my ($n) = m{([^/\\]+)\z}; App::FileSync::Trash::date_of($_) . " $n" } @{$list} ], [
		'2026-01-02 a.txt.10', '2026-01-02 a.txt.9', '2026-01-02 a.txt.1', '2026-01-02 a.txt',
		'2026-01-01 a.txt.10', '2026-01-01 a.txt.9', '2026-01-01 a.txt.1', '2026-01-01 a.txt',
	], 'newest day first, numeric suffixes, no lookalikes');
	is_deeply([ map { m{([^/\\]+)\z} } @{ App::FileSync::Trash::versions(root => $root, rel => 'd/a+b') } ], ['a+b'], 'a name with regex characters is literal');
	is_deeply(App::FileSync::Trash::versions(root => $root, rel => 'd/none'), [], 'nothing stored');
	is_deeply(App::FileSync::Trash::versions(root => File::Spec->catdir($root, 'none'), rel => 'a'), [], 'a missing root');
	error_is(sub { App::FileSync::Trash::versions(root => $root, rel => '../d/a.txt') },
		"Unsafe path '../d/a.txt': parent path component", 'a path that leaves the trash is refused');
	error_is(sub { App::FileSync::Trash::versions(root => $root) }, "Trash::versions: 'rel' is required", 'no rel');
};

subtest 'Trash::restore and _restore_entry' => sub {
	# Strategy: restore copies (the trash keeps its copy), never overwrites,
	# keeps metadata, and refuses entries it cannot represent.
	my $root = scratch();
	my $src = put_file(File::Spec->catfile($root, 'stored'), 'data', 4321);
	my $to = File::Spec->catfile($root, 'out', 'restored');
	is(App::FileSync::Trash::restore(src => $src, to => $to), $to, 'returns the destination');
	is(slurp($to), 'data', 'the content');
	is((stat $to)[9], 4321, 'the mtime');
	ok(-e $src, 'the trash keeps its copy');

	error_is(sub { App::FileSync::Trash::restore(src => $src, to => $to) }, "Trash: refusing to overwrite $to", 'an existing destination');
	my $missing = File::Spec->catfile($root, 'missing');
	error_is(sub { App::FileSync::Trash::restore(src => $missing, to => "$to.2") }, "Trash: $missing is not there", 'a missing source');

	my $dir = File::Spec->catdir($root, 'tree');
	put_file(File::Spec->catfile($dir, 'x', 'y'), 'y', 99);
	utime 77, 77, File::Spec->catdir($dir, 'x');
	my $tree_to = File::Spec->catdir($root, 'tree-out');
	App::FileSync::Trash::restore(src => $dir, to => $tree_to);
	is(slurp(File::Spec->catfile($tree_to, 'x', 'y')), 'y', 'a directory tree');
	is((stat File::Spec->catdir($tree_to, 'x'))[9], 77, 'with directory mtimes');

	SKIP: {
		my $link = File::Spec->catfile($root, 'link');
		skip 'no symlinks', 1 unless eval { symlink 'stored', $link };
		error_is(sub { App::FileSync::Trash::_restore_entry($link, File::Spec->catfile($root, 'l2')) }, "Trash: $link is not a regular file",
			'a symlink is not restored as a file');
	}
	error_is(sub { App::FileSync::Trash::_restore_entry($missing, "$to.3") },
		"Trash: cannot stat $missing: ${\ do { local $! = ENOENT; qq{$!} }}", '_restore_entry of a vanished entry');
};

subtest 'Trash::date_of, version_info and the bucket helpers' => sub {
	is(App::FileSync::Trash::date_of('/t/2026/10/22/a/b.txt'), '2026-10-22', 'a POSIX path');
	is(App::FileSync::Trash::date_of('C:\\t\\2026\\10\\22\\b.txt'), '2026-10-22', 'a Windows path');
	is(App::FileSync::Trash::date_of('/t/2026/10/b.txt'), undef, 'no day level');
	is(App::FileSync::Trash::date_of('2026/10/22/b.txt'), undef, 'no separator before the year');
	is(App::FileSync::Trash::date_of(undef), undef, 'undef');

	my $root = scratch();
	my $path = put_file(File::Spec->catfile($root, qw(2026 01 02), 'f'), 'abc', 1000);
	is_deeply(App::FileSync::Trash::version_info($path), { path => $path, date => '2026-01-02', size => 3, mtime => 1000 }, 'version_info');
	my $gone = File::Spec->catfile($root, qw(2026 01 02), 'gone');
	is_deeply(App::FileSync::Trash::version_info($gone), { path => $gone, date => '2026-01-02', size => undef, mtime => undef },
		'a version pruned meanwhile is reported, not fatal');

	is(App::FileSync::Trash::_bucket('/r', $TRASH_DAY), File::Spec->catdir('/r', @TRASH_BUCKET), '_bucket uses UTC');
	is(App::FileSync::Trash::_bucket('/r', 0), File::Spec->catdir('/r', qw(1970 01 01)), 'the epoch itself');
	make_path(File::Spec->catdir($root, qw(2026 1 02)), File::Spec->catdir($root, qw(26 01 02)), File::Spec->catdir($root, qw(2026 01 2)));
	is_deeply([ map { $_->{date} } @{ App::FileSync::Trash::_buckets($root) } ], ['2026-01-02'], '_buckets only accepts YYYY/MM/DD');
	is_deeply(App::FileSync::Trash::_buckets(File::Spec->catdir($root, 'none')), [], 'and nothing for a missing root');

	is(App::FileSync::Trash::_midnight_epoch(2026, 1, 2), Time::Local::timegm(0, 0, 0, 2, 0, 2026), '_midnight_epoch');
	is(App::FileSync::Trash::_midnight_epoch(2026, 13, 1), undef, 'month 13 is undef (old: died)');
	is(App::FileSync::Trash::_midnight_epoch(2026, 2, 29), undef, 'and so is 29 February 2026');
	is(App::FileSync::Trash::_midnight_epoch(2024, 2, 29), Time::Local::timegm(0, 0, 0, 29, 1, 2024), 'but not in a leap year');
	is(App::FileSync::Trash::_check_rel('a/b'), 1, '_check_rel accepts a safe path');
};

# ============================================================================
# App::FileSync::Protocol
# ============================================================================

# Purpose: a writer and a reader joined through a file, so a test can
# produce exact bytes on one side and parse them on the other without a
# second process.  sysread does not work on in-memory handles.
sub protocol_pair {
	my $path = File::Spec->catfile(scratch(), 'wire');
	open my $out, '>', $path or die $!;
	open my $nothing, '<', File::Spec->devnull() or die $!;
	my $writer = App::FileSync::Protocol->new(in => $nothing, out => $out);
	my $reader = sub {
		open my $in, '<', $path or die $!;
		open my $sink, '>', File::Spec->devnull() or die $!;
		return App::FileSync::Protocol->new(in => $in, out => $sink);
	};
	return ($writer, $reader, $path);
}

# Purpose: a reader whose peer sent exactly $bytes.
sub protocol_reading {
	my ($bytes) = @_;
	my (undef, $reader, $path) = protocol_pair();
	put_file($path, $bytes);
	return $reader->();
}

subtest 'Protocol::new' => sub {
	my ($writer) = protocol_pair();
	isa_ok($writer, 'App::FileSync::Protocol');
	freed_ok(sub { (protocol_pair())[0] }, 'a connection');
	is($writer->transport_failed(), 0, 'not failed');
	is($writer->bytes_sent(), 0, 'nothing sent');
	dies_ok { App::FileSync::Protocol->new(in => 'not a handle', out => \*STDOUT) } 'a string is not a handle';
	error_is(sub { App::FileSync::Protocol->new(in => \*STDIN) }, "Protocol->new: 'out' is required", 'no output');
};

subtest 'Protocol::send, recv and read_line' => sub {
	# Strategy: a message survives the round trip; anything that is not a
	# JSON object on one line is refused with a reason and no Perl location.
	my ($writer, $reader) = protocol_pair();
	$writer->send({ a => 1, s => "line\nbreak \xe9" });
	$writer->send({});
	my $in = $reader->();
	is_deeply($in->recv(), { a => 1, s => "line\nbreak \xe9" }, 'a newline or a high byte inside a value survives the frame');
	is_deeply($in->recv(), {}, 'an empty object');
	error_is(sub { $in->recv() }, 'Protocol: connection closed by the peer', 'then end of input');
	is($in->transport_failed(), 1, 'which marks the transport failed');

	error_is(sub { protocol_reading("[1,2]\n")->recv() }, 'Protocol: message is not an object', 'an array');
	error_is(sub { protocol_reading("\"str\"\n")->recv() }, 'Protocol: message is not an object', 'a string');
	my $error = do { eval { protocol_reading("{not json}\n")->recv() }; $@ };
	like(strip_location($error), qr/\AProtocol: malformed message from the peer: \S/, 'malformed JSON');
	unlike(strip_location($error), qr/ line \d+\.?\z/, 'without a Perl location');
	error_is(sub { protocol_reading("{\"a\":1}")->recv() }, 'Protocol: connection closed by the peer', 'a line with no newline at end of input');

	my $lines = protocol_reading("one\n\ntwo\n");
	is($lines->read_line(), 'one', 'read_line');
	is($lines->read_line(), '', 'an empty line');
	is($lines->read_line(), 'two', 'and the next');
};

subtest 'Protocol::send_bytes, send_data and read_data' => sub {
	# Strategy: payloads round-trip compressed or not, the byte counters
	# count wire bytes, and the length field is attacked in every way.
	my ($writer, $reader) = protocol_pair();
	my $compressible = 'a' x 10_000;
	my $random = noise(1000, 5);
	$writer->send_data({ op => 'x' }, $compressible);
	$writer->send_data({ op => 'y' }, $random);
	$writer->send_data({ op => 'z' }, '');
	$writer->send_data(undef, undef);
	is($writer->send_bytes(''), 1, 'send_bytes of nothing');
	cmp_ok($writer->bytes_sent(), '<', 10_000 + 1000, 'compression shows in the sent count');

	my $in = $reader->();
	my $h1 = $in->recv();
	is($h1->{z}, 1, 'a compressible payload is flagged');
	cmp_ok($h1->{len}, '<', 10_000, 'and is smaller on the wire');
	is($in->read_data($h1), $compressible, 'and inflates back');
	my $h2 = $in->recv();
	ok(!$h2->{z}, 'incompressible data is sent as it is');
	is($in->read_data($h2), $random, 'byte for byte');
	is($in->read_data($in->recv()), '', 'an empty payload');
	my $h4 = $in->recv();
	is($h4->{len}, 0, 'no header and no bytes');
	is($in->bytes_received(), $writer->bytes_sent(), 'both sides count the same wire bytes');

	my $any = protocol_reading('');
	for my $bad ('-1', '1.5', 'abc', "1\n", ' 1', '1e3', $App::FileSync::Protocol::MAX_WIRE + 1) {
		error_is(sub { $any->read_data({ len => $bad }) }, 'Protocol: bad payload length', "len '\Q$bad\E' is refused");
	}
	error_is(sub { protocol_reading('abc')->read_data({ len => 5 }) }, 'Protocol: connection closed by the peer', 'a payload cut short');
	error_is(sub { protocol_reading('not deflate')->read_data({ len => 11, z => 1 }) }, 'Protocol: corrupt compressed payload', 'a payload flagged z that is not deflate');
};

subtest 'Protocol::read_bytes' => sub {
	my $in = protocol_reading('abcdef');
	is($in->read_bytes(2), 'ab', 'a few bytes');
	is($in->read_bytes(0), '', 'none');
	is($in->read_bytes(4), 'cdef', 'the rest');
	error_is(sub { $in->read_bytes(-1) }, 'Protocol: negative payload length', 'a negative length');
	error_is(sub { $in->read_bytes(1) }, 'Protocol: connection closed by the peer', 'past the end');
};

subtest 'Protocol::close and _write' => sub {
	# Strategy: close is idempotent; writing afterwards, or to a full disk,
	# raises and marks the transport failed so the caller knows the session
	# cannot continue.
	my ($writer) = protocol_pair();
	is($writer->close(), 1, 'close returns 1');
	is($writer->close(), undef, 'a second close does nothing');
	error_is(sub { $writer->send({}) }, 'Protocol: connection is closed', 'no writing after close');

	SKIP: {
		my $full = full_disk_handle();
		skip 'no /dev/full', 2 unless $full;
		open my $nothing, '<', File::Spec->devnull() or die $!;
		my $p = App::FileSync::Protocol->new(in => $nothing, out => $full);
		error_is(sub { $p->send({ a => 1 }) }, "Protocol: cannot write to the connection: ${\ do { local $! = Errno::ENOSPC(); qq{$!} }}",
			'a write failure is reported');
		is($p->transport_failed(), 1, 'and marks the transport failed');
		discard_handle($full);
	}
	is(App::FileSync::Protocol::_write(protocol_pair(), 'x'), 1, '_write returns 1');
};

subtest 'Protocol::_fill' => sub {
	my $dir = scratch();
	open my $write_only, '>', File::Spec->catfile($dir, 'w') or die $!;
	open my $sink, '>', File::Spec->devnull() or die $!;
	my $p = App::FileSync::Protocol->new(in => $write_only, out => $sink);
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	error_is(sub { $p->_fill() }, "Protocol: read error: ${\ do { local $! = Errno::EBADF(); qq{$!} }}", 'a read error');
	is($p->transport_failed(), 1, 'marks the transport failed');
	ok(!$p->{closed}, 'but not closed: the peer did not hang up');
	discard_handle($write_only);

	my $eof = protocol_reading('');
	error_is(sub { $eof->_fill() }, 'Protocol: connection closed by the peer', 'end of file');
	ok($eof->{closed} && $eof->{transport_failed}, 'is closed and failed');
	my $one = protocol_reading('x');
	is($one->_fill(), 1, 'a read returns 1');
	is($one->{buffer}, 'x', 'and fills the buffer');
};

subtest 'Protocol::_deflate and _inflate' => sub {
	# Strategy: small or incompressible data is sent as it is; a zlib that
	# fails is survivable; a decompression bomb is refused while inflating,
	# not after (old: the whole payload was inflated first, so a 64 MiB frame
	# of zeros could need 64 GiB).
	my $p = protocol_reading('');
	is_deeply(App::FileSync::Protocol::_deflate('short'), [ 'short', 0 ], 'below the threshold: unchanged');
	my $text = 'abc' x 1000;
	my ($wire, $flag) = @{ App::FileSync::Protocol::_deflate($text) };
	is($flag, 1, 'compressible: compressed');
	is($p->_inflate($wire), $text, 'and inflates back');
	my $random = noise(4096, 6);
	is_deeply(App::FileSync::Protocol::_deflate($random), [ $random, 0 ], 'incompressible: unchanged');

	mock 'Compress::Raw::Zlib::Deflate::new' => sub { return (undef, -2) };
	is_deeply(App::FileSync::Protocol::_deflate($text), [ $text, 0 ], 'a zlib that will not start: sent as it is');
	restore_all();
	mock 'Compress::Raw::Zlib::Inflate::new' => sub { return (undef, -2) };
	error_is(sub { $p->_inflate($wire) }, 'Protocol: cannot decompress the payload', 'an inflater that will not start');
	restore_all();

	# The bomb: 16 MiB of zeros against a 1 MiB limit.  The inflater must be
	# asked to stop at its buffer size, and refuse before reaching 16 MiB.
	my ($bomb) = @{ App::FileSync::Protocol::_deflate("\0" x (16 * 1024 * 1024)) };
	cmp_ok(length $bomb, '<', 64 * 1024, 'the bomb is small on the wire');
	local $App::FileSync::Protocol::MAX_INFLATED = 1024 * 1024;
	my $real_new = \&Compress::Raw::Zlib::Inflate::new;
	my %options;
	mock 'Compress::Raw::Zlib::Inflate::new' => sub { my ($class, %args) = @_; %options = %args; return $real_new->($class, %args) };
	my $largest = 0;
	my $real_inflate = \&Compress::Raw::Zlib::inflateStream::inflate;
	mock 'Compress::Raw::Zlib::inflateStream::inflate' => sub {
		my $status = $real_inflate->(@_);
		$largest = length $_[2] if length $_[2] > $largest;
		return $status;
	};
	error_is(sub { $p->_inflate($bomb) }, 'Protocol: compressed payload expands beyond the limit', 'a bomb is refused');
	restore_all();
	ok($options{-LimitOutput}, 'the inflater is limited per call');
	cmp_ok($largest, '<=', 2 * 1024 * 1024, 'and no single call produced more than a couple of MiB');

	# Truncated and garbage streams.
	error_is(sub { $p->_inflate("\xff" x 20) }, 'Protocol: corrupt compressed payload', 'garbage');
	is($p->_inflate(substr($wire, 0, int(length($wire) / 2))), substr($text, 0, length $p->_inflate(substr($wire, 0, int(length($wire) / 2)))),
		'a stream cut short yields what it holds, as before');
};

# ============================================================================
# App::FileSync::Process
# ============================================================================

# Purpose: start a Perl one-liner as a child through Process::spawn, with its
# stderr thrown away.
sub spawn_perl {
	my ($code) = @_;
	open my $null, '>', File::Spec->devnull() or die $!;
	my $child = App::FileSync::Process::spawn(command => [ $^X, '-e', $code ], stderr => fileno($null));
	close $null;
	return $child;
}

subtest 'Process::spawn' => sub {
	# Strategy: the child gets our writer as its stdin and its stdout on our
	# reader; a program that cannot start is a catalogued error with only the
	# OS reason; bad arguments are refused before anything runs.
	SKIP: {
		skip 'children are tested on Windows CI', 6 if $^O eq 'MSWin32';
		my $child = spawn_perl('my $l = <STDIN>; print "echo:$l"; exit 0');
		returns_ok($child, { type => 'hashref' }, 'a hashref');
		ok($child->{pid} > 0, 'with a pid');
		print { $child->{writer} } "hello\n";
		close $child->{writer};
		is(readline($child->{reader}), "echo:hello\n", 'stdin and stdout are connected');
		close $child->{reader};
		is(App::FileSync::Process::reap(pid => $child->{pid})->{status}, 0, 'and the child exits cleanly');

		my $nowhere = File::Spec->catfile(scratch(), 'no-such-program');
		error_is(sub { App::FileSync::Process::spawn(command => [$nowhere], stderr => fileno(STDERR)) },
			"Cannot start '$nowhere': ${\ do { local $! = ENOENT; qq{$!} }}", 'a missing program');
		my $not_exec = put_file(File::Spec->catfile(scratch(), 'plain'), "#!/bin/sh\n");
		chmod oct(644), $not_exec;
		error_is(sub { App::FileSync::Process::spawn(command => [$not_exec], stderr => fileno(STDERR)) },
			"Cannot start '$not_exec': ${\ do { local $! = EACCES; qq{$!} }}", 'a file that is not executable');
	}
	error_is(sub { App::FileSync::Process::spawn(command => [], stderr => 2) }, "Process::spawn: 'command' must have at least 1 entry", 'an empty command');
	error_is(sub { App::FileSync::Process::spawn(command => ['x'], stderr => -1) }, "Process::spawn: 'stderr' must be at least 0, not -1", 'a negative descriptor');
	error_is(sub { App::FileSync::Process::spawn(command => ['x']) }, "Process::spawn: 'stderr' is required", 'no stderr');
};

subtest 'Process::reap and _wait_for' => sub {
	# Strategy: an exit status comes back; a child that will not exit is
	# stopped with TERM, and one that ignores TERM with KILL; a pid that is
	# not our child is reported as gone instead of hanging.
	SKIP: {
		skip 'children are tested on Windows CI', 9 if $^O eq 'MSWin32';
		my $seven = spawn_perl('exit 7');
		is_deeply(App::FileSync::Process::reap(pid => $seven->{pid}), { status => 7, signal => 0, killed => 0 }, 'an exit status');

		my $sleeper = spawn_perl('sleep 60');
		my $start = Time::HiRes::time();
		my $end = App::FileSync::Process::reap(pid => $sleeper->{pid}, grace => 0.2);
		is($end->{killed}, 1, 'a child that will not exit is stopped');
		is($end->{signal}, 15, 'politely, with TERM');
		cmp_ok(Time::HiRes::time() - $start, '<', 10, 'without waiting out its sleep');

		local $App::FileSync::Process::TERM_SECONDS = 0.3;
		my $stubborn = spawn_perl('$| = 1; $SIG{TERM} = "IGNORE"; print "ready\n"; sleep 60');
		readline($stubborn->{reader});	# TERM must arrive after the handler is set
		my $hard = App::FileSync::Process::reap(pid => $stubborn->{pid}, grace => 0.1);
		is($hard->{signal}, 9, 'one that ignores TERM gets KILL');
		is($hard->{killed}, 1, 'and is reported as killed');

		is_deeply(App::FileSync::Process::reap(pid => $seven->{pid}), { status => -1, signal => 0, killed => 0 }, 'a pid already reaped is gone, not a hang');
		is(App::FileSync::Process::_wait_for($seven->{pid}, 0), 1, '_wait_for of a vanished child is immediate');
		my $busy = spawn_perl('sleep 60');
		is(App::FileSync::Process::_wait_for($busy->{pid}, 0), 0, '_wait_for with no time left is 0 for a live child');
		App::FileSync::Process::reap(pid => $busy->{pid}, grace => 0);
	}
	error_is(sub { App::FileSync::Process::reap(pid => 0) }, "Process::reap: 'pid' must be at least 1, not 0", 'pid 0 would mean the process group');
	error_is(sub { App::FileSync::Process::reap(pid => -1) }, "Process::reap: 'pid' must be at least 1, not -1", 'pid -1 would mean every child');
	error_is(sub { App::FileSync::Process::reap(pid => 5, grace => -1) }, "Process::reap: 'grace' must be at least 0, not -1", 'a negative grace');
};

subtest 'Process::_reason' => sub {
	my $reason = \&App::FileSync::Process::_reason;
	is($reason->("open3: exec of /x failed: No such file or directory at lib/X.pm line 5.\n"), 'No such file or directory', 'open3 prefixes and the location');
	is($reason->("IO::Pipe: Can't spawn-NOWAIT: Permission denied"), 'Permission denied', 'the Windows prefix');
	is($reason->("exec of a\nb failed: Bad"), 'Bad', 'a program name with a newline');
	is($reason->('Plain reason'), 'Plain reason', 'plain text is kept');
	is($reason->(undef // ''), '', 'nothing');
};

subtest 'Process::_point' => sub {
	# Strategy: _point is used on Windows only, but is plain Perl: redirect
	# a private handle, check writes land in the target, then restore it.
	# Its Windows-only inheritance call is mocked away elsewhere.
	mock 'App::FileSync::Process::_no_inherit' => sub { 1 } unless $^O eq 'MSWin32';
	my $dir = scratch();
	my $original = File::Spec->catfile($dir, 'original');
	my $target = File::Spec->catfile($dir, 'target');
	no strict 'refs';
	open *{'Local::Point::H'}, '>', $original or die $!;
	open my $to, '>', $target or die $!;
	my $restore = App::FileSync::Process::_point(\*Local::Point::H, '>', $to);
	print {*Local::Point::H} "redirected\n";
	ref($restore) eq 'CODE' ? $restore->() : fail('a restore coderef');
	print {*Local::Point::H} "restored\n";
	close *{'Local::Point::H'};
	close $to;
	# What matters is where the bytes went, not the line ending: a text-mode
	# handle writes CRLF on Windows.
	(my $redirected = slurp($target)) =~ s/\r\n/\n/g;
	(my $back = slurp($original)) =~ s/\r\n/\n/g;
	is($redirected, "redirected\n", 'writes went to the target while pointed');
	is($back, "restored\n", 'and back to the original after');

	my $same = App::FileSync::Process::_point(\*STDERR, '>', fileno(STDERR));
	is($same->(), 1, 'pointing a handle at itself is a no-op');
	restore_all();
	SKIP: {
		skip 'Win32API::File is Windows only', 1 unless $^O eq 'MSWin32';
		is(App::FileSync::Process::_no_inherit(\*STDOUT), 1, '_no_inherit');
	}
};

# ============================================================================
# App::FileSync::Transport::Local
# ============================================================================

subtest 'Transport::Local::new, reader, writer, close and error_text' => sub {
	# Strategy: the command line is built from the arguments (captured by
	# mocking spawn), required arguments are enforced, and close reaps
	# exactly once.
	my @spawned;
	mock 'App::FileSync::Process::spawn' => sub { my %a = @_; push @spawned, \%a; return { pid => 0, writer => undef, reader => undef } };
	my $t = App::FileSync::Transport::Local->new(root => '/srv', repo => 'docs', client => 'pc', server_bin => '/x/server');
	is_deeply($spawned[0]{command}, [ $^X, '/x/server', '--root', '/srv', '--repo', 'docs', '--client', 'pc', '--role', 'client' ], 'the server command line');
	is($spawned[0]{stderr}, fileno(STDERR), 'the server shares our stderr');
	App::FileSync::Transport::Local->new(root => '/srv', repo => 'docs', client => 'pc', role => 'replica', server_bin => '/x/server');
	is($spawned[1]{command}[-1], 'replica', 'a role is passed on');
	for my $field (qw(root repo client)) {
		my %args = (root => '/srv', repo => 'docs', client => 'pc', $field => '');
		error_is(sub { App::FileSync::Transport::Local->new(%args) }, "Local transport: no $field given", "an empty $field");
	}
	error_is(sub { App::FileSync::Transport::Local->new(root => '/srv', repo => 'd', client => 'c', port => 22) },
		"Transport::Local->new: 'port' is not a known argument", 'an unknown argument');
	is($t->error_text(), '', 'error_text is always empty: the server writes to our stderr');
	restore_all();

	SKIP: {
		skip 'children are tested on Windows CI', 5 if $^O eq 'MSWin32';
		my $script = put_file(File::Spec->catfile(scratch(), 'fake-server'), "\$| = 1; print qq{ready\\n}; my \$x = <STDIN>; exit 3;\n");
		my $real = App::FileSync::Transport::Local->new(root => '/srv', repo => 'docs', client => 'pc', server_bin => $script);
		is(readline($real->reader()), "ready\n", 'reader is the child\'s stdout');
		ok(defined fileno($real->writer()), 'writer is its stdin');
		is($real->close(), 1, 'close returns 1');
		is($real->{end}{status}, 3, 'and has reaped the child');
		is($real->close(), 1, 'a second close does nothing');
	}
};

subtest 'Transport::Local::_default_server_bin' => sub {
	local %ENV = %ENV;
	$ENV{FILESYNC_SERVER_BIN} = '/opt/fs/server';
	is(App::FileSync::Transport::Local::_default_server_bin(), '/opt/fs/server', 'FILESYNC_SERVER_BIN wins');
	$ENV{FILESYNC_SERVER_BIN} = '';
	like(App::FileSync::Transport::Local::_default_server_bin(), qr{bin[/\\]filesync-server\z}, 'an empty one is ignored: the checkout copy');
	delete $ENV{FILESYNC_SERVER_BIN};
	ok(-f App::FileSync::Transport::Local::_default_server_bin(), 'which exists');
};

# ============================================================================
# App::FileSync::Transport::SSH
# ============================================================================

Readonly my %SSH_OK => (server => 'user@host', repo => 'docs', client => 'pc');

# Purpose: build an SSH transport without starting ssh, returning the argv.
sub ssh_command {
	my (%args) = @_;
	my $argv;
	mock 'App::FileSync::Transport::SSH::_spawn' => sub { $argv = $_[0]; return { pid => 0 } };
	my $t = eval { App::FileSync::Transport::SSH->new(%SSH_OK, %args) };
	my $error = $@;
	restore_all();
	die $error unless $t;
	return $argv;
}

subtest 'Transport::SSH::new (the command line)' => sub {
	# Strategy: every value that reaches the remote shell is restricted, and
	# every attempt to smuggle an option or a command through one is
	# refused before ssh starts.
	my $argv = ssh_command();
	is_deeply($argv, [ 'ssh', '-T', '-o', 'BatchMode=yes', '-o', 'ServerAliveInterval=30', '-o', 'ConnectTimeout=10',
		'-o', 'StrictHostKeyChecking=yes', 'user@host', 'filesync-server', '--repo', 'docs', '--client', 'pc', '--role', 'client',
		'--proto', $App::FileSync::Transport::SSH::PROTO ], 'the default command');
	my $full = ssh_command(host_key_checking => 'accept-new', known_hosts => '/k h', identity => '/id', port => '2222',
		extra_args => [ '-v', '-oProxyJump=bastion' ], server_command => '/opt/bin/fs', role => 'replica', command => '/usr/bin/ssh');
	is($full->[0], '/usr/bin/ssh', 'a chosen ssh program');
	ok((grep { $_ eq 'StrictHostKeyChecking=accept-new' } @{$full}), 'accept-new');
	ok((grep { $_ eq 'UserKnownHostsFile=/k h' } @{$full}), 'a known_hosts file stays one argument');
	my $joined = join ' ', @{$full};
	like($joined, qr/-i \/id -p 2222 -v -oProxyJump=bastion user\@host \/opt\/bin\/fs /, 'identity, port and extra arguments, before the host');
	like($joined, qr/--role replica /, 'the role');
	is_deeply(ssh_command(server_command => '', known_hosts => '', identity => '', port => '')->[-9], 'filesync-server', 'empty strings mean defaults');

	my %bad = (
		server            => [ '-oProxyCommand=evil', 'user@', '@host', 'host;rm', 'a b', "host\n", '[::1', 'user@-host', 'host-' ],
		server_command    => [ '-x', 'a;b', 'a b', '$(evil)', '`evil`', 'a|b', "a\nb" ],
		role              => [ 'admin', 'CLIENT' ],
		host_key_checking => [ 'no', 'off', 'yes ' ],
		port              => [ '0', '65536', '-1', '22a', '1e3', '123456' ],
		known_hosts       => [ "a\nb", "a\0b" ],
		identity          => [ "a\nb", "a\0b" ],
	);
	for my $field (sort keys %bad) {
		for my $value (@{ $bad{$field} }) {
			error_is(sub { ssh_command($field => $value) }, "SSH transport: bad $field '$value'", "$field '\Q$value\E' is refused");
		}
	}
	error_is(sub { ssh_command(extra_args => [ "a\nb" ]) }, "SSH transport: bad extra_args 'a\nb'", 'an extra argument with a newline');
	error_is(sub { ssh_command(extra_args => [undef]) }, "SSH transport: bad extra_args ''", 'an undefined extra argument');
	dies_ok { ssh_command(extra_args => [ [] ]) } 'a reference as an extra argument';
	error_is(sub { ssh_command(repo => 'a;b') }, 'SSH transport: ' . (App::FileSync::validate_repo_name('a;b'))[1], 'a hostile repo name');
	error_is(sub { ssh_command(client => '$(id)') }, 'SSH transport: ' . (App::FileSync::validate_client_id('$(id)'))[1], 'a hostile client id');
	error_is(sub { ssh_command(server => '') }, 'SSH transport: no server given', 'no server');
	error_is(sub { ssh_command(user => 'x') }, "Transport::SSH->new: 'user' is not a known argument", 'an unknown option');

	# Each refused value must stop ssh from starting at all.
	my $started = 0;
	mock 'App::FileSync::Transport::SSH::_spawn' => sub { $started++; return { pid => 0 } };
	eval { App::FileSync::Transport::SSH->new(%SSH_OK, port => 'x') };
	restore_all();
	is($started, 0, 'nothing is started for a refused value');
};

subtest 'Transport::SSH (a real child) close, exit_status, error_text, command' => sub {
	# Strategy: a fake ssh that writes to stderr and exits non-zero shows the
	# exit status, the cleaned-up error text and the failure from close.
	SKIP: {
		skip 'children are tested on Windows CI', 7 if $^O eq 'MSWin32';
		my $fake = put_file(File::Spec->catfile(scratch(), 'fake-ssh'),
			"#!$^X\nprint STDERR qq{\\n  Permission denied (publickey).\\n\\n\\nsecond line  \\n}; my \$x = <STDIN>; exit 255;\n");
		chmod oct(755), $fake;
		my $t = App::FileSync::Transport::SSH->new(%SSH_OK, command => $fake);
		is($t->command()->[0], $fake, 'command returns the argv');
		push @{ $t->command() }, 'x';
		isnt($t->command()->[-1], 'x', 'as a copy that cannot change the transport');
		is($t->exit_status(), undef, 'no status before close');
		is($t->close(), 0, 'a failed ssh makes close false');
		is($t->exit_status(), 255, 'its exit status');
		is($t->error_text(), "Permission denied (publickey).\nsecond line", 'stderr, trimmed, blank lines squeezed');
		ok($t->close(), 'a second close does nothing');
	}
};

subtest 'Transport::SSH::valid_server, valid_program and the helpers' => sub {
	ok(App::FileSync::Transport::SSH::valid_server($_), "server '$_'") for qw(host h user@host a.b-c.d [::1] [fe80::1] u_1@h-2.example);
	ok(!App::FileSync::Transport::SSH::valid_server($_), "not server '\Q$_\E'") for ('', '-h', 'h-', '.h', 'u@', 'a@b@c', '[::1]x', 'h h', 'h:22');
	is(App::FileSync::Transport::SSH::valid_server(undef), 0, 'undef is not a server');
	ok(App::FileSync::Transport::SSH::valid_program($_), "program '$_'") for qw(filesync-server /usr/local/bin/fs ./fs a.b_c);
	ok(!App::FileSync::Transport::SSH::valid_program($_), "not program '\Q$_\E'") for ('', '-fs', 'a b', 'a;b', '~/fs', "a\nb", 'a$b');
	is(App::FileSync::Transport::SSH::valid_program(undef), 0, 'undef is not a program');

	is(App::FileSync::Transport::SSH::_given(''), undef, '_given: empty is absent');
	is(App::FileSync::Transport::SSH::_given('0'), '0', '_given: "0" is a value');
	is(App::FileSync::Transport::SSH::_check('f', 'v', 1), 1, '_check passes');
	error_is(sub { App::FileSync::Transport::SSH::_check('f', 'v', 0) }, "SSH transport: bad f 'v'", '_check refuses');
	is(App::FileSync::Transport::SSH::_slurp(undef), '', '_slurp of nothing');
	is(App::FileSync::Transport::SSH::_slurp(File::Spec->catfile(scratch(), 'gone')), '', '_slurp of a vanished file');
	is(App::FileSync::Transport::SSH::_slurp(put_file(File::Spec->catfile(scratch(), 'e'), 'err')), 'err', '_slurp of a file');

	mock 'App::FileSync::Process::spawn' => sub { die "spawn failed\n" };
	error_is(sub { App::FileSync::Transport::SSH::_spawn(['ssh']) }, 'spawn failed', '_spawn passes a start failure on');
	restore_all();
};

# ============================================================================
# App::FileSync (the shared functions)
# ============================================================================

subtest 'App::FileSync::json_encode and json_decode' => sub {
	# Strategy: canonical output, byte strings back from decode (so a path
	# names the same file), and malformed input refused.
	is(App::FileSync::json_encode({ b => 1, a => [ 'x', undef ] }), '{"a":["x",null],"b":1}', 'canonical');
	is(App::FileSync::json_encode('s'), '"s"', 'a bare string');
	my $decoded = App::FileSync::json_decode('{"p":"caf\u00e9.txt","caf\u00e9":1}');
	is(length $decoded->{p}, 8, 'a non-ASCII value is bytes, not characters');
	ok(!utf8::is_utf8($decoded->{p}), 'without the UTF-8 flag');
	ok(exists $decoded->{"caf\xe9"}, 'keys are bytes too');
	my $wide = App::FileSync::json_decode('["\u263a"]');
	is($wide->[0], "\xe2\x98\xba", 'a character beyond a byte comes back as its UTF-8 bytes');
	my $path = "dir/\xc3\xa9t\xc3\xa9";
	is(App::FileSync::json_decode(App::FileSync::json_encode([$path]))->[0], $path, 'a UTF-8 path round-trips byte for byte');
	memory_cycle_ok(App::FileSync::json_decode('{"a":{"b":[1,{"c":2}]}}'), 'a nested structure has no cycles');
	dies_ok { App::FileSync::json_decode('{bad') } 'malformed JSON dies';
	dies_ok { App::FileSync::json_decode('') } 'an empty document dies';
	dies_ok { App::FileSync::json_encode({ code => sub { 1 } }) } 'a code reference cannot be encoded';
	my $deep = '[' x 100_000 . ']' x 100_000;
	dies_ok { App::FileSync::json_decode($deep) } 'nesting past the backend limit is refused, not a stack overflow';
};

subtest 'App::FileSync::validate_relpath' => sub {
	# Strategy: one input per rejection, in the order they are checked, and
	# the edges of both length limits.
	my $v = sub { my ($ok, $why) = App::FileSync::validate_relpath(@_); return $ok ? 'ok' : $why };
	is($v->('a/b.txt'), 'ok', 'a normal path');
	is($v->('.hidden/..dots/...'), 'ok', 'dots that are not . or .. are fine');
	is($v->("caf\xc3\xa9"), 'ok', 'non-ASCII bytes are fine');
	my %bad = (
		'missing path'               => undef,
		'path is not text'           => [],
		'empty path'                 => '',
		'path is too long'           => 'a/' x 2048 . 'b',
		'absolute path'              => '/etc/passwd',
		'drive-relative path'        => 'C:x',
		'backslash in path'          => 'a\\b',
		'NUL in path'                => "a\0b",
		'control character in path'  => "a\x1bb",
		'empty path component'       => 'a//b',
		'dot path component'         => 'a/./b',
		'parent path component'      => 'a/../b',
		'path component is too long' => 'x' x 256,
	);
	is($v->($bad{$_}), $_, "refused: $_") for sort keys %bad;
	is($v->('a/'), 'empty path component', 'a trailing slash');
	is($v->('..'), 'parent path component', 'a bare ..');
	is($v->("a\x7f"), 'control character in path', 'DEL');
	is($v->('x' x 255), 'ok', 'a 255-byte component is the limit');
	is($v->(join('/', ('a' x 200) x 20) . '/' . 'b' x 76), 'ok', 'a 4096-byte path is the limit');
	is($v->(join('/', ('a' x 200) x 20) . '/' . 'b' x 77), 'path is too long', 'one byte more is not');
	returns_ok([ App::FileSync::validate_relpath('a') ], { type => 'arrayref', min => 2, max => 2 }, 'a pair');
};

subtest 'App::FileSync::validate_repo_name, validate_client_id and _validate_id' => sub {
	my $repo = sub { my ($ok, $why) = App::FileSync::validate_repo_name(@_); return $ok ? 'ok' : $why };
	my $client = sub { my ($ok, $why) = App::FileSync::validate_client_id(@_); return $ok ? 'ok' : $why };
	is($repo->('docs'), 'ok', 'a repo name');
	is($client->('laptop-1.home_x'), 'ok', 'a client id with every allowed punctuation');
	is($repo->('x' x 64), 'ok', '64 characters is the limit');
	for my $bad ('-x', '.x', '_x', 'a b', 'a/b', '../x', 'a;b', '$(id)', "a\n", 'x' x 65, '', undef, []) {
		my $label = defined $bad ? (ref $bad ? 'a reference' : "'\Q$bad\E'") : 'undef';
		isnt($repo->($bad), 'ok', "repo name $label refused");
		isnt($client->($bad), 'ok', "client id $label refused");
	}
	isnt($repo->('a b'), $client->('a b'), 'the two messages name what was checked');
	my ($ok, $why) = App::FileSync::_validate_id('id.repo_name', 'ok');
	is_deeply([ $ok, $why ], [ 1, undef ], '_validate_id accepts');
};

subtest 'App::FileSync::parse_since, parse_until and _parse_when' => sub {
	# Strategy: an epoch, a date (inclusive at both ends of a range), and
	# every malformed or impossible date refused with the catalogue text
	# (old: an impossible date leaked Time::Local's croak and location).
	my $day = Time::Local::timegm(0, 0, 0, 2, 0, 2026);
	is(App::FileSync::parse_since('2026-01-02'), $day, 'a date starts at midnight');
	is(App::FileSync::parse_until('2026-01-02'), $day + 86_399, 'and ends at its last second');
	is(App::FileSync::parse_since('1700000000'), 1_700_000_000, 'an epoch');
	is(App::FileSync::parse_until('1700000000'), 1_700_000_000, 'an epoch is exact at the end too');
	is(App::FileSync::parse_since(undef), undef, 'no value');
	is(App::FileSync::parse_until(undef), undef, 'no value');
	for my $bad ('2026-13-01', '2026-02-30', '2026-00-10', '2026-1-2', '26-01-02', 'yesterday', '-5', '1.5', "2026-01-02\n", '') {
		error_is(sub { App::FileSync::parse_since($bad) }, "Bad --since '$bad' (use YYYY-MM-DD or an epoch)", "since '\Q$bad\E'");
	}
	error_is(sub { App::FileSync::parse_until('2026-02-30', '--before') }, "Bad --before '2026-02-30' (use YYYY-MM-DD or an epoch)", 'the option is named');
	is_deeply(App::FileSync::_parse_when('2024-02-29', 'x'), [ Time::Local::timegm(0, 0, 0, 29, 1, 2024), 1 ], 'a leap day');
};

subtest 'App::FileSync::format_utc, split_name, name_with_suffix and _join_dir' => sub {
	is(App::FileSync::format_utc(0), '19700101T000000Z', 'format_utc of the epoch');
	is(App::FileSync::format_utc(1_700_000_000), '20231114T221320Z', 'and of a known time');
	like(App::FileSync::format_utc(), qr/\A\d{8}T\d{6}Z\z/, 'default: now');
	is_deeply(App::FileSync::split_name('a/b/c.tar.gz'), [ 'a/b', 'c.tar', '.gz' ], 'the last extension');
	is_deeply(App::FileSync::split_name('.bashrc'), [ '', '.bashrc', '' ], 'a dotfile has no extension');
	is_deeply(App::FileSync::split_name('README'), [ '', 'README', '' ], 'no extension');
	is_deeply(App::FileSync::split_name('d/x.'), [ 'd', 'x.', '' ], 'a trailing dot is not an extension');
	is(App::FileSync::name_with_suffix('a/b.txt', '2'), 'a/b-2.txt', 'name_with_suffix');
	is(App::FileSync::name_with_suffix('b', 'x'), 'b-x', 'at the top level, no extension');
	is(App::FileSync::_join_dir('', 'n'), 'n', '_join_dir without a directory');
	is(App::FileSync::_join_dir('d', 'n'), 'd/n', 'and with one');
};

subtest 'App::FileSync::conflict_name' => sub {
	# Strategy: the marker goes before the extension, a hostile client id is
	# flattened, and every name, however long its parts, fits in 255 bytes
	# (old: a long extension gave names over 255 bytes, which cannot be made).
	is(App::FileSync::conflict_name('d/notes.txt', 'laptop', 0), 'd/notes.conflict-laptop-19700101T000000Z.txt', 'the shape');
	is(App::FileSync::conflict_name('n', undef, 0), 'n.conflict-unknown-19700101T000000Z', 'no client id');
	my $flat = App::FileSync::conflict_name('n', '../$(rm -rf)/', 0);
	unlike($flat, qr{[/\$() ]}, 'a hostile id cannot add a directory or shell syntax');
	is(App::FileSync::conflict_name('n', '///', 0), 'n.conflict-_-19700101T000000Z', 'an id of only bad characters');
	is(App::FileSync::conflict_name('n', '', 0), 'n.conflict-unknown-19700101T000000Z', 'an empty id');

	my $leaf = sub { my ($name) = $_[0] =~ m{([^/]+)\z}; return $name };
	for my $case (
		[ 'x' x 250 . '.txt', 'a long stem' ],
		[ 'a.' . 'x' x 240, 'a long extension' ],
		[ 'x' x 120 . '.' . 'y' x 120, 'both long' ],
	) {
		my $name = App::FileSync::conflict_name("dir/$case->[0]", 'c' x 64, 0);
		cmp_ok(length $leaf->($name), '<=', 255, "$case->[1]: fits in 255 bytes");
		my ($safe) = App::FileSync::validate_relpath($name);
		ok($safe, "$case->[1]: and is a valid path");
		like($name, qr/\.conflict-c{64}-19700101T000000Z/, "$case->[1]: with the whole marker");
	}
	like(App::FileSync::conflict_name('x' x 250 . '.txt', 'id', 0), qr/\.txt\z/, 'a short extension is kept');
};

# ============================================================================
# App::FileSync::Config
# ============================================================================

subtest 'Config::home_dir, client_config_path and _env' => sub {
	# Strategy: the precedence of the environment variables, and empty
	# values treated as unset (a cron job may export them empty).
	local %ENV = %ENV;
	delete @ENV{qw(FILESYNC_HOME FILESYNC_CONFIG HOME USERPROFILE)};
	error_is(sub { App::FileSync::Config::home_dir() }, 'Cannot determine your home directory; set FILESYNC_HOME', 'no home at all');
	$ENV{USERPROFILE} = '/win';
	is(App::FileSync::Config::home_dir(), File::Spec->catdir('/win', '.filesync'), 'USERPROFILE');
	$ENV{HOME} = '/home/u';
	is(App::FileSync::Config::home_dir(), File::Spec->catdir('/home/u', '.filesync'), 'HOME beats USERPROFILE');
	$ENV{HOME} = '';
	is(App::FileSync::Config::home_dir(), File::Spec->catdir('/win', '.filesync'), 'an empty HOME is unset');
	$ENV{FILESYNC_HOME} = '/fs';
	is(App::FileSync::Config::home_dir(), '/fs', 'FILESYNC_HOME is the directory itself');
	is(App::FileSync::Config::client_config_path(), File::Spec->catfile('/fs', 'config.json'), 'the config under it');
	$ENV{FILESYNC_CONFIG} = '/etc/fs.json';
	is(App::FileSync::Config::client_config_path(), '/etc/fs.json', 'FILESYNC_CONFIG wins');
	$ENV{FILESYNC_CONFIG} = '';
	is(App::FileSync::Config::client_config_path(), File::Spec->catfile('/fs', 'config.json'), 'unless empty');
	is(App::FileSync::Config::_env('NO_SUCH_VARIABLE_HERE'), undef, '_env of an unset variable');
	$ENV{ZERO} = '0';
	is(App::FileSync::Config::_env('ZERO'), '0', '_env keeps "0"');
	is(App::FileSync::Config::_or_default('', sub { 'dflt' }), 'dflt', '_or_default of empty');
	is(App::FileSync::Config::_or_default('given', sub { die 'not called' }), 'given', '_or_default of a value');
};

subtest 'Config::load_client, save_client and default_client_config' => sub {
	# Strategy: a missing file is the default; a damaged one is refused with
	# its path; a partial one is completed; save writes atomically.
	my $dir = scratch();
	my $path = File::Spec->catfile($dir, 'config.json');
	is_deeply(App::FileSync::Config::load_client($path), App::FileSync::Config::default_client_config(), 'no file: the default');
	isnt(App::FileSync::Config::default_client_config()->{ssh}, App::FileSync::Config::default_client_config()->{ssh},
		'each default is a fresh structure, so changing one cannot change the next');

	my $config = { version => 1, repos => { docs => { root => '/d' } }, ssh => { command => 'ssh' } };
	is(App::FileSync::Config::save_client($config, $path), $path, 'save returns the path');
	is_deeply(App::FileSync::Config::load_client($path), $config, 'and load reads it back');
	like(slurp($path), qr/\n\z/, 'the file ends with a newline');

	put_file($path, '{"version":1}');
	is_deeply(App::FileSync::Config::load_client($path), { version => 1, repos => {}, ssh => { command => 'ssh', extra_args => [] } }, 'missing sections are filled in');
	put_file($path, '{"repos":[],"ssh":"x"}');
	my $fixed = App::FileSync::Config::load_client($path);
	ok(ref $fixed->{repos} eq 'HASH' && ref $fixed->{ssh} eq 'HASH', 'sections of the wrong type are replaced');

	put_file($path, '[1]');
	error_is(sub { App::FileSync::Config::load_client($path) }, "$path is not a JSON object", 'an array');
	put_file($path, '{"repos":');
	my $error = do { eval { App::FileSync::Config::load_client($path) }; $@ };
	like(strip_location($error), qr/\ACannot parse \Q$path\E: \S/, 'truncated JSON');
	unlike(strip_location($error), qr/ line \d+\.\z/, 'without a Perl location');
	dies_ok { App::FileSync::Config::save_client('not a hash', $path) } 'save of a non-hash';
	error_is(sub { App::FileSync::Config::load_client($path, 'extra') }, 'load_client: takes at most 1 argument, not 2', 'an extra argument');

	local %ENV = %ENV;
	$ENV{FILESYNC_CONFIG} = File::Spec->catfile($dir, 'env.json');
	App::FileSync::Config::save_client({ version => 2 });
	ok(-f $ENV{FILESYNC_CONFIG}, 'no path: the environment\'s');
};

subtest 'Config::repo paths, default_repo_config, load_repo and save_repo' => sub {
	# Strategy: the policy round-trips, missing sections are restored, and a
	# repo name that would leave the server root is refused (old: joined to
	# the path as given).
	my $root = scratch();
	is(App::FileSync::Config::repo_meta_dir('/srv', 'docs'), File::Spec->catdir('/srv', '.filesync', 'repos', 'docs'), 'repo_meta_dir');
	is(App::FileSync::Config::repo_config_path('/srv', 'docs'), File::Spec->catfile('/srv', '.filesync', 'repos', 'docs', 'config.json'), 'repo_config_path');

	my $policy = App::FileSync::Config::default_repo_config('docs');
	is($policy->{name}, 'docs', 'the default names the repo');
	is_deeply($policy->{ignore}, \@App::FileSync::Config::DEFAULT_IGNORE, 'with the default ignores');
	isnt($policy->{ignore}, \@App::FileSync::Config::DEFAULT_IGNORE, 'as a copy');
	ok(!$policy->{allow_symlinks}, 'symlinks are off by default');
	ok((grep { $_ eq '.filesync-tmp-*' } @{ $policy->{ignore} }), 'temp files are always ignored');

	my $saved = App::FileSync::Config::save_repo($root, 'docs', $policy);
	is($saved, App::FileSync::Config::repo_config_path($root, 'docs'), 'save_repo returns the path');
	my $loaded = App::FileSync::Config::load_repo($root, 'docs');
	is($loaded->{max_deletes}, $App::FileSync::Constants::MAX_DELETES, 'load_repo reads it back');

	put_file($saved, '{"name":"docs","ignore":"*.o","clients":[]}');
	my $repaired = App::FileSync::Config::load_repo($root, 'docs');
	is_deeply($repaired->{ignore}, \@App::FileSync::Config::DEFAULT_IGNORE, 'an ignore of the wrong type becomes the default');
	is_deeply($repaired->{clients}, {}, 'and so do clients');

	error_is(sub { App::FileSync::Config::load_repo($root, 'nope') }, "No such repo 'nope' under $root (run filesync-admin repo create)", 'a missing repo');
	for my $bad ('../../etc', 'a/b', '.hidden', 'a b') {
		my (undef, $reason) = App::FileSync::validate_repo_name($bad);
		error_is(sub { App::FileSync::Config::load_repo($root, $bad) }, "Bad repo name: $reason", "load_repo refuses '\Q$bad\E'");
		error_is(sub { App::FileSync::Config::save_repo($root, $bad, {}) }, "Bad repo name: $reason", "save_repo refuses '\Q$bad\E'");
	}
	ok(!-e File::Spec->catdir($root, '.filesync', 'etc'), 'and nothing was written outside the repos directory');
	error_is(sub { App::FileSync::Config::default_repo_config('') }, "default_repo_config: 'name' must be at least 1 character long", 'an empty name');
	is(App::FileSync::Config::_check_repo('docs'), 1, '_check_repo accepts a valid name');
	is_deeply(App::FileSync::Config::_default_ssh(), { command => 'ssh', extra_args => [] }, '_default_ssh');
	error_is(sub { App::FileSync::Config::_load_object(put_file(File::Spec->catfile($root, 'n.json'), 'null')) },
		"${\ File::Spec->catfile($root, 'n.json') } is not a JSON object", '_load_object of null');
};

# ============================================================================
# App::FileSync::Settings
# ============================================================================

# Purpose: an environment with no settings from the real user: HOME points
# at an empty scratch directory and every settings variable is gone.
sub clean_settings_env {
	delete $ENV{$_} for grep { /\A(?:App__FileSync__|UNIVERSAL__|FILESYNC_SETTINGS\z)/i } keys %ENV;
	$ENV{HOME} = scratch();
	delete $ENV{USERPROFILE};
	return $ENV{HOME};
}

subtest 'Settings::config_file and _default_config_path' => sub {
	# Strategy: an explicit file is used even if missing (so a typo shows);
	# a stale FILESYNC_SETTINGS or a missing default is ignored.
	local %ENV = %ENV;
	my $home = clean_settings_env();
	is(App::FileSync::Settings::config_file('/given/x.json'), '/given/x.json', 'an explicit file, even a missing one');
	is(App::FileSync::Settings::config_file(), undef, 'no default file: none');
	my $default = put_file(File::Spec->catfile($home, '.conf', 'app-filesync.json'), '{}');
	is(App::FileSync::Settings::config_file(''), $default, 'the default under HOME once it exists');
	$ENV{FILESYNC_SETTINGS} = File::Spec->catfile($home, 'stale.json');
	is(App::FileSync::Settings::config_file(), undef, 'a stale FILESYNC_SETTINGS is ignored, not fatal');
	is(App::FileSync::Settings::_default_config_path(), $ENV{FILESYNC_SETTINGS}, 'but it is the default path');
	delete @ENV{qw(FILESYNC_SETTINGS HOME USERPROFILE)};
	is(App::FileSync::Settings::_default_config_path(), undef, 'no home: no default');
	$ENV{HOME} = '';
	$ENV{USERPROFILE} = '/w';
	is(App::FileSync::Settings::_default_config_path(), File::Spec->catfile('/w', '.conf', 'app-filesync.json'), 'an empty HOME falls through to USERPROFILE');
};

subtest 'Settings::load and _defaults' => sub {
	local %ENV = %ENV;
	my $home = clean_settings_env();
	my $defaults = App::FileSync::Settings::load();
	is_deeply({ map { $_ => $defaults->{$_} } @App::FileSync::Settings::SETTING_KEYS }, App::FileSync::Settings::_defaults(),
		'no file: every setting is the default');
	ok(!exists $defaults->{logger}, 'and no logger object leaks out');
	isnt(App::FileSync::Settings::_defaults(), App::FileSync::Settings::_defaults(), '_defaults is a fresh hash each time');

	my $file = put_file(File::Spec->catfile($home, 's.json'), '{"App__FileSync":{"log_level":"debug","server_command":"/opt/fs"}}');
	my $loaded = App::FileSync::Settings::load(config_file => $file);
	is($loaded->{log_level}, 'debug', 'a file value');
	is($loaded->{server_command}, '/opt/fs', 'another');
	is($loaded->{log_format}, $App::FileSync::Settings::DEFAULT_FORMAT, 'and defaults for the rest');
	local $ENV{App__FileSync__log_level} = 'error';
	is(App::FileSync::Settings::load(config_file => $file)->{log_level}, 'error', 'the environment beats the file');

	my $missing = File::Spec->catfile($home, 'missing.json');
	throws_ok { App::FileSync::Settings::load(config_file => $missing) } qr/No such file or directory/, 'a missing explicit file is an error';
	error_is(sub { App::FileSync::Settings::load(colour => 1) }, "Settings::load: 'colour' is not a known argument", 'an unknown argument');
	dies_ok { App::FileSync::Settings::load(config_dirs => 'x') } 'config_dirs must be a list';
};

subtest 'Settings::logger' => sub {
	# Strategy: the level comes from the argument, the file, then the
	# default; an unknown level is refused with the list; verbose and quiet
	# override; a log file's directory is created.
	local %ENV = %ENV;
	my $home = clean_settings_env();
	my $logger = App::FileSync::Settings::logger();
	isa_ok($logger, 'Log::Abstraction');

	my $bad = put_file(File::Spec->catfile($home, 'bad.json'), '{"App__FileSync":{"log_level":"loud"}}');
	my $valid = join ', ', @App::FileSync::Settings::VALID_LEVELS;
	error_is(sub { App::FileSync::Settings::logger(config_file => $bad) }, "Invalid log_level 'loud' (want $valid)", 'a bad level in the file');
	error_is(sub { App::FileSync::Settings::logger(level => "warning\n") }, "Invalid log_level 'warning\n' (want $valid)", 'a level with a newline');
	lives_ok { App::FileSync::Settings::logger(level => 'WARNING') } 'levels ignore case';
	lives_ok { App::FileSync::Settings::logger(config_file => $bad, level => 'info') } 'an argument level beats a bad one in the file';

	my $log = File::Spec->catfile($home, 'logs', 'deep', 'fs.log');
	# Through the encoder: a Windows path is full of backslashes, which are
	# JSON escapes when written by hand.
	my $to_file = put_file(File::Spec->catfile($home, 'file.json'),
		App::FileSync::json_encode({ App__FileSync => { log_file => $log } }));
	App::FileSync::Settings::logger(config_file => $to_file);
	ok(-d File::Spec->catdir($home, 'logs', 'deep'), 'a log file\'s directory is created');

	lives_ok { App::FileSync::Settings::logger(verbose => 1, quiet => 1) } 'verbose and quiet together';
	error_is(sub { App::FileSync::Settings::logger(loud => 1) }, "Settings::logger: 'loud' is not a known argument", 'an unknown option');
};

subtest 'Settings::explain' => sub {
	# Strategy: every key gets a row naming where its value came from:
	# default, file, environment, or a merge of several.
	local %ENV = %ENV;
	my $home = clean_settings_env();
	my $plain = App::FileSync::Settings::explain();
	is($plain->{settings_file}, undef, 'no file');
	is_deeply([ map { $_->{key} } @{ $plain->{settings} } ], \@App::FileSync::Settings::SETTING_KEYS, 'one row per key, in order');
	ok(!grep({ $_->{source} ne 'default' } @{ $plain->{settings} }), 'all defaults');

	local $ENV{App__FileSync__ssh_identity} = '/id';
	my ($identity) = grep { $_->{key} eq 'ssh_identity' } @{ App::FileSync::Settings::explain()->{settings} };
	is_deeply($identity, { key => 'ssh_identity', value => '/id', source => 'env', label => env_name('App__FileSync__ssh_identity') },
		'from the environment');

	my $file = put_file(File::Spec->catfile($home, 's.json'), '{"App__FileSync":{"log_level":"debug"}}');
	my ($level) = grep { $_->{key} eq 'log_level' } @{ App::FileSync::Settings::explain(config_file => $file)->{settings} };
	is($level->{value}, 'debug', 'a file value');
	is($level->{label}, "$file [App__FileSync]", 'labelled with its file and section');
	memory_cycle_ok(App::FileSync::Settings::explain(config_file => $file), 'the report has no cycles');
};

subtest 'Settings::explain_repos' => sub {
	# Strategy: a repo value beats the process setting, which beats ssh's
	# own default; the local transport has no ssh rows; junk entries are
	# survivable.
	my $report = { settings => [ { key => 'ssh_identity', value => '/process/id', label => 'P' }, { key => 'server_command', value => '', label => 'E' } ] };
	my $repos = App::FileSync::Settings::explain_repos(config_file => '/c.json', report => $report, config => { repos => {
		b => { transport => 'ssh', server => 'h', identity => '/repo/id', port => 2222 },
		a => { transport => 'local' },
		c => 'not a hash',
	} });
	is_deeply([ map { $_->{repo} } @{$repos} ], [qw(a b c)], 'sorted by name');
	is($repos->[0]{ssh}, undef, 'a local repo has no ssh settings');
	my %b = map { $_->{key} => $_ } @{ $repos->[1]{ssh} };
	is_deeply($b{ssh_identity}, { key => 'ssh_identity', value => '/repo/id', source => 'repo', label => '/c.json [b]' }, 'the repo value wins');
	is($b{ssh_known_hosts}{source}, 'default', 'nothing set: ssh default');
	is($b{server_command}{source}, 'default', 'an empty process value is not a value');
	is_deeply($b{port}, { key => 'port', repo_only => 1, value => 2222, source => 'repo', label => '/c.json [b]' }, 'a repo-only port');
	is($b{host_key_checking}{value}, 'yes', 'and the host-key default');
	is($repos->[2]{transport}, 'ssh', 'a junk entry is treated as an empty ssh repo');
	my %c = map { $_->{key} => $_ } @{ $repos->[2]{ssh} };
	is_deeply($c{ssh_identity}, { key => 'ssh_identity', value => '/process/id', source => 'process', label => 'P' }, 'and inherits the process setting');
	is_deeply(App::FileSync::Settings::explain_repos(), [], 'nothing at all');
};

subtest 'Settings private helpers' => sub {
	is(App::FileSync::Settings::_set(''), 0, '_set: empty');
	is(App::FileSync::Settings::_set('0'), 1, '_set: "0"');
	is(App::FileSync::Settings::_set(undef), 0, '_set: undef');
	is(App::FileSync::Settings::_repo_label('/c', 'r'), '/c [r]', '_repo_label with a file');
	is(App::FileSync::Settings::_repo_label('', 'r'), '[r]', 'and without');
	is(App::FileSync::Settings::_differs(undef, undef), 0, '_differs: both undef');
	is(App::FileSync::Settings::_differs(undef, ''), 1, '_differs: one undef');
	is(App::FileSync::Settings::_differs(1, '1'), 0, '_differs: numerically and stringly the same');
	is(App::FileSync::Settings::_differs('1.0', '1'), 1, '_differs compares as strings');

	# Keep HARNESS_ACTIVE: without it the private subs refuse to run.
	my $mixed = env_name('Mixed_Case');
	local %ENV = ($mixed => 'v', HARNESS_ACTIVE => $ENV{HARNESS_ACTIVE});
	is(App::FileSync::Settings::_env_key($mixed), $mixed, '_env_key: exact');
	is(App::FileSync::Settings::_env_key(uc $mixed), $mixed, '_env_key: the environment\'s spelling');
	is(App::FileSync::Settings::_env_key('nothing'), undef, '_env_key: absent');

	my $explanation = { 'App__FileSync.k' => { sources => [ { type => 'file', label => 'f1', value => 1 }, { type => 'env', label => 'E', value => 2 } ] },
		'global.g' => { sources => [ { type => 'file', label => 'f2', value => 3 } ] }, 'empty' => { sources => [] }, 'junk' => 'x' };
	is_deeply(App::FileSync::Settings::_pick($explanation, 'App__FileSync', 'k'), { type => 'env', label => 'E', value => 2 }, '_pick: the last source wins');
	is_deeply(App::FileSync::Settings::_pick($explanation, 'App__FileSync', 'g'), { type => 'file', label => 'f2', value => 3 }, '_pick: global');
	is(App::FileSync::Settings::_pick($explanation, 'S', 'empty'), undef, '_pick: no sources');
	is(App::FileSync::Settings::_pick($explanation, 'S', 'junk'), undef, '_pick: a malformed entry');
	is_deeply(App::FileSync::Settings::_labels_for('k', $explanation, { k => { sources => [ { label => 'f1' }, { label => '' } ] } }), [qw(f1 E)],
		'_labels_for: each label once, empty ones dropped');

	my $dir = scratch();
	my $file = put_file(File::Spec->catfile($dir, 'app.yml'), "x: 1\n");
	is(App::FileSync::Settings::_universal_file($file), undef, '_universal_file: none');
	my $yml = put_file(File::Spec->catfile($dir, 'universal.yml'), "x: 1\n");
	put_file(File::Spec->catfile($dir, 'universal.json'), '{}');
	is(App::FileSync::Settings::_universal_file($file), $yml, 'the same extension is preferred');
	my $cwd = Cwd::getcwd();
	chdir $dir or die $!;
	my $relative = App::FileSync::Settings::_universal_file('app.yml');
	chdir $cwd or die $!;
	is($relative, File::Spec->catfile('.', 'universal.yml'), 'a bare file name looks beside it (old: looked in /)');
	ok(ref App::FileSync::Settings::_explanation($yml, 'S') eq 'HASH', '_explanation is always a hash');
};

# ============================================================================
# App::FileSync::Snapshot
# ============================================================================

# Purpose: a small replica tree with the bookkeeping names a snapshot must
# leave out.
sub replica_tree {
	my $root = scratch();
	put_file(File::Spec->catfile($root, 'a.txt'), 'aaa', 1000);
	put_file(File::Spec->catfile($root, 'sub', 'b.txt'), 'bb', 1000);
	put_file(File::Spec->catfile($root, '.filesync-root'), 'marker');
	put_file(File::Spec->catfile($root, 'sub', '.filesync-root'), 'data, not the marker');
	put_file(File::Spec->catfile($root, '.filesync-tmp-x'), 'temp');
	put_file(File::Spec->catfile($root, '.filesync-other'), 'data');
	make_path(File::Spec->catdir($root, 'empty'));
	return $root;
}

subtest 'Snapshot::snapshot_root, date_for_epoch, is_date and default_mode' => sub {
	is(App::FileSync::Snapshot::snapshot_root('/r'), File::Spec->catdir('/r', '.filesync-snapshots'), 'snapshot_root');
	error_is(sub { App::FileSync::Snapshot::snapshot_root('') }, 'Snapshot: no sync root given', 'an empty root');
	error_is(sub { App::FileSync::Snapshot::snapshot_root(undef) }, 'Snapshot: no sync root given', 'no root');
	is(App::FileSync::Snapshot::date_for_epoch(0), '1970-01-01', 'date_for_epoch is UTC');
	like(App::FileSync::Snapshot::date_for_epoch(), qr/\A\d{4}-\d{2}-\d{2}\z/, 'default: today');
	is(App::FileSync::Snapshot::is_date('2026-10-22'), 1, 'a date');
	is(App::FileSync::Snapshot::is_date($_), 0, "not '\Q$_\E'") for ('2026-1-22', '26-10-22', "2026-10-22\n", '../2026-10-22', '');
	is(App::FileSync::Snapshot::is_date(undef), 0, 'not undef');
	is(App::FileSync::Snapshot::default_mode(), $^O eq 'MSWin32' ? 'copy' : 'hardlink', 'default_mode');
};

subtest 'Snapshot::create and _mirror' => sub {
	# Strategy: content arrives, bookkeeping does not, a second run the same
	# day does nothing, a failure part-way leaves no half snapshot behind,
	# and every argument is guarded.
	my $root = replica_tree();
	my $made = App::FileSync::Snapshot::create(root => $root, date => '2026-01-01');
	verbose(explain($made));
	is($made->{created}, 1, 'created');
	is($made->{files}, 4, 'four content files: a.txt, sub/b.txt, sub/.filesync-root and .filesync-other');
	my $snap = $made->{path};
	ok(-f File::Spec->catfile($snap, 'sub', '.filesync-root'), 'a marker name below the root is data');
	ok(!-e File::Spec->catfile($snap, '.filesync-root'), 'the root marker is not');
	ok(!-e File::Spec->catfile($snap, '.filesync-tmp-x'), 'nor are temporaries');
	ok(-f File::Spec->catfile($snap, '.filesync-other'), 'other .filesync- names are data');
	ok(!-e File::Spec->catfile($snap, '.filesync-snapshots'), 'the snapshots do not contain themselves');
	ok(-d File::Spec->catdir($snap, 'empty'), 'empty directories are kept');
	SKIP: {
		skip 'hard links are not the default here', 1 unless App::FileSync::Snapshot::default_mode() eq 'hardlink';
		is((stat File::Spec->catfile($snap, 'a.txt'))[1], (stat File::Spec->catfile($root, 'a.txt'))[1], 'hardlink mode shares the inode');
	}
	my $again = App::FileSync::Snapshot::create(root => $root, date => '2026-01-01');
	is_deeply([ @{$again}{qw(created files)} ], [ 0, 0 ], 'the same day again does nothing');

	my $copy = App::FileSync::Snapshot::create(root => $root, date => '2026-01-02', mode => 'copy');
	is($copy->{copied}, 4, 'copy mode copies');
	isnt((stat File::Spec->catfile($copy->{path}, 'a.txt'))[1], (stat File::Spec->catfile($root, 'a.txt'))[1], 'with new inodes');
	is((stat File::Spec->catfile($copy->{path}, 'a.txt'))[9], 1000, 'and the mtime');

	# A failure part-way: the temporary directory is removed and no dated
	# snapshot appears, so tomorrow's run is not fooled into skipping.
	my $real = \&App::FileSync::Snapshot::copy_preserving;
	mock 'App::FileSync::Snapshot::copy_preserving' => sub { App::FileSync::I18N::throw('io.copy', { from => $_[0], to => $_[1], error => 'disk full' }) };
	my $error = do { eval { App::FileSync::Snapshot::create(root => $root, date => '2026-01-03', mode => 'copy') }; $@ };
	restore_all();
	like(strip_location($error), qr/\ACannot copy .+: disk full\z/, 'a catalogued failure passes through unchanged');
	my $dir = App::FileSync::Snapshot::snapshot_root($root);
	ok(!-e File::Spec->catdir($dir, '2026-01-03'), 'no half snapshot');
	is_deeply([ grep { /\A\.tmp-/ } @{ App::FileSync::IO::list_dir($dir) } ], [], 'and no temporary directory');

	error_is(sub { App::FileSync::Snapshot::create(root => File::Spec->catdir($root, 'none')) },
		"Snapshot: ${\ File::Spec->catdir($root, 'none') } is not a directory", 'a missing root');
	for my $bad ('2026/01/01', '../x', '2026-01-01; rm', 'today') {
		error_is(sub { App::FileSync::Snapshot::create(root => $root, date => $bad) }, "Snapshot: bad date '$bad' (want YYYY-MM-DD)", "date '\Q$bad\E'");
	}
	error_is(sub { App::FileSync::Snapshot::create(root => $root, date => '2026-01-04', mode => 'symlink') },
		"Snapshot: bad mode 'symlink' (want hardlink or copy)", 'a bad mode');
	SKIP: {
		skip 'root reads everything', 1 if $> == 0 || $^O eq 'MSWin32';
		my $locked = File::Spec->catdir($root, 'locked');
		make_path($locked);
		chmod 0, $locked;
		my $failure = do { eval { App::FileSync::Snapshot::create(root => $root, date => '2026-01-05') }; $@ };
		chmod oct(700), $locked;
		is(strip_location($failure), "Snapshot: cannot read $locked: ${\ do { local $! = EACCES; qq{$!} }}", 'an unreadable directory stops the snapshot');
	}
};

subtest 'Snapshot::list, prune and their helpers' => sub {
	my $root = replica_tree();
	App::FileSync::Snapshot::create(root => $root, date => $_) for qw(2026-01-01 2026-01-03 2026-01-02);
	my $dir = App::FileSync::Snapshot::snapshot_root($root);
	put_file(File::Spec->catfile($dir, '2026-01-09'), 'a file named like a date');
	make_path(File::Spec->catdir($dir, 'notes'));

	my $list = App::FileSync::Snapshot::list(root => $root);
	is_deeply([ map { $_->{date} } @{$list} ], [qw(2026-01-03 2026-01-02 2026-01-01)], 'newest first, only dated directories');
	is($list->[0]{files}, 4, 'each with its file count');
	is_deeply(App::FileSync::Snapshot::list(root => scratch()), [], 'no snapshots yet');

	my $dry = App::FileSync::Snapshot::prune(root => $root, keep => 1, dry_run => 1);
	is_deeply($dry, { removed => [qw(2026-01-02 2026-01-01)], kept => ['2026-01-03'] }, 'a dry run');
	is(scalar @{ App::FileSync::Snapshot::list(root => $root) }, 3, 'removes nothing');
	is_deeply(App::FileSync::Snapshot::prune(root => $root, keep => 0)->{removed}, [], 'keep 0 keeps all');
	is_deeply(App::FileSync::Snapshot::prune(root => $root, keep => 5)->{removed}, [], 'keeping more than exist removes nothing');
	is_deeply(App::FileSync::Snapshot::prune(root => $root, keep => 2)->{removed}, ['2026-01-01'], 'the oldest goes');
	ok(-f File::Spec->catfile($root, 'a.txt'), 'and the replica is untouched even with hard links');
	error_is(sub { App::FileSync::Snapshot::prune(root => $root, keep => -1) }, "Snapshot::prune: 'keep' must be at least 0, not -1", 'a negative keep');

	mock 'App::FileSync::Snapshot::remove_tree' => sub { ${ $_[1]{error} } = [ { '/x/f' => 'Device or resource busy' } ]; return 0 };
	my $one = File::Spec->catdir($dir, '2026-01-02');
	error_is(sub { App::FileSync::Snapshot::_remove_snapshot($one) }, "Snapshot: cannot remove $one (/x/f: Device or resource busy)", 'a snapshot that will not go');
	restore_all();

	my $old = File::Spec->catdir($dir, '.tmp-1-2');
	my $young = File::Spec->catdir($dir, '.tmp-3-4');
	make_path($old, $young, File::Spec->catdir($dir, '.tmp-x'));
	utime 1, 1, $old;
	App::FileSync::Snapshot::_clean_stale_temps($dir);
	ok(!-e $old, 'a stale attempt is removed');
	ok(-d $young, 'a recent one may be running and is kept');
	ok(-d File::Spec->catdir($dir, '.tmp-x'), 'a name that is not an attempt is kept');

	my $counts = { files => 0, bytes => 0 };
	App::FileSync::Snapshot::_count($root, $counts);
	cmp_ok($counts->{files}, '>=', 6, '_count walks the whole tree');
};

subtest 'Snapshot::restore and _copy_out' => sub {
	# Strategy: restore copies out of the snapshot over whatever is there,
	# refuses paths that would escape either tree, and a dry run only counts.
	my $root = replica_tree();
	App::FileSync::Snapshot::create(root => $root, date => '2026-01-01', mode => 'copy');
	my $to = scratch();
	put_file(File::Spec->catfile($to, 'a.txt'), 'changed since');
	put_file(File::Spec->catfile($to, 'sub', 'b.txt', 'x'), 'a directory in the way');

	my $dry = App::FileSync::Snapshot::restore(root => $root, date => '2026-01-01', to => $to, dry_run => 1);
	is($dry->{files}, 4, 'a dry run counts');
	is(slurp(File::Spec->catfile($to, 'a.txt')), 'changed since', 'and changes nothing');

	my $done = App::FileSync::Snapshot::restore(root => $root, date => '2026-01-01', to => $to, paths => [ 'a.txt', 'sub' ]);
	is(slurp(File::Spec->catfile($to, 'a.txt')), 'aaa', 'a file is restored');
	is(slurp(File::Spec->catfile($to, 'sub', 'b.txt')), 'bb', 'a directory in the way is replaced');
	is_deeply($done->{paths}, [ 'a.txt', 'sub' ], 'the paths are reported');

	my $s = sub { App::FileSync::Snapshot::restore(root => $root, date => '2026-01-01', to => $to, @_) };
	error_is(sub { $s->(paths => ['../../etc/passwd']) }, "Unsafe snapshot path '../../etc/passwd': parent path component", 'a path escaping the snapshot');
	error_is(sub { $s->(paths => ['/etc']) }, "Unsafe snapshot path '/etc': absolute path", 'an absolute path');
	error_is(sub { $s->(paths => ['none']) }, "Snapshot 2026-01-01 has no path 'none'", 'a path not in the snapshot');
	error_is(sub { App::FileSync::Snapshot::restore(root => $root, to => $to) }, 'Snapshot: --date is required', 'no date');
	error_is(sub { App::FileSync::Snapshot::restore(root => $root, date => '../x', to => $to) }, "Snapshot: bad date '../x' (want YYYY-MM-DD)", 'a bad date');
	error_is(sub { App::FileSync::Snapshot::restore(root => $root, date => '2020-01-01', to => $to) },
		"Snapshot: no snapshot for 2020-01-01 under ${\ App::FileSync::Snapshot::snapshot_root($root) }", 'a date with no snapshot');
	error_is(sub { App::FileSync::Snapshot::restore(root => $root, date => '2026-01-01') }, 'Snapshot: no destination given', 'no destination');
	my $file = File::Spec->catfile($to, 'a.txt');
	my $error = do { eval { App::FileSync::Snapshot::restore(root => $root, date => '2026-01-01', to => $file) }; $@ };
	like(strip_location($error), qr/\ACannot create directory \Q$file\E: |\ASnapshot: destination \Q$file\E is not a directory\z/, 'a file as the destination');

	SKIP: {
		my $link = File::Spec->catfile(scratch(), 'link');
		skip 'no symlinks', 1 unless eval { symlink '/etc', $link };
		error_is(sub { App::FileSync::Snapshot::_copy_out($link, File::Spec->catfile($to, 'l'), { files => 0, bytes => 0 }) },
			"Snapshot: $link is not a regular file", 'a symlink is never copied out');
	}
	my $gone = File::Spec->catfile($to, 'gone');
	error_is(sub { App::FileSync::Snapshot::_copy_out($gone, "$gone.2", {}) }, "Snapshot: cannot stat $gone: ${\ do { local $! = ENOENT; qq{$!} }}", 'a vanished entry');
};

# ============================================================================
# App::FileSync::Store
# ============================================================================

# Purpose: a Store over a fresh server root with the default policy.
sub new_store {
	my (%args) = @_;
	my $root = scratch();
	my $store = App::FileSync::Store->new(root => $root, repo => 'docs', config => App::FileSync::Config::default_repo_config('docs'), %args);
	make_path($store->master_dir());
	return $store;
}

subtest 'Store::new and the path accessors' => sub {
	# Strategy: every path is under the root, built from a validated name;
	# a hostile repo name is refused before any path exists.
	my $store = new_store();
	my $root = $store->root();
	isa_ok($store, 'App::FileSync::Store');
	memory_cycle_ok($store->config(), 'the config has no cycles');
	freed_ok(sub { new_store() }, 'a store');
	is($store->repo(), 'docs', 'repo');
	is($store->master_dir(), File::Spec->catdir($root, 'master', 'docs'), 'master_dir');
	is($store->meta_dir(), File::Spec->catdir($root, '.filesync', 'repos', 'docs'), 'meta_dir');
	is($store->index_path(), File::Spec->catfile($store->meta_dir(), 'master.json'), 'index_path');
	is($store->trash_dir(), File::Spec->catdir($store->meta_dir(), 'trash'), 'trash_dir');
	is($store->lock_path(), File::Spec->catfile($store->meta_dir(), 'locks', 'repo.lock'), 'lock_path');
	like($store->journal_path(), qr{journal[/\\]\d{4}-\d{2}\.jsonl\z}, 'journal_path is monthly');
	is($store->base_path('pc'), File::Spec->catfile($store->meta_dir(), 'clients', 'pc.json'), 'base_path');

	for my $bad ('../x', 'a/b', '', '-x') {
		my (undef, $reason) = App::FileSync::validate_repo_name($bad);
		my $shown = length $bad ? $bad : '';
		if (length $bad) {
			error_is(sub { App::FileSync::Store->new(root => $root, repo => $bad, config => {}) }, "Store: $reason", "repo '\Q$bad\E' is refused");
		} else {
			error_is(sub { App::FileSync::Store->new(root => $root, repo => $bad, config => {}) }, "Store->new: 'repo' must be at least 1 character long", 'an empty repo');
		}
	}
	error_is(sub { App::FileSync::Store->new(root => $root, repo => 'none') }, "No such repo 'none' under $root (run filesync-admin repo create)", 'no config on disk');
	for my $bad ('../../etc/passwd', 'a/b', '') {
		my (undef, $reason) = App::FileSync::validate_client_id($bad);
		error_is(sub { $store->base_path($bad) }, "Store: $reason", "client '\Q$bad\E' cannot name a file outside clients/");
	}
};

subtest 'Store::abs_path and _assert_no_symlinked_parent' => sub {
	# Strategy: a validated path maps into the master; an unsafe one, or one
	# whose parent is a symlink (which would let a write land outside the
	# master), is refused.
	my $store = new_store();
	my $master = $store->master_dir();
	is($store->abs_path('a/b.txt'), File::Spec->catfile($master, 'a', 'b.txt'), 'a normal path');
	error_is(sub { $store->abs_path('../x') }, "Unsafe path '../x': parent path component", 'a parent component');
	dies_ok { $store->abs_path(undef) } 'no path';
	SKIP: {
		my $outside = scratch();
		skip 'no symlinks', 3 unless eval { symlink $outside, File::Spec->catfile($master, 'link') };
		my $through = File::Spec->catfile($master, 'link');
		error_is(sub { $store->abs_path('link/x.txt') }, "Refusing to write through symlinked directory $through", 'a symlinked parent');
		error_is(sub { $store->abs_path('link/deeper/x.txt') }, "Refusing to write through symlinked directory $through", 'at any depth');
		is($store->abs_path('link'), $through, 'the link itself can still be named (to delete or replace it)');
	}
	is($store->_assert_no_symlinked_parent('missing/dirs/f'), 1, 'directories that do not exist yet are fine');
};

subtest 'Store::load_index, save_index, load_base, save_base and the entry helpers' => sub {
	my $store = new_store();
	is_deeply($store->load_index(), {}, 'no index yet');
	is($store->save_index({ a => { t => 'f', h => 'x' } }), 1, 'save_index');
	is_deeply($store->load_index(), { a => { t => 'f', h => 'x' } }, 'load_index reads it back');
	$store->save_base('pc', { b => { t => 'd' } });
	is_deeply($store->load_base('pc'), { b => { t => 'd' } }, 'a client base');
	is_deeply($store->load_base('other'), {}, 'another client has none');
	$store->save_index(undef);
	is_deeply($store->load_index(), {}, 'undef is saved as empty');

	put_file($store->index_path(), '{"entries":[1]}');
	is_deeply($store->load_index(), {}, 'entries that are not a hash are empty');
	put_file($store->index_path(), '{"entries":');
	my $error = do { eval { $store->load_index() }; $@ };
	like(strip_location($error), qr/\ACannot parse \Q${\ $store->index_path() }\E: \S/, 'a corrupt index is an error, not silently empty');
	unlike(strip_location($error), qr/ line \d+\.\z/, 'with no Perl location');
};

subtest 'Store::walk_master, ensure_parent, temp_file, commit_temp and move_to_trash' => sub {
	my $store = new_store();
	my $master = $store->master_dir();
	put_file(File::Spec->catfile($master, 'keep.txt'), 'k');
	put_file(File::Spec->catfile($master, 'x.swp'), 'ignored by the default policy');
	my $walk = $store->walk_master();
	is_deeply([ sort keys %{ $walk->{manifest} } ], ['keep.txt'], 'walk_master applies the ignores');

	is($store->ensure_parent('new/deep/f.txt'), File::Spec->catdir($master, 'new', 'deep'), 'ensure_parent');
	ok(-d File::Spec->catdir($master, 'new', 'deep'), 'and makes it');
	my ($fh, $temp) = @{ $store->temp_file('new/deep/f.txt') };
	print {$fh} 'content';
	close $fh;
	is(File::Basename::dirname($temp), File::Spec->catdir($master, 'new', 'deep'), 'the temp is beside its target, so the rename is atomic');
	is($store->commit_temp('new/deep/f.txt', $temp, 1234, oct(600)), File::Spec->catfile($master, 'new', 'deep', 'f.txt'), 'commit_temp');
	is(slurp(File::Spec->catfile($master, 'new', 'deep', 'f.txt')), 'content', 'installs it');

	my $where = $store->move_to_trash('keep.txt', 0);
	like($where, qr{trash[/\\]1970[/\\]01[/\\]01[/\\]keep\.txt\z}, 'move_to_trash uses the day bucket');
	is($store->move_to_trash('keep.txt'), undef, 'a path already gone is undef');
	error_is(sub { $store->move_to_trash('../escape') }, "Unsafe path '../escape': parent path component", 'an unsafe path is refused');

	remove_tree_quiet($master);
	error_is(sub { $store->walk_master() }, "Master directory is missing: $master", 'a missing master is an error, not an empty tree');
	is($store->clean_stale_temps(), 0, 'clean_stale_temps of a missing master does nothing');
};

subtest 'Store::clean_stale_temps, prune_trash, acquire_lock and journal' => sub {
	my $store = new_store();
	my $master = $store->master_dir();
	put_file(File::Spec->catfile($master, '.filesync-tmp-old'), 'x', 1);
	is($store->clean_stale_temps(), 1, 'a stale temp is removed');
	put_file(File::Spec->catfile($master, '.filesync-tmp-new'), 'x');
	is($store->clean_stale_temps(max_age => 0), 1, 'max_age is passed on');

	make_path(File::Spec->catdir($store->trash_dir(), qw(2000 01 01)));
	is(scalar @{ $store->prune_trash(dry_run => 1) }, 1, 'prune_trash uses the policy\'s retention');
	is(scalar @{ $store->prune_trash(days => 0) }, 0, 'and a days argument overrides it');

	my $lock = $store->acquire_lock();
	ok($lock, 'acquire_lock');
	SKIP: {
		skip 'flock semantics differ on Windows', 1 if $^O eq 'MSWin32';
		is($store->acquire_lock(), undef, 'a second holder is refused, not blocked');
	}
	close $lock;

	is($store->journal({ event => 'sync', n => 1 }), 1, 'journal returns 1');
	$store->journal({ event => 'two' });
	my @lines = split /\n/, slurp($store->journal_path());
	is(scalar @lines, 2, 'one line per event');
	my $first = App::FileSync::json_decode($lines[0]);
	ok($first->{ts} && $first->{event} eq 'sync', 'with a timestamp');
	$store->journal({ event => "line\nbreak" });
	is(scalar(split /\n/, slurp($store->journal_path())), 3, 'a newline in a value cannot split an entry');
};

# ============================================================================
# App::FileSync::Admin
# ============================================================================

# Purpose: a logger that records what it was told, so a test can check what
# an administrative action logged without writing to the real stderr.
{
	package Function::Logger;
	sub new { return bless { lines => [] }, shift }
	for my $level (qw(trace debug info notice warn warning error)) {
		no strict 'refs';
		*{$level} = sub { my ($self, $message, $data) = @_; push @{ $self->{lines} }, [ $level, $message, $data ]; return 1 };
	}
}

# Purpose: an Admin over a fresh server root holding one repo, 'docs'.
sub new_admin {
	my $admin = App::FileSync::Admin->new(root => scratch(), logger => Function::Logger->new());
	$admin->repo_create(name => 'docs');
	return $admin;
}

# Purpose: put a file into a repo's trash for a given day, as a deletion would.
sub trash_version {
	my ($admin, $rel, $day, $content) = @_;
	my $store = App::FileSync::Store->new(root => $admin->root(), repo => 'docs');
	return put_file(File::Spec->catfile($store->trash_dir(), split(m{-}, $day), split(m{/}, $rel)), $content);
}

subtest 'Admin::new and root' => sub {
	# Strategy: the root comes from the argument, then FILESYNC_ROOT, then
	# the built-in default; an empty value is not a root.
	local $ENV{FILESYNC_ROOT} = '/env/root';
	my $logger = Function::Logger->new();
	is(App::FileSync::Admin->new(root => '/given', logger => $logger)->root(), '/given', 'the argument');
	is(App::FileSync::Admin->new(root => '', logger => $logger)->root(), '/env/root', 'an empty argument falls to the environment');
	local $ENV{FILESYNC_ROOT} = '';
	is(App::FileSync::Admin->new(logger => $logger)->root(), $App::FileSync::Constants::DEFAULT_SERVER_ROOT, 'then the default');
	freed_ok(sub { App::FileSync::Admin->new(root => '/r', logger => Function::Logger->new()) }, 'an Admin');
	dies_ok { App::FileSync::Admin->new(root => '/r', logger => 'not an object') } 'a logger must be an object';
	error_is(sub { App::FileSync::Admin->new(rooot => '/r') }, "Admin->new: 'rooot' is not a known argument", 'a misspelt argument');
};

subtest 'Admin::repo_create, repo_list, repo_show and _unwritable_base' => sub {
	my $admin = App::FileSync::Admin->new(root => scratch(), logger => Function::Logger->new());
	my @ignore = ('*.bak');
	my $made = $admin->repo_create(name => 'docs', trash_days => 7, max_deletes => '10', max_delete_percent => 50, ignore => \@ignore);
	is($made->{name}, 'docs', 'created');
	ok(-d $made->{master}, 'with its master');
	my $show = $admin->repo_show('docs');
	is_deeply([ @{ $show->{config} }{qw(trash_days max_deletes max_delete_percent)} ], [ 7, 10, 50 ], 'the limits are stored as numbers');
	push @ignore, 'later';
	is_deeply($show->{config}{ignore}, ['*.bak'], 'the stored ignore list is a copy of the caller\'s');
	is_deeply($show->{clients}, [], 'no clients yet');
	ok(-d File::Spec->catdir($show->{meta}, $_), "the $_ directory") for qw(clients trash journal locks);
	is_deeply(App::FileSync::Store->new(root => $admin->root(), repo => 'docs')->load_index(), {}, 'an empty index');
	$admin->repo_create(name => 'alpha');
	is_deeply([ sort @{ $admin->repo_list() } ], [qw(alpha docs)], 'repo_list');
	is_deeply(App::FileSync::Admin->new(root => scratch(), logger => Function::Logger->new())->repo_list(), [], 'an empty root');

	error_is(sub { $admin->repo_create(name => 'docs') }, "Repo 'docs' already exists at ${\ App::FileSync::Config::repo_config_path($admin->root(), 'docs') }", 'a repo cannot be created twice');
	for my $bad ('../etc', 'a/b', '.hidden') {
		my (undef, $reason) = App::FileSync::validate_repo_name($bad);
		error_is(sub { $admin->repo_create(name => $bad) }, "Invalid repo name: $reason", "name '\Q$bad\E'");
	}
	my (undef, $none) = App::FileSync::validate_repo_name(undef);
	error_is(sub { $admin->repo_create() }, "Invalid repo name: $none", 'no name');
	error_is(sub { $admin->repo_create(name => 'x', max_delete_percent => 101) }, "Admin::repo_create: 'max_delete_percent' must be no more than 100, not 101", 'a percentage over 100');
	error_is(sub { $admin->repo_create(name => 'x', trash_days => -1) }, "Admin::repo_create: 'trash_days' must be at least 0, not -1", 'negative retention');
	error_is(sub { $admin->repo_create(name => 'x', max_deletes => 1.5) }, "Admin::repo_create: 'max_deletes' must be a whole number, not '1.5'", 'a fractional limit');
	ok(!-e App::FileSync::Config::repo_config_path($admin->root(), 'x'), 'and a refused create leaves nothing behind');
	error_is(sub { $admin->repo_show('missing') }, "No such repo 'missing' under ${\ $admin->root() } (run filesync-admin repo create)", 'repo_show of a missing repo');

	SKIP: {
		skip 'root can write anywhere', 2 if $> == 0 || $^O eq 'MSWin32';
		my $locked = scratch();
		chmod oct(500), $locked;
		my $blocked = App::FileSync::Admin->new(root => File::Spec->catdir($locked, 'srv'), logger => Function::Logger->new());
		my $error = do { eval { $blocked->repo_create(name => 'docs') }; $@ };
		chmod oct(700), $locked;
		is(strip_location($error), "Server root '${\ $blocked->root() }' is not writable by this account ($locked); chown it to the account that runs filesync-admin and filesync-server, or use --root elsewhere",
			'an unwritable root names the directory to fix, not the deepest one');
		is(App::FileSync::Admin::_unwritable_base(File::Spec->catdir(scratch(), 'a', 'b')), undef, '_unwritable_base: a writable parent');
	}
};

subtest 'Admin::client_allow, client_list and client_forget' => sub {
	my $admin = new_admin();
	is_deeply($admin->client_allow(repo => 'docs', client => 'pc'), { client => 'pc', role => 'client' }, 'the default role');
	is_deeply($admin->client_allow(repo => 'docs', client => 'mirror', role => 'replica'), { client => 'mirror', role => 'replica' }, 'a replica');
	my $valid = join ', ', @App::FileSync::Constants::ROLES;
	error_is(sub { $admin->client_allow(repo => 'docs', client => 'pc', role => 'admin') }, "Invalid role 'admin' (want $valid)", 'an unknown role');
	for my $bad ('../pc', 'a b', '') {
		my (undef, $reason) = App::FileSync::validate_client_id($bad);
		error_is(sub { $admin->client_allow(repo => 'docs', client => $bad) }, "Invalid client id: $reason", "client '\Q$bad\E'");
	}
	error_is(sub { $admin->client_allow(repo => 'none', client => 'pc') }, "No such repo 'none' under ${\ $admin->root() } (run filesync-admin repo create)", 'a missing repo');

	my $store = App::FileSync::Store->new(root => $admin->root(), repo => 'docs');
	$store->save_base('pc', {});
	my $config = App::FileSync::Config::load_repo($admin->root(), 'docs');
	$config->{clients}{'../evil'} = 'junk';
	App::FileSync::Config::save_repo($admin->root(), 'docs', $config);
	is_deeply($admin->client_list('docs'), [
		{ client => '../evil', role => 'client', base => 0 },
		{ client => 'mirror', role => 'replica', base => 0 },
		{ client => 'pc', role => 'client', base => 1 },
	], 'client_list survives a hand-edited id and junk entry');

	is($admin->client_forget(repo => 'docs', client => 'pc')->{removed}, 1, 'client_forget removes the base');
	is($admin->client_forget(repo => 'docs', client => 'pc')->{removed}, 0, 'twice is harmless');
	my (undef, $reason) = App::FileSync::validate_client_id('../../master');
	error_is(sub { $admin->client_forget(repo => 'docs', client => '../../master') }, "Store: $reason", 'client_forget cannot reach outside clients/');
	error_is(sub { $admin->client_forget(repo => 'docs') }, "Admin::client_forget: 'client' is required", 'no client');
	SKIP: {
		skip 'root can remove anything', 1 if $> == 0 || $^O eq 'MSWin32';
		$store->save_base('pc', {});
		my $clients = File::Spec->catdir($store->meta_dir(), 'clients');
		chmod oct(500), $clients;
		my $error = do { eval { $admin->client_forget(repo => 'docs', client => 'pc') }; $@ };
		chmod oct(700), $clients;
		like(strip_location($error), qr/\ACannot remove \Q${\ $store->base_path('pc') }\E: Permission denied\z/, 'an undeletable base');
	}
};

subtest 'Admin::journal_dir, journal_read, _event_filter and _read_events' => sub {
	# Strategy: events from every month file, sorted by time and filtered;
	# a corrupt or non-object line is skipped rather than ending the listing.
	my $admin = new_admin();
	my $dir = $admin->journal_dir('docs');
	put_file(File::Spec->catfile($dir, '2026-02.jsonl'), join "\n",
		'{"ts":300,"client":"pc","action":"session","exit":0,"conflicts":2}',
		'not json at all',
		'[1,2,3]',
		'',
		'{"ts":100,"client":"laptop","action":"session","exit":3}');
	put_file(File::Spec->catfile($dir, '2026-01.jsonl'), qq({"ts":200,"client":"pc","action":"plan","conflicts":1}\n));
	put_file(File::Spec->catfile($dir, 'notes.txt'), qq({"ts":1}\n));

	my $all = $admin->journal_read(repo => 'docs');
	is_deeply([ map { $_->{ts} } @{$all} ], [ 100, 200, 300 ], 'sorted across files, junk lines and other files ignored');
	is_deeply([ map { $_->{ts} } @{ $admin->journal_read(repo => 'docs', client => 'pc') } ], [ 200, 300 ], 'by client');
	is_deeply([ map { $_->{ts} } @{ $admin->journal_read(repo => 'docs', since => '150', until => '250') } ], [200], 'by time');
	is_deeply([ map { $_->{ts} } @{ $admin->journal_read(repo => 'docs', exits => ['3']) } ], [100], 'by exit code');
	is_deeply([ map { $_->{ts} } @{ $admin->journal_read(repo => 'docs', exits => [0]) } ], [300], 'exit 0 is a real code, not false');
	is_deeply([ map { $_->{ts} } @{ $admin->journal_read(repo => 'docs', warnings => 1) } ], [300], 'warnings: sessions that kept conflicts');
	is_deeply([ map { $_->{ts} } @{ $admin->journal_read(repo => 'docs', limit => 2) } ], [ 200, 300 ], 'the limit keeps the newest');
	is(scalar @{ $admin->journal_read(repo => 'docs', limit => 0) }, 3, 'limit 0 is no limit');
	error_is(sub { $admin->journal_read(repo => 'docs', since => 'yesterday') }, "Bad --since 'yesterday' (use YYYY-MM-DD or an epoch)", 'a bad --since');
	error_is(sub { $admin->journal_read(repo => 'docs', limit => 'ten') }, "Admin::journal_read: 'limit' must be a whole number, not 'ten'", 'a bad limit');

	my $filter = $admin->_event_filter({ client => '' });
	is($filter->({}), 1, 'an empty client filter selects everything');
	is($admin->_event_filter({ exits => [1] })->({ ts => 1 }), 0, 'an event with no exit never matches an exit filter');
	SKIP: {
		skip 'root reads everything', 1 if $> == 0 || $^O eq 'MSWin32';
		my $file = File::Spec->catfile($dir, '2026-01.jsonl');
		chmod 0, $file;
		my $error = do { eval { App::FileSync::Admin::_read_events($file) }; $@ };
		chmod oct(600), $file;
		like(strip_location($error), qr/Permission denied/, 'an unreadable journal is an error, not an empty history');
	}
};

subtest 'Admin::verify and reindex' => sub {
	my $admin = new_admin();
	my $store = App::FileSync::Store->new(root => $admin->root(), repo => 'docs');
	put_file(File::Spec->catfile($store->master_dir(), 'a.txt'), 'aaa');

	my $before = $admin->verify(repo => 'docs');
	is($before->{ok} ? 1 : 0, 0, 'an unindexed file is not ok');
	is_deeply([ map { $_->{p} } @{ $before->{extra} } ], ['a.txt'], 'it is extra');
	is($before->{repo}, 'docs', 'the report names the repo');

	my $dry = $admin->reindex(repo => 'docs', dry_run => 1);
	is_deeply([ @{$dry}{qw(files written dry_run)} ], [ 1, 0, 1 ], 'a dry reindex counts but writes nothing');
	is_deeply($store->load_index(), {}, 'the index is untouched');
	my $done = $admin->reindex(repo => 'docs');
	is($done->{written}, 1, 'reindex writes');
	ok($admin->verify(repo => 'docs', deep => 1)->{ok}, 'and verify then agrees');
	is((grep { $_->{action} eq 'reindex' } @{ $admin->journal_read(repo => 'docs') }) ? 1 : 0, 1, 'the reindex is journalled');
	ok((grep { $_->[1] eq 'verify finished' } @{ $admin->{logger}{lines} }), 'verify logs its result');

	my $lock = $store->acquire_lock();
	SKIP: {
		skip 'flock semantics differ on Windows', 1 if $^O eq 'MSWin32';
		error_is(sub { $admin->reindex(repo => 'docs') }, "Another sync session holds the lock for repo 'docs'", 'reindex will not run beside a sync');
	}
	close $lock;
	error_is(sub { $admin->verify(repo => 'docs', sample => -1) }, "Admin::verify: 'sample' must be at least 0, not -1", 'a negative sample');
	my (undef, $reason) = App::FileSync::validate_repo_name('../x');
	error_is(sub { $admin->verify(repo => '../x') }, "Invalid repo name: $reason", 'a hostile repo name');
};

subtest 'Admin::restore and _choose_version' => sub {
	# Strategy: the newest version by default, or the one from a date;
	# never over an existing file; never along a path that escapes the
	# master, whether by name or through a symlinked directory.
	my $admin = new_admin();
	my $store = App::FileSync::Store->new(root => $admin->root(), repo => 'docs');
	trash_version($admin, 'dir/a.txt', '2026-01-01', 'old');
	trash_version($admin, 'dir/a.txt', '2026-02-01', 'new');

	my $listing = $admin->restore(repo => 'docs', path => 'dir/a.txt', list => 1);
	is_deeply([ map { $_->{date} } @{ $listing->{versions} } ], [qw(2026-02-01 2026-01-01)], 'list: newest first');

	my $to = scratch();
	my $old = $admin->restore(repo => 'docs', path => 'dir/a.txt', date => '2026-01-01', to => $to);
	is(slurp(File::Spec->catfile($to, 'dir', 'a.txt')), 'old', 'a dated version, exported');
	is($old->{into_master}, 0, 'not into the master');

	my $new = $admin->restore(repo => 'docs', path => 'dir/a.txt');
	is(slurp(File::Spec->catfile($store->master_dir(), 'dir', 'a.txt')), 'new', 'the newest, into the master');
	is($new->{sha256}, Digest::SHA::sha256_hex('new'), 'with its hash');
	ok(exists $store->load_index()->{'dir/a.txt'}, 'and the index now lists it');

	trash_version($admin, 'dir/a.txt', '2026-03-01', 'newer');
	my $target = File::Spec->catfile($store->master_dir(), 'dir', 'a.txt');
	error_is(sub { $admin->restore(repo => 'docs', path => 'dir/a.txt') }, "Refusing to overwrite $target; move it aside first", 'never over an existing file');
	error_is(sub { $admin->restore(repo => 'docs', path => 'dir/a.txt', date => '2026-1-1') }, "Bad --date '2026-1-1' (want YYYY-MM-DD)", 'a bad date');
	error_is(sub { $admin->restore(repo => 'docs', path => 'dir/a.txt', date => '2025-01-01') }, "No version of 'dir/a.txt' in the trash for 2025-01-01", 'a date with no version');
	error_is(sub { $admin->restore(repo => 'docs', path => 'none') }, "No trashed version of 'none' in repo 'docs'", 'nothing trashed');
	error_is(sub { $admin->restore(repo => 'docs', path => '../../etc/passwd') }, "Unsafe path '../../etc/passwd': parent path component", 'a path escaping the master');
	my (undef, $missing) = App::FileSync::validate_relpath(undef);
	error_is(sub { $admin->restore(repo => 'docs') }, "Unsafe path '': $missing", 'no path');
	my $file = File::Spec->catfile($to, 'dir', 'a.txt');
	my $error = do { eval { $admin->restore(repo => 'docs', path => 'dir/a.txt', to => $file) }; $@ };
	like(strip_location($error), qr/\A(?:Cannot create directory \Q$file\E: .+|Restore target \Q$file\E is not a directory)\z/, 'an export target that is a file');

	SKIP: {
		my $outside = scratch();
		my $link = File::Spec->catfile($store->master_dir(), 'linked');
		skip 'no symlinks', 2 unless eval { symlink $outside, $link };
		trash_version($admin, 'linked/b.txt', '2026-01-01', 'b');
		error_is(sub { $admin->restore(repo => 'docs', path => 'linked/b.txt') }, "Refusing to write through symlinked directory $link",
			'a symlinked directory in the master is refused (old: the file was written outside the master)');
		ok(!-e File::Spec->catfile($outside, 'b.txt'), 'nothing lands outside');
	}

	is($admin->_choose_version([ '/t/x' ], { path => 'x', repo => 'docs' }), '/t/x', '_choose_version: the first without a date');
	error_is(sub { $admin->_choose_version([ '/no/date/layout' ], { path => 'x', repo => 'docs', date => '2026-01-01' }) },
		"No version of 'x' in the trash for 2026-01-01", 'a version outside the dated layout never matches a date');
};

# ============================================================================
# App::FileSync::Server
# ============================================================================

# Purpose: a scripted connection.  Each queued request is a header, with an
# optional payload the handler reads through read_data; every reply is kept.
# This drives the server's handlers without a child process, so a test can
# send exactly the malformed request it wants.
{
	package Function::Connection;
	sub new { my ($class, @requests) = @_; return bless { queue => [ @requests ], sent => [], received => 0, failed => 0 }, $class }
	sub recv {
		my ($self) = @_;
		my $next = shift @{ $self->{queue} } or die "connection closed\n";
		$self->{pending} = delete $next->{_payload};
		return $next;
	}
	sub read_data { my ($self) = @_; my $bytes = delete $self->{pending} // ''; $self->{received} += length $bytes; return $bytes }
	sub read_bytes { my ($self, $length) = @_; $self->{received} += $length; $self->{discarded} += $length; delete $self->{pending}; return 'x' x $length }
	sub send { my ($self, $message) = @_; push @{ $self->{sent} }, $message; return 1 }
	sub send_data { my ($self, $message, $bytes) = @_; push @{ $self->{sent} }, { %{$message}, _bytes => $bytes }; return 1 }
	sub bytes_received { return $_[0]{received} }
	sub transport_failed { return $_[0]{failed} }
	sub last_reply { return $_[0]{sent}[-1] }
}

Readonly my %PIN => (repo => 'docs', client => 'pc', role => 'client');

# Purpose: a server for repo 'docs' over a fresh root, with its store open
# and a plan of the given actions, ready for a handler to be called.
sub new_server {
	my (%args) = @_;
	my $admin = new_admin();
	my $conn = Function::Connection->new(@{ $args{requests} || [] });
	my $server = App::FileSync::Server->new(root => $admin->root(), %PIN, connection => $conn, logger => Function::Logger->new());
	$server->{store} = App::FileSync::Store->new(root => $admin->root(), repo => 'docs');
	$server->{plan} = { map { $_->{p} => $_ } @{ $args{plan} || [] } };
	return ($server, $conn);
}

# Purpose: the master path of a relative name, and a file put there.
sub master_file {
	my ($server, $rel, $content) = @_;
	my $abs = File::Spec->catfile($server->{store}->master_dir(), split m{/}, $rel);
	put_file($abs, $content) if defined $content;
	return $abs;
}

# Purpose: the hello a pinned client sends.
sub hello { return { cmd => 'hello', proto => $App::FileSync::Server::PROTO, %PIN, @_ } }

subtest 'Server::new' => sub {
	# Strategy: every pinned field is required and validated before any
	# path is built from it, and the refusal reads as a server message.
	my $conn = Function::Connection->new();
	my %good = (root => '/r', %PIN, connection => $conn, logger => Function::Logger->new());
	isa_ok(App::FileSync::Server->new(%good), 'App::FileSync::Server');
	for my $field (qw(root repo client role)) {
		error_is(sub { App::FileSync::Server->new(%good, $field => '') }, "Server: no $field given", "no $field");
	}
	error_is(sub { App::FileSync::Server->new(%good, role => 'admin') }, "Server: bad role 'admin'", 'a bad role');
	my (undef, $repo) = App::FileSync::validate_repo_name('../x');
	error_is(sub { App::FileSync::Server->new(%good, repo => '../x') }, "Server: $repo", 'a hostile repo');
	my (undef, $client) = App::FileSync::validate_client_id('a/b');
	error_is(sub { App::FileSync::Server->new(%good, client => 'a/b') }, "Server: $client", 'a hostile client');
	error_is(sub { App::FileSync::Server->new(%good, connection => undef) }, 'Server: no connection', 'no connection');
	freed_ok(sub { App::FileSync::Server->new(%good, connection => Function::Connection->new()) }, 'a server');
};

subtest 'Server::validate_forced_command' => sub {
	# Strategy: an authorized_keys forced command may only repeat what the
	# key is pinned to; anything else, however it is spelt, is refused.
	my %pinned = (repo => 'docs', client => 'pc', role => 'client');
	my $v = sub { [ App::FileSync::Server::validate_forced_command($_[0], \%pinned) ] };
	is_deeply($v->(undef), [ 1, undef ], 'no command');
	is_deeply($v->(''), [ 1, undef ], 'an empty command');
	is_deeply($v->('filesync-server --repo docs --client=pc'), [ 1, undef ], 'pinned values');
	is_deeply($v->('/usr/bin/filesync-server --role client --proto ' . $App::FileSync::Server::PROTO), [ 1, undef ], 'a full path and the protocol');
	is_deeply($v->('--repo docs'), [ 1, undef ], 'flags alone');
	is_deeply($v->('bash -c x'), [ 0, "unexpected program 'bash' in the remote command" ], 'another program');
	is_deeply($v->('evilfilesync-server'), [ 0, "unexpected program 'evilfilesync-server' in the remote command" ], 'a program whose name only ends the same');
	is_deeply($v->('filesync-server; rm'), [ 0, "unexpected program 'filesync-server;' in the remote command" ], 'shell punctuation');
	is_deeply($v->('filesync-server --repo other'), [ 0, "the remote command asks for repo 'other' but this key is pinned to 'docs'" ], 'another repo');
	is_deeply($v->('filesync-server --root /'), [ 0, 'the remote command may not set --root' ], 'an unpinned flag');
	is_deeply($v->('filesync-server --repo'), [ 0, 'the remote command gives --repo without a value' ], 'a missing value');
	is_deeply($v->('filesync-server -r docs'), [ 0, "unexpected argument '-r' in the remote command" ], 'a short option');
	is_deeply($v->('filesync-server --proto 99'), [ 0, "the remote command asks for protocol '99'" ], 'another protocol');
	is_deeply([ App::FileSync::Server::validate_forced_command('--repo docs', {}) ], [ 0, "the remote command asks for repo 'docs' but this key is pinned to ''" ], 'a key pinned to nothing');
};

subtest 'Server::run: the hello and session refusals' => sub {
	# Strategy: run never dies; every refusal is one fatal reply naming the
	# problem without the server's file layout, and is journalled.
	my $session = sub {
		my ($admin, @requests) = @_;
		my $conn = Function::Connection->new(@requests);
		my $server = App::FileSync::Server->new(root => $admin->root(), %PIN, connection => $conn, logger => Function::Logger->new());
		return ($server->run(), $conn->last_reply(), $server);
	};
	my $admin = new_admin();
	my ($ok, $reply) = $session->($admin, hello(proto => 1));
	is($ok, 0, 'run returns 0 on a refusal');
	is_deeply($reply, { ok => 0, error => 'Unsupported protocol version', fatal => 1 }, 'an old protocol');
	(undef, $reply) = $session->($admin, hello(client => 'laptop'));
	is($reply->{error}, "Session is pinned to client 'pc' but the client asked for 'laptop'", 'a hello for another client');
	(undef, $reply) = $session->($admin);
	is($reply->{error}, 'connection closed', 'no hello at all');
	(undef, $reply) = $session->($admin, hello(), { cmd => 'format_disk' });
	is($reply->{error}, "Unknown command 'format_disk'", 'an unknown command');

	$admin->client_allow(repo => 'docs', client => 'other');
	(undef, $reply) = $session->($admin, hello());
	is($reply->{error}, "Client 'pc' is not allowed on repo 'docs'", 'a client not on the list');
	$admin->client_allow(repo => 'docs', client => 'pc', role => 'replica');
	(undef, $reply) = $session->($admin, hello());
	is($reply->{error}, "Client 'pc' is registered as 'replica', not 'client'", 'the wrong role');
	$admin->client_allow(repo => 'docs', client => 'pc');

	my $lock = App::FileSync::Store->new(root => $admin->root(), repo => 'docs')->acquire_lock();
	SKIP: {
		skip 'flock semantics differ on Windows', 2 if $^O eq 'MSWin32';
		(undef, $reply) = $session->($admin, hello());
		is_deeply($reply, { ok => 0, error => "Another sync session holds the lock for repo 'docs'", fatal => 1, code => 'locked' }, 'locked, with the code');
		my ($last) = grep { $_->{action} eq 'session' } reverse @{ $admin->journal_read(repo => 'docs') };
		is($last->{exit}, $App::FileSync::Constants::EXIT_LOCKED, 'journalled with the locked exit code');
	}
	close $lock;

	my ($done, $summary) = $session->($admin, hello(), { cmd => 'manifest', entries => [] }, { cmd => 'plan' }, { cmd => 'done' });
	is($done, 1, 'an empty session succeeds');
	is_deeply($summary, { ok => 1, summary => { pulled => 0, pushed => 0, deleted => 0, conflicts => 0 } }, 'with an empty summary');
};

subtest 'Server::_for_client and _journal_failed_session' => sub {
	my ($server) = new_server();
	my $root = $server->{root};
	my $master = $server->{store}->master_dir();
	is($server->_for_client("Cannot read $master/a/b.txt: denied"), 'Cannot read a/b.txt: denied', 'a master path becomes repo-relative');
	is($server->_for_client("Cannot open $root/.filesync/x"), 'Cannot open [server root]/.filesync/x', 'the root becomes a placeholder');
	is($server->_for_client("${root}data/x"), "${root}data/x", 'only a whole path component');
	$server->{root} = "$root/";
	is($server->_for_client("$master/a"), 'a', 'a root given with a trailing slash still matches');
	# The configured spelling as well as the canonical one, which differ on
	# Windows ("/srv" against "\\srv"); a doubled slash differs everywhere.
	# The last separator is doubled: POSIX keeps a leading "//" as it is.
	(my $doubled = $root) =~ s{/(?=[^/]*\z)}{//};
	$server->{root} = $doubled;
	is($server->_for_client("under $doubled (x)"), 'under [server root] (x)', 'the root as configured, with no part of it left over');
	is($server->_for_client("under $root (x)"), 'under [server root] (x)', 'and canonically');
	$server->{root} = "$doubled//";
	is($server->_for_client("under $doubled: x"), 'under [server root]: x', 'trailing separators are not part of it');

	$server->{root} = $root;
	is($server->_journal_failed_session('boom'), 1, 'a failed session is journalled');
	my ($last) = grep { $_->{action} eq 'session' } reverse @{ App::FileSync::Admin->new(root => $root, logger => Function::Logger->new())->journal_read(repo => 'docs') };
	is_deeply([ @{$last}{qw(result exit error client)} ], [ 'error', $App::FileSync::Constants::EXIT_FATAL, 'boom', 'pc' ], 'with the fatal exit code');
	$server->{session_journalled} = 1;
	is($server->_journal_failed_session('again'), 0, 'but only once');
	delete $server->{session_journalled};
	$server->{dry_run} = 1;
	is($server->_journal_failed_session('dry'), 0, 'never on a dry run');
	$server->{dry_run} = 0;
	mock 'App::FileSync::Store::journal' => sub { die "disk full at $root/x line 3.\n" };
	is($server->_journal_failed_session('masked?'), 0, 'a journal that cannot be written');
	restore_all();
	like($server->{logger}{lines}[-1][1], qr/\Acannot journal the failed session: disk full/, 'is logged, not raised over the original error');
	unlike($server->{logger}{lines}[-1][1], qr/\Q$root\E/, 'and the log has no server root');
	delete $server->{store};
	is($server->_journal_failed_session('no store'), 0, 'nothing without a store');
};

subtest 'Server::_validate_hello, _check_client_allowed, _uint and _reply' => sub {
	my ($server, $conn) = new_server();
	is($server->_validate_hello(hello(dry_run => 'yes', force => 0)), 1, 'a good hello');
	is_deeply([ @{$server}{qw(dry_run force)} ], [ 1, 0 ], 'records dry_run and force as booleans');
	error_is(sub { $server->_validate_hello({ cmd => 'hello' }) }, 'Unsupported protocol version', 'no protocol');
	error_is(sub { $server->_validate_hello({}) }, "Command '' is not allowed at this point in the session", 'no command');
	error_is(sub { $server->_validate_hello(hello(role => undef)) }, "Session is pinned to role 'client' but the client asked for ''", 'a missing role');
	error_is(sub { $server->_validate_hello(hello(repo => 'docs ')) }, "Session is pinned to repo 'docs' but the client asked for 'docs '", 'a near miss');
	is($server->_check_client_allowed(), 1, 'an empty client list allows everyone');

	is($server->_uint({ n => '12' }, 'n'), 12, '_uint');
	is($server->_uint({}, 'n', 5), 5, 'its default');
	for my $bad ('-1', '1.5', '0x10', '1e3', ' 1', "1\n", '') {
		error_is(sub { $server->_uint({ n => $bad, p => 'f' }, 'n') }, "Bad 'n' for 'f'", "_uint refuses '\Q$bad\E'");
	}
	error_is(sub { $server->_uint({}, 'n') }, "Bad 'n' for ''", 'a required field');
	is($server->_reply({ ok => 1, x => 2 }), 1, '_reply');
	is_deeply($conn->last_reply(), { ok => 1, x => 2 }, 'sends it');
};

subtest 'Server::_loop and _discard_payload' => sub {
	# Strategy: a refused request's payload is drained so the client's write
	# does not meet a closed pipe; a bad length is never trusted.
	my ($server, $conn) = new_server(requests => [ { cmd => 'chunk', p => 'nothing', len => 10, _payload => 'x' x 10 } ]);
	error_is(sub { $server->_loop() }, "Data for 'nothing' without a put", 'a chunk without a put');
	is($conn->{discarded}, 10, 'its payload was read and dropped');

	($server, $conn) = new_server();
	for my $len ('-5', 'abc', 0, $App::FileSync::Protocol::MAX_WIRE + 1) {
		$server->_discard_payload({ len => $len });
	}
	is($conn->{discarded} // 0, 0, 'a negative, junk, zero or huge length reads nothing');
	$conn->{failed} = 1;
	$server->_discard_payload({ len => 4 });
	is($conn->{discarded} // 0, 0, 'nor does a failed transport');
	$conn->{failed} = 0;
	$server->_discard_payload({ len => 4 });
	is($conn->{discarded}, 4, 'a sane length is drained');
};

subtest 'Server::_manifest' => sub {
	# Strategy: every entry is checked before the plan can see it.
	my ($server, $conn) = new_server();
	my $hash = Digest::SHA::sha256_hex('x');
	is($server->_manifest({ entries => [ { p => 'a', s => '1', h => $hash, m => '-5.5', mode => '420' }, { p => 'd', t => 'd', junk => 1 } ] }), 1, 'a good manifest');
	is_deeply($server->{client_manifest}, { a => { t => 'f', h => $hash, s => 1, m => -5.5, mode => 420 }, d => { t => 'd' } }, 'normalised, numbers as numbers, extras dropped');
	is_deeply($conn->last_reply(), { ok => 1 }, 'acknowledged');
	$server->_manifest({ entries => [ { p => 'b', s => 0, h => $hash } ] });
	is_deeply([ @{ $server->{client_manifest}{b} }{qw(m mode)} ], [ 0, oct(644) ], 'mtime and mode default');

	error_is(sub { $server->_manifest({ entries => {} }) }, 'Manifest is not a list', 'not a list');
	error_is(sub { $server->_manifest({ entries => ['a'] }) }, 'Manifest entry is not an object', 'an entry that is not an object');
	error_is(sub { $server->_manifest({ entries => [ { p => '../x', s => 0, h => $hash } ] }) }, 'Manifest path rejected: parent path component', 'a parent path');
	error_is(sub { $server->_manifest({ entries => [ { p => 'l', t => 'l' } ] }) }, "Bad manifest field 't' for l", 'a symlink type');
	my %bad = (h => 'ABC', s => '-1', m => '1e9', mode => 'rwx');
	for my $field (sort keys %bad) {
		my %entry = (p => 'f', s => 0, h => $hash, $field => $bad{$field});
		error_is(sub { $server->_manifest({ entries => [ \%entry ] }) }, "Bad manifest field '$field' for f", "a bad $field");
	}
	error_is(sub { $server->_manifest({ entries => [ { p => 'f', h => $hash, s => undef } ] }) }, "Bad manifest field 's' for f", 'a missing size');
};

subtest 'Server::_expect and _unique_loser_names' => sub {
	# Strategy: each kind of request serves only the planned actions %MAY
	# lists; a conflict is labelled by which side won.
	my ($server) = new_server(plan => [
		{ p => 'pull', a => 'pull' }, { p => 'push', a => 'push' }, { p => 'gone', a => 'delete_remote' },
		{ p => 'cr', a => 'conflict', winner => 'remote' }, { p => 'cc', a => 'conflict', winner => 'client' },
		{ p => 'odd', a => 'conflict' },
	]);
	my %allowed = (
		read   => [qw(pull cr)],
		write  => [qw(push cc)],
		delta  => [qw(push)],
		pull   => [qw(pull)],
		mkdir  => [qw(push)],
		delete => [qw(gone)],
		ack    => [qw(pull cr)],
	);
	my %what = (read => 'Read', write => 'Write', delta => 'Delta write', pull => 'Signature upload', mkdir => 'Directory creation', delete => 'Deletion', ack => 'Ack');
	for my $kind (sort keys %allowed) {
		my %yes = map { $_ => 1 } @{ $allowed{$kind} };
		for my $path (qw(pull push gone cr cc odd)) {
			if ($yes{$path}) {
				is($server->_expect($kind, $path)->{p}, $path, "$kind may serve $path");
			} else {
				error_is(sub { $server->_expect($kind, $path) }, "$what{$kind} of '$path' is not in the plan", "$kind may not serve $path");
			}
		}
	}
	error_is(sub { $server->_expect('read', 'other') }, "Read of unplanned path 'other'", 'an unplanned path');
	error_is(sub { $server->_expect('read', undef) }, "Read of unplanned path ''", 'no path');

	$server->{index} = { 'a (conflict).txt' => {} };
	my @actions = ({ a => 'conflict', loser_name => 'a (conflict).txt' }, { a => 'conflict', loser_name => 'a (conflict).txt' }, { a => 'push', loser_name => 'x' });
	$server->_unique_loser_names(\@actions);
	isnt($actions[0]{loser_name}, 'a (conflict).txt', 'a loser name taken in the master is changed');
	isnt($actions[0]{loser_name}, $actions[1]{loser_name}, 'two conflicts get different names');
	is($actions[2]{loser_name}, 'x', 'non-conflicts are left alone');
};

subtest 'Server::_get and _file_stat' => sub {
	my ($server, $conn) = new_server(plan => [ { p => 'f', a => 'pull' }, { p => 'd', a => 'pull' }, { p => 'gone', a => 'pull' } ]);
	master_file($server, 'f', 'abcdef');
	make_path(master_file($server, 'd'));
	$server->_get({ p => 'f', off => 2, max => 3 });
	is($conn->last_reply()->{_bytes}, 'cde', 'a range');
	is($conn->last_reply()->{eof}, 0, 'not the end');
	$server->_get({ p => 'f', off => 6 });
	is_deeply([ @{ $conn->last_reply() }{qw(_bytes eof s)} ], [ '', 1, 6 ], 'an offset at the end is an empty last chunk');
	error_is(sub { $server->_get({ p => 'f', off => 7 }) }, "Bad 'off' for 'f'", 'past the end');
	error_is(sub { $server->_get({ p => 'f', off => -1 }) }, "Bad 'off' for 'f'", 'a negative offset');
	error_is(sub { $server->_get({ p => 'f', max => '1.5' }) }, "Bad 'max' for 'f'", 'a fractional max');
	mock 'App::FileSync::Delta::read_exact' => sub { return 'x' x $_[1] };
	$server->_get({ p => 'f', max => 10**12 });
	restore_all();
	is(length $conn->last_reply()->{_bytes}, 6, 'a huge max is clamped, never trusted');
	error_is(sub { $server->_get({ p => 'd' }) }, "Cannot send 'd': not a regular file", 'a directory');
	error_is(sub { $server->_get({ p => 'gone' }) }, "Cannot stat gone: ${\ do { local $! = ENOENT; qq{$!} }}", 'a vanished file');
	is_deeply($server->_file_stat(master_file($server, 'f'), 'f')->{s}, 6, '_file_stat');
	SKIP: {
		skip 'no symlinks', 1 unless eval { symlink '/etc/passwd', master_file($server, 'evil') };
		# Scan never lists a symlink, but the master can change between the
		# plan and the read: a link put there must not be followed out of it.
		$server->{plan}{evil} = { p => 'evil', a => 'pull' };
		error_is(sub { $server->_get({ p => 'evil' }) }, "Cannot send 'evil': not a regular file", 'a symlink is never followed (old: sent its target)');
	}
};

subtest 'Server::_put, _chunk, _chunk_end and the upload helpers' => sub {
	# Strategy: a whole-file push is verified against its announced size
	# and hash before it replaces anything; every failure removes the temp.
	my ($server, $conn) = new_server(plan => [ { p => 'new.txt', a => 'push' }, { p => 'b', a => 'push' } ]);
	my $content = 'hello world';
	my %file = (p => 'new.txt', s => length $content, h => Digest::SHA::sha256_hex($content), m => 1000, mode => oct(600));
	$server->_put({ %file });
	is_deeply($conn->last_reply(), { ok => 1, off => 0 }, 'put opens the upload');
	my $temp = $server->{uploads}{'new.txt'}{temp};
	ok(-e $temp, 'with a temporary file');
	error_is(sub { $server->_put({ %file }) }, "Already receiving 'new.txt'", 'a second put of the same path');
	$conn->{queue} = [];
	$conn->{pending} = 'hello ';
	$server->_chunk({ p => 'new.txt', len => 6 });
	is_deeply($conn->last_reply(), { ok => 1, off => 6 }, 'a chunk');
	$conn->{pending} = 'world';
	$server->_chunk({ p => 'new.txt', len => 5 });
	$server->_chunk_end({ p => 'new.txt' });
	my $abs = master_file($server, 'new.txt');
	is(slurp($abs), $content, 'installed');
	is((stat $abs)[9], 1000, 'with its mtime');
	is($server->{index}{'new.txt'}{h}, $file{h}, 'indexed');
	ok($server->{applied}{'new.txt'}, 'and applied');
	ok(!-e $temp, 'the temp is gone');

	# A client that sends more than it announced cannot fill the disk.
	$server->_put({ p => 'b', s => 2, h => $file{h} });
	$temp = $server->{uploads}{b}{temp};
	$conn->{pending} = 'abc';
	error_is(sub { $server->_chunk({ p => 'b', len => 3 }) }, "Upload of 'b' is larger than announced", 'an overflow');
	ok(!-e $temp && !$server->{uploads}{b}, 'discards the upload');

	$server->_put({ p => 'b', s => 3, h => Digest::SHA::sha256_hex('xyz') });
	$temp = $server->{uploads}{b}{temp};
	$conn->{pending} = 'abc';
	$server->_chunk({ p => 'b', len => 3 });
	error_is(sub { $server->_chunk_end({ p => 'b' }) }, "Hash mismatch for 'b': expected ${\ Digest::SHA::sha256_hex('xyz') }, got ${\ Digest::SHA::sha256_hex('abc') }", 'a hash mismatch');
	ok(!-e $temp, 'removes the temp');
	ok(!-e master_file($server, 'b'), 'and installs nothing');

	$server->_put({ p => 'b', s => 5, h => Digest::SHA::sha256_hex('abc') });
	$conn->{pending} = 'abc';
	$server->_chunk({ p => 'b', len => 3 });
	error_is(sub { $server->_chunk_end({ p => 'b' }) }, "Size mismatch for 'b': expected 5, got 3", 'a short upload');

	error_is(sub { $server->_chunk({ p => 'b', len => $App::FileSync::Constants::MAX_CHUNK_BYTES + 1 }) }, "Data for 'b' without a put", 'a chunk with no put');
	$server->_put({ p => 'b', s => 1, h => $file{h} });
	error_is(sub { $server->_chunk({ p => 'b', len => $App::FileSync::Constants::MAX_CHUNK_BYTES + 1 }) }, "Chunk for 'b' is too large", 'an oversized chunk');
	error_is(sub { $server->_chunk({ p => 'b', len => 'lots' }) }, "Bad 'len' for 'b'", 'a junk length');
	error_is(sub { $server->_chunk_end({}) }, "Data for '' without a put", 'chunk_end with no path');
	$server->_discard_uploads();

	# The fields that reach chmod, utime and the index are checked before
	# anything is opened (old: only the manifest was checked), and a put
	# must announce its size and hash (old: without them the upload had no
	# size limit and nothing checked what arrived).
	my %good = (p => 'b', s => 1, h => $file{h});
	for my $bad ([ m => 'yesterday' ], [ mode => '-1' ], [ mode => '0x1ff' ], [ h => 'nothex' ], [ s => '1.5' ], [ s => undef ], [ h => undef ]) {
		my ($field, $value) = @{$bad};
		my $shown = $value // 'missing';
		error_is(sub { $server->_put({ %good, $field => $value }) }, "Bad '$field' for 'b'", "put with $field $shown");
		ok(!$server->{uploads}{b}, '... opens nothing');
	}

	$server->_put({ %good });
	my $upload = $server->{uploads}{b};
	# A write that fails mid-upload (here a handle that has gone away, as
	# a lost disk would leave it) is reported and the upload abandoned.
	my $temp_b = $upload->{temp};
	close $upload->{fh};
	{
		local $SIG{__WARN__} = sub {};
		error_is(sub { $server->_append_upload('b', $upload, 'x') }, "Cannot write $temp_b: ${\ do { local $! = Errno::EBADF(); qq{$!} }}", 'a failed write');
	}
	ok(!$server->{uploads}{b}, 'discards the upload');
	ok(!-e $temp_b, 'and its temp');
	error_is(sub { $server->_put({ p => 'other' }) }, "Write of unplanned path 'other'", 'an unplanned put');
};

subtest 'Server::_put of a conflict and _preserve_loser' => sub {
	# Strategy: the master's losing version is moved aside under the plan's
	# name, whatever the client says, and the name cannot escape.
	my ($server, $conn) = new_server(plan => [ { p => 'c.txt', a => 'conflict', winner => 'client', loser_name => 'c (conflict).txt' } ]);
	master_file($server, 'c.txt', 'master version');
	$server->{index}{'c.txt'} = { t => 'f', h => 'old' };
	error_is(sub { $server->_put({ p => 'c.txt', conflict_name => '../../etc/x' }) }, "Conflict copy of 'c.txt' must be named 'c (conflict).txt'", 'a client cannot choose the name');
	$server->_put({ p => 'c.txt', s => 6, h => Digest::SHA::sha256_hex('client') });
	is(slurp(master_file($server, 'c (conflict).txt')), 'master version', 'the loser is kept');
	is_deeply($server->{index}{'c (conflict).txt'}, { t => 'f', h => 'old' }, 'with its index entry');
	ok(!exists $server->{index}{'c.txt'}, 'moved, not copied');
	$server->_discard_uploads();

	error_is(sub { $server->_preserve_loser('a', '../x', {}) }, 'Unsafe conflict name: parent path component', 'an unsafe name');
	error_is(sub { $server->_preserve_loser('a', 'a', {}) }, "Conflict name for 'a' is the same as the path", 'the same name');
	is($server->_preserve_loser('missing', 'missing (c)', {}), 1, 'nothing to preserve');
	master_file($server, 'p', 'p');
	master_file($server, 'p (c)', 'in the way');
	error_is(sub { $server->_preserve_loser('p', 'p (c)', {}) }, 'Conflict copy already exists: p (c)', 'never over an existing file');
	is(slurp(master_file($server, 'p')), 'p', 'which leaves the original');
	is($server->_journal_conflict('x', 'client', 'y', undef, undef), 1, '_journal_conflict with no entries');
};

subtest 'Server::_signature, _delta_start, _delta_copy, _delta_literal, _delta_end and _open_delta' => sub {
	my ($server, $conn) = new_server(plan => [ { p => 'big', a => 'push' }, { p => 'small', a => 'push' } ]);
	my $old = noise($App::FileSync::Delta::MIN_SIZE * 2, 1);
	master_file($server, 'big', $old);
	master_file($server, 'small', 'x');
	$server->_signature({ p => 'small' });
	is_deeply($conn->last_reply(), { ok => 1, delta => 0 }, 'too small for a delta');
	$server->_signature({ p => 'big' });
	is($conn->last_reply()->{delta}, 1, 'a signature for a big file');
	ok(length $conn->last_reply()->{_bytes}, 'with its blocks');

	my $new = substr($old, 0, 100) . 'NEW';
	$server->_delta_start({ p => 'big', h => Digest::SHA::sha256_hex($new), s => length $new, m => 5 });
	error_is(sub { $server->_delta_copy({ p => 'big', off => length($old) - 1, len => 2 }) }, "Delta copy outside 'big'", 'a copy past the old end');
	($server, $conn) = new_server(plan => [ { p => 'big', a => 'push' } ]);
	master_file($server, 'big', $old);
	$server->_delta_start({ p => 'big', h => Digest::SHA::sha256_hex($new), s => length $new });
	error_is(sub { $server->_delta_copy({ p => 'big', off => 0, len => 0 }) }, "Delta copy outside 'big'", 'an empty copy');
	$server->_delta_copy({ p => 'big', off => 0, len => 100 });
	$conn->{pending} = 'NEW';
	$server->_delta_literal({ p => 'big' });
	is($conn->last_reply()->{off}, 103, 'copy and literal advance the offset');
	$server->_delta_end({ p => 'big' });
	is(slurp(master_file($server, 'big')), $new, 'the new version is installed');
	is_deeply($conn->last_reply(), { ok => 1, delta => 1 }, 'delta_end');

	error_is(sub { $server->_delta_literal({ p => 'big' }) }, "Delta data for 'big' without a delta", 'a literal after the end');
	# Plan big afresh: once applied, a path takes no second change.
	$server->{plan}{big} = { p => 'big', a => 'push' };
	delete $server->{applied}{big};
	$server->_put({ p => 'big', s => 0, h => Digest::SHA::sha256_hex('') });
	error_is(sub { $server->_open_delta({ p => 'big' }) }, "Delta data for 'big' without a delta", 'a delta record for a whole-file put');
	$server->_discard_uploads();
	error_is(sub { $server->_delta_start({ p => 'big', h => 'short', s => 1 }) }, "Bad 'h' for 'big'", 'a delta without a real hash');
	error_is(sub { $server->_delta_start({ p => 'big', h => Digest::SHA::sha256_hex('') }) }, "Bad 's' for 'big'", 'or without a size');
	error_is(sub { $server->_delta_start({ p => 'big', h => Digest::SHA::sha256_hex(''), s => 0, mode => 'x' }) }, "Bad 'mode' for 'big'", 'or with a junk mode');
	$server->_delta_start({ p => 'big', h => Digest::SHA::sha256_hex(''), s => 0 });
	error_is(sub { $server->_delta_copy({ p => 'big', off => 'x', len => 1 }) }, "Bad 'off' for 'big'", 'a junk copy offset');
	$server->_discard_uploads();
};

subtest 'Server::_pull_signature and _pull_op' => sub {
	# Strategy: the client's signature is bounded before it is decoded, and
	# the spooled delta is served record by record, then forgotten.
	my ($server, $conn) = new_server(plan => [ { p => 'big', a => 'pull' }, { p => 'tiny', a => 'pull' } ]);
	my $content = noise($App::FileSync::Delta::MIN_SIZE * 4, 2);
	my $abs = master_file($server, 'big', $content);
	master_file($server, 'tiny', 'x');
	my $client_copy = put_file(File::Spec->catfile(scratch(), 'old'), substr($content, 0, length($content) - 10) . 'tail');
	my $signature = App::FileSync::Delta::signature($client_copy);
	my %sig = (p => 'big', n => scalar @{ $signature->{blocks} }, b => $signature->{blocklen});
	$conn->{pending} = App::FileSync::Delta::encode_signature($signature);
	$server->_pull_signature({ %sig });
	is($conn->last_reply()->{delta}, 1, 'a delta is worth it');
	my ($built, @ops) = ('');
	while (1) {
		$server->_pull_op({ p => 'big' });
		my $reply = $conn->last_reply();
		last if $reply->{done};
		$built .= $reply->{op} eq 'copy' ? substr(slurp($client_copy), $reply->{off}, $reply->{len}) : $reply->{_bytes};
	}
	is($built, $content, 'the records rebuild the master file');
	error_is(sub { $server->_pull_op({ p => 'big' }) }, "Delta read for 'big' without a signature", 'and the spool is forgotten at the end');

	$conn->{pending} = '';
	$server->_pull_signature({ p => 'tiny', n => 0, b => 1024 });
	is_deeply($conn->last_reply(), { ok => 1, delta => 0 }, 'a small file: no delta');
	for my $bad ([ n => 16_385 ], [ b => 1023 ], [ b => $App::FileSync::Constants::MAX_DELTA_BLOCK + 1 ]) {
		error_is(sub { $server->_pull_signature({ %sig, @{$bad} }) }, "Bad signature for 'big'", "a signature with $bad->[0] = $bad->[1]");
	}
	error_is(sub { $server->_pull_signature({ %sig, n => '-1' }) }, "Bad 'n' for 'big'", 'a negative count');
	error_is(sub { $server->_pull_signature({ %sig, p => 'tiny2' }) }, "Signature upload of unplanned path 'tiny2'", 'an unplanned path');
	error_is(sub { $server->_pull_op({}) }, "Delta read for '' without a signature", 'a read with no signature');
};

subtest 'Server::_mkdir, _delete and _ack' => sub {
	my ($server, $conn) = new_server(plan => [
		{ p => 'dir', a => 'push' }, { p => 'old.txt', a => 'delete_remote' },
		{ p => 'pulled', a => 'pull' }, { p => 'local', a => 'delete_local' },
		{ p => 'cr', a => 'conflict', winner => 'remote', loser_name => 'cr (c)' },
	]);
	$server->_mkdir({ p => 'dir' });
	ok(-d master_file($server, 'dir'), 'mkdir');
	is_deeply($server->{base_after}{dir}, { t => 'd' }, 'recorded');
	master_file($server, 'old.txt', 'bye');
	$server->_delete({ p => 'old.txt' });
	ok(!-e master_file($server, 'old.txt'), 'delete moves it out of the master');
	like($conn->last_reply()->{trash}, qr/old\.txt\z/, 'and says where');
	# As if planned afresh, with the file already gone from the master.
	delete $server->{applied}{'old.txt'};
	$server->_delete({ p => 'old.txt' });
	is($conn->last_reply()->{trash}, undef, 'deleting what is already gone is not an error');

	my $hash = Digest::SHA::sha256_hex('p');
	$server->_ack({ p => 'pulled', h => $hash, s => 1, m => 7 });
	is_deeply($server->{base_after}{pulled}, { t => 'f', h => $hash, s => 1, m => 7, mode => oct(644) }, 'an ack records what the client holds');
	$server->{base_after}{local} = { t => 'f' };
	$server->_ack({ p => 'local', deleted => 1 });
	ok(!exists $server->{base_after}{local}, 'a delete_local ack removes the base entry');
	$server->_ack({ p => 'cr', t => 'd' });
	is_deeply($server->{base_after}{cr}, { t => 'd' }, 'a directory ack');
	ok((grep { $_->{action} eq 'conflict' && $_->{winner} eq 'remote' } @{ App::FileSync::Admin->new(root => $server->{root}, logger => Function::Logger->new())->journal_read(repo => 'docs') }), 'a conflict the master won is journalled');

	# The field checks below run on paths not yet acknowledged.
	$server->{applied} = {};
	error_is(sub { $server->_ack({ p => 'pulled', deleted => 1 }) }, "Ack for 'pulled' does not match its planned action", 'deleted for a pull');
	error_is(sub { $server->_ack({ p => 'local' }) }, "Ack for 'local' does not match its planned action", 'no deleted for a delete_local');
	error_is(sub { $server->_ack({ p => 'pulled', h => 'nothex' }) }, "Bad 'h' for 'pulled'", 'a bad hash');
	error_is(sub { $server->_ack({ p => 'pulled', h => $hash, s => '-1' }) }, "Bad 's' for 'pulled'", 'a bad size');
	error_is(sub { $server->_ack({ p => 'dir', h => $hash }) }, "Ack of 'dir' is not in the plan", 'an ack for a push: a client cannot write its own base');
	error_is(sub { $server->_ack({ p => 'master.json', h => $hash }) }, "Ack of unplanned path 'master.json'", 'or for an unplanned path');
	error_is(sub { $server->_mkdir({ p => 'old.txt' }) }, "Directory creation of 'old.txt' is not in the plan", 'mkdir of a planned delete');
	error_is(sub { $server->_delete({ p => 'pulled' }) }, "Deletion of 'pulled' is not in the plan", 'delete of a pull');
};

subtest 'Server::_plan and _finish' => sub {
	# Strategy: the plan is journalled and served; the delete guard refuses
	# a plan that empties the master; finish refuses a session that skipped
	# planned work, so a half-done sync never saves its base.
	my ($server, $conn) = new_server();
	master_file($server, 'm.txt', 'master');
	$server->_plan();
	is_deeply([ map { "$_->{a}:$_->{p}" } @{ $conn->last_reply()->{actions} } ], ['pull:m.txt'], 'a pull of the master file');
	error_is(sub { $server->_finish() }, 'Session ended before all actions completed: m.txt', 'finishing before it is done');
	ok(!$server->{finished}, 'is not finished');
	ok(!-e $server->{store}->base_path('pc'), 'and saves no base');
	$server->{applied}{'m.txt'} = 1;
	$server->_finish();
	is_deeply($conn->last_reply()->{summary}, { pulled => 1, pushed => 0, deleted => 0, conflicts => 0 }, 'then finishes');
	ok(-e $server->{store}->base_path('pc'), 'saving the base');

	# The delete guard: a client that lost every file must not empty the master.
	my $guard = App::FileSync::Config::load_repo($server->{root}, 'docs');
	$guard->{max_deletes} = 1;
	App::FileSync::Config::save_repo($server->{root}, 'docs', $guard);
	($server, $conn) = new_server();
	$server->{store} = App::FileSync::Store->new(root => $server->{root}, repo => 'docs');
	my $hash = Digest::SHA::sha256_hex('x');
	for my $n (1 .. 3) {
		master_file($server, "f$n", 'x');
		$server->{base}{"f$n"} = { t => 'f', h => $hash, s => 1, m => 0, mode => oct(644) };
	}
	$server->{index} = $server->{store}->walk_master()->{manifest};
	my $error = do { eval { $server->_plan() }; strip_location($@) };
	like($error, qr/\S/, 'a plan deleting more than max_deletes is refused');
	ok(-e master_file($server, 'f1'), 'and deletes nothing');
	$server->{force} = 1;
	lives_ok { $server->_plan() } 'unless forced';

	($server, $conn) = new_server();
	$server->{dry_run} = 1;
	$server->{plan} = { x => { p => 'x', a => 'pull' } };
	$server->_finish();
	ok($server->{finished}, 'a dry run finishes without applying anything');
	ok(!-e $server->{store}->base_path('pc'), 'and writes no base');
};

# ============================================================================
# App::FileSync::Client
# ============================================================================

# Purpose: a client for repo 'docs' in a fresh TestSync world (server root,
# client root with its marker, home), logging to a recorder instead of
# stderr.  The caller localises %ENV, which new_env changes.
sub new_client {
	my (%opts) = @_;
	my $env = TestSync->new_env();
	my $client = App::FileSync::Client->new(
		config   => App::FileSync::Config::load_client($env->{config_path}),
		name     => 'docs',
		opts     => \%opts,
		logger   => Function::Logger->new(),
		settings => {},
	);
	return ($client, $env);
}

subtest 'Client::new and the path accessors' => sub {
	local %ENV = %ENV;
	my ($client, $env) = new_client();
	isa_ok($client, 'App::FileSync::Client');
	is($client->cache_path(), File::Spec->catfile($env->{home}, 'cache', 'docs.json'), 'cache_path');
	is($client->log_path(), File::Spec->catfile($env->{home}, 'logs', 'docs.jsonl'), 'log_path');
	is($client->_trash_root(), File::Spec->catdir($env->{home}, 'trash', 'repos', 'docs'), '_trash_root');
	is($client->_legacy_trash_root(), File::Spec->catdir($env->{home}, 'trash'), '_legacy_trash_root');
	freed_ok(sub { App::FileSync::Client->new(config => {}, name => 'docs', logger => Function::Logger->new()) }, 'a client');

	error_is(sub { App::FileSync::Client->new(name => 'docs') }, 'Client: no config', 'no config');
	for my $bad ('../x', 'a/b', '') {
		my (undef, $reason) = App::FileSync::validate_repo_name($bad);
		error_is(sub { App::FileSync::Client->new(config => {}, name => $bad, logger => Function::Logger->new()) }, "Client: $reason", "name '\Q$bad\E' cannot reach outside the home");
	}
	my $nameless = App::FileSync::Client->new(config => { repos => {} }, name => 'gone', logger => Function::Logger->new());
	error_is(sub { $nameless->sync() }, "No repo 'gone' in ${\ App::FileSync::Config::client_config_path() }", 'a repo the config does not have');
};

subtest 'Client::sync end to end' => sub {
	# Strategy: one real session over the local transport moves a file each
	# way and records the run; a dry run changes nothing.
	local %ENV = %ENV;
	my ($client, $env) = new_client();
	$env->write_file(client => 'up.txt', 'from the client');
	$env->write_file(server => 'down.txt', 'from the server');

	my $preview = App::FileSync::Client->new(config => $client->{config}, name => 'docs', opts => { dry_run => 1 }, logger => Function::Logger->new(), settings => {})->sync();
	is($preview->{dry_run}, 1, 'a dry run');
	is_deeply([ sort map { "$_->{a}:$_->{p}" } @{ $preview->{actions} } ], [ 'pull:down.txt', 'push:up.txt' ], 'lists the plan');
	ok(!$env->exists_in(client => 'down.txt'), 'and pulls nothing');

	my $result = $client->sync();
	verbose(explain($result->{summary}));
	is($result->{exit}, 0, 'a clean sync');
	is_deeply([ @{ $result->{summary} }{qw(pulled pushed)} ], [ 1, 1 ], 'one each way');
	is($env->read_file(client => 'down.txt'), 'from the server', 'pulled');
	is($env->read_file(server => 'up.txt'), 'from the client', 'pushed');
	ok(exists $client->cache()->{entries}{'up.txt'}, 'the cache records the tree');
	is(scalar @{ $client->log()->{runs} }, 2, 'both runs are in the log');
	memory_cycle_ok($result, 'the result has no cycles');

	unlink File::Spec->catfile($env->{client}, '.filesync-root');
	error_is(sub { $client->sync() }, "Sync root $env->{client} has no .filesync-root marker (unmounted drive?); refusing to sync", 'an unmounted root is never synced');
	my $last = $client->log()->{runs}[-1];
	is($last->{exit}, $App::FileSync::Constants::EXIT_FATAL, 'and the failed attempt is recorded');
	unlike($last->{error}, qr/ line \d+/, 'without a Perl location');
};

subtest 'Client::sync refuses a symlinked directory in the client tree' => sub {
	# Strategy: Scan never lists what is under a symlink, so a path under one
	# can only come from another client.  Pulling it would write through
	# the link to wherever it points (old: it did).
	local %ENV = %ENV;
	my ($client, $env) = new_client();
	my $elsewhere = scratch();
	SKIP: {
		skip 'no symlinks', 3 unless eval { symlink $elsewhere, File::Spec->catfile($env->{client}, 'linked') };
		$env->write_file(server => 'linked/planted.txt', 'from another client');
		my $link = File::Spec->catfile($env->{client}, 'linked');
		my $error = do { eval { $client->sync() }; strip_location($@) };
		is($error, "Refusing to go through symlinked directory $link", 'the pull is refused');
		ok(!-e File::Spec->catfile($elsewhere, 'planted.txt'), 'nothing lands outside the root');
		error_is(sub { $client->_abs('linked/deeper/x') }, "Refusing to go through symlinked directory $link", '_abs at any depth');
	}
	is($client->_abs('new/dir/x'), File::Spec->catfile($env->{client}, qw(new dir x)), '_abs of directories not yet made');
	error_is(sub { $client->_abs('../x') }, "Unsafe path '../x': parent path component", '_abs of a parent path');
	error_is(sub { $client->_abs('/etc/passwd') }, "Unsafe path '/etc/passwd': absolute path", '_abs of an absolute path');
};

subtest 'Client::log, _read_jsonl and _has_warnings' => sub {
	local %ENV = %ENV;
	my ($client) = new_client();
	put_file($client->log_path(), join "\n",
		'{"ts":100,"exit":0}', 'garbage', '[1]', '{"ts":200,"exit":3,"summary":{"conflicts":1}}',
		'{"ts":300,"exit":0,"warnings":["w"]}', '{"ts":400,"exit":2,"summary":{"skipped":1}}', '');
	is_deeply([ map { $_->{ts} } @{ $client->log()->{runs} } ], [ 100, 200, 300, 400 ], 'junk lines are skipped');
	is_deeply([ map { $_->{ts} } @{ $client->log(limit => 2)->{runs} } ], [ 300, 400 ], 'the newest within the limit');
	is_deeply([ map { $_->{ts} } @{ $client->log(exits => 0)->{runs} } ], [ 100, 300 ], 'one exit code');
	is_deeply([ map { $_->{ts} } @{ $client->log(exits => [ 2, 3 ])->{runs} } ], [ 200, 400 ], 'several');
	is_deeply([ map { $_->{ts} } @{ $client->log(warnings => 1)->{runs} } ], [ 200, 300, 400 ], 'runs with warnings');
	is_deeply([ map { $_->{ts} } @{ $client->log(since => 150, until => 350)->{runs} } ], [ 200, 300 ], 'a time window');
	error_is(sub { $client->log(since => 'soon') }, "Bad --since 'soon' (use YYYY-MM-DD or an epoch)", 'a bad --since');
	error_is(sub { $client->log(limit => 'all') }, "Client::log: 'limit' must be a whole number, not 'all'", 'a bad limit');
	error_is(sub { $client->log(colour => 1) }, "Client::log: 'colour' is not a known argument", 'an unknown option');
	is_deeply(App::FileSync::Client::_read_jsonl(File::Spec->catfile(scratch(), 'none')), [], '_read_jsonl of a missing file');
	is(App::FileSync::Client::_has_warnings({ warnings => 'not a list' }), 0, '_has_warnings ignores a malformed list');
	is(App::FileSync::Client::_has_warnings({}), 0, 'and an empty entry');
};

subtest 'Client::verify, cache and _save_cache' => sub {
	local %ENV = %ENV;
	my ($client, $env) = new_client();
	$env->write_file(client => 'a.txt', 'a');
	$client->sync();
	ok($client->verify()->{ok}, 'verify after a sync');
	$env->write_file(client => 'a.txt', 'changed!');
	ok(!$client->verify(deep => 1)->{ok}, 'a change is found');
	put_file($client->cache_path(), '{"entries":');
	is_deeply($client->cache(), { entries => {} }, 'a corrupt cache is empty, so the next sync rescans');
	put_file($client->cache_path(), '{"entries":[]}');
	is_deeply($client->cache()->{entries}, {}, 'entries that are not a hash are empty');
	error_is(sub { $client->verify(fast => 1) }, "Client::verify: 'fast' is not a known argument", 'an unknown option');
	is($client->_save_cache({ x => { t => 'd' } }, {}, ['*.tmp']), 1, '_save_cache');
	is_deeply($client->cache()->{ignore}, ['*.tmp'], 'records the patterns verify needs offline');
};

subtest 'Client::restore' => sub {
	# Strategy: the newest trashed version comes back, never over a file
	# and never along a path that leaves the root.
	local %ENV = %ENV;
	my ($client, $env) = new_client();
	my $trash = $client->_trash_root();
	put_file(File::Spec->catfile($trash, qw(2026 01 01 d x.txt)), 'old');
	put_file(File::Spec->catfile($trash, qw(2026 02 01 d x.txt)), 'new');
	is(scalar @{ $client->restore(path => 'd/x.txt', list => 1)->{versions} }, 2, 'list');
	my $done = $client->restore(path => 'd/x.txt');
	is($env->read_file(client => 'd/x.txt'), 'new', 'the newest');
	my $target = File::Spec->catfile($env->{client}, 'd', 'x.txt');
	error_is(sub { $client->restore(path => 'd/x.txt') }, "Refusing to overwrite $target; move it aside or use --to DIR", 'never over a file');
	my $to = scratch();
	$client->restore(path => 'd/x.txt', to => $to);
	is(slurp(File::Spec->catfile($to, 'd', 'x.txt')), 'new', 'or into another directory');
	error_is(sub { $client->restore(path => 'none') }, "No trashed version of 'none' for repo 'docs' in $trash", 'nothing trashed');
	error_is(sub { $client->restore(path => '../../.ssh/id_rsa') }, "Unsafe path '../../.ssh/id_rsa': parent path component", 'a path out of the root');
	my (undef, $missing) = App::FileSync::validate_relpath(undef);
	error_is(sub { $client->restore() }, "Unsafe path '': $missing", 'no path');
};

subtest 'Client::snapshot_create, snapshot_list and snapshot_restore' => sub {
	local %ENV = %ENV;
	my ($client, $env) = new_client();
	error_is(sub { $client->snapshot_create() }, "Repo 'docs' is a client, not a replica; only a replica keeps snapshots", 'a client keeps no snapshots');
	$client->{config}{repos}{docs}{role} = 'replica';
	$env->write_file(client => 'r.txt', 'replica data');
	my $made = $client->snapshot_create(keep => 0);
	is($made->{created}, 1, 'a replica snapshots');
	is_deeply($made->{pruned}, [], 'keep 0 prunes nothing');
	is(scalar @{ $client->snapshot_list()->{snapshots} }, 1, 'snapshot_list');
	# Replace rather than edit in place, as a sync does: a hard-linked
	# snapshot shares the inode, so an in-place edit would change it too
	# (a documented limitation of hardlink mode).
	unlink File::Spec->catfile($env->{client}, 'r.txt');
	$env->write_file(client => 'r.txt', 'damaged');
	my $back = $client->snapshot_restore(date => $made->{date}, path => 'r.txt');
	is($env->read_file(client => 'r.txt'), 'replica data', 'snapshot_restore rolls a path back');
	is($back->{into_root}, 1, 'into the root');
	error_is(sub { $client->snapshot_create(keep => -1) }, "Client::snapshot_create: 'keep' must be at least 0, not -1", 'a negative keep');

	my $lock = $client->_lock();
	SKIP: {
		skip 'flock semantics differ on Windows', 2 if $^O eq 'MSWin32';
		is($client->snapshot_create()->{exit}, $App::FileSync::Constants::EXIT_LOCKED, 'a locked repo is exit 2, not an error');
		is($client->sync()->{locked}, 1, 'and so is a sync');
	}
	close $lock;
	is_deeply($client->_locked_result('why'), { repo => 'docs', ok => 0, exit => $App::FileSync::Constants::EXIT_LOCKED, locked => 1, error => 'why' }, '_locked_result');
	is($client->_locked_result()->{error}, "Another filesync run holds the lock for 'docs'", 'with its default reason');
};

subtest 'Client::_transport, _settings, _repo_config and _checked_root' => sub {
	local %ENV = %ENV;
	my ($client, $env) = new_client();
	error_is(sub { $client->_transport({ transport => 'local' }) }, 'Repo docs needs a server_root for the local transport', 'local without a root');
	error_is(sub { $client->_transport({ transport => 'carrier-pigeon' }) }, "Unknown transport 'carrier-pigeon' for repo docs", 'an unknown transport');
	error_is(sub { $client->_transport({}) }, 'Repo docs needs a server (user@host) for the ssh transport', 'ssh without a server');
	is_deeply($client->_settings(), {}, '_settings as given');
	my $fresh = App::FileSync::Client->new(config => {}, name => 'docs', logger => Function::Logger->new());
	mock 'App::FileSync::Settings::load' => sub { return undef };
	is_deeply($fresh->_settings(), {}, '_settings never returns undef');
	restore_all();

	error_is(sub { $client->_checked_root({}) }, "Sync root for 'docs' is not a directory: (unset)", 'no root');
	my $file = put_file(File::Spec->catfile(scratch(), 'f'), 'x');
	error_is(sub { $client->_checked_root({ root => $file }) }, "Sync root for 'docs' is not a directory: $file", 'a file as the root');
	is($client->_checked_root({ root => $env->{client} }), $env->{client}, 'a marked root');
	$client->{config}{repos}{docs} = 'junk';
	error_is(sub { $client->_repo_config() }, "No repo 'docs' in ${\ App::FileSync::Config::client_config_path() }", 'a repo entry that is not a hash');
};

subtest 'Client::_request, _delta_bytes, _receive and _finish_pull' => sub {
	# Strategy: everything the server sends is checked before it touches
	# the client's tree: refusals, copy ranges, hashes and sizes.
	local %ENV = %ENV;
	my ($client, $env) = new_client();
	my $conn = Function::Connection->new({ ok => 0, error => 'nope' }, { ok => 0 });
	my $first = do { eval { $client->_request($conn, { cmd => 'x' }, 'client.req.plan', {}) }; strip_location($@) };
	like($first, qr/nope/, 'a refusal carries the server\'s reason');
	my $second = do { eval { $client->_request($conn, { cmd => 'x' }, 'client.req.plan', {}) }; strip_location($@) };
	like($second, qr/unknown error/, 'and a refusal without one says so');

	my $old_file = put_file(File::Spec->catfile(scratch(), 'old'), 'abcdef');
	open my $old, '<:raw', $old_file or die $!;
	is($client->_delta_bytes($conn, { op => 'copy', off => 1, len => 3 }, $old, $old_file, 'p', 6), 'bcd', 'a copy');
	is($client->_delta_bytes($conn, { op => 'copy', off => 6, len => 0 }, $old, $old_file, 'p', 6), '', 'an empty copy at the end');
	for my $bad ([ 5, 2 ], [ -1, 1 ], [ '1.5', 1 ], [ 0, undef ], [ undef, 1 ]) {
		error_is(sub { $client->_delta_bytes($conn, { op => 'copy', off => $bad->[0], len => $bad->[1] }, $old, $old_file, 'p', 6) },
			'Bad copy instruction for p', 'a copy of ' . join(',', map { $_ // 'undef' } @{$bad}));
	}
	error_is(sub { $client->_delta_bytes($conn, { op => 'rm' }, $old, $old_file, 'p', 6) }, 'Unknown delta instruction for p', 'an unknown op');
	close $old;

	my $dir = scratch();
	my $abs = File::Spec->catfile($dir, 'f');
	my $receipt = $client->_receive($abs, sub { $_[0]->('he'); $_[0]->('llo'); return { s => 5 } });
	is_deeply([ @{$receipt}{qw(written hash)} ], [ 5, Digest::SHA::sha256_hex('hello') ], '_receive counts and hashes');
	ok(-e $receipt->{temp}, 'into a temp beside the target');
	unlink $receipt->{temp};
	my $temps = sub { [ grep { /\A\.filesync-tmp/ } @{ App::FileSync::IO::list_dir($dir) } ] };
	throws_ok { $client->_receive($abs, sub { $_[0]->('x'); die "connection lost\n" }) } qr/\Aconnection lost\n\z/, 'a failure mid-transfer is re-raised unchanged';
	is_deeply($temps->(), [], 'and its temp removed');

	my $action = { p => 'f', h => Digest::SHA::sha256_hex('expected') };
	$receipt = $client->_receive($abs, sub { $_[0]->('tampered'); return {} });
	error_is(sub { $client->_finish_pull($conn, $action, {}, $abs, $receipt) },
		"Hash mismatch while copying f: expected $action->{h}, got ${\ Digest::SHA::sha256_hex('tampered') }", 'a hash mismatch');
	ok(!-e $abs, 'installs nothing');
	is_deeply($temps->(), [], 'and removes the temp');
	$receipt = $client->_receive($abs, sub { $_[0]->('abc'); return { s => 4 } });
	error_is(sub { $client->_finish_pull($conn, { p => 'f' }, {}, $abs, $receipt) }, 'Size mismatch while copying f: expected 4, got 3', 'a size mismatch');
	ok(!-e $abs, 'installs nothing either');
};

subtest 'Client::_record_run, _trim_log and small helpers' => sub {
	local %ENV = %ENV;
	my ($client) = new_client();
	is($client->_record_run({ exit => '3', summary => 'junk', warnings => ["w at x.pm line 1.\n"], error => "e at y.pm line 2.\n", locked => 1 }), 1, '_record_run');
	my $run = $client->log()->{runs}[-1];
	is_deeply([ @{$run}{qw(exit locked error)} ], [ 3, 1, 'e' ], 'the exit as a number, the error without a location');
	is_deeply($run->{warnings}, ['w'], 'and the warnings too');
	is($run->{summary}{pulled}, 0, 'a malformed summary becomes zeros');
	mock 'App::FileSync::Client::append_line' => sub { die "disk full\n" };
	is($client->_record_run({}), 0, 'a log that cannot be written');
	restore_all();
	is($client->{logger}{lines}[-1][0], 'warn', 'is a warning, not a failed sync');

	my $log = $client->log_path();
	put_file($log, join('', map { "{\"ts\":$_}\n" } 1 .. $App::FileSync::Client::LOG_LIMIT + 5));
	is($client->_trim_log($log), 1, '_trim_log trims');
	my @left = split /\n/, slurp($log);
	is(scalar @left, $App::FileSync::Client::LOG_LIMIT, 'to the limit');
	is($left[0], '{"ts":6}', 'keeping the newest');
	is($client->_trim_log($log), 0, 'and leaves a short log alone');

	is_deeply(App::FileSync::Config::with_reserved_ignore(['*.tmp']), [ '*.tmp', '.filesync-root', '.filesync-tmp-*', '.filesync-snapshots' ],
		'with_reserved_ignore adds the marker, temporary files and snapshot directory');
	is_deeply(App::FileSync::Config::with_reserved_ignore([ '.filesync-snapshots', '.filesync-tmp-*', '.filesync-root' ]),
		[ '.filesync-snapshots', '.filesync-tmp-*', '.filesync-root' ], 'once');
	my $root = scratch();
	like(App::FileSync::Client::_case_insensitive($root), qr/\A[01]\z/, '_case_insensitive answers 1 or 0');
	is_deeply(App::FileSync::IO::list_dir($root), [], 'and leaves no probe behind');
	is(App::FileSync::Client::_case_insensitive(File::Spec->catdir($root, 'missing')), $^O eq 'MSWin32' ? 1 : 0, 'an unwritable root falls back to the OS');
	error_is(sub { $client->_apply(Function::Connection->new(), { a => 'explode', p => 'x' }, {}, {}) }, "Unknown action 'explode' for x", 'an unknown planned action');
};

# ============================================================================
# App::FileSync::CLI
# ============================================================================

# Purpose: run code with standard output captured, returning what it printed
# and what it returned.  The handlers print with plain print, which goes to
# the selected handle.
sub stdout_of {
	my ($code) = @_;
	my $out = '';
	open my $fh, '>', \$out or die $!;
	my $old = select $fh;
	my @result = eval { $code->() };
	my $error = $@;
	select $old;
	close $fh;
	die $error if $error;
	return ($out, $result[0]);
}

# Purpose: run a program entry point and return its exit code, its output
# and the error it reported, without the report reaching the real stderr.
sub run_cli {
	my ($entry, @args) = @_;
	my @reported;
	mock 'App::FileSync::CLI::_report_error' => sub { push @reported, $_[0]; return 1 };
	my ($out, $exit) = eval { stdout_of(sub { no strict 'refs'; &{"App::FileSync::CLI::$entry"}(@args) }) };
	my $error = $@;
	restore_all();
	die $error if $error;
	return { exit => $exit, out => $out, error => $reported[0] };
}

subtest 'CLI::run_client, _run, _dispatch and the argument helpers' => sub {
	# Strategy: every failure becomes exit 1 and one reported line with no
	# Perl location; stray arguments are refused, not ignored.
	local %ENV = %ENV;
	my $env = TestSync->new_env();
	my $help = run_cli('run_client');
	is($help->{exit}, 0, 'no command is help');
	like($help->{out}, qr/\S/, 'and prints it');
	my $version = run_cli('run_client', 'version');
	is($version->{out}, "filesync $App::FileSync::VERSION (protocol $App::FileSync::Constants::PROTOCOL_VERSION)\n", 'version');
	my $unknown = run_cli('run_client', 'frobnicate');
	is_deeply([ @{$unknown}{qw(exit error)} ], [ 1, "Unknown command 'frobnicate' (try: filesync help)" ], 'an unknown command');
	is(run_cli('run_client', 'DESTROY')->{exit}, 1, 'a method name is not a command');
	my $stray = run_cli('run_client', 'sync', 'docs');
	is($stray->{error}, 'sync: unexpected arguments: docs', 'a repo given without --repo is refused (old: every repo was synced)');
	is(run_cli('run_client', 'status', 'docs')->{error}, 'status: unexpected arguments: docs', 'status too');
	{
		local $SIG{__WARN__} = sub {};
		like(run_cli('run_client', 'log', '--bogus')->{error}, qr/\AUsage: filesync log /, 'an unknown option prints the usage');
	}

	is(App::FileSync::CLI::_run(sub { 7 }), 7, '_run passes the exit code through');
	mock 'App::FileSync::CLI::_report_error' => sub { $main::reported = $_[0]; 1 };
	is(App::FileSync::CLI::_run(sub { die "boom at lib/x.pm line 9.\n" }), 1, 'a death is exit 1');
	restore_all();
	is($main::reported, 'boom', 'reported without its location');

	error_is(sub { App::FileSync::CLI::_no_more([ 'a', 'b' ], 'cmd') }, 'cmd: unexpected arguments: a b', '_no_more');
	is(App::FileSync::CLI::_no_more([], 'cmd'), 1, 'nothing left');
	error_is(sub { App::FileSync::CLI::_require('', 'cmd', '--x') }, 'cmd: --x is required', '_require of an empty value');
	is(App::FileSync::CLI::_require('0', 'cmd', '--x'), '0', '"0" is a value');
	my $config = { repos => { a => {}, b => {} } };
	is_deeply(App::FileSync::CLI::_repos($config, [], 1), [qw(a b)], '_repos: all, sorted');
	error_is(sub { App::FileSync::CLI::_repos($config, ['c'], 1) }, "No repo 'c' in the configuration", 'an unknown repo');
	error_is(sub { App::FileSync::CLI::_repos({ repos => {} }, [], 1) }, 'No repos configured; run filesync init first', 'none configured');
	is_deeply(App::FileSync::CLI::_repos({ repos => {} }, [], 0), [], 'which may be fine');
	is(App::FileSync::CLI::_one_repo({ repos => { a => {} } }, undef, 'x'), 'a', '_one_repo: the only one');
	error_is(sub { App::FileSync::CLI::_one_repo($config, undef, 'restore') }, 'restore: --repo is required when several repos are configured', 'several');
	error_is(sub { App::FileSync::CLI::_one_repo({ repos => {} }, 'a', 'x') }, 'No repos configured; run filesync init first', 'none');
};

subtest 'CLI::_client_init and _check_id' => sub {
	# Strategy: everything that will reach the server is checked at init,
	# before any file is written.
	local %ENV = %ENV;
	my $env = TestSync->new_env();
	my $root = File::Spec->catdir(scratch(), 'tree');
	my $config = File::Spec->catfile(scratch(), 'c.json');
	my %base = ('--repo' => 'notes', '--root' => $root, '--config' => $config);
	my @local = ('--server-root', File::Spec->catdir(scratch(), 'srv'));
	my ($out, $exit) = stdout_of(sub { App::FileSync::CLI::_client_init(%base, @local, '--id', 'laptop') });
	is($exit, 0, 'init');
	like($out, qr/\AInitialised repo 'notes'\n  client id: laptop\n/, 'reports what it did');
	ok(-e File::Spec->catfile($root, '.filesync-root'), 'writes the root marker');
	my $saved = App::FileSync::Config::load_client($config);
	is_deeply([ @{ $saved->{repos}{notes} }{qw(transport role remote_repo)} ], [qw(local client notes)], 'and the repo');

	my $init = sub { my @args = @_; return sub { stdout_of(sub { App::FileSync::CLI::_client_init(%base, @args) }) } };
	my (undef, $repo_reason) = App::FileSync::validate_repo_name('../x');
	error_is($init->(@local, '--remote-repo', '../x'), "init: $repo_reason", 'a hostile remote repo');
	my (undef, $id_reason) = App::FileSync::validate_client_id('a b');
	error_is($init->(@local, '--id', 'a b'), "init: $id_reason", 'a hostile client id');
	error_is($init->(@local, '--role', 'boss'), "init: bad role 'boss'", 'a bad role');
	error_is($init->(@local, '--snapshot-mode', 'symlink'), "init: bad snapshot mode 'symlink' (want hardlink or copy)", 'a bad snapshot mode');
	error_is($init->('--transport', 'ftp'), "init: unknown transport 'ftp'", 'an unknown transport');
	error_is($init->('--transport', 'local'), 'init: the local transport needs --server-root', 'local without a root');
	error_is($init->(), 'init: the ssh transport needs --server', 'ssh without a server');
	error_is($init->('--server', '-oProxyCommand=x'), "init: bad server '-oProxyCommand=x' (want user\@host or host)", 'a server that is an ssh option');
	my $missing = File::Spec->catfile(scratch(), 'none');
	error_is($init->('--server', 'h', '--known-hosts', $missing), "init: --known-hosts does not exist: $missing", 'a missing known-hosts file');
	error_is($init->(@local, '--accept-host-key'), 'init: --accept-host-key only applies to the ssh transport', '--accept-host-key with local');
	error_is($init->(@local, 'extra'), 'init: unexpected arguments: extra', 'a stray argument (old: ignored)');
	error_is(sub { stdout_of(sub { App::FileSync::CLI::_client_init('--root', $root) }) }, 'init: --repo is required', 'no repo');
	my ($help) = stdout_of(sub { App::FileSync::CLI::_client_init('--help') });
	like($help, qr/\S/, 'init --help');

	is(App::FileSync::CLI::_check_id(\&App::FileSync::validate_client_id, 'ok-id'), 1, '_check_id');
	mock 'Sys::Hostname::hostname' => sub { 'My_Laptop.example.com' };
	is(App::FileSync::CLI::_default_client_id(), 'my_laptop', '_default_client_id: the short host name, lower-cased');
	mock 'Sys::Hostname::hostname' => sub { '---' };
	is(App::FileSync::CLI::_default_client_id(), 'client', 'nothing usable: "client"');
	mock 'Sys::Hostname::hostname' => sub { 'a' x 100 };
	is(length App::FileSync::CLI::_default_client_id(), $App::FileSync::Constants::MAX_ID_LENGTH, 'at most the id length');
	mock 'Sys::Hostname::hostname' => sub { "evil host\n../x" };
	my $id = App::FileSync::CLI::_default_client_id();
	restore_all();
	ok((App::FileSync::validate_client_id($id))[0], "a hostile host name still gives a valid id ($id)");
};

subtest 'CLI::_client_sync, _idle, _print_sync and _print_warnings' => sub {
	local %ENV = %ENV;
	my $env = TestSync->new_env();
	$env->write_file(client => 'a.txt', 'a');
	my $sync = run_cli('run_client', 'sync');
	is($sync->{exit}, 0, 'a sync');
	like($sync->{out}, qr/\bdocs\b.*\b1\b/s, 'prints a summary');
	my $quiet = run_cli('run_client', 'sync', '--quiet');
	is($quiet->{out}, '', 'an idle quiet sync prints nothing');
	my $json = run_cli('run_client', 'sync', '--json');
	my $decoded = App::FileSync::json_decode($json->{out});
	is_deeply([ sort keys %{$decoded} ], [qw(errors results)], '--json');
	is(run_cli('run_client', 'sync', '--repo', 'nope')->{error}, "No repo 'nope' in the configuration", 'an unknown repo');

	ok(App::FileSync::CLI::_idle({ summary => {} }), '_idle: nothing happened');
	ok(!App::FileSync::CLI::_idle({ summary => { bytes_received => 1 } }), 'bytes moved');
	ok(!App::FileSync::CLI::_idle({ actions => [ {} ] }), 'a dry run with planned actions');
	my ($out) = stdout_of(sub { App::FileSync::CLI::_print_warnings([ 'one', 'two' ]) });
	is($out, "  warning: one\n  warning: two\n", '_print_warnings');
	($out) = stdout_of(sub { App::FileSync::CLI::_print_sync('docs', { actions => [ { a => 'delete_local', p => 'x' } ], summary => {}, warnings => ['w'] }, { 'dry-run' => 1, quiet => 1 }) });
	like($out, qr/delete local x/, 'a dry run lists what it would do');
	unlike($out, qr/warning/, 'quiet hides warnings');
	unlike($out, qr/sent /, 'and a dry run has no transfer line');

	# One repo failing must not stop the others, and the worst exit wins.
	my $config = App::FileSync::Config::load_client($env->{config_path});
	$config->{repos}{broken} = { %{ $config->{repos}{docs} }, root => File::Spec->catdir(scratch(), 'missing') };
	App::FileSync::Config::save_client($config, $env->{config_path});
	my $mixed;
	{
		local $SIG{__WARN__} = sub {};
		open my $saved, '>&', \*STDERR or die $!;
		open STDERR, '>', File::Spec->devnull() or die $!;
		$mixed = run_cli('run_client', 'sync');
		open STDERR, '>&', $saved or die $!;
	}
	is($mixed->{exit}, $App::FileSync::Constants::EXIT_FATAL, 'a failing repo makes the run fail');
	like($mixed->{out}, qr/\bdocs\b/, 'but the other repo still synced');
};

subtest 'CLI::_client_status, _client_log, _print_runs, _check_exits and _check_window' => sub {
	local %ENV = %ENV;
	my $env = TestSync->new_env();
	like(run_cli('run_client', 'status')->{out}, qr/never/, 'status before any run');
	run_cli('run_client', 'sync');
	my $status = App::FileSync::json_decode(run_cli('run_client', 'status', '--json')->{out});
	is($status->{repos}[0]{repo}, 'docs', 'status --json');
	like(run_cli('run_client', 'log')->{out}, qr/\bdocs\b/, 'log');
	is(run_cli('run_client', 'log', '-n', '0')->{error}, 'log: -n must be positive', '-n 0');
	is(run_cli('run_client', 'log', '--exit', '256')->{error}, "log: --exit must be between 0 and $App::FileSync::Constants::EXIT_MAX", 'an exit code out of range');
	is(run_cli('run_client', 'log', '--since', 'never')->{error}, "Bad --since 'never' (use YYYY-MM-DD or an epoch)", 'a bad window is refused before anything runs');
	is(run_cli('run_client', 'log', 'extra')->{error}, 'log: unexpected arguments: extra', 'a stray argument');

	my ($out) = stdout_of(sub { App::FileSync::CLI::_print_runs('docs', []) });
	like($out, qr/docs/, '_print_runs with nothing');
	($out) = stdout_of(sub { App::FileSync::CLI::_print_runs('docs', [ { ts => 0, exit => 1, error => "two\nlines" } ]) });
	like($out, qr/two lines/, 'an error is flattened to one line');
	unlike($out, qr/\n.*\n/, 'so a log line stays a line');
	error_is(sub { App::FileSync::CLI::_check_exits([-1]) }, "log: --exit must be between 0 and $App::FileSync::Constants::EXIT_MAX", '_check_exits');
	is(App::FileSync::CLI::_check_exits([ 0, $App::FileSync::Constants::EXIT_MAX ]), 1, 'the bounds are allowed');
	is(App::FileSync::CLI::_check_window(undef, undef), 1, '_check_window with nothing');
	error_is(sub { App::FileSync::CLI::_check_window(undef, '2026-13-01') }, "Bad --until '2026-13-01' (use YYYY-MM-DD or an epoch)", 'an impossible date');
};

subtest 'CLI::_client_settings, _client_verify, _client_restore, snapshots and their printers' => sub {
	local %ENV = %ENV;
	my $env = TestSync->new_env();
	my $settings = run_cli('run_client', 'settings');
	is($settings->{exit}, 0, 'settings');
	like($settings->{out}, qr/log_level/, 'lists the settings');
	is(ref App::FileSync::json_decode(run_cli('run_client', 'settings', '--json')->{out})->{settings}, 'ARRAY', 'settings --json');
	is(App::FileSync::CLI::_display_setting({ key => 'ssh_identity', value => '' }), App::FileSync::I18N::message('cli.settings.ssh_default'), 'a blank ssh setting is named');
	is(App::FileSync::CLI::_display_setting({ key => 'other', value => undef }), '', 'a blank other setting is empty');
	is(App::FileSync::CLI::_describe_source({ source => 'yaml', label => 'f' }), App::FileSync::I18N::message('cli.source.file', { source => 'yaml', label => 'f' }), 'any file-like source is a file');
	like(App::FileSync::CLI::_describe_repo_source({ source => 'repo', label => 'L', repo_only => 1 }), qr/\S/, '_describe_repo_source');

	run_cli('run_client', 'sync');
	is(run_cli('run_client', 'verify')->{exit}, 0, 'verify clean');
	$env->write_file(client => 'new.txt', 'n');
	is(run_cli('run_client', 'verify')->{exit}, $App::FileSync::Constants::EXIT_DRIFT, 'verify drift is exit 4');

	is(run_cli('run_client', 'restore')->{error}, 'restore: PATH is required', 'restore without a path');
	is(run_cli('run_client', 'restore', '../x')->{error}, "Unsafe path '../x': parent path component", 'restore of a hostile path');
	like(run_cli('run_client', 'restore', 'none', '--list')->{out}, qr/none/, 'restore --list with nothing');
	my ($out) = stdout_of(sub { App::FileSync::CLI::_print_versions([ { path => '/t/x' } ], 'cli.restore.no_versions', {}) });
	like($out, qr{- .*/t/x}, '_print_versions of a vanished version shows dashes');

	is(run_cli('run_client', 'snapshot', 'explode')->{error}, "Unknown snapshot command 'explode' (try: filesync help)", 'an unknown snapshot verb');
	is(run_cli('run_client', 'snapshot', '--keep', '-1')->{error}, 'snapshot: --keep must not be negative', '--keep -1 (0 keeps all)');
	is(run_cli('run_client', 'snapshot')->{error}, "Repo 'docs' is a client, not a replica; only a replica keeps snapshots", 'a client has no snapshots');
	is(run_cli('run_client', 'snapshot', 'restore')->{error}, 'snapshot restore: DATE is required', 'snapshot restore without a date');
	is(run_cli('run_client', 'snapshot', 'list', 'x')->{error}, 'snapshot list: unexpected arguments: x', 'a stray argument');
};

subtest 'CLI formatting helpers' => sub {
	# Strategy: sizes are scaled for people and exact for accounting;
	# junk never reaches the format.
	is(App::FileSync::CLI::_format_bytes(0), '0 B', '_format_bytes: zero');
	is(App::FileSync::CLI::_format_bytes(undef), '0 B', 'undef');
	is(App::FileSync::CLI::_format_bytes(1023), '1023 B', 'just under a kB');
	is(App::FileSync::CLI::_format_bytes(1024), '1.0 kB', 'a kB');
	is(App::FileSync::CLI::_format_bytes(1024 ** 3 * 5), '5.0 GB', 'GB');
	is(App::FileSync::CLI::_bytes_exact(1234567), '1,234,567 B', '_bytes_exact groups digits');
	is(App::FileSync::CLI::_bytes_exact(999), '999 B', 'small');
	is(App::FileSync::CLI::_bytes_exact('12abc'), '0 B', 'junk is zero');
	is(App::FileSync::CLI::_bytes_exact(-5), '0 B', 'so is a negative');
	is(App::FileSync::CLI::_transfer_report({ bytes_sent => 1000, bytes_received => 2000, delta_pulled => 1 }),
		'sent 1,000 B, received 2,000 B, 1 file by delta (1 pulled)', '_transfer_report');
	is(App::FileSync::CLI::_transfer_report({}), 'sent 0 B, received 0 B, 0 files by delta', 'with nothing');
	is(App::FileSync::CLI::_event_detail({ path => 'p', winner => 'client', loser_name => 'l', exit => 0, dry_run => 1, error => "a\n b" }),
		'p winner=client loser=l exit=0 dry-run a b', '_event_detail');
	is(App::FileSync::CLI::_event_detail({}), '', 'an empty event');
	my ($out) = stdout_of(sub { App::FileSync::CLI::_say('cli.warning', { warning => 'w' }) });
	is($out, "  warning: w\n", '_say');
	preserves_globals(sub { App::FileSync::CLI::_bytes_exact(1234) }, '_bytes_exact');
};

subtest 'CLI::run_admin and the admin commands' => sub {
	local %ENV = %ENV;
	my $root = scratch();
	my $admin = sub { run_cli('run_admin', '--root', $root, @_) };
	like($admin->()->{out}, qr/\S/, 'no command is help');
	is($admin->('frob')->{error}, "Unknown command 'frob' (try: filesync-admin help)", 'an unknown command');
	is($admin->('repo', 'destroy')->{error}, "Unknown repo command 'destroy'", 'an unknown verb');
	is(run_cli('run_admin', '--root')->{error}, 'filesync-admin: --root needs a value', '--root without a value');
	like($admin->('repo', 'create', 'docs', '--max-delete-percent', '150')->{error}, qr/\A--max-delete-percent must be no more than 100, not 150\z/, 'a bad limit names the option');
	is($admin->('repo', 'create', 'docs')->{exit}, 0, 'repo create');
	is($admin->('repo', 'list')->{out}, "docs\n", 'repo list');
	is($admin->('repo', 'list', 'x')->{error}, 'repo list: unexpected arguments: x', 'repo list refuses a stray argument (old: ignored)');
	like($admin->('repo', 'show', 'docs')->{out}, qr/docs/, 'repo show');
	is($admin->('repo', 'show', 'docs', 'more')->{error}, 'repo show: unexpected arguments: more', 'repo show with two names (old: the second was ignored)');
	is($admin->('client', 'allow', 'pc', '--repo', 'docs')->{exit}, 0, 'client allow');
	is($admin->('client', 'allow', 'pc', 'laptop', '--repo', 'docs')->{error}, 'client allow: unexpected arguments: laptop', 'client allow with two ids (old: the second was ignored)');
	like($admin->('client', 'list', '--repo', 'docs')->{out}, qr/pc/, 'client list');
	is($admin->('client', 'list', '--repo', 'docs', 'x')->{error}, 'client list: unexpected arguments: x', 'client list refuses a stray argument');
	is($admin->('client', 'forget', 'pc', 'laptop', '--repo', 'docs')->{error}, 'client forget: unexpected arguments: laptop', 'client forget with two ids (old: only the first was forgotten)');
	is($admin->('client', 'forget', 'pc', '--repo', 'docs')->{exit}, 0, 'client forget');
	is($admin->('client', 'forget', '--repo', 'docs')->{error}, 'client forget: ID is required', 'client forget without an id');
	is($admin->('log')->{error}, 'log: NAME is required', 'log without a repo');
	is($admin->('log', '')->{error}, 'log: NAME must not be empty', 'log with an empty name');
	is($admin->('log', 'docs')->{exit}, 0, 'log');
	is($admin->('reindex', 'docs', '--dry-run')->{exit}, 0, 'reindex --dry-run');
	is($admin->('verify', 'docs', '--sample', '0')->{error}, 'verify: --sample must be positive', 'verify --sample 0');
	is($admin->('verify', 'docs')->{exit}, 0, 'verify');
	is($admin->('restore', 'docs')->{error}, 'restore: NAME and PATH is required', 'restore without a path');
	is($admin->('restore', 'docs', '../etc/passwd')->{error}, "Unsafe path '../etc/passwd': parent path component", 'restore of a hostile path');
	local $ENV{FILESYNC_ROOT} = $root;
	is(run_cli('run_admin', 'repo', 'list')->{out}, "docs\n", 'FILESYNC_ROOT is the default root');
};

subtest 'CLI::run_server and _server_main' => sub {
	# Strategy: the pinned session comes from the command line and must
	# agree with SSH_ORIGINAL_COMMAND; nothing runs on a terminal.
	local %ENV = %ENV;
	delete $ENV{SSH_ORIGINAL_COMMAND};
	my $server = sub { run_cli('run_server', @_) };
	my @pinned = ('--root', scratch(), '--repo', 'docs', '--client', 'pc', '--role', 'client');
	is($server->('--repo', 'docs')->{error}, 'filesync-server: --client is required', 'a missing pin');
	is($server->(@pinned[0 .. 5], '--role', 'god')->{error}, "filesync-server: bad role 'god'", 'a bad role');
	is($server->(@pinned, '--proto', '99')->{error}, "filesync-server: unsupported protocol '99'", 'another protocol');
	is($server->(@pinned, 'extra')->{error}, 'filesync-server: unexpected arguments: extra', 'a stray argument');
	local $ENV{SSH_ORIGINAL_COMMAND} = 'filesync-server --repo other';
	is($server->(@pinned)->{error}, "filesync-server: the remote command asks for repo 'other' but this key is pinned to 'docs'", 'an ssh command that disagrees with the pin');
	local $ENV{SSH_ORIGINAL_COMMAND} = 'rm -rf /';
	is($server->(@pinned)->{error}, "filesync-server: unexpected program 'rm' in the remote command", 'or runs something else');
	delete $ENV{SSH_ORIGINAL_COMMAND};
	SKIP: {
		skip 'standard input is not a terminal here', 1 unless -t STDIN;
		delete local $ENV{FILESYNC_ALLOW_TTY};
		like($server->(@pinned)->{error}, qr/\Afilesync-server speaks the sync protocol on stdin/, 'a terminal is refused');
	}
};

# ============================================================================
# Follow-up: unreadable paths, line length, wide characters, set-id bits
# ============================================================================

subtest 'Client::_refuse_unreadable_deletes' => sub {
	# Strategy: only a delete_remote at or below an unreadable path is
	# refused; '.' (an unlistable root) covers everything; the message
	# counts the paths and names the first.
	local %ENV = %ENV;
	my ($client) = new_client();
	my @plan = ({ a => 'delete_remote', p => 'dark/a' }, { a => 'delete_remote', p => 'dark/b' }, { a => 'delete_remote', p => 'darker/c' },
		{ a => 'pull', p => 'dark/d' }, { a => 'delete_remote', p => 'lit' });
	my $refuse = sub { $client->_refuse_unreadable_deletes(\@plan, @_) };
	is($refuse->({}, {}), 1, 'nothing unreadable');
	is($refuse->(undef, undef), 1, 'no scan details at all');
	is($refuse->({ elsewhere => 1 }, { elsewhere => 'r' }), 1, 'an unreadable path no deletion touches');
	error_is(sub { $refuse->({ dark => 1 }, { dark => 'cannot read directory: denied' }) },
		"Refusing to delete 2 paths, such as 'dark/a', from the server: 'dark' could not be read here (cannot read directory: denied), so they only look deleted; fix its permissions and sync again",
		'a directory: its deletions, and not darker/ (a prefix of the name, not a parent)');
	error_is(sub { $refuse->({ lit => 1 }, { lit => 'cannot read: denied' }) },
		"Refusing to delete 'lit' from the server: 'lit' could not be read here (cannot read: denied), so it only looks deleted; fix its permissions and sync again",
		'an unreadable file itself');
	error_is(sub { $refuse->({ '.' => 1 }, {}) },
		"Refusing to delete 4 paths, such as 'dark/a', from the server: '.' could not be read here (), so they only look deleted; fix its permissions and sync again",
		'an unlistable root covers every deletion, even without a reason');
	is($client->_refuse_unreadable_deletes([ { a => 'pull', p => 'x' } ], { x => 1 }, {}), 1, 'a pull under it is not a deletion');
};

subtest 'Scan::scan reports unreadable paths' => sub {
	my $root = scratch();
	put_file(File::Spec->catfile($root, 'a'), 'a');
	is_deeply(App::FileSync::Scan::scan(root => $root)->{unreadable}, {}, 'none in a readable tree');
	SKIP: {
		skip 'no symlinks', 1 unless eval { symlink 'a', File::Spec->catfile($root, 'l') };
		is_deeply(App::FileSync::Scan::scan(root => $root)->{unreadable}, {}, 'a symlink is skipped, not unreadable');
	}
	is_deeply(App::FileSync::Scan::scan(root => File::Spec->catdir($root, 'none'))->{unreadable}, { '.' => 1 }, 'an unlistable root is "."');
	mock 'Digest::SHA::addfile' => sub { die "denied\n" };
	my $result = App::FileSync::Scan::scan(root => $root);
	restore_all();
	is_deeply($result->{unreadable}, { a => 1 }, 'a file that cannot be hashed');
};

subtest 'Protocol::read_line: length limit and long lines' => sub {
	# Strategy: a line just under the limit is read whole across many reads;
	# one over it is refused instead of buffered without end.
	my $long = 'y' x 300_000;
	my $p = protocol_reading("$long\nnext\n");
	is($p->read_line(), $long, 'a line spread over many reads');
	is($p->read_line(), 'next', 'and the one after it');
	local $App::FileSync::Protocol::MAX_LINE = 100_000;
	error_is(sub { protocol_reading("$long\n")->read_line() }, 'Protocol: a message from the peer is longer than 100000 bytes', 'over the limit');
	is(protocol_reading('z' x 99_000 . "\n")->read_line(), 'z' x 99_000, 'under it');
};

subtest 'App::FileSync::json_encode and wide characters' => sub {
	my $wide = App::FileSync::json_encode({ k => "\x{1f600}", b => "\xff" });
	unlike($wide, qr/[^\x00-\x7f]/, 'a character beyond the BMP is escaped too');
	my $back = App::FileSync::json_decode($wide);
	is($back->{b}, "\xff", 'byte 255 comes back as one byte');
	is($back->{k}, Encode::encode('UTF-8', "\x{1f600}"), 'the wide one as its UTF-8 bytes, as json_decode documents');
	is(App::FileSync::json_encode("\xe9"), qq("\xe9"), 'a lone byte string is not escaped');
	preserves_globals(sub { App::FileSync::json_encode({ w => "\x{100}" }) }, 'json_encode');
};

subtest 'Constants::MODE_MASK leaves out the set-id bits' => sub {
	is($App::FileSync::Constants::MODE_MASK & oct(6000), 0, 'no setuid or setgid');
	is($App::FileSync::Constants::MODE_MASK & oct(1777), oct(1777), 'permissions and the sticky bit are kept');
};

# ============================================================================
# Functions that had no subtest of their own
# ============================================================================
#
# Each subtest below takes one function that was only reached through its
# callers and attacks it directly: malformed arguments, collaborators that
# fail part-way, a server that lies or hangs up, a full disk.  Most of the
# checks are of the refusals, because a helper that only works on good input
# is the one that corrupts a tree on bad input.

Readonly my %GAP => (
	bad_ids       => [ undef, '', '.', '..', '../x', 'a/b', "a\nb", '-x', 'a' x 65, "a\x00b" ],
	small_chunk   => 2,
	entries       => 5,
	many_entries  => 10_000,
	big_file      => 70_000,
	local_days    => 7,
	date          => '2026-11-28',
	snapshot_path => '/snapshots/2026-11-28',
	locked_text   => 'another run holds the lock',
);

# Purpose: what a call printed on standard error (the logger's fallback
# writes there directly, bypassing select).
sub stderr_of {
	my ($code) = @_;
	my $path = File::Spec->catfile(scratch(), 'stderr');
	open my $saved, '>&', \*STDERR or die "dup: $!";
	# Reopening a standard handle keeps its old PerlIO layers (Perl dup2s the
	# new file onto descriptor 2), so a ":raw" in the open is lost and Windows
	# still writes CRLF.  binmode afterwards is what takes the :crlf off.
	open STDERR, '>', $path or die "stderr: $!";
	binmode STDERR;
	my @result = eval { $code->() };
	my $error = $@;
	open STDERR, '>&', $saved or die "restore: $!";
	die $error if $error;
	return (slurp($path), $result[0]);
}

# Purpose: a transport double: real pipes, so a Protocol can be built on it,
# with an error text of the test's choosing and a count of closes.
{
	package Function::Transport;
	sub new {
		my ($class, %args) = @_;
		pipe(my $reader, my $writer) or die "pipe: $!";
		return bless { reader => $reader, writer => $writer, closed => 0, text => $args{text} }, $class;
	}
	sub reader { return $_[0]{reader} }
	sub writer { return $_[0]{writer} }
	sub close { $_[0]{closed}++; return 1 }
	sub error_text { return $_[0]{text} }
}

# --- Admin ------------------------------------------------------------------

subtest 'Admin::_valid_repo and _valid_client' => sub {
	# Strategy: both stand between a command-line argument and a path on
	# the server, so every shape of hostile id must be refused with the
	# reason, and a good one must come back unchanged.
	my $admin = new_admin();
	is($admin->_valid_repo('docs'), 'docs', 'a good repo name is returned');
	is($admin->_valid_client('pc-1.home'), 'pc-1.home', 'a good client id is returned');
	for my $bad (@{ $GAP{bad_ids} }) {
		my $shown = defined $bad ? $bad =~ s/([^\x20-\x7e])/sprintf('\\x%02x', ord $1)/ger : 'undef';
		my (undef, $repo_reason) = App::FileSync::validate_repo_name($bad);
		my (undef, $client_reason) = App::FileSync::validate_client_id($bad);
		error_is(sub { $admin->_valid_repo($bad) }, "Invalid repo name: $repo_reason", "repo name $shown");
		error_is(sub { $admin->_valid_client($bad) }, "Invalid client id: $client_reason", "client id $shown");
	}
	preserves_globals(sub { $admin->_valid_repo('docs'); $admin->_valid_client('pc') }, '_valid_repo and _valid_client');
};

subtest 'Admin::_store' => sub {
	# Strategy: the store is where every admin action touches disk, so a
	# bad name must be refused before a path is built from it, and a
	# missing repo must be reported rather than created.
	my $admin = new_admin();
	my $store = $admin->_store('docs');
	isa_ok($store, 'App::FileSync::Store');
	is($store->master_dir, File::Spec->catdir($admin->root, 'master', 'docs'), 'for this root and repo');
	freed_ok(sub { $admin->_store('docs') }, 'the store');
	is($admin->_store('ghost', { name => 'given' })->config->{name}, 'given', 'a config passed in is used, not read');
	error_is(sub { $admin->_store('../etc') }, "Invalid repo name: bad repo name '../etc'", 'a hostile name is refused first');
	error_is(sub { $admin->_store('ghost') }, "No such repo 'ghost' under ${\ $admin->root } (run filesync-admin repo create)", 'a missing repo');
	my $foreign = App::FileSync::Admin->new(root => $admin->root, logger => Function::Logger->new, language => 'en');
	is($foreign->_store('docs')->{language}, 'en', 'the admin\'s language reaches the store');
};

# --- Store ------------------------------------------------------------------

subtest 'Store::_load_entries' => sub {
	# Strategy: the index and bases are read on every session, so whatever
	# a crash or a hand edit leaves in them must either load or be refused
	# by name; it must never be half-read as entries.
	my $store = App::FileSync::Store->new(root => new_admin()->root, repo => 'docs');
	my $path = File::Spec->catfile(scratch(), 'entries.json');
	is_deeply($store->_load_entries($path), {}, 'no file: empty');
	for my $odd ('[1,2]', '"text"', '{"version":1}', '{"entries":[1]}', '{"entries":"x"}', 'null') {
		put_file($path, $odd);
		is_deeply($store->_load_entries($path), {}, "not entries: $odd");
	}
	for my $broken ('{broken', '', "{\"entries\":{}}\x00garbage") {
		put_file($path, $broken);
		my $shown = $broken =~ s/\x00/\\0/gr;
		like(do { eval { $store->_load_entries($path) }; strip_location($@) }, qr/\ACannot parse \Q$path\E: \S/, "refused by name: '$shown'");
	}
	SKIP: {
		skip 'root ignores permissions', 1 if $> == 0 || $^O eq $CONFIG{win32};
		put_file($path, '{"entries":{}}');
		chmod 0, $path;
		like(do { eval { $store->_load_entries($path) }; strip_location($@) }, qr/\ACannot read \Q$path\E: \S/, 'an unreadable file');
		chmod oct(600), $path;
	}
	local $@ = $CONFIG{sentinel};
	put_file($path, '{"entries":{"a":{"t":"f"}}}');
	is_deeply($store->_load_entries($path), { a => { t => 'f' } }, 'a good file');
	is($@, $CONFIG{sentinel}, '... and the caller\'s $@ survives the parse');
};

subtest 'Store::_save_entries' => sub {
	# Strategy: a save must be all or nothing, so a failing write leaves
	# the old file, and whatever is saved loads back the same.
	my $store = App::FileSync::Store->new(root => new_admin()->root, repo => 'docs');
	my $path = File::Spec->catfile(scratch(), 'entries.json');
	is($store->_save_entries($path, undef), 1, 'undef entries are saved as none');
	is(slurp($path), qq({"entries":{},"version":1}\n), 'as { version, entries }, one line');
	my %many = map { ("dir/f$_" => { t => 'f', h => 'x' x 64, s => $_ }) } 1 .. $GAP{many_entries};
	$store->_save_entries($path, \%many);
	is(scalar keys %{ $store->_load_entries($path) }, $GAP{many_entries}, 'a large index round-trips');
	my $before = slurp($path);
	{
		my $guard = mock_scoped 'App::FileSync::Store::write_atomic' => sub { die "disk full\n" };
		throws_ok { $store->_save_entries($path, { a => {} }) } qr/\Adisk full\n\z/, 'a failed write is raised unchanged';
	}
	is(slurp($path), $before, '... and the old file is untouched');
	my $nasty = { "a\nb" => { t => 'f' }, "\x{263a}" => { t => 'f' }, '%s%n' => { t => 'f' } };
	$store->_save_entries($path, $nasty);
	is(scalar keys %{ $store->_load_entries($path) }, 3, 'names with newlines, wide characters and format codes survive');
};

# --- Server -----------------------------------------------------------------

subtest 'Server::_open_upload' => sub {
	# Strategy: an upload header comes straight from the client, and its
	# fields end up in chmod, utime and a size check, so each malformed
	# field must be refused by name before a temporary is made.
	my ($server) = new_server();
	my %good = (p => 'up.txt', s => 3, h => Digest::SHA::sha256_hex('abc'), m => 1_700_000_000, mode => oct(644));
	my $upload = $server->_open_upload('up.txt', \%good);
	ok(-e $upload->{temp}, 'a temporary beside the target');
	is(File::Basename::dirname($upload->{temp}), $server->{store}->master_dir, '... in the master');
	is_deeply([ @{$upload}{qw(got size hash)} ], [ 0, 3, $good{h} ], 'nothing received yet, and what was announced');
	error_is(sub { $server->_open_upload('up.txt', \%good) }, "Already receiving 'up.txt'", 'a second upload of the same path');
	$server->_discard_upload('up.txt');

	for my $case ([ s => undef ], [ s => -1 ], [ s => '1e3' ], [ s => '3 ' ], [ s => "3\n" ],
		[ h => undef ], [ h => 'abc' ], [ h => uc $good{h} ], [ h => "$good{h}\n" ],
		[ m => 'noon' ], [ m => '1e9' ], [ mode => '-1' ], [ mode => '0x1ff' ], [ mode => 'rwx' ]) {
		my ($field, $value) = @{$case};
		my %message = (%good, $field => $value);
		delete $message{$field} unless defined $value;
		my $shown = $value // 'missing';
		$shown =~ s/\n/\\n/g;
		error_is(sub { $server->_open_upload('up.txt', \%message) }, "Bad '$field' for 'up.txt'", "$field $shown");
	}
	is_deeply([ grep { /\A\.filesync-tmp-/ } @{ App::FileSync::IO::list_dir($server->{store}->master_dir) } ], [],
		'no refused header left a temporary behind');
	error_is(sub { $server->_open_upload('../escape', \%good) }, "Unsafe path '../escape': parent path component", 'an unsafe path');
};

subtest 'Server::_commit_upload' => sub {
	# Strategy: commit is the last chance to catch a lying client, so the
	# hash, the size and the final write are each made to fail, and each
	# failure must leave the master as it was, without a temporary.
	my ($server) = new_server();
	my $master = $server->{store}->master_dir;
	my $temps = sub { [ grep { /\A\.filesync-tmp-/ } @{ App::FileSync::IO::list_dir($master) } ] };
	my $open = sub {
		my ($path, $bytes, %override) = @_;
		my $upload = $server->_open_upload($path, { s => length $bytes, h => Digest::SHA::sha256_hex($bytes), %override });
		delete $server->{uploads}{$path};
		print { $upload->{fh} } $bytes;
		$upload->{sha}->add($bytes);
		$upload->{got} = length $bytes;
		return $upload;
	};

	master_file($server, 'keep.txt', 'old');
	my $lie = $open->('keep.txt', 'new', h => Digest::SHA::sha256_hex('other'));
	error_is(sub { $server->_commit_upload('keep.txt', $lie) },
		"Hash mismatch for 'keep.txt': expected ${\ Digest::SHA::sha256_hex('other') }, got ${\ Digest::SHA::sha256_hex('new') }", 'a hash mismatch');
	is(slurp(master_file($server, 'keep.txt')), 'old', '... leaves the master copy');
	my $short = $open->('keep.txt', 'new', s => 4);
	error_is(sub { $server->_commit_upload('keep.txt', $short) }, "Size mismatch for 'keep.txt': expected 4, got 3", 'a size mismatch');
	is_deeply($temps->(), [], 'neither left a temporary');

	SKIP: {
		my $full = full_disk_handle() or skip 'no /dev/full here', 2;
		my $upload = $open->('full.txt', 'bytes');
		close $upload->{fh};
		$upload->{fh} = $full;
		print {$full} 'bytes';
		local $SIG{__WARN__} = sub { };
		like(do { eval { $server->_commit_upload('full.txt', $upload) }; strip_location($@) },
			qr/\ACannot write \Q$upload->{temp}\E: \S/, 'a write that fails at close: io.write');
		ok(!-e master_file($server, 'full.txt'), '... and nothing is installed');
	}

	# A directory holding untracked files is moved to the trash, not
	# merged into or silently deleted.
	master_file($server, 'was_dir/ignored.tmp', 'x');
	my $entry = $server->_commit_upload('was_dir', $open->('was_dir', 'now a file'));
	is(slurp(master_file($server, 'was_dir')), 'now a file', 'a non-empty directory is replaced by the file');
	my ($event) = grep { ($_->{reason} // '') eq 'replaced by a file' } map { App::FileSync::json_decode($_) } split /\n/, slurp($server->{store}->journal_path);
	ok($event && -e File::Spec->catfile($event->{trash}, 'ignored.tmp'), '... after moving it, contents and all, to the trash');
	is_deeply([ @{$entry}{qw(t s h)} ], [ 'f', 10, Digest::SHA::sha256_hex('now a file') ], 'the index entry');
	is($server->{applied}{was_dir}, 1, 'and the action is marked applied');
};

subtest 'Server::_discard_upload' => sub {
	# Strategy: discard runs on every failure path, so it must be safe to
	# call for an unknown path, twice, or with handles already closed.
	my ($server) = new_server();
	is($server->_discard_upload('never'), 1, 'an unknown path is a no-op');
	my $upload = $server->_open_upload('d.txt', { s => 1, h => Digest::SHA::sha256_hex('d') });
	close $upload->{fh};
	is($server->_discard_upload('d.txt'), 1, 'a handle already closed is fine');
	ok(!-e $upload->{temp}, 'the temporary is removed');
	ok(!exists $server->{uploads}{'d.txt'}, 'and the upload forgotten');
	is($server->_discard_upload('d.txt'), 1, 'discarding again is a no-op');
	my $again = $server->_open_upload('e.txt', { s => 1, h => Digest::SHA::sha256_hex('e') });
	unlink $again->{temp};
	is($server->_discard_upload('e.txt'), 1, 'a temporary already gone is fine');
	preserves_globals(sub { $server->_discard_upload('never') }, '_discard_upload');
};

subtest 'Server::_journal' => sub {
	# Strategy: every journal line must say which client did it, and a
	# journal that cannot be written must stop the session, not be skipped.
	my ($server) = new_server();
	my @events;
	{
		my $guard = mock_scoped 'App::FileSync::Store::journal' => sub { push @events, $_[1]; return 1 };
		is($server->_journal({ action => 'push', path => 'a' }), 1, 'returns 1');
	}
	is_deeply(\@events, [ { client => 'pc', action => 'push', path => 'a' } ], 'the session\'s client is added');
	my $guard = mock_scoped 'App::FileSync::Store::journal' => sub { die "journal full\n" };
	throws_ok { $server->_journal({ action => 'push' }) } qr/\Ajournal full\n\z/, 'a failed append is raised';
};

# --- Client -----------------------------------------------------------------

subtest 'Client::_home_file' => sub {
	# Strategy: every client-side file lives under the home, so the path
	# must follow FILESYNC_HOME, and no home at all must be an error rather
	# than a file in the current directory.
	local %ENV = %ENV;
	my ($client, $env) = new_client();
	is($client->_home_file('cache', 'docs.json'), File::Spec->catfile($env->{home}, 'cache', 'docs.json'), 'under FILESYNC_HOME');
	delete @ENV{qw(FILESYNC_HOME HOME USERPROFILE)};
	error_is(sub { $client->_home_file('x') }, 'Cannot determine your home directory; set FILESYNC_HOME', 'no home');
};

subtest 'Client::_delete_local' => sub {
	# Strategy: a local deletion is a move to the trash, so nothing may be
	# lost, and a path from the server must not reach outside the root.
	local %ENV = %ENV;
	my ($client, $env) = new_client();
	is($client->_delete_local('absent.txt'), 1, 'a path already gone needs nothing');
	is_deeply(App::FileSync::IO::list_dir(File::Spec->catdir($env->{home}, 'trash')) // [], [], '... and nothing reaches the trash');
	$env->write_file('client', 'sub/doomed.txt', "keep me\n");
	$client->_delete_local('sub/doomed.txt');
	ok(!$env->exists_in('client', 'sub/doomed.txt'), 'a file is taken out of the tree');
	is(scalar @{ App::FileSync::Trash::versions(root => $client->_trash_root, rel => 'sub/doomed.txt') }, 1, '... into the trash');
	error_is(sub { $client->_delete_local('../outside') }, "Unsafe path '../outside': parent path component", 'a path out of the root');
	error_is(sub { $client->_delete_local('/etc/passwd') }, "Unsafe path '/etc/passwd': absolute path", 'an absolute path');
	SKIP: {
		skip 'no symlinks on Windows', 3 if $^O eq $CONFIG{win32};
		my $outside = scratch();
		put_file(File::Spec->catfile($outside, 'victim.txt'), 'not yours');
		symlink $outside, $env->client_path('link');
		error_is(sub { $client->_delete_local('link/victim.txt') }, "Refusing to go through symlinked directory ${\ $env->client_path('link') }",
			'a path through a symlinked directory');
		ok(-e File::Spec->catfile($outside, 'victim.txt'), '... leaves what the link points at');
		symlink File::Spec->catfile($outside, 'nothing'), $env->client_path('dangling');
		$client->_delete_local('dangling');
		ok(!-l $env->client_path('dangling'), 'a dangling symlink is still moved away');
	}
};

subtest 'Client::_prune_local_trash' => sub {
	# Strategy: both trashes are pruned, each with its own retention, and
	# a failing prune is not hidden.
	local %ENV = %ENV;
	my ($client) = new_client();
	my @calls;
	{
		my $guard = mock_scoped 'App::FileSync::Trash::prune' => sub { my %args = @_; push @calls, [ @args{qw(root days)} ]; return [] };
		$client->_prune_local_trash({ local_trash_days => $GAP{local_days} });
		$client->_prune_local_trash({});
		$client->_prune_local_trash({ local_trash_days => 0 });
	}
	is_deeply(\@calls, [
		[ $client->_trash_root, $GAP{local_days} ], [ $client->_legacy_trash_root, $App::FileSync::Constants::TRASH_DAYS ],
		[ $client->_trash_root, $App::FileSync::Constants::TRASH_DAYS ], [ $client->_legacy_trash_root, $App::FileSync::Constants::TRASH_DAYS ],
		[ $client->_trash_root, 0 ], [ $client->_legacy_trash_root, $App::FileSync::Constants::TRASH_DAYS ],
	], "the repo's retention (0 included, which keeps all), the default when unset, and the legacy trash at the default");
	my $guard = mock_scoped 'App::FileSync::Trash::prune' => sub { die "cannot prune\n" };
	throws_ok { $client->_prune_local_trash({}) } qr/\Acannot prune\n\z/, 'a failing prune is raised';
};

subtest 'Client::_send_manifest' => sub {
	# Strategy: the manifest is split into parts, so the split is checked at
	# its boundaries, and a refusal of any part must stop the sync.
	local %ENV = %ENV;
	local $App::FileSync::Client::MANIFEST_CHUNK = $GAP{small_chunk};
	my ($client) = new_client();
	my $sent = sub {
		my ($count) = @_;
		my $conn = Function::Connection->new(map { { ok => 1 } } 1 .. $count + 1);	# one more than needed: an empty tree still sends a part
		$client->_send_manifest($conn, { map { ("f$_" => { t => 'f' }) } 1 .. $count });
		return [ map { [ @{$_}{qw(part of)}, scalar @{ $_->{entries} } ] } @{ $conn->{sent} } ];
	};
	is_deeply($sent->(0), [ [ 0, 1, 0 ] ], 'an empty tree still sends one (empty) part');
	is_deeply($sent->($GAP{small_chunk}), [ [ 0, 1, 2 ] ], 'exactly one chunk: one part');
	is_deeply($sent->($GAP{small_chunk} + 1), [ [ 0, 2, 2 ], [ 1, 2, 1 ] ], 'one more: two parts');
	is_deeply($sent->($GAP{entries}), [ [ 0, 3, 2 ], [ 1, 3, 2 ], [ 2, 3, 1 ] ], 'several parts, the last short');

	my $conn = Function::Connection->new({ ok => 1 }, { ok => 0, error => 'too big' });
	error_is(sub { $client->_send_manifest($conn, { map { ("f$_" => {}) } 1 .. $GAP{entries} }) },
		'Server rejected the manifest: too big', 'a refused second part');
	is(scalar @{ $conn->{sent} }, 2, '... and no part after it is sent');
	my $silent = Function::Connection->new({ ok => 1 });
	throws_ok { $client->_send_manifest($silent, { map { ("f$_" => {}) } 1 .. $GAP{entries} }) } qr/\Aconnection closed\n\z/,
		'a server that hangs up mid-manifest';
	my $entries = Function::Connection->new({ ok => 1 });
	$client->_send_manifest($entries, { 'b' => { t => 'f' }, 'a' => { t => 'd' } });
	is_deeply([ map { $_->{p} } @{ $entries->{sent}[0]{entries} } ], [ 'a', 'b' ], 'entries go in path order, each with its path');
};

subtest 'Client::_pull' => sub {
	# Strategy: a pull replaces a local file with what the server sends, so
	# every way the server can misbehave - refusing, hanging up, sending
	# other bytes - must leave the old local copy in place.
	local %ENV = %ENV;
	my ($client, $env) = new_client(no_delta => 1);
	my $hash = Digest::SHA::sha256_hex('hello');

	my $conn = Function::Connection->new({ ok => 1, eof => 1, s => 5, m => 1_700_000_000, _payload => 'hello' }, { ok => 1 });
	my %after;
	is($client->_pull($conn, { p => 'new.txt', h => $hash }, \%after), 1, 'a whole-file pull');
	is($env->read_file('client', 'new.txt'), 'hello', '... installs the file');
	is_deeply([ @{ $after{'new.txt'} }{qw(t h s)} ], [ 'f', $hash, 5 ], '... records it');
	is_deeply([ map { $_->{cmd} } @{ $conn->{sent} } ], [ 'get', 'ack' ], '... and acknowledges it');

	$conn = Function::Connection->new({ ok => 1, eof => 0, s => 5, _payload => 'hel' }, { ok => 1, eof => 1, s => 5, _payload => 'lo' }, { ok => 1 });
	$client->_pull($conn, { p => 'chunked.txt', h => $hash }, {});
	is_deeply([ map { $_->{off} } grep { $_->{cmd} eq 'get' } @{ $conn->{sent} } ], [ 0, 3 ], 'chunks are asked for at the offset reached');

	$env->write_file('client', 'old.txt', 'original');
	my @hostile = (
		[ 'a refusal',  [ { ok => 0, error => 'gone' } ],                    "Cannot read old.txt from the server: gone" ],
		[ 'other bytes', [ { ok => 1, eof => 1, s => 5, _payload => 'HELLO' }, { ok => 1 } ],
			"Hash mismatch while copying old.txt: expected $hash, got ${\ Digest::SHA::sha256_hex('HELLO') }" ],
	);
	for my $case (@hostile) {
		my ($name, $replies, $text) = @{$case};
		error_is(sub { $client->_pull(Function::Connection->new(@{$replies}), { p => 'old.txt', h => $hash }, {}) }, $text, $name);
	}
	is($env->read_file('client', 'old.txt'), 'original', 'a refusal or a corrupt transfer leaves the old copy');
	# The ack reports what the client now holds, so it follows the install:
	# a refused ack fails the sync with the new copy already in place.
	error_is(sub { $client->_pull(Function::Connection->new({ ok => 1, eof => 1, s => 5, _payload => 'hello' }, { ok => 0, error => 'no' }),
		{ p => 'old.txt', h => $hash }, {}) }, 'Server did not accept old.txt: no', 'a refused ack');
	throws_ok { $client->_pull(Function::Connection->new({ ok => 1, eof => 0, s => 5, _payload => 'he' }), { p => 'cut.txt', h => $hash }, {}) }
		qr/\Aconnection closed\n\z/, 'a server that hangs up mid-file';
	ok(!$env->exists_in('client', 'cut.txt'), '... installs nothing');
	is_deeply([ grep { /\A\.filesync-tmp/ } @{ App::FileSync::IO::list_dir($env->{client}) } ], [], 'and no temporary is left');

	$conn = Function::Connection->new({ ok => 1 });
	$client->_pull($conn, { p => 'newdir', t => 'd' }, \%after);
	ok(-d $env->client_path('newdir'), 'a directory is created');
	is_deeply($conn->{sent}[0], { cmd => 'ack', p => 'newdir', t => 'd' }, '... and acknowledged as one');
	error_is(sub { $client->_pull(Function::Connection->new({ ok => 0, error => 'no' }), { p => 'dir2', t => 'd' }, {}) },
		'Server did not accept directory dir2: no', 'a refused directory ack');
	error_is(sub { $client->_pull(Function::Connection->new, { p => '../x' }, {}) }, "Unsafe path '../x': parent path component",
		'an unsafe path from the server, before anything is asked for');
};

subtest 'Client::_pull_delta' => sub {
	# Strategy: a delta pull is only worth trying for a large regular file;
	# for anything else it must decline without saying a word to the server,
	# or the lock-step protocol would fall out of step.
	local %ENV = %ENV;
	my ($client, $env) = new_client();
	my ($quiet) = new_client(no_delta => 1);
	my $conn = Function::Connection->new;
	$env->write_file('client', 'small.txt', 'small');
	$env->write_file('client', 'big.bin', 'b' x $GAP{big_file});
	my $abs = sub { $env->client_path($_[0]) };
	is($client->_pull_delta($conn, { p => 'absent' }, {}, $abs->('absent')), 0, 'no local copy');
	is($client->_pull_delta($conn, { p => 'small.txt' }, {}, $abs->('small.txt')), 0, 'a local copy below the delta minimum');
	is($quiet->_pull_delta($conn, { p => 'big.bin' }, {}, $abs->('big.bin')), 0, 'no_delta');
	make_path($abs->('a_dir'));
	is($client->_pull_delta($conn, { p => 'a_dir' }, {}, $abs->('a_dir')), 0, 'a directory');
	SKIP: {
		skip 'no symlinks on Windows', 1 if $^O eq $CONFIG{win32};
		symlink $abs->('big.bin'), $abs->('link.bin');
		is($client->_pull_delta($conn, { p => 'link.bin' }, {}, $abs->('link.bin')), 0, 'a symlink to a large file');
	}
	is_deeply($conn->{sent}, [], 'none of them sent anything');

	my $declined = Function::Connection->new({ ok => 1, delta => 0 });
	is($client->_pull_delta($declined, { p => 'big.bin' }, {}, $abs->('big.bin')), 0, 'the server declines');
	is_deeply([ map { $_->{cmd} } @{ $declined->{sent} } ], [ 'dsig' ], '... after only the signature');
	error_is(sub { $client->_pull_delta(Function::Connection->new({ ok => 0, error => 'bad sig' }), { p => 'big.bin' }, {}, $abs->('big.bin')) },
		'Server refused the signature for big.bin: bad sig', 'a refused signature');
	my $lying = Function::Connection->new({ ok => 1, delta => 1, s => 1 }, { ok => 1, op => 'copy', off => 0, len => $GAP{big_file} + 1 });
	error_is(sub { $client->_pull_delta($lying, { p => 'big.bin' }, {}, $abs->('big.bin')) }, 'Bad copy instruction for big.bin',
		'a copy past the end of the local file');
	is($env->read_file('client', 'big.bin'), 'b' x $GAP{big_file}, '... leaves the local file');
};

subtest 'Client::_push' => sub {
	# Strategy: a push reads the local file and streams it; each step the
	# server can refuse is refused once, and a file that vanished between
	# the scan and the push is reported by name.
	local %ENV = %ENV;
	my ($client, $env) = new_client(no_delta => 1);
	$env->write_file('client', 'p.txt', 'pushed');
	my $hash = Digest::SHA::sha256_hex('pushed');

	my $conn = Function::Connection->new(map { { ok => 1 } } 1 .. 3);
	is($client->_push($conn, { p => 'p.txt', h => $hash }), 1, 'a push');
	is_deeply([ map { $_->{cmd} } @{ $conn->{sent} } ], [ 'put', 'chunk', 'chunk_end' ], 'put, the data, chunk_end');
	is_deeply([ @{ $conn->{sent}[0] }{qw(p s h)} ], [ 'p.txt', 6, $hash ], 'the header announces size and hash');
	is($conn->{sent}[1]{_bytes}, 'pushed', 'the data is the file');
	ok(!exists $conn->{sent}[0]{conflict_name}, 'no conflict name for a plain push');

	my $won = Function::Connection->new(map { { ok => 1 } } 1 .. 3);
	$client->_push($won, { p => 'p.txt', h => $hash, loser_name => 'p (conflict).txt' });
	is($won->{sent}[0]{conflict_name}, 'p (conflict).txt', 'a conflict this side won names the loser');

	for my $case ([ 1, 'Server refused p.txt: no' ], [ 2, 'Server rejected data for p.txt: no' ], [ 3, 'Cannot store p.txt on the server: no' ]) {
		my ($refused_at, $text) = @{$case};
		my @replies = ((map { { ok => 1 } } 1 .. $refused_at - 1), { ok => 0, error => 'no' });
		error_is(sub { $client->_push(Function::Connection->new(@replies), { p => 'p.txt', h => $hash }) }, $text, "refused at step $refused_at");
	}
	my $gone = $env->client_path('gone.txt');
	error_is(sub { $client->_push(Function::Connection->new, { p => 'gone.txt', h => $hash }) },
		"Cannot stat $gone: ${\ do { local $! = ENOENT; \"$!\" } }", 'a file that vanished after the scan');
	my $dir = Function::Connection->new({ ok => 1 });
	$client->_push($dir, { p => 'd', t => 'd' });
	is_deeply($dir->{sent}, [ { cmd => 'mkdir', p => 'd' } ], 'a directory is one mkdir');
	error_is(sub { $client->_push(Function::Connection->new({ ok => 0, error => 'no' }), { p => 'd', t => 'd' }) },
		'Cannot create directory d on the server: no', 'a refused mkdir');
};

subtest 'Client::_push_delta' => sub {
	# Strategy: like the pull, a delta push must decline silently when it
	# cannot help, and a refused signature must stop the sync.
	local %ENV = %ENV;
	my ($client, $env) = new_client();
	my ($quiet) = new_client(no_delta => 1);
	$env->write_file('client', 'big.bin', 'b' x $GAP{big_file});
	my $abs = $env->client_path('big.bin');
	my %file = (s => $GAP{big_file}, m => 1, mode => oct(644));
	my $conn = Function::Connection->new;
	is($quiet->_push_delta($conn, 'big.bin', $abs, \%file, 'h'), 0, 'no_delta');
	is($client->_push_delta($conn, 'big.bin', $abs, \%file, undef), 0, 'no planned hash');
	is($client->_push_delta($conn, 'big.bin', $abs, { %file, s => 1 }, 'h'), 0, 'a small file');
	is_deeply($conn->{sent}, [], 'none of them asked the server');
	my $declined = Function::Connection->new({ ok => 1, delta => 0 });
	is($client->_push_delta($declined, 'big.bin', $abs, \%file, 'h'), 0, 'the server has no version to diff against');
	error_is(sub { $client->_push_delta(Function::Connection->new({ ok => 0, error => 'no' }), 'big.bin', $abs, \%file, 'h') },
		'Server refused the signature for big.bin: no', 'a refused signature request');
	is_deeply([ grep { /\A\.filesync-tmp/ } @{ App::FileSync::IO::list_dir($env->{client}) } ], [], 'no spool file is left behind');
};

subtest 'Client::_resolve_conflict' => sub {
	# Strategy: when the master wins, the local copy must be kept under the
	# loser name before the pull overwrites it, and nothing already at that
	# name may be clobbered.
	local %ENV = %ENV;
	my ($client, $env) = new_client();
	my (@pushed, @pulled);
	my $push = mock_scoped 'App::FileSync::Client::_push' => sub { push @pushed, $_[2]; return 1 };
	my $pull = mock_scoped 'App::FileSync::Client::_pull' => sub { push @pulled, $_[2]; return 1 };

	$client->_resolve_conflict(undef, { p => 'a.txt', winner => 'client', h => 'H', loser_name => 'a (loser).txt' }, {});
	is_deeply(\@pushed, [ { p => 'a.txt', t => 'f', h => 'H', loser_name => 'a (loser).txt' } ], 'the client won: push, naming the loser');

	$env->write_file('client', 'b.txt', 'mine');
	my %after = ('b.txt' => { t => 'f', h => 'mine' });
	$client->_resolve_conflict(undef, { p => 'b.txt', winner => 'remote', loser_name => 'b (loser).txt' }, \%after);
	is($env->read_file('client', 'b (loser).txt'), 'mine', 'the master won: the local copy is kept as the loser');
	is_deeply([ sort keys %after ], [ 'b (loser).txt' ], '... and the record moves with it');
	is_deeply($pulled[-1], { p => 'b.txt', t => 'f' }, '... then the master\'s version is pulled');

	$env->write_file('client', 'c.txt', 'mine');
	$env->write_file('client', 'c (loser).txt', 'already here');
	error_is(sub { $client->_resolve_conflict(undef, { p => 'c.txt', winner => 'remote', loser_name => 'c (loser).txt' }, {}) },
		"Conflict copy already exists: ${\ $env->client_path('c (loser).txt') }", 'an existing file at the loser name');
	is($env->read_file('client', 'c (loser).txt'), 'already here', '... is not overwritten');
	is($env->read_file('client', 'c.txt'), 'mine', '... and the local copy stays');
	error_is(sub { $client->_resolve_conflict(undef, { p => 'c.txt', winner => 'remote', loser_name => '../evil' }, {}) },
		"Unsafe path '../evil': parent path component", 'a loser name out of the root');

	my $count = @pulled;
	$client->_resolve_conflict(undef, { p => 'nothing-here.txt', winner => 'remote', loser_name => 'n.txt' }, {});
	is(scalar @pulled, $count + 1, 'no local copy: just the pull');
	ok(!$env->exists_in('client', 'n.txt'), '... with no loser made');
};

subtest 'Client::_run_session' => sub {
	# Strategy: the session's own error usually just says the connection
	# closed; when the transport failed, its text (ssh's complaint) is the
	# real reason and must replace it.  The transport is closed on every
	# outcome, and a held lock is a result, not an error.
	local %ENV = %ENV;
	my ($client, $env) = new_client();
	my $repo = $client->_repo_config;
	my $transport;
	my $make = mock_scoped 'App::FileSync::Client::_transport' => sub { return $transport };

	$transport = Function::Transport->new(text => 'Permission denied (publickey).');
	{
		my $session = mock_scoped 'App::FileSync::Client::_session' => sub { die "Protocol: connection closed by the peer\n" };
		my $failed = mock_scoped 'App::FileSync::Protocol::transport_failed' => sub { 1 };
		throws_ok { $client->_run_session($repo) } qr/\APermission denied \(publickey\)\.\n\z/, "the transport's own complaint";
	}
	is($transport->{closed}, 1, '... and the transport is closed');

	for my $case ([ 'an empty transport error', '' ], [ 'no transport error', undef ]) {
		$transport = Function::Transport->new(text => $case->[1]);
		my $session = mock_scoped 'App::FileSync::Client::_session' => sub { die "the session's error\n" };
		my $failed = mock_scoped 'App::FileSync::Protocol::transport_failed' => sub { 1 };
		throws_ok { $client->_run_session($repo) } qr/\Athe session's error\n\z/, "$case->[0]: the session's error stands";
	}
	$transport = Function::Transport->new(text => 'ignored');
	{
		my $session = mock_scoped 'App::FileSync::Client::_session' => sub { die "a protocol error\n" };
		throws_ok { $client->_run_session($repo) } qr/\Aa protocol error\n\z/, 'a healthy transport: the session\'s error stands';
	}
	$transport = Function::Transport->new;
	{
		my $session = mock_scoped 'App::FileSync::Client::_session' => sub { return { ok => 1, exit => 0 } };
		is_deeply($client->_run_session($repo), { ok => 1, exit => 0 }, 'success returns the session\'s result');
		is($transport->{closed}, 1, '... after closing the transport');
	}

	my $lock = App::FileSync::Lock::acquire(path => $client->_home_file('locks', 'docs.lock'), nonblock => 1);
	$transport = Function::Transport->new;
	is($client->_run_session($repo)->{exit}, $App::FileSync::Constants::EXIT_LOCKED, 'a held lock: exit 2, without connecting');
	is($transport->{closed}, 0, '... the transport was never started');
	close $lock;

	unlink File::Spec->catfile($env->{client}, '.filesync-root');
	error_is(sub { $client->_run_session($repo) },
		"Sync root $env->{client} has no .filesync-root marker (unmounted drive?); refusing to sync", 'no marker: refused before the lock');
};

subtest 'Client::_session: the hello' => sub {
	# Strategy: the hello is where the server says no; each refusal must
	# reach the person with the server's reason, and a lock refusal must be
	# reported as the normal exit 2 rather than an error.
	local %ENV = %ENV;
	my ($client, $env) = new_client();
	my $repo = $client->_repo_config;
	my $session = sub { $client->_session(Function::Connection->new(@_), $repo, $env->{client}) };

	error_is(sub { $session->({ ok => 0, error => "Client 'pc' is not allowed" }) }, "Server refused the session: Client 'pc' is not allowed",
		'a refusal carries the reason');
	error_is(sub { $session->({ ok => 0 }) }, 'Server refused the session: unknown error', 'a refusal without a reason');
	my $locked = $session->({ ok => 0, error => $GAP{locked_text}, code => 'locked' });
	is_deeply([ @{$locked}{qw(ok exit locked error)} ], [ 0, 2, 1, $GAP{locked_text} ], 'a lock refusal is a result');
	is_deeply($locked->{summary}, { pulled => 0, pushed => 0, deleted => 0, conflicts => 0 }, '... with an empty summary');
	throws_ok { $session->() } qr/\Aconnection closed\n\z/, 'a server that hangs up before its hello';

	my $conn = Function::Connection->new({ ok => 0, error => 'x' });
	eval { $client->_session($conn, $repo, $env->{client}) };
	my $hello = $conn->{sent}[0];
	is_deeply([ @{$hello}{qw(cmd client repo role)} ], [ 'hello', 'test-1', 'docs', 'client' ], 'the hello names client, repo and role');
	is($hello->{proto}, $App::FileSync::Constants::PROTOCOL_VERSION, '... and the protocol');
};

# --- CLI --------------------------------------------------------------------

subtest 'CLI::_report_error' => sub {
	# Strategy: the error must reach the person even when the logger itself
	# cannot be built (a broken settings file is exactly when that happens).
	my $logger = Function::Logger->new;
	{
		my $guard = mock_scoped 'App::FileSync::Settings::logger' => sub { $logger };
		is(App::FileSync::CLI::_report_error('it broke'), 1, 'logged: 1');
	}
	is_deeply($logger->{lines}, [ [ 'error', 'it broke', undef ] ], '... at error level');
	my $guard = mock_scoped 'App::FileSync::Settings::logger' => sub { die "bad settings\n" };
	my ($err, $returned) = stderr_of(sub { App::FileSync::CLI::_report_error('it broke') });
	is($returned, 0, 'no logger: 0');
	is($err, "it broke\n", '... and the error is printed to stderr instead');
	preserves_globals(sub { stderr_of(sub { App::FileSync::CLI::_report_error('x') }) }, '_report_error');
};

subtest 'CLI::_options' => sub {
	# Strategy: a bad option must give the command's usage line, not
	# Getopt's text alone, and good options must be taken out of the list.
	my @args = ('--repo', 'docs', 'rest');
	is(App::FileSync::CLI::_options(\@args, { 'repo=s' => \my $repo }, 'sync'), 1, 'returns 1');
	is_deeply([ $repo, @args ], [ 'docs', 'rest' ], 'the option is parsed and removed');
	local $SIG{__WARN__} = sub { };
	for my $bad ([ '--nope' ], [ '-n', 'many' ], [ '--repo' ]) {
		error_is(sub { App::FileSync::CLI::_options([ @{$bad} ], { 'repo=s' => \my $r, 'n=i' => \my $n }, 'sync') },
			'Usage: filesync sync [--repo NAME] [--dry-run] [--force]', "refused: @{$bad}");
	}
};

subtest 'CLI::_client, _client_help and _client_version' => sub {
	# Strategy: the factory must refuse a hostile repo name from the
	# command line; help and version must print and exit 0.
	local %ENV = %ENV;
	my (undef, $env) = new_client();
	my $config = App::FileSync::Config::load_client($env->{config_path});
	isa_ok(App::FileSync::CLI::_client($config, 'docs', logger => Function::Logger->new), 'App::FileSync::Client');
	error_is(sub { App::FileSync::CLI::_client($config, '../x') }, "Client: bad repo name '../x'", 'a hostile repo name');
	my ($help, $help_exit) = stdout_of(sub { App::FileSync::CLI::_client_help() });
	is($help_exit, 0, 'help exits 0');
	like($help, qr/\Afilesync /, '... and prints the help');
	my ($version, $version_exit) = stdout_of(sub { App::FileSync::CLI::_client_version() });
	is($version_exit, 0, 'version exits 0');
	is($version, "filesync $App::FileSync::VERSION (protocol $App::FileSync::Constants::PROTOCOL_VERSION)\n", '... and prints the version');
};

subtest 'CLI::_print_verify' => sub {
	# Strategy: the report is what a person acts on, so each kind of drift
	# gets its own line, and an empty report must not print stray lines.
	my %clean = (repo => 'docs', ok => 1, files => 1, rehashed => 0, trusted => 1, known => 1, modified => [], missing => [], extra => []);
	is((stdout_of(sub { App::FileSync::CLI::_print_verify(\%clean, 1) }))[0], "docs: clean (1 file, 0 rehashed, 1 unchanged)\n", 'clean');
	my %drift = (%clean, ok => 0, files => 3, rehashed => 2, known => 0,
		modified => [ { p => 'a', reason => 'size' }, { p => 'b' } ], missing => [ { p => 'c' } ], extra => [ { p => 'd' } ]);
	is((stdout_of(sub { App::FileSync::CLI::_print_verify(\%drift, 1) }))[0],
		"docs: drift detected (3 files, 2 rehashed, 1 unchanged)\n"
		. "  no cached base for this repo (it has not synced yet)\n"
		. "  modified: a (size)\n  modified: b\n  missing:  c\n  extra:    d\n", 'drift, every kind, and the missing base');
	unlike((stdout_of(sub { App::FileSync::CLI::_print_verify({ %drift, known => 0 }, 0) }))[0], qr/no cached base/,
		'the base note only when asked for (the admin has no base)');
	is((stdout_of(sub { App::FileSync::CLI::_print_verify({ %clean, files => undef }, 0) }))[0], "docs: clean (0 files, 0 rehashed, 1 unchanged)\n",
		'a missing count is shown as 0');
};

subtest 'CLI::_warn_locked' => sub {
	# Strategy: a lock refusal is normal under cron, so it is a warning and
	# exit 2, never an error.
	my $logger = Function::Logger->new;
	my $guard = mock_scoped 'App::FileSync::Settings::logger' => sub { $logger };
	is(App::FileSync::CLI::_warn_locked('docs', { error => $GAP{locked_text} }), $App::FileSync::Constants::EXIT_LOCKED, 'exit 2');
	is_deeply($logger->{lines}, [ [ 'warn', "docs: $GAP{locked_text}", undef ] ], 'logged as a warning, naming the repo');
};

subtest 'CLI::_client_snapshot and its verbs' => sub {
	# Strategy: the verb is the first word unless it looks like an option,
	# and each verb's handler checks its own arguments before touching the
	# replica.  The Client calls are mocked: their behaviour is tested above.
	local %ENV = %ENV;
	new_client();
	my (@created, @restored);
	my $created = { created => 1, date => $GAP{date}, files => 1, bytes => 5, path => $GAP{snapshot_path}, pruned => [], older => [] };
	my $create = mock_scoped 'App::FileSync::Client::snapshot_create' => sub { my ($self, %args) = @_; push @created, \%args; return $created };
	my $list = mock_scoped 'App::FileSync::Client::snapshot_list' => sub { return { snapshots => [] } };
	my $restored = { date => $GAP{date}, paths => [], files => 2, bytes => 0, to => '/root', into_root => 1 };
	my $restore = mock_scoped 'App::FileSync::Client::snapshot_restore' => sub { my ($self, %args) = @_; push @restored, \%args; return $restored };
	my $snapshot = sub { my @args = @_; return stdout_of(sub { App::FileSync::CLI::_client_snapshot(@args) }) };
	local $SIG{__WARN__} = sub { };	# Getopt complains about the bad options on purpose

	my ($out, $exit) = $snapshot->('--keep', '0');
	is($exit, 0, 'snapshot --keep 0 exits 0');
	is($created[-1]{keep}, 0, '... passing 0, which keeps every snapshot');
	like($out, qr{\Adocs: snapshot \Q$GAP{date}\E taken \(1 file, 5 B\) in \Q$GAP{snapshot_path}\E\n\z}, '... and says what it took');
	$snapshot->('take');
	is(scalar @created, 2, '"take" is create');
	error_is(sub { $snapshot->('--keep', '-1') }, 'snapshot: --keep must not be negative', 'a negative --keep');
	error_is(sub { $snapshot->('--keep', 'many') }, 'Usage: filesync snapshot [--repo NAME] [--keep N]', 'a non-numeric --keep');
	error_is(sub { $snapshot->('explode') }, "Unknown snapshot command 'explode' (try: filesync help)", 'an unknown verb');
	error_is(sub { $snapshot->('create', 'extra') }, 'snapshot: unexpected arguments: extra', 'a stray argument');
	error_is(sub { $snapshot->('--repo', 'nope') }, "No repo 'nope' in the configuration", 'an unknown repo');
	is(scalar @created, 2, 'none of the refusals reached the replica');

	%{$created} = (created => 0, date => $GAP{date});
	is(($snapshot->())[0], "docs: snapshot $GAP{date} already exists; left as it was\n", 'a second snapshot the same day');
	%{$created} = (exit => $App::FileSync::Constants::EXIT_LOCKED, error => $GAP{locked_text});
	{
		my $logger = mock_scoped 'App::FileSync::Settings::logger' => sub { Function::Logger->new };
		is(($snapshot->())[1], $App::FileSync::Constants::EXIT_LOCKED, 'a held lock: exit 2');
		%{$restored} = (exit => $App::FileSync::Constants::EXIT_LOCKED, error => $GAP{locked_text});
		is(($snapshot->('restore', $GAP{date}))[1], $App::FileSync::Constants::EXIT_LOCKED, '... for restore too');
	}

	is(($snapshot->('list'))[0], "No snapshots for docs\n", 'list: none');
	%{$restored} = (date => $GAP{date}, paths => [], files => 2, bytes => 0, to => '/root', into_root => 1);
	($out, $exit) = $snapshot->('restore', $GAP{date});
	is($exit, 0, 'restore exits 0');
	like($out, qr/\Adocs: restored the whole tree from snapshot \Q$GAP{date}\E \(2 files, 0 B\) to \/root\nnote: /, '... and warns about the root');
	error_is(sub { $snapshot->('restore') }, 'snapshot restore: DATE is required', 'restore without a date');
	error_is(sub { $snapshot->('restore', $GAP{date}, 'a', 'b') }, 'snapshot restore: unexpected arguments: b', 'restore of two paths');
};

subtest 'CLI admin handlers' => sub {
	# Strategy: each handler checks its own arguments; a missing or stray
	# argument must be refused by name before the admin does anything.
	my $admin = new_admin();
	my $call = sub { my ($handler, @args) = @_; no strict 'refs'; return stdout_of(sub { &{"App::FileSync::CLI::$handler"}($admin, @args) }) };
	local $SIG{__WARN__} = sub { };

	my @refusals = (
		[ '_admin_repo_create',   [],                                'repo create: NAME is required' ],
		[ '_admin_repo_create',   [ 'x', 'y' ],                      'repo create: unexpected arguments: y' ],
		[ '_admin_repo_create',   [ '../x' ],                        "Invalid repo name: bad repo name '../x'" ],
		[ '_admin_repo_create',   [ 'docs' ],                        "Repo 'docs' already exists at ${\ App::FileSync::Config::repo_config_path($admin->root, 'docs') }" ],
		[ '_admin_repo_list',     [ 'x' ],                           'repo list: unexpected arguments: x' ],
		[ '_admin_repo_show',     [],                                'repo show: NAME is required' ],
		[ '_admin_log',           [],                                'log: NAME is required' ],
		[ '_admin_log',           [ '' ],                            'log: NAME must not be empty' ],
		[ '_admin_reindex',       [],                                'reindex: NAME is required' ],
		[ '_admin_verify',        [ 'docs', '--sample', '0' ],       'verify: --sample must be positive' ],
		[ '_admin_verify',        [],                                'verify: NAME is required' ],
		[ '_admin_restore',       [ 'docs' ],                        'restore: NAME and PATH is required' ],
		[ '_admin_restore',       [ 'docs', 'a', 'b' ],              'restore: unexpected arguments: b' ],
		[ '_admin_client_allow',  [ '--repo', 'docs' ],              'client allow: ID is required' ],
		[ '_admin_client_allow',  [ 'pc' ],                          'client allow: --repo is required' ],
		[ '_admin_client_list',   [],                                'client list: --repo is required' ],
		[ '_admin_client_forget', [ 'pc' ],                          'client forget: --repo is required' ],
		[ '_admin_client_forget', [ '--repo', 'docs' ],              'client forget: ID is required' ],
	);
	for my $case (@refusals) {
		my ($handler, $args, $text) = @{$case};
		error_is(sub { $call->($handler, @{$args}) }, $text, "$handler @{$args}");
	}
	like(do { eval { $call->('_admin_repo_create', 'x', '--trash-days', '-1') }; strip_location($@) }, qr/--trash-days/,
		'a bad limit is reported by the option typed');
	is_deeply($admin->repo_list, [ 'docs' ], 'no refusal created a repo');

	my ($out) = $call->('_admin_repo_create', 'open', '--trash-days', '0', '--max-deletes', '0', '--max-delete-percent', '0');
	like($out, qr/\ACreated repo 'open'\n  master: /, 'repo create says what it made');
	like(($call->('_admin_repo_show', 'open'))[0], qr/^trash:   kept forever\nlimits:  none \(any number of deletions\)\nclients: \(none\)$/m,
		'repo show of a repo with every limit off');
	is(($call->('_admin_client_list', '--repo', 'docs'))[0], "No clients registered for docs\n", 'client list: none');
	is(($call->('_admin_client_forget', 'pc', '--repo', 'docs'))[0], "No stored state for pc\n", 'client forget of a client with no base');
	is(($call->('_admin_client_allow', 'pc', '--repo', 'docs', '--role', 'replica'))[0], "Allowed pc on docs as replica\n", 'client allow');
	my ($json) = $call->('_admin_reindex', 'docs', '--json');
	is(App::FileSync::json_decode($json)->{files}, 0, 'reindex --json is JSON');
	put_file(File::Spec->catfile($admin->root, 'master', 'docs', 'stray.txt'), 'x');
	is(($call->('_admin_verify', 'docs'))[1], $App::FileSync::Constants::EXIT_DRIFT, 'verify of a drifted master: exit 4');
	is(($call->('_admin_repo_list'))[0], "docs\nopen\n", 'repo list');
	my $empty = App::FileSync::Admin->new(root => scratch(), logger => Function::Logger->new);
	is((stdout_of(sub { App::FileSync::CLI::_admin_repo_list($empty) }))[0], "No repos under ${\ $empty->root }\n", 'repo list of an empty root');
	error_is(sub { stdout_of(sub { App::FileSync::CLI::_admin_log($admin, 'ghost') }) },
		"No such repo 'ghost' under ${\ $admin->root } (run filesync-admin repo create)", 'log of an unknown repo');
};

subtest 'CLI::_admin_dispatch' => sub {
	# Strategy: the dispatcher parses --root before the command and must
	# refuse an unknown group or verb without running anything.
	local $ENV{FILESYNC_ROOT};
	my $root = new_admin()->root;
	my $dispatch = sub { my @args = @_; return stdout_of(sub { App::FileSync::CLI::_admin_dispatch(@args) }) };
	local $SIG{__WARN__} = sub { };
	is(($dispatch->('--root', $root, 'repo', 'list'))[0], "docs\n", '--root DIR');
	is(($dispatch->("--root=$root", 'repo', 'list'))[0], "docs\n", '--root=DIR');
	is(($dispatch->("--root=/nowhere", "--root=$root", 'repo', 'list'))[0], "docs\n", 'the last --root wins');
	{
		local $ENV{FILESYNC_ROOT} = $root;
		is(($dispatch->('repo', 'list'))[0], "docs\n", 'FILESYNC_ROOT');
	}
	error_is(sub { $dispatch->('--root') }, 'filesync-admin: --root needs a value', '--root at the end');
	error_is(sub { $dispatch->('--root', $root, 'explode') }, "Unknown command 'explode' (try: filesync-admin help)", 'an unknown group');
	error_is(sub { $dispatch->('--root', $root, 'repo') }, "Unknown repo command ''", 'a group without a verb');
	error_is(sub { $dispatch->('--root', $root, 'client', 'destroy') }, "Unknown client command 'destroy'", 'an unknown verb');
	error_is(sub { $dispatch->('--root', $root, 'repo', 'create', '--root', '/elsewhere', 'x') },
		'Usage: filesync-admin repo create NAME [--trash-days N] ...', '--root after the command is not an option of it');
	my ($help, $exit) = $dispatch->();
	is($exit, 0, 'no command: help, exit 0');
	like($help, qr/\Afilesync-admin /, '... on standard output');
};


subtest 'Process::_windows_findable' => sub {
	# Strategy: Windows hands a program it cannot start to cmd.exe, which
	# then "starts" and only complains on its stderr, so this check is the
	# only thing between a missing program and a silent success.  A path
	# that names nothing must be refused, with or without an extension; a
	# bare name is Windows' to search for and must be let through.
	my $dir = scratch();
	my $exe = put_file(File::Spec->catfile($dir, 'tool.EXE'), 'x');
	my $find = \&App::FileSync::Process::_windows_findable;
	is($find->('ssh', undef), 1, 'a bare name is left to the PATH search');
	is($find->($exe, undef), 1, 'a path to a file');
	is($find->(File::Spec->catfile($dir, 'tool'), undef), 1, 'a path that names a file once .EXE is added');
	is($find->(File::Spec->catfile($dir, 'tool'), '.COM;;.EXE'), 1, 'an empty entry in PATHEXT is skipped');
	is($find->(File::Spec->catfile($dir, 'tool'), '.BAT'), 0, 'not with an extension PATHEXT lacks');
	is($find->(File::Spec->catfile($dir, 'missing'), undef), 0, 'a path that names nothing');
	is($find->("$dir/", undef), 0, 'a directory is not a program');
	is($find->(File::Spec->catfile($dir, 'tool'), ''), 0, 'an empty PATHEXT adds nothing');
	# A drive-relative name (a letter and a colon, nothing after it) is a path,
	# so it is looked up rather than waved through as a bare name.  Which
	# directory drive C: is in depends on what earlier tests left there, and
	# the default PATHEXT adds .EXE to whatever is named, so the lookup is made
	# one no filesystem can resolve: a single component longer than a filename
	# may be.  Only the colon then decides the answer, which is what is asked.
	my $unsatisfiable = 'x' x 300;
	is($find->($unsatisfiable, undef), 1, 'that name on its own is a bare name');
	is($find->("C:$unsatisfiable", undef), 0, 'a drive-relative name counts as a path');
	preserves_globals(sub { $find->(File::Spec->catfile($dir, 'missing'), undef) }, '_windows_findable');
};


subtest 'Process::_spawn_windows' => sub {
	# Strategy: on Windows the child inherits the process's standard handles,
	# so they are pointed at the child's pipes for the moment of the spawn.
	# The test proves the child gets the pipes, and that the parent's own
	# handles are put back afterwards, on success and on failure alike: a
	# handle left pointing at a pipe would send the parent's output to the
	# child.  It needs system(1, ...) and the Win32 handle flags, so it runs
	# only in the Windows CI job.
	plan skip_all => 'Windows only: system(1, ...) and Win32 handle flags' unless $^O eq $CONFIG{win32};
	open my $null, '>', File::Spec->devnull() or die $!;
	my @before = map { fileno $_ } \*STDIN, \*STDOUT, \*STDERR;

	my ($pid, $writer, $reader) = App::FileSync::Process::_spawn_windows([ $^X, '-e', 'print scalar <STDIN>' ], fileno($null));
	ok($pid > 0, 'a child was started');
	print {$writer} "ping\n";
	close $writer;
	# A pipe on Windows carries CRLF, because the child's standard handles
	# translate the newline it writes back.
	(my $echoed = scalar <$reader>) =~ s/\r\n/\n/g;
	is($echoed, "ping\n", 'it reads the writer and writes the reader');
	close $reader;
	waitpid($pid, 0);
	is_deeply([ map { fileno $_ } \*STDIN, \*STDOUT, \*STDERR ], \@before, 'the standard handles are put back');

	my $nowhere = File::Spec->catfile(scratch(), 'no-such-program.exe');
	like(do { eval { App::FileSync::Process::_spawn_windows([$nowhere], fileno($null)) }; strip_location($@) },
		qr/\ACannot start '\Q$nowhere\E': \S/, 'a program that cannot start: process.spawn');
	is_deeply([ map { fileno $_ } \*STDIN, \*STDOUT, \*STDERR ], \@before, '... and the handles are put back after a failure too');
	close $null;
};


done_testing();
