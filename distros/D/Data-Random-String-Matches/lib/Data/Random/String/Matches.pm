package Data::Random::String::Matches;

use 5.014;

use strict;
use warnings;

use Carp qw(carp croak);
use Params::Get;
use utf8;

our $VERSION = '0.06';

# A quantifier in braces.  Perl 5.34 added {,n} and blanks within the braces:
# earlier versions read those as literal text, as do all versions for any
# other braces, such as {x}
my $braces = $] >= 5.034
	? qr/\{[ \t]*(?:(?<min>\d+)[ \t]*(?:(?<comma>,)[ \t]*(?<max>\d*))?|(?<comma>,)[ \t]*(?<max>\d+))[ \t]*\}/
	: qr/\{(?<min>\d+)(?:(?<comma>,)(?<max>\d*))?\}/;

=head1 NAME

Data::Random::String::Matches - Generate random strings matching a regex

=head1 SYNOPSIS

	use Data::Random::String::Matches;

	# Create a generator with regex and optional length
	my $gen = Data::Random::String::Matches->new(qr/[A-Z]{3}\d{4}/, 7);

	# Generate a matching string
	my $str = $gen->generate();
	print $str;  # e.g., "XYZ1234"

	# Alternation
	my $gen2 = Data::Random::String::Matches->new(qr/(cat|dog|bird)/);
	my $animal = $gen2->generate_smart();  # "cat", "dog", or "bird"

	# Backreferences
	my $gen3 = Data::Random::String::Matches->new(qr/(\w{3})-\1/);
	my $str3 = $gen3->generate_smart();  # e.g., "abc-abc"

	# Groups and quantifiers
	my $gen4 = Data::Random::String::Matches->new(qr/(ha){2,4}/);
	my $laugh = $gen4->generate_smart();  # "haha", "hahaha", or "hahahaha"

	# Unicode
	$gen = Data::Random::String::Matches->new(qr/\p{L}{5}/);

	# Named captures
	$gen = Data::Random::String::Matches->new(qr/(?<year>\d{4})-\k<year>/);

	# Possessive
	$gen = Data::Random::String::Matches->new(qr/\d++[A-Z]/);

	# Lookaheads
	$gen = Data::Random::String::Matches->new(qr/\d{3}(?=[A-Z])/);

	# Combined
	$gen = Data::Random::String::Matches->new(
		qr/(?<prefix>\p{Lu}{2})\d++\k<prefix>(?=[A-Z])/
	);

	# Consistency with Legacy software
	print Data::Random::String::Matches->create_random_string(length => 3, regex => '\d{3}'), "\n";

=head1 DESCRIPTION

This module generates random strings that match a given regular expression pattern.
It parses the regex pattern and intelligently builds matching strings, supporting
a wide range of regex features.

=head1 SUPPORTED REGEX FEATURES

=head2 Character Classes

=over 4

=item * Basic classes: C<[a-z]>, C<[A-Z]>, C<[0-9]>, C<[abc]>

=item * Negated classes: C<[^a-z]>

=item * Ranges: C<[a-zA-Z0-9]>

=item * Escape sequences in classes: C<[\d\w]>

=item * POSIX classes: C<[[:digit:]]>, C<[[:^alpha:]]>

