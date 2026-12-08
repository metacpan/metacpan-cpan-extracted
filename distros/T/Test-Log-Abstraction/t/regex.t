#!/usr/bin/env perl

# Regex audit tests.  The module's own regular expressions were hardened
# against catastrophic backtracking (possessive quantifiers, a lookbehind so
# a match can only start where a run of whitespace starts).  This file
# proves two things about each change:
#
#   1. It changed nothing: the old and new forms give identical results on
#      thousands of generated strings built from the characters each
#      pattern cares about.
#   2. It is linear: on inputs built to make backtracking explode, ten
#      times the input takes about ten times as long, not a hundred.  A
#      fixed time limit would fail on a slow machine and could pass a
#      quadratic bug on a fast one.

use strict;
use warnings;

use Test::Most;
use Readonly;
use List::Util ();
use Scalar::Util ();

use Test::Log::Abstraction;

Readonly::Scalar my $SEED => 20261010;	# fixed, so every run checks the same strings
Readonly::Scalar my $SAMPLES => 5_000;
Readonly::Scalar my $MAX_TOKENS => 12;
Readonly::Scalar my $HUGE => 1_000_000;	# characters in an adversarial input
# Whitespace floods are smaller: a long-running regex cannot be interrupted
# by alarm(), so a quadratic regression must show itself in seconds, not
# minutes.  At this size a linear pattern takes about 0.01s and the
# quadratic one described below about 9s.
Readonly::Scalar my $FLOOD => 200_000;
# Zeros before the end of a number: the old integer-fit pattern took 2.3s
# at 20,000 and grows with the square, so about 14s here
Readonly::Scalar my $ZERO_FLOOD => 50_000;
Readonly::Scalar my $SCALE => 10;	# the large input is this many times the small one
Readonly::Scalar my $MAX_GROWTH => 30;	# linear work grows by about $SCALE, quadratic by $SCALE ** 2
Readonly::Scalar my $TOO_QUICK => 1;	# seconds; a large run faster than this passes untimed
# The clock behind times() ticks every 10ms on Linux and about 16ms on
# Windows, so a quick small run can read as 0.  Taking it as at least this
# keeps the ratio finite: a quadratic large run, at over $TOO_QUICK, still
# shows a growth above $MAX_GROWTH
Readonly::Scalar my $CLOCK_TICK => 0.02;	# seconds
Readonly::Scalar my $FILE => $INC{'Test/Log/Abstraction.pm'};