=item * Punctuation, a C<-> at either end and a C<]> at the start are literal, as in C<[!#.]>, C<[a-]> and C<[]a]>

=item * C<[\b]> is a backspace

=item * Negated classes, and C<\D>, C<\W> and C<\S>, give printable ASCII characters where the class allows any

=back

=head2 Escape Sequences

=over 4

=item * C<\d> - digit [0-9]

=item * C<\w> - word character [a-zA-Z0-9_]

=item * C<\s> - whitespace

=item * C<\D> - non-digit

=item * C<\W> - non-word character

=item * C<\S> - non-whitespace

=item * C<\b>, C<\B> - word boundary and non-boundary

=item * C<\A>, C<\z>, C<\Z> - start and end of string, C<\Z> also allowing a final newline

=item * C<\x41>, C<\x{263A}> - characters given in hexadecimal

=item * C<\t>, C<\n>, C<\r> - tab, newline, carriage return

=item * C<\p{L}>, C<\p{Lu}>, C<\p{Ll}>, C<\p{N}>, C<\p{Nd}>, C<\p{P}>, C<\p{S}>, C<\p{Z}> - Unicode properties

=back

=head2 Quantifiers

=over 4

=item * C<{n}> - exactly n times

=item * C<{n,m}> - between n and m times

=item * C<{n,}> - n or more times (n to n+4 times)

=item * C<{,n}> - up to n times, from Perl 5.34

=item * C<+> - one or more (1-5 times)

=item * C<*> - zero or more (0-5 times)

=item * C<?> - zero or one

=item * C<++>, C<*+>, C<?+>, C<{n,m}+> - possessive quantifiers

=item * C<+?>, C<*?>, C<??>, C<{n,m}?> - lazy quantifiers

=back

From Perl 5.34 there may be blanks within the braces, as in C<a{ 1, 3 }>.
Braces which do not form a quantifier, such as those in C<a{x}>, are literal characters,
but a pattern or group cannot start with one.

=head2 Grouping and Alternation

=over 4

=item * C<(...)> - capturing group

=item * C<(?:...)> - non-capturing group

=item * C<(?E<gt>...)> - atomic group

=item * C<(?i)> - inline case insensitivity. Strings use the case written in the pattern

=item * C<|> - alternation (e.g., C<cat|dog|bird>)

=item * C<< (?<name>...) >> - named capturing group

=item * C<\1> to C<\9> - backreferences, with groups numbered by their opening parenthesis

=item * C<\g1>, C<\g{1}> - backreferences, and C<\g{-1}> counting back from the latest group

=item * C<< \k<name> >>, C<\k{name}>, C<\k'name'>, C<\g{name}> - named backreference

=item * Backreferences may be quantified, as in C<(a)\1{2}>

=item * Groups and alternations may be nested, an alternative may be empty, and alternation need not be within a group

=item * Each repetition of a group is generated separately, so C<(a|b){3}> can give C<aba>.
A backreference to the group is to its last repetition

=item * Groups in alternatives which are not chosen still take a number

=item * A group which is left out captures nothing, so with C<(a)?\1> it is always included

=back

=head2 Lookaheads and Lookbehinds

C<(?=...)>, C<(?!...)>, C<(?<=...)> and C<(?<!...)> are supported.
Generated strings match the regex, and are accepted by C<validate()>.

=over 4

=item * A lookahead at the end of the pattern, or a lookbehind at the start,
needs text next to the match, so that text is included in the string.
C<qr/\d{3}(?=[A-Z])/> generates strings such as C<123A>,
and C<qr/(?<=\$)\d{2}/> strings such as C<$42>.
C<validate()> requires that text too.

=item * Elsewhere they restrict what may be generated,
as in C<qr/^(?!000)\d{3}$/>.
Candidates are generated until one matches.

=back

=head2 Other

=over 4

=item * C<.> - any character (printable ASCII, excluding the space)

=item * Literal characters

=item * C<^> and C<$> anchors (stripped during parsing)

=item * The C</x> and C</xx> modifiers, and the inline C<(?x)> flag: the whitespace and comments which they allow generate nothing

=back

=head1 LIMITATIONS

=over 4

=item * Lookarounds are satisfied by trial and error,
so a very restrictive one, such as C<qr/(?=XYZ)\w{3}/>,
can fail after the maximum number of attempts.
Only a lookbehind at the very start, or a lookahead at the very end,
of the pattern or of one of its top level alternatives adds text;
one inside a group does not.

=item * Negated Unicode properties (C<\P{...}>) are not supported

=item * Other Unicode properties are treated as ASCII letters

=item * Some complex nested patterns may not work correctly with smart parsing

=back

=head1 EXAMPLES

	# Email-like pattern
	my $gen = Data::Random::String::Matches->new(qr/[a-z]+@[a-z]+\.com/);

	# API key pattern
	my $gen = Data::Random::String::Matches->new(qr/^AIza[0-9A-Za-z_-]{35}$/);

	# Phone number
	my $gen = Data::Random::String::Matches->new(qr/\d{3}-\d{3}-\d{4}/);

	# Repeated pattern
	my $gen = Data::Random::String::Matches->new(qr/(\w{4})-\1/);

=head1 METHODS

=head2 new($regex, $length)

Creates a new generator. C<$regex> can be a compiled regex (qr//) or a string.
C<$length> is optional and defaults to 10 (used for fallback generation).

=head3 MESSAGES

=over 4

=item * C<Regex pattern is required> - C<$regex> is not defined

=item * A string which is not a valid regex dies with the error from Perl

=back

=head3 API SPECIFICATION

=head4 Input

    # Compatible with Params::Validate::Strict:
    {
        regex  => { type => [ 'string', 'regex' ] },
        length => { type => 'integer', min => 1, optional => 1, default => 10 },
    }
    # Passed by position: new($regex, $length)

=head4 Output

    # Compatible with Return::Set:
    { type => 'object', isa => 'Data::Random::String::Matches' }

=cut

sub new {
	my ($class, $regex, $length) = @_;

	croak 'Regex pattern is required' unless defined $regex;

	# Convert string to regex if needed
	my $regex_obj = ref($regex) eq 'Regexp' ? $regex : qr/$regex/;

	my $self = {
		regex	 => $regex_obj,
		regex_str => "$regex",
		length	=> $length || 10,
	};

	bless $self, $class;
	$self->_prepare_pattern();

	return $self;
}

# Work out what to parse, and what generated strings must be checked against
sub _prepare_pattern {
	my $self = $_[0];

	# Remove regex delimiters and modifiers, e.g. (?^:...) or (?^i:...)
	my ($flags, $body) = "$self->{regex}" =~ /^\(\?(\^?[a-z-]*):(.*)\)$/s;

	# Whitespace and comments allowed by the x flag are removed before parsing.
	# A copy of the whole pattern without them is kept for guesses and analysis
	my ($on) = $flags =~ /^\^?([a-z]*)/;
	my $stripped = $self->_strip_extended($body, ($on =~ tr/x//));
	$self->{plain_str} = $self->{regex_str};
	if ($stripped ne $body) {
		$body = $stripped;
		$self->{plain_str} = $self->{regex_str} eq "$self->{regex}" ? "(?$flags:$body)" : $body;
	}

	# Lookarounds, \b, \B, \A, \z, \Z, atomic groups and inline flags restrict
	# what can be generated
	$self->{has_assertion} = $body =~ /\(\?(?:<?[=!]|>|\^?[a-z-]*\))|\\[bBAzZ]/ ? 1 : 0;
	$self->{parse_str} = $body;
	$self->{full_regex} = $self->{regex};

	return unless $self->{has_assertion};

	my $expanded = join('|', map { $self->_consume_edge_lookarounds($_) } $self->_split_alternatives($body));
	if ($expanded ne $body) {
		$self->{parse_str} = $expanded;
		$self->{full_regex} = qr/(?$flags:$expanded)/;
	}
}

# Remove the whitespace and comments which the x flag allows.  $level is the
# number of x flags in force; with two, blanks in classes are also ignored
sub _strip_extended {
	my ($self, $pattern, $level) = @_;

	my $result = '';
	my @outer;	# The levels outside of the groups we are within

	pos($pattern) = 0;
	while (pos($pattern) < length($pattern)) {
		if ($pattern =~ /\G(\(\?#[^)]*\))/gc) {
			$result .= $1 unless $level;
		} elsif ($pattern =~ /\G(\(\?(\^?)([a-z]*)(?:-([a-z]*))?([:)]))/gc) {
			my ($text, $reset, $set, $unset, $end) = ($1, $2, $3, $4 // '', $5);
			push @outer, $level if $end eq ':';
			$level = 0 if $reset || $unset =~ /x/;
			$level = ($set =~ tr/x//) if $set =~ /x/;
			$result .= $text;
		} elsif ($pattern =~ /\G\(/gc) {
			push @outer, $level;
			$result .= '(';
		} elsif ($pattern =~ /\G\)/gc) {
			$level = pop(@outer) if @outer;
			$result .= ')';
		} elsif ($level > 1 && $pattern =~ /\G(\[[ \t]*\^?[ \t]*\]?(?:\\.|\[:\^?\w+:\]|[^\]\\])*\])/gcs) {
			my $class = $1;
			$class =~ s/(\\.)|[ \t]+/$1 \/\/ ''/ges;
			$result .= $class;
		} elsif ($pattern =~ /\G(\[\^?\]?(?:\\.|\[:\^?\w+:\]|[^\]\\])*\])/gcs) {
			$result .= $1;
		} elsif ($pattern =~ /\G(\\[xpPgkNo]\{[^}]*\})/gc) {
			$result .= $1;
		} elsif ($level && $pattern =~ /\G\\(?:g(-?\d+)|([1-9])(?!\d))/gc) {
			# Braces stop a following digit from joining on
			$result .= '\\g{' . ($1 // $2) . '}';
		} elsif ($level && $pattern =~ /\G\\x([0-9A-Fa-f]{0,2})/gc) {
			$result .= "\\x{$1}";
		} elsif ($pattern =~ /\G(\\.)/gcs) {
			$result .= $1;
		} elsif ($level && $pattern =~ /\G(?:[\t\n\x0B\f\r \x{85}\x{200E}\x{200F}\x{2028}\x{2029}]+|#[^\n]*)/gc) {
			next;
		} elsif ($level && $pattern =~ /\G($braces)/gc) {
			$result .= $1;
		} elsif ($level && $pattern =~ /\G\{/gc) {
			# Not a quantifier, even if removing space would make it look like one
			$result .= '\\{';
		} else {
			$pattern =~ /\G(.)/gcs;
			$result .= $1;
		}
	}

	return $result;
}

# A lookbehind at the start, or a lookahead at the end, asks for text outside
# of the match, so turn it into an ordinary group to include that text
sub _consume_edge_lookarounds {
	my ($self, $branch) = @_;

	$branch =~ s/^((?:\\A|\(\?\^?[a-z-]*\))*)\(\?<=/$1(?:/;

	# Find where the group which ends the branch starts, if there is one
	my @tokens = $self->_tokenize($branch);
	my (@open, $last_start);
	my $offset = 0;

	for my $i (0 .. $#tokens) {
		if ($tokens[$i] eq '(') {
			push @open, $offset;
		} elsif ($tokens[$i] eq ')') {
			my $start = pop @open;
			$last_start = $start if $i == $#tokens;
		}
		$offset += length($tokens[$i]);
	}

	if (defined($last_start) && substr($branch, $last_start, 3) eq '(?=') {
		substr($branch, $last_start, 3) = '(?:';
	}

	return $branch;
}

# Does the whole string match the pattern?
sub _matches {
	my ($self, $string) = @_;

	my $regex = $self->{full_regex};

	# \A and \z rather than ^ and $, which would allow a trailing newline
	return $string =~ /\A$regex\z/ unless $self->{has_assertion};

	return $string =~ /\A$regex\z/ && $string =~ $self->{regex};
}

=head2 generate($max_attempts)

Generates a random string matching the regex. First tries smart parsing, then
falls back to brute force if needed. Tries up to C<$max_attempts> times
(default 1000) before croaking.

=head3 MESSAGES

=over 4

=item * C<Failed to generate matching string after %d attempts. Pattern: %s>

=item * With the environment variable C<DEBUG_REGEX_GEN> set, a warning says why smart parsing failed

=back

=head3 API SPECIFICATION

=head4 Input

    # Compatible with Params::Validate::Strict:
    {
        max_attempts => { type => 'integer', min => 1, optional => 1, default => 1000 },
    }
    # Passed by position

=head4 Output

    # Compatible with Return::Set:
    { type => 'string' }

=cut

sub generate {
	my ($self, $max_attempts) = @_;
	$max_attempts //= 1000;

	my $length = $self->{length};

	# First try the smart approach.  Lookarounds, and backreferences to
	# groups which were left out, are satisfied by trying again
	my $str;

	for (1 .. ($max_attempts || 1)) {
		$str = eval { $self->_build_from_pattern() };
		return $str if defined $str && $self->_matches($str);
		last unless $self->{has_assertion} || $self->{unset_backref};
	}

	# If smart approach failed, show warning in debug mode
	if ($ENV{DEBUG_REGEX_GEN} && $@) {
		warn "Smart generation failed: $@";
	}

	# Fall back to brute force with character set matching
	for (1 .. $max_attempts) {
		$str = $self->_random_string_smart($length);
		return $str if $self->_matches($str);
	}

	croak "Failed to generate matching string after $max_attempts attempts. Pattern: $self->{regex_str}";
}

sub _random_string_smart {
	my ($self, $len) = @_;

	my $regex_str = $self->{plain_str};

	# Detect common patterns and generate appropriate characters
	my @chars;

	if ($regex_str =~ /\\d/ || $regex_str =~ /\[0-9\]/ || $regex_str =~ /\[\^[^\]]*[A-Za-z]/) {
		# Digit patterns
		@chars = ('0'..'9');
	} elsif ($regex_str =~ /\[A-Z\]/ || $regex_str =~ /\[A-Z[^\]]*\]/) {
		# Uppercase patterns
		@chars = ('A'..'Z');
	} elsif ($regex_str =~ /\[a-z\]/ || $regex_str =~ /\[a-z[^\]]*\]/) {
		# Lowercase patterns
		@chars = ('a'..'z');
	} elsif ($regex_str =~ /\\w/ || $regex_str =~ /\[a-zA-Z0-9_\]/) {
		# Word characters
		@chars = ('a'..'z', 'A'..'Z', '0'..'9', '_');
	} else {
		# Default to printable ASCII
		@chars = map { chr($_) } (33 .. 126);
	}

	my $str = '';
	$str .= $chars[int(rand(@chars))] for (1 .. $len);

	return $str;
}

=head2 generate_smart()

Parses the regex and builds a matching string directly. Faster and more reliable
than brute force, but may not handle all edge cases.
A backreference to a group which was left out, as can happen with C<(a)?\1>,
cannot match, so it tries again, up to 1000 times.
For patterns with lookarounds, word boundaries, C<\A>, C<\z>, C<\Z>, atomic groups
or inline flags it tries up to 1000 times to build a string which
matches, then croaks.

=head3 MESSAGES

=over 4

=item * C<Failed to generate matching string after 1000 attempts. Pattern: %s>

=item * C<Backreference %s used before group defined>, or C<Named backreference %s used before group defined>

=item * C<Unmatched [>, C<Unmatched (> or C<Quantifier '%s' without preceding element> - the pattern could not be parsed

=back

=head3 API SPECIFICATION

=head4 Input

    # Compatible with Params::Validate::Strict:
    {}

=head4 Output

    # Compatible with Return::Set:
    { type => 'string' }

=cut

sub generate_smart {
	my $self = $_[0];

	my $max_attempts = 1000;
	my $error;

	for (1 .. $max_attempts) {
		my $str = eval { $self->_build_from_pattern() };
		if (defined $str) {
			return $str if !$self->{has_assertion} || $self->_matches($str);
			undef $error;
		} else {
			$error = $@;
			die $error unless $self->{unset_backref};
		}
	}

	die $error if $error;
	croak "Failed to generate matching string after $max_attempts attempts. Pattern: $self->{regex_str}";
}

=head2 generate_many($count, $unique)

Generates multiple random strings matching the regex.

    my @strings = $gen->generate_many(10);           # 10 strings (may have duplicates)
    my @strings = $gen->generate_many(10, 1);        # 10 unique strings
    my @strings = $gen->generate_many(10, 'unique'); # 10 unique strings

    # Generate until you have 1000 unique codes
    my $gen = Data::Random::String::Matches->new(qr/[A-Z]{3}\d{4}/);
    my @codes = $gen->generate_many(1000, 'unique');

Parameters:

=over 4

=item * C<$count> - Number of strings to generate (required, must be positive)

=item * C<$unique> - If true, ensures all generated strings are unique. May return fewer
than C<$count> strings if uniqueness cannot be achieved within reasonable attempts.
Accepts any true value (1, 'unique', etc.)
Up to 100 strings are generated for each one requested.

=back

Returns: List of generated strings, in the order they were generated.
In scalar context, the number of strings.

=head3 MESSAGES

=over 4

=item * C<Count must be a positive integer>

=item * C<Only generated %d unique strings out of %d requested> - a warning; the strings which were found are returned

=item * Any message from C<generate()>

=back

=head3 API SPECIFICATION

=head4 Input

    # Compatible with Params::Validate::Strict:
    {
        count  => { type => 'integer', min => 1 },
        unique => { type => 'boolean', optional => 1, default => 0 },
    }
    # Passed by position

=head4 Output

    # Compatible with Return::Set:
    # Returned as a list: this describes [ $gen->generate_many($count) ]
    { type => 'arrayref', element_type => 'string' }

=cut

sub generate_many {
	my ($self, $count, $unique) = @_;

	croak 'Count must be a positive integer' unless defined $count && $count =~ /\A[0-9]+\z/ && $count > 0;

	my @results;

	if ($unique) {
		# Generate unique strings
		my %seen;
		my $attempts = 0;
		my $max_attempts = $count * 100;	# Reasonable limit

		# Keep the order of generation, since the order of hash keys would
		# differ each time, even with the same seed
		while (@results < $count && $attempts < $max_attempts) {
			my $str = $self->generate();
			push @results, $str unless $seen{$str}++;
			$attempts++;
		}

		if (@results < $count) {
			carp 'Only generated ', scalar(@results), " unique strings out of $count requested";
		}
	} else {
		# Generate any strings (may have duplicates)
		push @results, $self->generate() for (1 .. $count);
	}

	return @results;
}

=head2 get_seed()

Gets the random seed for reproducible generation.
Returns C<undef> if C<set_seed()> has not been called on this object.

=head3 API SPECIFICATION

=head4 Input

    # Compatible with Params::Validate::Strict:
    {}

=head4 Output

    # Compatible with Return::Set:
    { type => 'integer', optional => 1 }  # undef until set_seed() is called

=cut

sub get_seed {
	my $self = $_[0];

	return $self->{seed};
}

=head2 set_seed($seed)

Sets the random seed for reproducible generation,
and returns the object so that calls can be chained.
Any defined value, including 0, may be used.
This calls C<srand()>, so it also affects every other use of Perl's random number generator.

  my $str = $gen->set_seed(42)->generate();

=head3 MESSAGES

=over 4

=item * C<Seed must be defined>

=back

=head3 API SPECIFICATION

=head4 Input

    # Compatible with Params::Validate::Strict:
    {
        seed => { type => 'integer' },
    }
    # set_seed($seed), set_seed(seed => $seed) or set_seed({ seed => $seed })

=head4 Output

    # Compatible with Return::Set:
    { type => 'object', isa => 'Data::Random::String::Matches' }  # for chaining

=cut

sub set_seed {
	my $self = shift;
	my $params = Params::Get::get_params('seed', \@_);
	my $seed = $params->{'seed'};

	croak 'Seed must be defined' unless defined $seed;

	srand($seed);
	$self->{seed} = $seed;

	return $self;
}

=head2 suggest_simpler_pattern()

Analyzes patterns and suggests improvements.

  my $suggestion = $gen->suggest_simpler_pattern();

  if ($suggestion) {
    print "Reason: $suggestion->{reason}\n";
    print "Better pattern: $suggestion->{pattern}\n" if $suggestion->{pattern};
    print "Tips:\n";
    print "  - $_\n" for @{$suggestion->{tips}};
  }

Returns C<undef> if there is nothing to suggest, otherwise a reference to a hash with these keys:

=over 4

=item * C<reason> - why the suggestion is made

=item * C<tips> - a reference to an array of advice

=item * C<pattern> - a replacement pattern, or C<undef> where none can be offered

=back

Only the first of these which applies is reported:

=over 4

=item * A very complex pattern. No replacement

=item * Backreferences. No replacement

=item * A range C<{n,m}> more than 10 wide. The replacement uses the midpoint

=item * More than 10 alternatives. No replacement

=item * A group of three single letters, such as C<(a|b|c)>. The replacement is a class, C<[abc]>

=item * Lookarounds. Those at the edges are replaced by ordinary groups; for others there is no replacement

=item * C<\p{L}>. The replacement is C<[A-Za-z]>

=item * A run of 20 or more literal letters. No replacement

=back

Apart from the one for lookarounds, a replacement does not generate the same set of strings.

=head3 API SPECIFICATION

=head4 Input

    # Compatible with Params::Validate::Strict:
    {}

=head4 Output

    # Compatible with Return::Set:
    # undef if there is nothing to suggest, otherwise
    {
        type   => 'hashref',
        schema => {
            pattern => { type => 'string', optional => 1 },  # may be undef
            reason  => { type => 'string' },
            tips    => { type => 'arrayref' },
        },
    }

=cut

sub suggest_simpler_pattern {
	my $self = $_[0];

	my $pattern = $self->{plain_str};
	my $info = $self->pattern_info();

	# Check for patterns that are too complex
	if ($info->{complexity} eq 'very_complex') {
		return {
			pattern => undef,
			reason  => 'Pattern is very complex. Consider breaking it into multiple simpler patterns.',
			tips    => [
				'Split alternations into separate generators',
				'Avoid deeply nested groups',
				'Use fixed-length patterns when possible',
			],
		};
	}

	# Suggest removing unnecessary backreferences
	if ($info->{features}{has_backreferences}) {
		# Can't automatically simplify backreferences, but can suggest
		return {
			pattern => undef,
			reason  => 'Backreferences add complexity. Consider if you really need repeated groups.',
			tips    => [
				'If the repeated part doesn\'t need to match, use two separate patterns',
				'For validation, backreferences are great; for generation, they limit variation',
			],
		};
	}

	# Suggest fixed quantifiers instead of ranges
	if ($pattern =~ /\{(\d+),(\d+)\}/) {
		my ($min, $max) = ($1, $2);
		if ($max - $min > 10) {
			my $mid = int(($min + $max) / 2);
			my $simpler = $pattern;
			$simpler =~ s/\{\d+,\d+\}/\{$mid\}/;
			return {
				pattern => $simpler,
				reason  => "Large quantifier range {$min,$max} creates high variability. Consider fixed length {$mid}.",
				tips    => [
					'Fixed lengths are faster to generate',
					'If you need variety, generate multiple patterns with different fixed lengths',
				],
			};
		}
	}

	# Suggest limiting alternations
	if ($info->{features}{has_alternation}) {
		my @alts = split /\|/, $pattern;
		if (@alts > 10) {
			return {
				pattern => undef,
				reason  => 'Too many alternations (' . scalar(@alts) . '). Consider splitting into multiple patterns.',
				tips    => [
					'Create separate generators for different alternatives',
					'Group similar patterns together',
					'Use character classes [abc] instead of (a|b|c)',
				],
			};
		}

		# Check if alternations could be a character class
		if ($pattern =~ /\(([a-zA-Z])\|([a-zA-Z])\|([a-zA-Z])\)/) {
			my $chars = join('', $1, $2, $3);
			my $simpler = $pattern;
			$simpler =~ s/\([a-zA-Z]\|[a-zA-Z]\|[a-zA-Z]\)/[$chars]/;
			return {
				pattern => $simpler,
				reason  => 'Single-character alternations can be simplified to character classes.',
				tips    => [
					'Use [abc] instead of (a|b|c)',
					'Character classes are faster to process',
				],
			};
		}
	}

	# Lookarounds
	if ($info->{features}{has_lookahead} || $info->{features}{has_lookbehind}) {
		my $kind = join(' and ',
			($info->{features}{has_lookahead} ? 'lookaheads' : ()),
			($info->{features}{has_lookbehind} ? 'lookbehinds' : ()));

		# Lookarounds at the edges can be written as ordinary groups.  There
		# is no equivalent for any others, which are still there afterwards
		if ($self->{parse_str} !~ /\(\?<?[=!]/) {
			my ($flags) = "$self->{regex}" =~ /^\(\?(\^?[a-z-]*):/;
			my $simpler = $self->{parse_str};
			$simpler = "(?$flags:$simpler)" if $pattern =~ /^\(\?\^/;

			return {
				pattern => $simpler,
				reason  => "The $kind at the edge of the pattern can be written as ordinary groups.",
				tips    => [
					'The replacement pattern generates the same strings',
					'Keep the original if you need to match only the part outside the lookaround',
				],
			};
		}

		return {
			pattern => undef,
			reason  => "The $kind restrict what may be generated, so candidates are tried until one matches.",
			tips    => [
				'Write what is wanted directly where you can, to avoid retries',
				'Removing a lookaround would change which strings are generated',
			],
		};
	}

	# Check for Unicode when ASCII would work
	if ($info->{features}{has_unicode} && $pattern =~ /\\p\{L\}/) {
		my $simpler = $pattern;
		$simpler =~ s/\\p\{L\}/[A-Za-z]/g;
		return {
			pattern => $simpler,
			reason  => 'Unicode \\p{L} can be simplified to [A-Za-z] if you only need ASCII letters.',
			tips    => [
				'ASCII patterns are faster',
				'Only use Unicode if you need non-ASCII characters',
			],
		};
	}

	# Check for overly long fixed strings
	if ($pattern =~ /([a-zA-Z]{20,})/) {
		return {
			pattern => undef,
			reason  => 'Pattern contains very long fixed literal strings. Consider if you need such specific patterns.',
			tips    => [
				'Use variables instead of long literals',
				'Break into smaller patterns',
			],
		};
	}

	# Pattern seems reasonable
	return undef;
}

=head2 validate($string)

Checks if a string matches the pattern without generating.
The whole string must match: a trailing newline is not ignored.
Returns 1 if it does, otherwise 0.

  if ($gen->validate('1234')) {
    print "Valid!\n";
  }

=head3 MESSAGES

=over 4

=item * C<String must be defined>

=back

=head3 API SPECIFICATION

=head4 Input

    # Compatible with Params::Validate::Strict:
    {
        string => { type => 'string' },
    }
    # validate($string), validate(string => $string) or validate({ string => $string })

=head4 Output

    # Compatible with Return::Set:
    { type => 'boolean' }

=cut

sub validate {
	my $self = shift;
	my $params = Params::Get::get_params('string', \@_);
	my $string = $params->{'string'};

	croak('String must be defined') unless defined $string;

	return $self->_matches($string) ? 1 : 0;
}

=head2 pattern_info()

Returns detailed information about the pattern.

  my $info = $gen->pattern_info();
  print "Complexity: $info->{complexity}\n";
  print "Min length: $info->{min_length}\n";
  print "Has Unicode: ", $info->{features}{has_unicode} ? "Yes" : "No", "\n";

The result is a reference to a hash with these keys:

=over 4

=item * C<pattern> - the pattern, as a string

=item * C<min_length>, C<max_length> - the shortest and longest strings which would be generated

=item * C<estimated_length> - midway between the two, rounded down

=item * C<features> - a reference to a hash of the flags below, each 1 or 0

=item * C<complexity> - C<simple>, C<moderate>, C<complex> or C<very_complex>, from the length of the pattern and its features

=back

The flags are:

=over 4

=item * C<has_alternation>

=item * C<has_backreferences>

=item * C<has_lookahead>, C<has_lookbehind>

=item * C<has_named_groups>

=item * C<has_possessive> - possessive quantifiers

=item * C<has_unicode> - Unicode properties, C<\p>

=back

The lengths are estimates.
They follow the repetition counts used for generation, so C<a+> is taken to be 1 to 5 characters.
The result is calculated once for each object, and the same reference is returned each time.

=head3 API SPECIFICATION

=head4 Input

    # Compatible with Params::Validate::Strict:
    {}

=head4 Output

    # Compatible with Return::Set:
    {
        type   => 'hashref',
        schema => {
            pattern          => { type => 'string' },
            min_length       => { type => 'integer' },
            max_length       => { type => 'integer' },
            estimated_length => { type => 'integer' },
            features         => { type => 'hashref' },  # has_* booleans
            complexity       => { type => 'string', memberof => [ 'simple', 'moderate', 'complex', 'very_complex' ] },
        },
    }

=cut

sub pattern_info {
	my $self = $_[0];

	return $self->{'_pattern_info_cache'} if $self->{'_pattern_info_cache'};

	my $pattern = $self->{'regex_str'};

	# Calculate approximate min/max lengths
	my ($min_len, $max_len) = $self->_estimate_length($self->{parse_str});

	# Detect pattern features.  Escapes and classes are replaced in a copy
	# of the pattern, so that what is within them is not mistaken for syntax
	my @tokens = $self->_tokenize($self->{plain_str});
	my $syntax = join('', map { /\A\\[pxgkN]\z/ ? "\x01" : length($_) > 1 ? 'x' : $_ } @tokens);
	$syntax =~ s/\x01(?:\{[^}]*\})?/x/g;	# \p{L} and \x{12} are not quantified atoms

	my %features = (
		has_alternation     => ($syntax =~ /\|/ ? 1 : 0),
		has_backreferences  => ((grep { /\A\\[1-9gk]\z/ } @tokens) ? 1 : 0),
		has_unicode         => ((grep { /\A(?:\\p\z|\[.*\\p\{)/s } @tokens) ? 1 : 0),
		has_lookahead       => ($syntax =~ /\(\?[=!]/ ? 1 : 0),
		has_lookbehind      => ($syntax =~ /\(\?<[=!]/ ? 1 : 0),
		has_named_groups    => ($syntax =~ /\(\?(?:P?<(?![=!])|')/ ? 1 : 0),
		has_possessive      => ($syntax =~ /(?:[+*?]|$braces)\+/ ? 1 : 0),
	);

	my $info = {
		pattern             => $pattern,
		min_length          => $min_len,
		max_length          => $max_len,
		estimated_length    => int(($min_len + $max_len) / 2),
		features            => \%features,
		complexity          => $self->_calculate_complexity(\%features, $self->{plain_str}),
	};

	$self->{'_pattern_info_cache'} = $info;

	return $info;
}

# The shortest and longest strings which generation would give for a pattern.
# $groups holds the lengths of the groups seen so far, for backreferences
sub _estimate_length {
	my ($self, $pattern, $groups) = @_;

	$groups //= { count => 0 };

	my @ranges = map { [ $self->_sequence_length($_, $groups) ] } $self->_split_alternatives($pattern);

	my ($min, $max) = @{$ranges[0]};
	for my $range (@ranges) {
		$min = $range->[0] if $range->[0] < $min;
		$max = $range->[1] if $range->[1] > $max;
	}

	return ($min, $max);
}

# As _estimate_length, for a pattern with no alternation outside of groups
sub _sequence_length {
	my ($self, $pattern, $groups) = @_;

	my ($min, $max) = (0, 0);

	pos($pattern) = 0;
	while (pos($pattern) < length($pattern)) {
		my @atom = (1, 1);	# Most things are one character

		if ($pattern =~ /\G(?=\()/gc) {
			my $start = pos($pattern);
			my $end = $self->_find_matching_paren($pattern, $start);
			last if $end == -1;

			@atom = $self->_group_length(substr($pattern, $start + 1, $end - $start - 1), $groups);
			pos($pattern) = $end + 1;
		} elsif ($pattern =~ /\G\\([1-9])/gc) {
			@atom = @{$groups->{$1} // [ 0, 0 ]};
		} elsif ($pattern =~ /\G\\g(?:\{\s*(-?\d+)\s*\}|(-?\d+))/gc) {
			my $number = $1 // $2;
			$number += $groups->{count} + 1 if $number < 0;
			@atom = @{$groups->{$number} // [ 0, 0 ]};
		} elsif ($pattern =~ /\G\\[kg](?:<\s*(\w+)\s*>|\{\s*(\w+)\s*\}|'(\w+)')/gc) {
			@atom = @{$groups->{'name ' . ($1 // $2 // $3)} // [ 0, 0 ]};
		} elsif ($pattern =~ /\G(?:\\[bBAzZ]|[\^\$])/gc) {
			@atom = (0, 0);
		} elsif ($pattern !~ /\G\\[pP](?:\{[^}]*\}|\w)/gc
		      && $pattern !~ /\G\\x(?:\{[^}]*\}|[0-9A-Fa-f]{0,2})/gc
		      && $pattern !~ /\G\\./gcs) {
			if ($pattern =~ /\G(?=\[)/gc && (my $end = $self->_find_matching_bracket($pattern, pos($pattern))) != -1) {
				pos($pattern) = $end + 1;
			} else {
				$pattern =~ /\G./gcs;
			}
		}

		# The same number of repetitions as _handle_quantifier chooses
		my ($least, $most, $length) = $self->_quantifier($pattern, pos($pattern));
		if (defined $length) {
			pos($pattern) += $length;
		} else {
			($least, $most) = (1, 1);
		}

		$min += $atom[0] * $least;
		$max += $atom[1] * $most;
	}

	return ($min, $max);
}

# The length of what is within a pair of parentheses
sub _group_length {
	my ($self, $content, $groups) = @_;

	# Comments and inline flags generate nothing
	return (0, 0) if $content =~ /^\?(?:#|\^?[a-z-]*$)/;

	# Nor do assertions that look ahead or behind, though groups in them are numbered
	if ($content =~ /^\?<?[=!]/) {
		$groups->{count} += $self->_count_captures($content);
		return (0, 0);
	}

	my ($number, $name);
	if ($content =~ s/^\?(?:P?<(\w+)>|'(\w+)')//) {
		$name = $1 // $2;
		$number = ++$groups->{count};
	} elsif ($content !~ s/^\?(?:\^?[a-z-]*:|>)//) {
		$number = ++$groups->{count};
	}

	my @range = $self->_estimate_length($content, $groups);

	$groups->{$number} = \@range if defined $number;
	$groups->{"name $name"} = \@range if defined $name;

	return @range;
}

sub _calculate_complexity {
	my ($self, $features, $pattern) = @_;

	my $score = 0;

	# Base complexity from pattern length
	$score += length($pattern) / 10;

	# Add complexity for features
	$score += 2 if $features->{has_alternation};
	$score += 3 if $features->{has_backreferences};
	$score += 2 if $features->{has_unicode};
	$score += 2 if $features->{has_lookahead};
	$score += 2 if $features->{has_lookbehind};
	$score += 1 if $features->{has_named_groups};
	$score += 1 if $features->{has_possessive};

	# Classify
	return 'simple'   if $score < 3;
	return 'moderate' if $score < 7;
	return 'complex'  if $score < 12;
	return 'very_complex';
}

sub _build_from_pattern {
	my $self = $_[0];

	# Reset backreferences for each generation
	$self->{backrefs} = {};
	$self->{named_refs} = {};
	$self->{group_counter} = 0;
	$self->{unset_backref} = 0;

	return $self->_handle_alternation($self->{parse_str});
}

sub _parse_sequence {
	my ($self, $pattern) = @_;

	my $result = '';
	my $i = 0;
	my $len = length($pattern);

	while ($i < $len) {
		my $char = substr($pattern, $i, 1);

		if ($char eq '\\') {
			# Escape sequence
			$i++;
			my $next = substr($pattern, $i, 1);

			if ($next =~ /[1-9]/
			    || ($next eq 'g' && substr($pattern, $i+1) =~ /^(\{\s*(-?\d+)\s*\}|(-?\d+))/)) {
				# Numbered backreference \1, \g1, \g{1} or \g{-1}
				my ($ref_num, $end) = ($next, $i);
				if ($next eq 'g') {
					$ref_num = defined($2) ? $2 : $3;
					$end += length($1);
				}
				my $description = 'Backreference \\' . substr($pattern, $i, $end - $i + 1);

				# A negative number counts back from the last group opened
				$ref_num += $self->{group_counter} + 1 if $ref_num < 0;

				my ($generated, $new_i) = $self->_handle_quantifier($pattern, $end, sub {
					$self->_backref($self->{backrefs}, $ref_num, $description);
				});
				$result .= $generated;
				$i = $new_i;
			} elsif (($next eq 'k' && substr($pattern, $i+1) =~ /^(<\s*([^\W\d]\w*)\s*>|\{\s*([^\W\d]\w*)\s*\})/)
			    || ($next eq 'g' && substr($pattern, $i+1) =~ /^(\{\s*()([^\W\d]\w*)\s*\})/)
			    || ($next eq 'k' && substr($pattern, $i+1) =~ /^('()([^\W\d]\w*)')/)) {
				# Backreference by name, in angle brackets, braces or quotes
				my $end = $i + length($1);
				my $name = $2 || $3;
				my ($generated, $new_i) = $self->_handle_quantifier($pattern, $end, sub {
					$self->_backref($self->{named_refs}, $name, "Named backreference \\$next\{$name}");
				});
				$result .= $generated;
				$i = $new_i;
			} elsif ($next eq 'p' && substr($pattern, $i+1, 1) eq '{') {
				# Unicode property \p{L}, \p{N}, etc.
				my $end = index($pattern, '}', $i+2);
				my $prop = substr($pattern, $i+2, $end-$i-2);
				my ($generated, $new_i) = $self->_handle_quantifier($pattern, $end, sub {
					$self->_unicode_property_char($prop);
				});
				$result .= $generated;
				$i = $new_i;
			} elsif ($next eq 'd') {
				my ($generated, $new_i) = $self->_handle_quantifier($pattern, $i, sub { int(rand(10)) });
				$result .= $generated;
				$i = $new_i;
			} elsif ($next eq 'w') {
				my ($generated, $new_i) = $self->_handle_quantifier($pattern, $i, sub {
					my @chars = ('a'..'z', 'A'..'Z', '0'..'9', '_');
					$chars[int(rand(@chars))];
				});
				$result .= $generated;
				$i = $new_i;
			} elsif ($next eq 's') {
				my ($generated, $new_i) = $self->_handle_quantifier($pattern, $i, sub { ' ' });
				$result .= $generated;
				$i = $new_i;
			} elsif ($next eq 'D') {
				my ($generated, $new_i) = $self->_handle_quantifier($pattern, $i, sub {
					my @chars = map { chr($_) } grep { chr($_) !~ /\d/ } (33..126);
					$chars[int(rand(@chars))];
				});
				$result .= $generated;
				$i = $new_i;
			} elsif ($next eq 'W') {
				my ($generated, $new_i) = $self->_handle_quantifier($pattern, $i, sub {
					my @chars = map { chr($_) } grep { chr($_) !~ /\w/ } (33..126);
					$chars[int(rand(@chars))];
				});
				$result .= $generated;
				$i = $new_i;
			} elsif ($next eq 'S') {
				my @chars = $self->_escape_chars('S');
				my ($generated, $new_i) = $self->_handle_quantifier($pattern, $i, sub { $chars[int(rand(@chars))] });
				$result .= $generated;
				$i = $new_i;
			} elsif ($next =~ /^[bBAzZ]$/) {
				# Boundaries and anchors add nothing: the result is checked later
			} elsif ($next eq 'x' && substr($pattern, $i + 1) =~ /^(\{\s*([0-9A-Fa-f]*)\s*\}|([0-9A-Fa-f]{0,2}))/) {
				# Hexadecimal character, \x41 or \x{263A}
				my $literal = chr(hex(defined($2) ? $2 : $3));
				my ($generated, $new_i) = $self->_handle_quantifier($pattern, $i + length($1), sub { $literal });
				$result .= $generated;
				$i = $new_i;
			} else {
				# \t, \n, \r or an escaped literal
				my %controls = (t => "\t", n => "\n", r => "\r");
				my $literal = exists($controls{$next}) ? $controls{$next} : $next;
				my ($generated, $new_i) = $self->_handle_quantifier($pattern, $i, sub { $literal });
				$result .= $generated;
				$i = $new_i;
			}
			$i++;
		} elsif ($char eq '[') {
			# Character class
			my $end = $self->_find_matching_bracket($pattern, $i);
			croak 'Unmatched [' if $end == -1;

			my $class = substr($pattern, $i+1, $end-$i-1);
			my ($generated, $new_i) = $self->_handle_quantifier($pattern, $end, sub {
				$self->_random_from_class($class);
			});
			$result .= $generated;
			$i = $new_i + 1;
		} elsif ($char eq '(') {
			# Group - could be various types
			my $end = $self->_find_matching_paren($pattern, $i);
			croak 'Unmatched (' if $end == -1;

			my $group_content = substr($pattern, $i+1, $end-$i-1);

			# Inline flags such as (?i) add nothing: the result is checked later
			if ($group_content =~ /^\?\^?[a-z-]*$/) {
				$i = $end + 1;
				next;
			}

			# Check for special group types
			my $is_capturing = 1;
			my $is_lookahead = 0;
			my $is_lookbehind = 0;
			my $group_name = undef;

			if ($group_content =~ /^(\?\^?[a-z-]*:|\?>)/) {
				# Non-capturing group, including atomic groups and
				# embedded qr// objects
				$is_capturing = 0;
				$group_content = substr($group_content, length($1));
			} elsif ($group_content =~ /^\?<([^>]+)>/) {
				# Named capture (?<name>...)
				$group_name = $1;
				$group_content = substr($group_content, length($1) + 3);
			} elsif ($group_content =~ /^\?=/) {
				# Positive lookahead (?=...)
				$is_lookahead = 1;
				$is_capturing = 0;
				$group_content = substr($group_content, 2);
			} elsif ($group_content =~ /^\?!/) {
				# Negative lookahead (?!...)
				$is_lookahead = 1;
				$is_capturing = 0;
				$group_content = substr($group_content, 2);
			} elsif ($group_content =~ /^\?<=/) {
				# Positive lookbehind (?<=...)
				$is_lookbehind = 1;
				$is_capturing = 0;
				$group_content = substr($group_content, 3);
			} elsif ($group_content =~ /^\?<!/) {
				# Negative lookbehind (?<!...)
				$is_lookbehind = 1;
				$is_capturing = 0;
				$group_content = substr($group_content, 3);
			}

			# Lookaheads and lookbehinds are skipped: they add nothing to the
			# result, but any groups within them still take a number
			if ($is_lookahead || $is_lookbehind) {
				$self->{group_counter} += $self->_count_captures($group_content);
				$i = $end + 1;
				next;
			}

			# Groups are numbered by their opening parenthesis, so take
			# the number before parsing any nested groups
			my $group_num = $is_capturing ? ++$self->{group_counter} : undef;

			# Groups within this one are numbered from here
			my $before = $self->{group_counter};
			my $inner = $self->_count_captures($group_content);
			my @inner_names = $group_content =~ /\(\?<([^\W\d]\w*)>/g;

			# Called once for each repetition, so that each is chosen afresh.
			# A group which is left out captures nothing
			my $group = sub {
				$self->{group_counter} = $before;

				# Perl versions differ on whether inner captures from an earlier
				# repetition are kept, so don't rely on them
				delete @{$self->{backrefs}}{$before + 1 .. $before + $inner};
				delete @{$self->{named_refs}}{@inner_names};

				my $generated = $self->_handle_alternation($group_content);

				# Store backreference if capturing
				if ($is_capturing) {
					$self->{backrefs}{$group_num} = $generated;

					if (defined $group_name) {
						$self->{named_refs}{$group_name} = $generated;
					}
				}
				return $generated;
			};

			# Handle quantifier after group
			my ($final_generated, $new_i) = $self->_handle_quantifier($pattern, $end, $group);

			# The groups within take their numbers however often this one was used
			$self->{group_counter} = $before + $inner;
			$result .= $final_generated;
			$i = $new_i + 1;
		} elsif ($char eq '.') {
			# Any character (except newline)
			my ($generated, $new_i) = $self->_handle_quantifier($pattern, $i, sub {
				my @chars = map { chr($_) } (33 .. 126);
				$chars[int(rand(@chars))];
			});
			$result .= $generated;
			$i = $new_i + 1;
		} elsif ($char =~ /[+*?]/ || ($char eq '{' && $i == 0)) {
			# Quantifier without preceding element - shouldn't happen in valid regex.
			# A { further on, which is not part of a quantifier, is a literal
			croak "$pattern: Quantifier '$char' without preceding element";
		} else {
			# Literal character
			my ($generated, $new_i) = $self->_handle_quantifier($pattern, $i, sub { $char });
			$result .= $generated;
			$i = $new_i + 1;
		}
	}

	return $result;
}

# The text captured by an earlier group.  There is none if the group was
# left out, in which case the caller needs to try again
sub _backref {
	my ($self, $refs, $key, $description) = @_;

	return $refs->{$key} if exists $refs->{$key};

	$self->{unset_backref} = 1;
	croak "$description used before group defined";
}

sub _handle_quantifier {
	my ($self, $pattern, $pos, $generator) = @_;

	my ($least, $most, $length) = $self->_quantifier($pattern, $pos + 1);

	return ($generator->(), $pos) unless defined $least;

	my $count = $least == $most ? $least : $least + int(rand($most - $least + 1));

	my $result = '';
	$result .= $generator->() for (1 .. $count);

	return ($result, $pos + $length);	# The last character of the quantifier
}

# If there is a quantifier at the given position, return the fewest and most repetitions to
# generate, and its length.  Otherwise return nothing: braces which do not
# form a quantifier are literal characters
sub _quantifier {
	my ($self, $pattern, $pos) = @_;

	pos($pattern) = $pos;

	# A lazy (?) or possessive (+) modifier affects how a string is matched,
	# not which whole strings can be generated
	return unless $pattern =~ /\G(?:(?<symbol>[+*?])|$braces)[?+]?/gc;

	my $length = pos($pattern) - $pos;

	if (defined(my $symbol = $+{symbol})) {
		return ($symbol eq '+' ? (1, 5) : $symbol eq '*' ? (0, 5) : (0, 1), $length);
	}

	my $least = $+{min} // 0;
	my $most = !defined($+{comma}) ? $least : length($+{max}) ? $+{max} : $least + 4;

	return ($least, $most, $length);
}

sub _handle_alternation {
	my ($self, $pattern) = @_;

	my @alternatives = $self->_split_alternatives($pattern);

	# Choose one alternative randomly
	my $choice = int(rand(@alternatives));
	my $chosen = $alternatives[$choice];

	# Remove anchors (they're handled by the regex match itself)
	$chosen =~ s/^((?:\(\?\^?[a-z-]*\))*)\^/$1/;	# Inline flags may come first
	$chosen =~ s/(?<!\\)((?:\\\\)*)\$$/$1/;

	# Groups in the alternatives not chosen still take a number
	$self->{group_counter} += $self->_count_captures($_) for @alternatives[0 .. $choice - 1];
	my $result = $self->_parse_sequence($chosen);
	$self->{group_counter} += $self->_count_captures($_) for @alternatives[$choice + 1 .. $#alternatives];

	return $result;
}

# Split a pattern into tokens: escapes, whole character classes and
# single characters, so that metacharacters can be reliably found
sub _tokenize {
	my ($self, $pattern) = @_;

	return $pattern =~ /\G(\\.|\[\^?\]?(?:\\.|\[:\^?\w+:\]|[^\]\\])*\]|.)/gs;
}

# Split on those | which are not within a group or a character class
sub _split_alternatives {
	my ($self, $pattern) = @_;

	my @alternatives = ('');
	my $depth = 0;

	for my $token ($self->_tokenize($pattern)) {
		if ($token eq '|' && $depth == 0) {
			push @alternatives, '';
			next;
		}
		if ($token eq '(') {
			$depth++;
		} elsif ($token eq ')') {
			$depth--;
		}
		$alternatives[-1] .= $token;
	}

	return @alternatives;
}

# Count the capturing groups, plain and named, within a pattern
sub _count_captures {
	my ($self, $pattern) = @_;

	my @tokens = $self->_tokenize($pattern);
	my $count = 0;

	for my $i (0 .. $#tokens) {
		next unless $tokens[$i] eq '(';
		my $rest = join('', @tokens[$i + 1 .. $#tokens]);
		$count++ if $rest !~ /^\?/ || $rest =~ /^\?<(?![=!])/;
	}

	return $count;
}

# Return the position of the ] which ends the class starting at $start, or -1
sub _find_matching_bracket {
	my ($self, $pattern, $start) = @_;

	my ($class) = $self->_tokenize(substr($pattern, $start));

	# A class with no closing ] is not a token, so only the [ is returned
	return length($class) > 1 ? $start + length($class) - 1 : -1;
}

# Return the position of the ) which ends the group starting at $start, or -1
sub _find_matching_paren {
	my ($self, $pattern, $start) = @_;

	my $depth = 0;
	my $position = $start;

	# Parentheses which are escaped or within a class are not tokens
	for my $token ($self->_tokenize(substr($pattern, $start))) {
		if ($token eq '(') {
			$depth++;
		} elsif ($token eq ')') {
			return $position if --$depth == 0;
		}
		$position += length($token);
	}

	return -1;
}

sub _random_from_class {
	my ($self, $class) = @_;

	my @chars;

	# Handle negation
	my $negate = 0;
	if (substr($class, 0, 1) eq '^') {
		$negate = 1;
		$class = substr($class, 1);
	}

	# Parse the class into items: either a single character, which may be
	# the end of a range, or a set of characters
	my @items;
	pos($class) = 0;
	while (pos($class) < length($class)) {
		if ($class =~ /\G\[:(\^?)(\w+):\]/gc) {
			push @items, { set => [ $self->_posix_chars($2, $1) ] };
		} elsif ($class =~ /\G\\p\{([^}]*)\}/gc) {
			push @items, { set => [ $self->_unicode_property_chars($1) ] };
		} elsif ($class =~ /\G\\([dwsDWS])/gc) {
			push @items, { set => [ $self->_escape_chars($1) ] };
		} elsif ($class =~ /\G\\x(?:\{\s*([0-9A-Fa-f]*)\s*\}|([0-9A-Fa-f]{0,2}))/gc) {
			push @items, { char => chr(hex(defined($1) ? $1 : $2)) };
		} elsif ($class =~ /\G\\(.)/gcs) {
			# \b is a backspace within a class
			my %controls = (t => "\t", n => "\n", r => "\r", f => "\f", b => "\x08");
			push @items, { char => exists($controls{$1}) ? $controls{$1} : $1 };
		} else {
			$class =~ /\G(.)/gcs;
			push @items, { char => $1, dash => $1 eq '-' };
		}
	}

	for (my $i = 0; $i < @items; $i++) {
		my ($start, $dash, $end) = @items[$i .. $i + 2];

		if (defined($start->{char}) && $dash && $dash->{dash} && $end && defined($end->{char})
		    && ord($end->{char}) >= ord($start->{char})) {
			# Valid range - use ord/chr to avoid quote interpolation issues
			push @chars, map { chr($_) } (ord($start->{char}) .. ord($end->{char}));
			$i += 2;
		} elsif (defined $start->{char}) {
			push @chars, $start->{char};
		} else {
			push @chars, @{$start->{set}};
		}
	}

	if ($negate) {
		my %excluded = map { $_ => 1 } @chars;
		@chars = grep { !$excluded{$_} } map { chr($_) } (33 .. 126);

		# e.g. [^\S] can only be satisfied by unprintable characters
		# Ask Perl, since the list of excluded characters is only complete
		# for printable ones
		unless (@chars) {
			my $negated = qr/[^$class]/;
			@chars = grep { /$negated/ } map { chr($_) } (0 .. 127);
		}
	}

	return @chars ? $chars[int(rand(@chars))] : 'X';
}

# The characters matched by \d, \w, \s and their negations
sub _escape_chars {
	my ($self, $escape) = @_;

	return ('0'..'9') if $escape eq 'd';
	return ('a'..'z', 'A'..'Z', '0'..'9', '_') if $escape eq 'w';
	return (' ', "\t", "\n") if $escape eq 's';

	my $excluded = $escape eq 'D' ? qr/\d/ : $escape eq 'W' ? qr/\w/ : qr/\s/;

	return grep { !/$excluded/ } map { chr($_) } (33 .. 126);
}

# The characters in a POSIX class such as [:alpha:] or [:^alpha:],
# preferring those which are printable
sub _posix_chars {
	my ($self, $name, $negate) = @_;

	my $class = qr/[[:$negate$name:]]/;
	my @chars = grep { /$class/ } map { chr($_) } (33 .. 126);

	# e.g. [:space:] has no printable characters
	@chars = grep { /$class/ } map { chr($_) } (0 .. 127) unless @chars;

	return @chars;
}

sub _unicode_property_char {
	my ($self, $prop) = @_;
	my @chars = $self->_unicode_property_chars($prop);
	return $chars[int(rand(@chars))];	# No property has an empty list
}

sub _unicode_property_chars {
	my ($self, $prop) = @_;

	# Common Unicode properties
	if ($prop eq 'L' || $prop eq 'Letter') {
		# Letters, skip × and ÷ which are symbols
		return ('a' .. 'z', 'A' .. 'Z', map { chr($_) } ((ord'À')..ord('Ö'), ord('Ø')..ord('ö'), ord('ø')..ord('ÿ')));
	} elsif ($prop eq 'N' || $prop eq 'Number') {
		# Numbers
		return ('0' .. '9');
	} elsif ($prop eq 'Lu' || $prop eq 'Uppercase_Letter') {
		# Uppercase letters, skip × which is not a letter
		return ('A' .. 'Z', map { chr($_) } (ord('À') .. ord('Ö'), ord('Ø') .. ord('Þ')));
	} elsif ($prop eq 'Ll' || $prop eq 'Lowercase_Letter') {
		# Lowercase letters, skip ÷ which is not a letter
		return ('a' .. 'z', map { chr($_) } (ord('à') .. ord('ö'), ord('ø') .. ord('ÿ')));
	} elsif ($prop eq 'P' || $prop eq 'Punctuation') {
		# Punctuation
		return ('.', ',', '!', '?', ';', ':', '-', '—', '…');
	} elsif ($prop eq 'S' || $prop eq 'Symbol') {
		# Symbols
		return ('$', '€', '£', '¥', '©', '®', '™', '°', '±', '×', '÷');
	} elsif ($prop eq 'Z' || $prop eq 'Separator') {
		# Separators
		return (' ', "\t", "\n");
	} elsif ($prop eq 'Nd' || $prop eq 'Decimal_Number') {
		# Decimal numbers
		return ('0'..'9');
	} else {
		# Unknown property - return letters as default
		return ('a'..'z', 'A'..'Z');
	}
}

=head2 create_random_string

For consistency with L<Data::Random::String>.

  print Data::Random::String::Matches->create_random_string(length => 3, regex => '\d{3}'), "\n";

This is a class method which creates a generator and calls C<generate()> once.
It takes named parameters, or a reference to a hash of them:

=over 4

=item * C<regex> - the pattern, required

=item * C<length> - as for C<new()>, optional

=back

=head3 MESSAGES

=over 4

=item * C<Regex pattern is required>

=item * Any message from C<new()> or C<generate()>

=back

=head3 API SPECIFICATION

=head4 Input

    # Compatible with Params::Validate::Strict:
    {
        regex  => { type => [ 'string', 'regex' ] },
        length => { type => 'integer', min => 1, optional => 1, default => 10 },
    }
    # Class method: named parameters or a hash reference

=head4 Output

    # Compatible with Return::Set:
    { type => 'string' }

=cut

sub create_random_string
{
	my $class = shift;
	my $params = Params::Get::get_params(undef, \@_);

	my $regex = $params->{'regex'};
	my $length = $params->{'length'};

	return $class->new($regex, $length)->generate();
}

=head1 AUTHOR

Nigel Horne, C<< <njh at nigelhorne.com> >>

=head1 SEE ALSO

=over 4

=item * L<Test Dashboard|https://nigelhorne.github.io/Data-Random-String-Matches/coverage/>

=item * L<String::Random>

=item * L<Regexp::Genex>

=back

=head1 LICENCE AND COPYRIGHT

Copyright 2025-2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it,
please let me know.

=cut

1;