# The forms before the audit, kept here as the reference behaviour
Readonly::Scalar my $OLD_TRAILING => qr/\s+at \S+ line \d+\.?\s*\z/s;
Readonly::Scalar my $OLD_THIS_FILE => qr/\s+at \Q$FILE\E line \d+\.?/;
Readonly::Scalar my $OLD_PLACEHOLDER => qr/%(?:(%)|\{(\w+)\}([-+ 0#]*\d{0,3}(?:\.\d{1,3})?[sdiufeEgGxXobc]))/;
Readonly::Scalar my $OLD_LANG => qr/\A(?:(?i:auto)|[A-Za-z]{2,3}(?:[_.\@-][\w.\@-]*)?)\z/;
Readonly::Scalar my $OLD_DIGITS => qr/\A([+-]?)0*(\d+)\z/;
Readonly::Scalar my $OLD_VALIDATOR => qr/\A.*validate_strict:\s*/s;

# The forms after the audit, as the module now writes them
Readonly::Scalar my $NEW_TRAILING => qr/(?<!\s)\s++at\ \S++\ line\ \d++\.?\s*+\z/sx;
Readonly::Scalar my $NEW_THIS_FILE => qr/(?<!\s)\s++at\ \Q$FILE\E\ line\ \d++\.?/x;
Readonly::Scalar my $NEW_PLACEHOLDER => qr/%(?:(%)|\{(\w+)\}([-+\ 0\#]*+\d{0,3}(?:\.\d{1,3})?[sdiufeEgGxXobc]))/x;
Readonly::Scalar my $NEW_LANG => qr/\A(?:(?i:auto)|[A-Za-z]{2,3}(?:[_.\@-][\w.\@-]*+)?)\z/;
Readonly::Scalar my $NEW_DIGITS => qr/\A([+-]?+)(?>0*(?=\d))(\d++)\z/a;
Readonly::Scalar my $NEW_VALIDATOR => qr/\A.*Params::Validate::Strict\ line\ \d++:\ validate_strict:\s*+/sx;
# The prefix Params::Validate::Strict puts on each of its messages
Readonly::Scalar my $PREFIX => q{Params::Validate::Strict line 2503: validate_strict: };

# Deterministic random strings made of the given pieces
sub corpus {
	my @tokens = @_;

	srand($SEED);
	return map { join('', map { $tokens[int(rand(@tokens))] } 1 .. 1 + int(rand($MAX_TOKENS))) } 1 .. $SAMPLES;
}

# Every match of a pattern in a string, with all its captures
sub all_matches {
	my ($regex, $string) = @_;

	my @found;
	while($string =~ /$regex/g) {
		push @found, join("\0", $-[0], $+[0], map { defined($_) ? $_ : '<undef>' } ($1, $2, $3));
	}
	return \@found;
}

# The CPU time this process has used, in seconds.  Unlike the wall clock,
# it does not grow while the process waits for a busy machine
sub cpu_seconds {
	my ($user, $system) = times();

	return $user + $system;
}

# Check that the time $code->($size) takes grows linearly with $size, by
# timing it at $size / $SCALE and at $size.  Linear work at these sizes
# takes milliseconds, so it passes under $TOO_QUICK; a quadratic regression
# takes seconds at $size, and its growth gives it away on any machine.
# It counts CPU time, so a loaded machine does not make linear work look
# quadratic
sub grows_linearly {
	my ($name, $size, $code) = @_;

	my $small = int($size / $SCALE);
	my %taken;
	foreach my $n ($small, $size) {
		my $started = cpu_seconds();
		$code->($n);
		$taken{$n} = cpu_seconds() - $started;
	}
	my $growth = $taken{$size} / List::Util::max($taken{$small}, $CLOCK_TICK);
	ok(($taken{$size} < $TOO_QUICK) || ($growth < $MAX_GROWTH),
		sprintf('%s: grows linearly (%.3fs for %d, %.3fs for %d)', $name, $taken{$small}, $small, $taken{$size}, $size));
	return;
}

# ===========================================================================
# 1. Nothing changed
# ===========================================================================

subtest 'trailing location: old and new remove exactly the same text' => sub {
	my @strings = corpus(' ', "\t", "\n", 'at', 'at ', ' line ', 'line', '1', '12', '.', 'x', 'y.pm', 'a b');
	my $differ = 0;
	foreach my $string (@strings) {
		(my $old = $string) =~ s/$OLD_TRAILING//;
		(my $new = $string) =~ s/$NEW_TRAILING//;
		$differ++ if($old ne $new);
	}
	is($differ, 0, "$SAMPLES generated strings: no difference");
};

subtest 'this-file location: old and new remove exactly the same text' => sub {
	my @strings = corpus(' ', "\t", 'at ', " $FILE", ' line ', '1', '.', 'x', ' at ');
	my $differ = 0;
	foreach my $string (@strings) {
		(my $old = $string) =~ s/$OLD_THIS_FILE//g;
		(my $new = $string) =~ s/$NEW_THIS_FILE//g;
		$differ++ if($old ne $new);
	}
	is($differ, 0, "$SAMPLES generated strings: no difference");
};

subtest 'placeholders: old and new find the same matches and captures' => sub {
	my @strings = corpus('%', '%%', '{', '}', 'a', 'name', '0', '00', '-', '+', ' ', '#', '5', '123', '1234', '.', '.2', 'd', 's', 'x', 'n', 'v');
	my $differ = 0;
	foreach my $string (@strings) {
		$differ++ if(join('|', @{all_matches($OLD_PLACEHOLDER, $string)}) ne join('|', @{all_matches($NEW_PLACEHOLDER, $string)}));
	}
	is($differ, 0, "$SAMPLES generated templates: no difference");
};

subtest 'lang format: old and new accept the same values' => sub {
	my @strings = corpus('a', 'B', 'auto', 'AUTO', 'de', 'eng', '_', '.', '@', '-', 'UTF', '8', ' ', "\x{e9}", "\n", 'x');
	my $differ = grep { (($_ =~ $OLD_LANG) ? 1 : 0) != (($_ =~ $NEW_LANG) ? 1 : 0) } @strings;
	is($differ, 0, "$SAMPLES generated values: no difference");
};

subtest 'integer digits: old and new give the same sign and digits' => sub {
	my @strings = ('', '0', '-0', '+0', '00', '007', '-007', corpus('0', '00', '1', '9', '+', '-', '.', 'e', ' ', 'x'));
	my $differ = 0;
	foreach my $string (@strings) {
		my @old = ($string =~ $OLD_DIGITS);
		my @new = ($string =~ $NEW_DIGITS);
		$differ++ if(join("\0", map { defined($_) ? $_ : '<undef>' } @old) ne join("\0", map { defined($_) ? $_ : '<undef>' } @new));
	}
	is($differ, 0, scalar(@strings) . ' generated strings: no difference');
	# The one deliberate difference, /a, can never be seen: a value reaches
	# the pattern only if looks_like_number() accepts it, and it accepts no
	# digits but ASCII ones
	ok(!Scalar::Util::looks_like_number("\x{661}\x{662}"), 'Arabic-Indic digits are not a number, so never reach it');
};

# This one changed on purpose, so the two forms are compared only on
# messages as the validator writes them: every 'validate_strict:' in them
# is part of its prefix.  There they must agree.  Where a caller's value
# holds 'validate_strict:' on its own, the old form cut the message there;
# the new one must not
subtest 'validator prefix: same on real messages, and no longer cut by a value' => sub {
	my @strings = corpus($PREFIX, "Parameter 'lang' ", '(x) ', 'regex ', 'error: ', 'must match ', ' ', "\n", 'at x line 3.');
	my $differ = 0;
	foreach my $string (@strings) {
		(my $old = $string) =~ s/$OLD_VALIDATOR//;
		(my $new = $string) =~ s/$NEW_VALIDATOR//;
		$differ++ if($old ne $new);
	}
	is($differ, 0, "$SAMPLES generated messages: no difference");

	my $nested = "${PREFIX}Parameter 'lang' regex 'p' error: ${PREFIX}Parameter 'lang' (A1) must match";
	(my $innermost = $nested) =~ s/$NEW_VALIDATOR//;
	is($innermost, "Parameter 'lang' (A1) must match", 'a nested message: only the innermost is kept');

	throws_ok { Test::Log::Abstraction->new(lang => 'x validate_strict: y') } qr/invalid argument: Parameter 'lang' \(x validate_strict: y\) must match/, 'a value holding validate_strict: is shown whole, with the name';
};

# ===========================================================================
# 2. Linear on hostile input, through the module's public behaviour
# ===========================================================================

subtest 'location stripping: whitespace floods' => sub {
	# A huge run of whitespace before an almost-location: every space is a
	# possible start.  The old \s+at was linear only because perl's
	# optimiser happened to skip those starts.  The textbook fix - making
	# it possessive, \s++at, without the lookbehind - is a trap: each
	# start then consumes the rest of the run, the optimiser no longer
	# helps, and the work is quadratic (measured: 2.3s at 100,000 spaces,
	# 20s at 300,000).  The lookbehind (?<!\s) allows a start only where a
	# run begins, which makes it linear whatever the optimiser does.
	grows_linearly('spaces, then a location that fails at the end', $FLOOD, sub { Test::Log::Abstraction::_reason((' ' x $_[0]) . 'at x line 1.Q') });
	grows_linearly('spaces, then this file with no line number', $FLOOD, sub { Test::Log::Abstraction::_reason((' ' x $_[0]) . "at $FILE line Q") });
	grows_linearly('alternating spaces and tabs', $FLOOD, sub { Test::Log::Abstraction::_reason((" \t" x ($_[0] / 2)) . 'at x line Q') });
	grows_linearly('many almost-locations', $HUGE, sub { Test::Log::Abstraction::_reason((' at x line 1.' x ($_[0] / 16)) . 'Q') });
	grows_linearly('one word that never ends', $HUGE, sub { Test::Log::Abstraction::_reason(' at ' . ('x' x $_[0])) });
	is(Test::Log::Abstraction::_reason("bad   \t at x line 3.\n"), 'bad', 'and still removes a real location, with all the space before it');
};

subtest 'placeholders: zero floods' => sub {
	grows_linearly('one placeholder with a flood of zeros', $HUGE, sub { Test::Log::Abstraction::_interpolate('%{a}' . ('0' x $_[0]) . 'Q', { a => 1 }) });
	grows_linearly('many unfinished placeholders', $HUGE, sub { Test::Log::Abstraction::_interpolate(('%{a}0000' x ($_[0] / 8)) . 'Q', { a => 1 }) });
	is(Test::Log::Abstraction::_interpolate('[%{a}05d]', { a => 7 }), '[00007]', 'and still reads a zero flag followed by a width');
};

subtest 'integer placeholders: numbers with a flood of zeros' => sub {
	my $logger = Test::Log::Abstraction->new(diag => 'none', verbose => 0, i18n => { en => { n => '%{v}d' } });
	foreach my $tail ('.5', 'e5', '1.5') {
		grows_linearly("zeros, then $tail", $ZERO_FLOOD, sub { $logger->i18n('n', { v => ('0' x $_[0]) . $tail }) });
	}
	is($logger->i18n('n', { v => '0007' }), '7', 'and still drops leading zeros');
	is($logger->i18n('n', { v => '-0' }), '0', "and still reads '-0' as 0");
};

subtest 'lang: a long tail that fails at the end' => sub {
	grows_linearly('de_ + letters + !', $HUGE, sub { eval { Test::Log::Abstraction->new(lang => 'de_' . ('a' x $_[0]) . '!') } });
	grows_linearly('de_ + separators + !', $HUGE, sub { eval { Test::Log::Abstraction->new(lang => 'de_' . ('.-@' x ($_[0] / 3)) . '!') } });
	is(Test::Log::Abstraction->new(lang => 'de_DE.UTF-8@euro')->lang(), 'de', 'and still accepts a full locale name');
};

subtest 'validator prefix: values built to make it backtrack' => sub {
	# The value is quoted in the validator's message, so each of these
	# reaches the prefix pattern through a rejected country
	grows_linearly('many almost-prefixes', $HUGE, sub { eval { Test::Log::Abstraction->new(country => 'Params::Validate::Strict line ' x ($_[0] / 30)) } });
	grows_linearly('a prefix with a flood of digits and no colon', $HUGE, sub { eval { Test::Log::Abstraction->new(country => 'Params::Validate::Strict line ' . ('9' x $_[0])) } });
	grows_linearly(q{many bare 'validate_strict:'}, $HUGE, sub { eval { Test::Log::Abstraction->new(country => 'validate_strict: ' x ($_[0] / 17)) } });
	throws_ok { Test::Log::Abstraction->new(country => 'XYZ') } qr/invalid argument: Parameter 'country' \(XYZ\) must match/, 'and a plain bad value is still reported in full';
};

done_testing();
