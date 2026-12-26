package Log::Gate::Predicate;

use v5.40;
# log data is raw bytes of unknown encoding... under unicode_strings \s, \w,
# lc, and /i would read a high byte as a Latin-1 character, so it stays off
no feature 'unicode_strings';
use Exporter          qw( import );
use Ref::Util         qw( is_plain_arrayref is_plain_hashref );
use List::Util        qw( any );
use MIME::Base64      qw( decode_base64 );
use Encode            ();
use Log::Gate::IP     qw( compile_networks ip_in_networks );
use Log::Gate::Tokens qw( compile_tokened_regexp );
use Log::Gate::Shape  qw( is_kind );

our @EXPORT_OK
	= qw( compile_matchers matchers_hit compile_predicates predicates_pass compile_condition eval_condition );

=head1 NAME

Log::Gate::Predicate - Sigma-style tests of the fields of a hash, and conditions folding them, compiled and run.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Log::Gate::Predicate qw( compile_predicates predicates_pass );

    my $predicates = compile_predicates(
        [ { 'field' => 'event_type', 'values' => ['alert'] }, { 'field' => 'src_port', 'op' => 'lt', 'value' => 1024 }, ],
        'The gate of the rule "json/example"'
    );

    if ( predicates_pass( $predicates, $fields, undef ) ) { ... }

=head1 DESCRIPTION

What the L<gate|Log::Gate::gate>, L<condition|Log::Gate::condition>, and
L<keywords|Log::Gate::keywords> gates are made of... the
string-or-C<//regexp//> matcher lists, the typed predicates with their
operators and decode chains, the lists built from either, and the Sigma-style
condition that folds named selections.

Everything here is a plain function holding no state. A list goes in and a
compiled one comes out, then a compiled one and a hash of field values go in
and a verdict comes out.

=head1 ENTRIES

A list is of entries, each a hash naming a C<field> and what to test it for,
and it holds when every one of them does. The C<field> is a key of the hash of
values, C<MESSAGE> for the message passed beside it, C<%%%ANY%%%> for any
field at all, or C<%%%ANY:http%%%> for C<http> and any field whose name starts
with C<http.>.

The plain form has C<values> and nothing else, a array of which the field has
to match any. One is compared as a string, or matched as a regexp when it
starts and ends with C<//>.

    { 'field' => 'event_type', 'values' => [ 'alert', '//^anomal//' ] }

The typed form has any of the below, and is what a entry with a key of theirs
is.

    - op :: The operator. C<eq>, C<contains>, C<startswith>, C<endswith>,
          C<re> for a regexp, which may have the tokens of
          L<Log::Gate::Tokens>, C<gt>, C<lt>, C<ge>, and C<le> for numbers,
          C<cidr> for a address in a network, and C<exists> for the field
          being there at all.
        Default :: eq

    - value / values :: What to compare the field to, or a array of them any
          of which will do. C<exists> takes neither.

    - all :: True for every one of the values to have to match.

    - negate :: True to turn the test around. A field that is not there does
          not match, and so with this does.

    - nocase :: True to compare with out regard to case. Not for the numeric
          operators or C<cidr>.

    - fieldref :: In place of a value, the name of another field to compare
          to. For any operator but C<re>, C<cidr>, and C<exists>.

    - times :: Beside a C<fieldref> under a numeric operator, what to
          multiply the other field by first.

    - measure :: Under a numeric operator, what to make a number of the field
          by... C<length>, how many bytes it is, C<entropy>, how many bits
          each byte of it carries, or C<count>, how many times the regexp in
          C<of> matches in it.

    - of :: The regexp a C<measure> of C<count> counts.

    - decode :: A array of what to put the field through first, in order...
          C<lower>, C<upper>, C<url>, C<windash>, C<base64>,
          C<base64offset>, C<utf16>, C<utf16le>, C<utf16be>, or C<wide>,
          which is C<utf16le>. One that can not be decoded does not match.

    { 'field' => 'args', 'op' => 'contains', 'value' => 'IEX', 'decode' => [ 'base64', 'wide' ] }

=head1 FUNCTIONS

=head2 compile_matchers

Compiles a list of string-or-C<//regexp//> entries into a matcher set. A
entry starting and ending with C<//> is a regexp, the rest are string
equality checks. Dies on a entry that is not a string or a regexp that does
not compile.

    - list :: Array ref of the entries.

    - where :: The lead in for the die messages, naming the rule and the
          key, such as C<The daemons of the rule "syslog/sshd">.

Returns a hash ref of C<strings>, a hash of each plain string to 1, and
C<regexps>, a array ref of the compiled regexps.

    my $matchers = compile_matchers( [ 'sshd', '//^sshd-session//' ], $where );

=cut

sub compile_matchers {
	my ( $list, $where ) = @_;

	my $matchers = {
		'strings' => {},
		'regexps' => [],
	};

	foreach my $item ( @{$list} ) {
		if ( !defined($item) || ref($item) ne '' ) {
			die( $where . ' contains a non-string entry' );
		}
		if ( $item =~ /^\/\/(.*)\/\/$/ ) {
			my $regexp = $1;
			my $compiled;
			try {
				$compiled = qr/$regexp/;
			} catch ($caught) {
				die( $where . ' entry "' . $item . '" does not compile... ' . $caught );
			}
			push( @{ $matchers->{regexps} }, $compiled );
		} else {
			$matchers->{strings}{$item} = 1;
		}
	} ## end foreach my $item ( @{$list} )

	return $matchers;
} ## end sub compile_matchers

=head2 matchers_hit

Checks a value against a matcher set from L</compile_matchers>.

    - matchers :: The matcher set.

    - value :: The value to check. A undef never matches.

Returns 1 when the value equals one of the strings or matches one of the
regexps, else 0.

    if ( matchers_hit( $matchers, $parsed->{daemon} ) ) { ... }

=cut

sub matchers_hit {
	my ( $matchers, $value ) = @_;

	if ( !defined($value) ) {
		return 0;
	}

	if ( defined( $matchers->{strings}{$value} ) ) {
		return 1;
	}

	foreach my $regexp ( @{ $matchers->{regexps} } ) {
		if ( $value =~ $regexp ) {
			return 1;
		}
	}

	return 0;
} ## end sub matchers_hit

# the typed field operators, the opt-in richer form of a gate entry. legacy
# entries (field + values, equality or //regex//) are untouched and never reach
# here... this only fires for a entry naming any of @PREDICATE_ONLY_KEYS, which
# are op, value, all, negate, nocase, fieldref, times, measure, of, and decode
our %PREDICATE_OPS = map { $_ => 1 } qw( eq contains startswith endswith re gt lt ge le cidr exists );

# the comparators, resolved once at compile time onto the predicate as
# op_code so the per-line path dispatches straight to a static code ref
# instead of re-matching the op name per candidate
my %PREDICATE_NUM_OPS = (
	'gt' => sub { return ( $_[0] > $_[1] )  ? 1 : 0; },
	'lt' => sub { return ( $_[0] < $_[1] )  ? 1 : 0; },
	'ge' => sub { return ( $_[0] >= $_[1] ) ? 1 : 0; },
	'le' => sub { return ( $_[0] <= $_[1] ) ? 1 : 0; },
);
my %PREDICATE_STR_OPS = (
	'eq'         => sub { return ( $_[0] eq $_[1] )                               ? 1 : 0; },
	'contains'   => sub { return ( index( $_[0], $_[1] ) >= 0 )                   ? 1 : 0; },
	'startswith' => sub { return ( substr( $_[0], 0, length( $_[1] ) ) eq $_[1] ) ? 1 : 0; },
	'endswith'   => sub {
		return ( length( $_[1] ) <= length( $_[0] ) && substr( $_[0], length( $_[0] ) - length( $_[1] ) ) eq $_[1] )
			? 1
			: 0;
	},
);

# the decode transforms, each string -> zero or more candidate strings, run
# left to right over a field value before the operator so an obfuscated payload
# is compared decoded. a transform that can not decode yields no candidate and
# that branch drops. base64offset yields a candidate for each of the four places
# in a group of four a base64 string with something ahead of it may start. the
# utf16 ones hand back UTF-8 bytes, which is what they are compared against
our %PREDICATE_TRANSFORMS = (
	'lower' => sub { return ( lc( $_[0] ) ); },
	'upper' => sub { return ( uc( $_[0] ) ); },
	'url'   => sub {
		my $string = $_[0];
		$string =~ s/%([0-9A-Fa-f]{2})/chr(hex($1))/ge;
		return ($string);
	},
	'windash' => sub {
		my $string = $_[0];
		# the unicode dash variants a Windows flag accepts, U+2010 through
		# U+2015 as the UTF-8 bytes a value holds them in, folded to ascii -
		$string =~ s/\xe2\x80[\x90-\x95]/-/g;
		return ($string);
	},
	'base64' => sub {
		my $decoded;
		eval { $decoded = decode_base64( $_[0] ); };
		return ( defined($decoded) && $decoded ne '' ) ? ($decoded) : ();
	},
	'base64offset' => sub {
		# what is not of the alphabet is no part of a group, so is not counted. a
		# = goes as well, as decoding stops at one, be it the end of the string or
		# only what is ahead of it, and what is left needs none
		my $string = $_[0] =~ tr{A-Za-z0-9+/}{}cdr;
		my @out;
		foreach my $offset ( 0 .. 3 ) {
			if ( $offset >= length($string) ) {
				last;
			}
			my $decoded = decode_base64( substr( $string, $offset ) );
			if ( $decoded ne '' ) {
				push( @out, $decoded );
			}
		}
		return @out;
	},
	'utf16le' => sub {
		my $d;
		eval { $d = Encode::encode_utf8( Encode::decode( 'UTF-16LE', $_[0], Encode::FB_CROAK() ) ); };
		return defined($d) ? ($d) : ();
	},
	'utf16be' => sub {
		my $d;
		eval { $d = Encode::encode_utf8( Encode::decode( 'UTF-16BE', $_[0], Encode::FB_CROAK() ) ); };
		return defined($d) ? ($d) : ();
	},
	'utf16' => sub {
		my $d;
		eval { $d = Encode::encode_utf8( Encode::decode( 'UTF-16', $_[0], Encode::FB_CROAK() ) ); };
		return defined($d) ? ($d) : ();
	},
);
# wide is a Sigma alias for utf16le
$PREDICATE_TRANSFORMS{wide} = $PREDICATE_TRANSFORMS{utf16le};

# the gate entry keys only the predicate form carries... a entry naming any of
# them is a predicate, else it is the legacy field/values form
my @PREDICATE_ONLY_KEYS = qw( op value all negate nocase fieldref times measure of decode );

# compiles a predicate entry into a runnable form, dying on anything
# unusable... a unknown key or op, nocase on a numeric or cidr op, a
# fieldref paired with a literal or a op it does not fit, a bad measure, of,
# times, or decode, a missing or non-scalar value, a non-numeric value under
# a numeric op, or a bad CIDR. compile_predicates calls this for any entry naming
# one of @PREDICATE_ONLY_KEYS. op eq/contains/startswith/endswith are string
# tests, re a regexp (tokened), gt/lt/ge/le numeric, cidr a v4/v6 membership
# reusing the ignore-list machine, and exists a presence test.
#
# args:
#   $entry :: the entry hash ref as it was written... field, op
#             (default eq), value or values, and the optional all, negate,
#             nocase, fieldref, times, measure, of, and decode
#   $where :: the lead in for the die messages, such as 'The gate of the rule
#             "json/example" entry 0'
#
# returns:
#   the compiled predicate hash ref... field, op, negate, and for any op but
#   exists also all, nocase, fieldref, times, measure, count_of, decode when
#   set, and kind (string, re, num, or cidr) with the matching strings,
#   regexps, numbers, or cidr plus op_code for the string and numeric kinds.
#   a exists predicate is just { field, op => 'exists', negate }.
#
# example:
#   my $predicate = _compile_predicate( { field => 'port', op => 'gt', value => 1024 }, $where );
#   # { field => 'port', op => 'gt', kind => 'num', numbers => [1024], ... }
sub _compile_predicate {
	my ( $entry, $where ) = @_;

	foreach my $key ( keys( %{$entry} ) ) {
		if ( $key !~ /^(?:field|op|value|values|all|negate|nocase|fieldref|times|measure|of|decode)$/ ) {
			die( $where . ' has the unknown key "' . $key . '"' );
		}
	}

	my $op = $entry->{op} // 'eq';
	if ( ref($op) ne '' || !$PREDICATE_OPS{$op} ) {
		die( $where . ' has the unknown op "' . ( ref($op) ? ref($op) : $op ) . '"' );
	}

	foreach my $flag ( 'all', 'negate', 'nocase' ) {
		if ( defined( $entry->{$flag} ) && !is_kind( $entry->{$flag}, 'boolean' ) ) {
			die( $where . ' ' . $flag . ' is not true or false' );
		}
	}

	# nocase case-folds the string and re comparisons... meaningless on the
	# numeric and cidr ops, so a set there is a mistake worth naming
	my $nocase = $entry->{nocase} ? 1 : 0;
	if ( $nocase && ( $op eq 'cidr' || $op =~ /^(?:gt|lt|ge|le)$/ ) ) {
		die( $where . ' nocase does not apply to the ' . $op . ' op' );
	}

	# fieldref names another field to compare against, its value the needle
	# resolved from the line at match time rather than a literal. it stands in
	# for value/values. the string ops that compare a needle take it, and so
	# do the numeric ones, for which times scales the referenced number first,
	# so one field can be held to a share of another
	my $fieldref = $entry->{fieldref};
	if ( defined($fieldref) ) {
		if ( ref($fieldref) ne '' || $fieldref eq '' ) {
			die( $where . ' fieldref is not a non-empty field name' );
		}
		if ( exists( $entry->{value} ) || exists( $entry->{values} ) ) {
			die( $where . ' sets both fieldref and a literal value' );
		}
		if ( $op !~ /^(?:eq|contains|startswith|endswith|gt|lt|ge|le)$/ ) {
			die( $where . ' fieldref works only with the eq, contains, startswith, endswith, gt, lt, ge, and le ops' );
		}
	} ## end if ( defined($fieldref) )

	# measure makes a number of the value before a numeric op compares it...
	# how many bytes long it is, how many bits of entropy a byte of it has, or
	# how many times the regexp in of matches in it
	my $measure = $entry->{measure};
	my $count_of;
	if ( defined($measure) ) {
		if ( ref($measure) ne '' || $measure !~ /^(?:length|entropy|count)$/ ) {
			die( $where . ' measure is not one of length, entropy, or count' );
		}
		if ( $op !~ /^(?:gt|lt|ge|le)$/ ) {
			die( $where . ' measure works only with the gt, lt, ge, and le ops' );
		}
	}
	if ( defined( $entry->{of} ) || ( $measure // '' ) eq 'count' ) {
		if ( ( $measure // '' ) ne 'count' ) {
			die( $where . ' of works only with a measure of count' );
		}
		if ( !defined( $entry->{of} ) || ref( $entry->{of} ) ne '' || $entry->{of} eq '' ) {
			die( $where . ' has a measure of count with no of, the regexp to count' );
		}
		my $pattern = $nocase ? '(?i)' . $entry->{of} : $entry->{of};
		$count_of = compile_tokened_regexp( $pattern, $where . ' of' )->{regexp};
	} ## end if ( defined( $entry->{of} ) || ( $measure...))

	my $times = $entry->{times};
	if ( defined($times) ) {
		if ( !defined($fieldref) || $op !~ /^(?:gt|lt|ge|le)$/ ) {
			die( $where . ' times works only with a fieldref under the gt, lt, ge, and le ops' );
		}
		if ( ref($times) ne '' || $times !~ /^[0-9]+(?:\.[0-9]+)?$/ || $times + 0 <= 0 ) {
			die( $where . ' times is not a positive number' );
		}
	}

	# exists tests only whether the field is present, so it takes no needle...
	# negate turns it into the field-absent test, Sigma's C<|exists: false>
	if ( $op eq 'exists' ) {
		if (   exists( $entry->{value} )
			|| exists( $entry->{values} )
			|| defined($fieldref)
			|| exists( $entry->{decode} )
			|| $nocase
			|| $entry->{all} )
		{
			die( $where . ' the exists op takes no value, fieldref, decode, nocase, or all' );
		}
		return {
			'field'  => $entry->{field},
			'op'     => 'exists',
			'negate' => $entry->{negate} ? 1 : 0,
		};
	} ## end if ( $op eq 'exists' )

	my @values;
	if ( defined($fieldref) ) {
		# no literal needle... the referenced field is resolved at match time
	} elsif ( exists( $entry->{values} ) ) {
		if ( !is_plain_arrayref( $entry->{values} ) || !@{ $entry->{values} } ) {
			die( $where . ' values is not a non-empty array' );
		}
		@values = @{ $entry->{values} };
	} elsif ( exists( $entry->{value} ) ) {
		@values = ( $entry->{value} );
	} else {
		die( $where . ' lacks a value or values' );
	}
	foreach my $v (@values) {
		if ( !defined($v) || ref($v) ne '' ) {
			die( $where . ' has a non-scalar value' );
		}
	}

	my $predicate = {
		'field'    => $entry->{field},
		'op'       => $op,
		'all'      => $entry->{all}    ? 1 : 0,
		'negate'   => $entry->{negate} ? 1 : 0,
		'nocase'   => $nocase,
		'fieldref' => $fieldref,
		'times'    => ( $times // 1 ) + 0,
		'measure'  => $measure,
		'count_of' => $count_of,
	};

	if ( exists( $entry->{decode} ) ) {
		if ( !is_plain_arrayref( $entry->{decode} ) || !@{ $entry->{decode} } ) {
			die( $where . ' decode is not a non-empty array' );
		}
		foreach my $transform ( @{ $entry->{decode} } ) {
			if ( !defined($transform) || ref($transform) ne '' || !$PREDICATE_TRANSFORMS{$transform} ) {
				die(      $where
						. ' has the unknown decode transform "'
						. ( defined($transform) ? ( ref($transform) ? ref($transform) : $transform ) : 'undef' )
						. '"' );
			}
		}
		$predicate->{decode} = [ @{ $entry->{decode} } ];
	} ## end if ( exists( $entry->{decode} ) )

	if ( $op eq 're' ) {
		my @regexps;
		foreach my $v (@values) {
			# a leading (?i) applies to the whole pattern, token expansions
			# and all, so nocase folds a re without touching the tokens
			my $pat = $nocase ? '(?i)' . $v : $v;
			push( @regexps, compile_tokened_regexp( $pat, $where )->{regexp} );
		}
		$predicate->{regexps} = \@regexps;
		$predicate->{kind}    = 're';
	} elsif ( defined( $PREDICATE_NUM_OPS{$op} ) ) {
		my @numbers;
		foreach my $v (@values) {
			if ( $v !~ /^-?[0-9]+(?:\.[0-9]+)?$/ ) {
				die( $where . ' op ' . $op . ' needs numeric values, got "' . $v . '"' );
			}
			push( @numbers, $v + 0 );
		}
		$predicate->{numbers} = \@numbers;
		$predicate->{kind}    = 'num';
		$predicate->{op_code} = $PREDICATE_NUM_OPS{$op};
	} elsif ( $op eq 'cidr' ) {
		# dies on a bad CIDR
		$predicate->{cidr} = compile_networks( \@values, $where );
		$predicate->{kind} = 'cidr';
	} elsif ( defined($fieldref) ) {
		# the needle is the referenced field, injected at match time, so there
		# are no static strings to compile
		$predicate->{kind}    = 'string';
		$predicate->{op_code} = $PREDICATE_STR_OPS{$op};
	} else {
		# nocase folds the needles once here, the candidate folded to match at
		# test time, so a case-insensitive compare costs no per-hit lc of these
		$predicate->{strings} = $nocase ? [ map { lc } @values ] : \@values;
		$predicate->{kind}    = 'string';
		$predicate->{op_code} = $PREDICATE_STR_OPS{$op};
	}

	return $predicate;
} ## end sub _compile_predicate

# runs a compiled predicate's operator against one field value, without its
# negate... _gate_hit applies negate, once per value for a plain gate and once
# over the whole fan for a keyword gate, so a keyword's OR stays clean. a
# missing field is a false core, except under exists, which tests presence.
#
# args:
#   $predicate :: a compiled predicate from _compile_predicate
#   $value     :: the field value, undef when the field is absent
#   $ref       :: the referenced field's value for a fieldref predicate, the
#                 needle compared against, else undef
#
# returns:
#   1 when the operator holds for the value, or for any candidate its decode
#   chain fans it out to, else 0.
#
# example:
#   my $core = _predicate_core( $gate->{predicate}, $data->{user} );
sub _predicate_core {
	my ( $predicate, $value, $ref ) = @_;

	# exists tests presence, so it must see undef rather than short-circuit on
	# it... negate (applied by the caller) flips it to the field-absent test
	if ( $predicate->{op} eq 'exists' ) {
		return defined($value) ? 1 : 0;
	}

	if ( !defined($value) ) {
		return 0;
	}

	# the field value, run through any decode chain into one or more candidate
	# strings, the operator matching if any candidate satisfies it. with no
	# decode the candidate is just the value, so this is the plain path. $ref is
	# the referenced field's value for a fieldref predicate, the dynamic needle
	foreach my $candidate ( _decode_candidates( $predicate->{decode}, "$value" ) ) {
		if ( _predicate_test_one( $predicate, $candidate, $ref ) ) {
			return 1;
		}
	}

	return 0;
} ## end sub _predicate_core

# applies a predicate's decode chain to a value, fanning out... each transform
# maps every current candidate to zero or more, so base64offset widens and a
# failed decode narrows. no decode chain is the value unchanged.
#
# args:
#   $decode :: array ref of transform names from %PREDICATE_TRANSFORMS, in
#              the order they apply, such as [ 'base64', 'utf16le' ]... undef
#              when the predicate has no decode
#   $value  :: the field value as a string
#
# returns:
#   a list of candidate strings... ( $value ) with no decode chain, empty
#   when every decode in the chain failed.
#
# example:
#   my @candidates = _decode_candidates( [ 'base64' ], 'aGVsbG8=' );    # ( 'hello' )
sub _decode_candidates {
	my ( $decode, $value ) = @_;

	if ( !defined($decode) ) {
		return ($value);
	}

	my @candidates = ($value);
	foreach my $transform ( @{$decode} ) {
		my @next;
		foreach my $candidate (@candidates) {
			push( @next, $PREDICATE_TRANSFORMS{$transform}->($candidate) );
		}
		@candidates = @next;
		if ( !@candidates ) {
			return ();
		}
	} ## end foreach my $transform ( @{$decode} )

	return @candidates;
} ## end sub _decode_candidates

# tests one candidate string against a predicate's operator and values. $ref,
# the referenced field's value, is the dynamic needle for a fieldref predicate.
# the operator was resolved to kind and op_code at compile time and the any/all
# folds are inlined, as this is the innermost per-line call. a numeric
# predicate with a measure turns the value into its length, entropy, or match
# count first, and a fieldref numeric one scales the referenced number by times.
#
# args:
#   $predicate :: a compiled predicate from _compile_predicate, never exists
#   $value     :: one candidate string, defined
#   $ref       :: the referenced field's value for a fieldref predicate, else
#                 undef
#
# returns:
#   1 when the operator holds against any needle, or every needle under all,
#   else 0. a fieldref predicate whose referenced field is absent returns 0.
#
# example:
#   if ( _predicate_test_one( $predicate, $candidate, $ref ) ) { return 1; }
sub _predicate_test_one {
	my ( $predicate, $value, $ref ) = @_;

	my $kind = $predicate->{kind};

	# the string ops... eq/contains/startswith/endswith. under nocase the
	# needle was folded at compile time, so folding the candidate here makes
	# the compare case-insensitive
	if ( $kind eq 'string' ) {
		my $candidate = $predicate->{nocase} ? lc($value) : $value;

		# a fieldref predicate compares against another field's live value,
		# injected as the needle here, folded to match under nocase since it
		# was not folded at compile time... an absent referenced field is a
		# non-match
		my $needles = $predicate->{strings};
		if ( defined( $predicate->{fieldref} ) ) {
			if ( !defined($ref) ) {
				return 0;
			}
			$needles = [ $predicate->{nocase} ? lc($ref) : $ref ];
		}

		my $test = $predicate->{op_code};
		if ( $predicate->{all} ) {
			foreach my $needle ( @{$needles} ) {
				if ( !$test->( $candidate, $needle ) ) {
					return 0;
				}
			}
			return 1;
		}
		foreach my $needle ( @{$needles} ) {
			if ( $test->( $candidate, $needle ) ) {
				return 1;
			}
		}
		return 0;
	} ## end if ( $kind eq 'string' )

	if ( $kind eq 're' ) {
		if ( $predicate->{all} ) {
			foreach my $regexp ( @{ $predicate->{regexps} } ) {
				if ( $value !~ $regexp ) {
					return 0;
				}
			}
			return 1;
		}
		foreach my $regexp ( @{ $predicate->{regexps} } ) {
			if ( $value =~ $regexp ) {
				return 1;
			}
		}
		return 0;
	} ## end if ( $kind eq 're' )

	if ( $kind eq 'num' ) {
		my $measure = $predicate->{measure};
		if ( defined($measure) ) {
			if ( $measure eq 'length' ) {
				$value = length($value);
			} elsif ( $measure eq 'entropy' ) {
				$value = _entropy_of($value);
			} else {
				$value = () = $value =~ /$predicate->{count_of}/g;
			}
		}
		if ( $value !~ /^-?[0-9]+(?:\.[0-9]+)?$/ ) {
			return 0;
		}
		my $number = $value + 0;
		my $test   = $predicate->{op_code};

		# a fieldref predicate is held to another field's live number, scaled
		# by times... one that is absent or no number is a non-match
		my $thresholds = $predicate->{numbers};
		if ( defined( $predicate->{fieldref} ) ) {
			if ( !defined($ref) || $ref !~ /^-?[0-9]+(?:\.[0-9]+)?$/ ) {
				return 0;
			}
			$thresholds = [ $ref * $predicate->{times} ];
		}

		if ( $predicate->{all} ) {
			foreach my $threshold ( @{$thresholds} ) {
				if ( !$test->( $number, $threshold ) ) {
					return 0;
				}
			}
			return 1;
		}
		foreach my $threshold ( @{$thresholds} ) {
			if ( $test->( $number, $threshold ) ) {
				return 1;
			}
		}
		return 0;
	} ## end if ( $kind eq 'num' )

	# cidr
	return ip_in_networks( $predicate->{cidr}, $value ) ? 1 : 0;
} ## end sub _predicate_test_one

# the entropy of a value, in bits a byte, as Shannon has it... 0 for a value
# of one byte over and over, and up to 8 for one whose bytes are all as
# likely as each other. no value can score more than the log2 of its
# length, so twenty bytes of anything are 4.3 at the most... a english word
# is near 3, and a random hex string of 32 near 3.4 to 4.
#
# args:
#   $value :: the value, as bytes
#
# returns:
#   the bits a byte as a float, 0 for a empty value.
#
# example:
#   my $bits = _entropy_of('aaaa');    # 0
#   my $bits = _entropy_of('abcd');    # 2
sub _entropy_of {
	my ($value) = @_;

	my $total = length($value);
	if ( !$total ) {
		return 0;
	}

	my %count;
	$count{$_}++ foreach split( //, $value );

	my $bits = 0;
	foreach my $seen ( values(%count) ) {
		my $share = $seen / $total;
		$bits -= $share * log($share) / log(2);
	}

	return $bits;
} ## end sub _entropy_of

=head2 compile_predicates

Compiles a list of L</ENTRIES> into runnable ones, each either a plain
field/values matcher set or a typed predicate. Dies on anything unusable.

    - gate_def :: Array ref of the entries, each a hash with a C<field>.

    - where_prefix :: The lead in for the die messages, naming the rule and
          which list this is, such as C<The gate of the rule
          "json/example">, so a selection reads clearly.

Returns a array ref of compiled gates, each a hash as below.

    - field :: The field the gate reads.

    - matchers :: The matcher set of a plain entry, as
          L</compile_matchers> returns.

    - predicate :: The compiled predicate of a typed entry, in place of
          C<matchers>.

    - keyword :: 1 when the field is C<%%%ANY%%%> or a C<%%%ANY:prefix%%%>,
          the gate fanning over many values.

    - prefix :: The prefix of a C<%%%ANY:prefix%%%> field.

    - code :: A code ref taking the data hash ref and returning 1 or 0, for
          a plain field/values gate, else undef and L</predicates_pass> judges
          the gate the general way.

    my $gates = compile_predicates( $def->{gate}, 'The gate of the rule "' . $name . '"' );

=cut

sub compile_predicates {
	my ( $gate_def, $where_prefix ) = @_;

	if ( !is_plain_arrayref($gate_def) || !@{$gate_def} ) {
		die( $where_prefix . ' is not a array or is empty' );
	}

	my @gates;
	my $entry_int = 0;
	foreach my $entry ( @{$gate_def} ) {
		my $where = $where_prefix . ' entry ' . $entry_int;
		if ( !is_plain_hashref($entry) || !defined( $entry->{field} ) ) {
			die( $where . ' is not a hash with a field' );
		}
		my $gate;
		if ( any { exists( $entry->{$_} ) } @PREDICATE_ONLY_KEYS ) {
			$gate = { 'field' => $entry->{field}, 'predicate' => _compile_predicate( $entry, $where ) };
		} else {
			if ( !is_plain_arrayref( $entry->{values} ) ) {
				die( $where . ' is not a hash with a field and a values array' );
			}
			if ( !@{ $entry->{values} } ) {
				die( $where . ' has a empty values, which can never hold' );
			}
			foreach my $key ( keys( %{$entry} ) ) {
				if ( $key !~ /^(?:field|values)$/ ) {
					die( $where . ' has the unknown key "' . $key . '"' );
				}
			}
			$gate = { 'field' => $entry->{field}, 'matchers' => compile_matchers( $entry->{values}, $where ) };
		} ## end else [ if ( any { exists( $entry->{$_} ) } @PREDICATE_ONLY_KEYS)]

		# the reserved keyword fields, flagged at compile so the runtime fans
		# the predicate over many values... %%%ANY%%% every field, %%%ANY:pre%%%
		# the subtree at or under `pre`, so a keyword can search everything or
		# just a known branch without touching the rest
		if ( $entry->{field} eq '%%%ANY%%%' ) {
			$gate->{keyword} = 1;
		} elsif ( $entry->{field} =~ /^%%%ANY:(.+)%%%$/ ) {
			$gate->{keyword} = 1;
			$gate->{prefix}  = $1;
		}
		# the keyword fan has no referenced value to compare against, so a
		# fieldref under it would compile and then silently never match
		if ( $gate->{keyword} && defined( $gate->{predicate} ) && defined( $gate->{predicate}{fieldref} ) ) {
			die( $where . ' pairs fieldref with a keyword field, which can never match' );
		}
		$gate->{code} = _compile_gate_code($gate);
		push( @gates, $gate );
		$entry_int++;
	} ## end foreach my $entry ( @{$gate_def} )

	return \@gates;
} ## end sub compile_predicates

# compiles one gate to the code ref that runs it, or undef for a gate shape
# that is left to _gate_hit.
#
# _gate_hit asks the same three questions of every gate on every line...
# keyword or not, predicate or matchers, MESSAGE or a plain field... and the
# answers were settled when the rule was read. Resolving them once here, into
# a closure that does only what this gate needs, is where the saving is: a
# plain gate becomes one hash lookup with no branching around it, and the
# _gate_hit and matchers_hit frames both go.
#
# Only the plain-matchers shape compiles, which is the shape the per-line
# path is made of. A keyword fan, a typed predicate, and the MESSAGE field
# each keep their branching at runtime and stay with _gate_hit... they are
# the rare shapes, MESSAGE only reaching a gate at all after a syslog rule's
# regexp has already matched, so compiling them would restate three more
# paths to buy nothing.
#
# The closure takes the data hash alone and closes over nothing but the gate's
# own field and matchers, so it holds no reference to any rule. A gate whose
# values carry a //regexp// hands the test to matchers_hit rather than
# restating the walk... it is the strings-only case that is worth
# specializing, and it is the only one specialized here.
#
# args:
#   $gate :: one compiled gate hash ref as compile_predicates builds it... field,
#            matchers or predicate, and keyword/prefix when a keyword gate
#
# returns:
#   a code ref taking the data hash ref and returning 1 or 0, or undef when
#   the gate is a shape this does not compile.
#
# example:
#   my $code = _compile_gate_code($gate);
#   my $hit  = defined($code) ? $code->($data) : _gate_hit( $gate, $data, $message );
sub _compile_gate_code {
	my ($gate) = @_;

	if ( $gate->{keyword} || defined( $gate->{predicate} ) || !defined( $gate->{field} ) ) {
		return undef;
	}
	if ( $gate->{field} eq 'MESSAGE' ) {
		return undef;
	}

	my $field    = $gate->{field};
	my $matchers = $gate->{matchers};

	if ( @{ $matchers->{regexps} } ) {
		return sub {
			my ($data) = @_;

			return matchers_hit( $matchers, $data->{$field} );
		};
	}

	my $strings = $matchers->{strings};

	return sub {
		my $value = $_[0]->{$field};

		return ( defined($value) && $strings->{$value} ) ? 1 : 0;
	};
} ## end sub _compile_gate_code

=head2 predicates_pass

Runs a compiled gate list over a data hash, the entries ANDed. Shared by
each selection of the boolean form, by the json type's capture entries, by
a tracked entry's C<where>, by the keyword fan, and by the C<gate> gate for a
plain list. A entry that compiled to a code ref is run through it, the
rest the general way, so a list of mixed shapes still pays only for what it
is.

    - gates :: A compiled gate list, as L</compile_predicates> returns.

    - data :: Hash ref of field or capture name to value, what the gates
          read.

    - message :: The line's message, read by a gate on the reserved
          C<MESSAGE> field and searched by a C<%%%ANY%%%> keyword. undef
          when the caller has none.

Returns 1 when every gate holds, else 0.

    if ( predicates_pass( $gates, $found->{data}, $parsed->{message} ) ) { ... }

=cut

sub predicates_pass {
	my ( $gates, $data, $message ) = @_;

	foreach my $gate ( @{$gates} ) {
		my $code = $gate->{code};
		if ( defined($code) ) {
			if ( !$code->($data) ) {
				return 0;
			}
		} elsif ( !_gate_hit( $gate, $data, $message ) ) {
			return 0;
		}
	} ## end foreach my $gate ( @{$gates} )

	return 1;
} ## end sub predicates_pass

# tests one gate against a data hash, true when it holds. an ordinary gate reads
# its one field (MESSAGE reaching the whole message); a keyword gate fans its
# predicate over many field values, matching if any hits, so a string can be
# searched across every field or a subtree. negate is applied here, once per
# value for a plain gate and once over the whole fan for a keyword gate.
#
# args:
#   $gate    :: one compiled gate hash ref from compile_predicates
#   $data    :: hash ref of field or capture name to value
#   $message :: the line's message, read for the reserved MESSAGE field when
#               the data hash has no MESSAGE key, and searched by a bare
#               %%%ANY%%%... undef when the caller has none
#
# returns:
#   1 when the gate holds, else 0.
#
# example:
#   if ( !_gate_hit( $gate, $data, $message ) ) { return 0; }
sub _gate_hit {
	my ( $gate, $data, $message ) = @_;

	if ( $gate->{keyword} ) {
		my @values = _keyword_values( $data, $message, $gate->{prefix} );
		my $hit    = 0;
		foreach my $value (@values) {
			# the predicate core, no negate, so the fan is a clean OR
			my $core
				= defined( $gate->{predicate} )
				? _predicate_core( $gate->{predicate}, $value )
				: matchers_hit( $gate->{matchers}, $value );
			if ($core) {
				$hit = 1;
				last;
			}
		} ## end foreach my $value (@values)
		# a negated keyword means no field matched, so negate the whole fan once
		if ( defined( $gate->{predicate} ) && $gate->{predicate}{negate} ) {
			$hit = $hit ? 0 : 1;
		}
		return $hit;
	} ## end if ( $gate->{keyword} )

	my $value
		= ( $gate->{field} eq 'MESSAGE' && defined($message) && !exists( $data->{MESSAGE} ) )
		? $message
		: $data->{ $gate->{field} };
	if ( !defined( $gate->{predicate} ) ) {
		return matchers_hit( $gate->{matchers}, $value );
	}

	# a fieldref predicate's needle is another field's live value, resolved
	# here where the data hash is in hand and threaded into the compare
	my $ref;
	if ( defined( $gate->{predicate}{fieldref} ) ) {
		$ref = $data->{ $gate->{predicate}{fieldref} };
	}
	my $hit = _predicate_core( $gate->{predicate}, $value, $ref );
	# a missing field is a false core, so a plain predicate misses and a
	# negated one holds, matching Sigma's "field absent" semantics
	if ( $gate->{predicate}{negate} ) {
		$hit = $hit ? 0 : 1;
	}
	return $hit;
} ## end sub _gate_hit

# the values a keyword gate fans over... every field value plus the message for
# a bare %%%ANY%%%, or the values whose flattened path is the prefix or under it
# for a scoped %%%ANY:prefix%%%, so nothing unrelated is searched.
#
# args:
#   $data    :: hash ref of flattened field name to value, such as
#               { 'http.hostname' => 'example.org', 'src_ip' => '192.0.2.7' }
#   $message :: the line's message, added for a bare %%%ANY%%%, undef when
#               there is none
#   $prefix  :: the dotted path of a scoped keyword, such as 'http', undef
#               for a bare %%%ANY%%%
#
# returns:
#   a list of the values to search, in hash order.
#
# example:
#   my @values = _keyword_values( $data, undef, 'http' );    # ( 'example.org' )
sub _keyword_values {
	my ( $data, $message, $prefix ) = @_;

	if ( defined($prefix) ) {
		my @values;
		my $under = $prefix . '.';
		foreach my $field ( keys( %{$data} ) ) {
			if ( $field eq $prefix || index( $field, $under ) == 0 ) {
				push( @values, $data->{$field} );
			}
		}
		return @values;
	} ## end if ( defined($prefix) )

	my @values = values( %{$data} );
	if ( defined($message) ) {
		push( @values, $message );
	}
	return @values;
} ## end sub _keyword_values

=head2 compile_condition

Parses a Sigma-style condition string over the named selections into a
AST, dying on a syntax error or a reference to a unknown selection. The
grammar is or > and > not > primary, primary being a paren group, a
selection name, or a quantifier... C<all of them>, C<1 of them>,
C<N of prefix_*>.

    - string :: The condition.

    - selections :: Hash ref keyed by selection name, the names the
          condition may reference. Only the keys are read.

    - where :: The lead in for the die messages, such as C<The condition
          of the rule "json/example">.

Returns the AST, nested array refs each led by its kind... C<sel> with a
selection name, C<not> with one node, C<and> or C<or> with two, or C<count>
with a threshold and a array ref of selection names.

    my $ast = compile_condition( 'is_alert and not is_internal', \%compiled, $where );
    # [ 'and', [ 'sel', 'is_alert' ], [ 'not', [ 'sel', 'is_internal' ] ] ]

=cut

sub compile_condition {
	my ( $string, $selections, $where ) = @_;

	if ( !defined($string) || ref($string) ne '' || $string !~ /\S/ ) {
		die( $where . ' is not a non-empty string' );
	}

	my @tokens;
	while ( $string =~ /\G\s*([()]|[^\s()]+)/gc ) {
		push( @tokens, $1 );
	}

	my $pos  = 0;
	my $peek = sub { return $pos < scalar(@tokens) ? $tokens[$pos] : undef; };
	my $next = sub { return $tokens[ $pos++ ]; };

	my ( $parse_or, $parse_and, $parse_not, $parse_primary );

	$parse_primary = sub {
		my $tok = $peek->();
		if ( !defined($tok) ) {
			die( $where . ' ends unexpectedly' );
		}
		if ( $tok eq '(' ) {
			$next->();
			my $node  = $parse_or->();
			my $close = $next->();
			if ( !defined($close) || $close ne ')' ) {
				die( $where . ' has an unbalanced paren' );
			}
			return $node;
		}
		# a quantifier... (all|N) of (them | <prefix>_*)
		if (   ( lc($tok) eq 'all' || $tok =~ /^[0-9]+$/ )
			&& defined( $tokens[ $pos + 1 ] )
			&& lc( $tokens[ $pos + 1 ] ) eq 'of' )
		{
			my $qty = $next->();
			$next->();    # of
			my $target = $next->();
			if ( !defined($target) ) {
				die( $where . ' has an "of" with no target' );
			}
			my @names = _cond_resolve( $target, $selections, $where );
			# a *-pattern matching nothing would make "all of" vacuously
			# true, turning a typo into match-everything
			if ( !@names ) {
				die( $where . ' has an "of" target "' . $target . '" that covers no selections' );
			}
			my $threshold = ( lc($qty) eq 'all' ) ? scalar(@names) : $qty + 0;
			if ( $threshold < 1 ) {
				die( $where . ' asks for 0 of, which is vacuously true' );
			}
			if ( $threshold > scalar(@names) ) {
				die(      $where
						. ' asks for '
						. $threshold . ' of '
						. scalar(@names)
						. ' selections, which can never be met' );
			}
			return [ 'count', $threshold, \@names ];
		} ## end if ( ( lc($tok) eq 'all' || $tok =~ /^[0-9]+$/...))
		my $name = $next->();
		if ( $name =~ /^(?:and|or|not|of|them|all)$/i || $name eq ')' ) {
			die( $where . ' has a misplaced "' . $name . '"' );
		}
		if ( !exists( $selections->{$name} ) ) {
			die( $where . ' references the unknown selection "' . $name . '"' );
		}
		return [ 'sel', $name ];
	}; ## end $parse_primary = sub

	$parse_not = sub {
		my $tok = $peek->();
		if ( defined($tok) && lc($tok) eq 'not' ) {
			$next->();
			return [ 'not', $parse_not->() ];
		}
		return $parse_primary->();
	};

	$parse_and = sub {
		my $node = $parse_not->();
		while ( defined( $peek->() ) && lc( $peek->() ) eq 'and' ) {
			$next->();
			$node = [ 'and', $node, $parse_not->() ];
		}
		return $node;
	};

	$parse_or = sub {
		my $node = $parse_and->();
		while ( defined( $peek->() ) && lc( $peek->() ) eq 'or' ) {
			$next->();
			$node = [ 'or', $node, $parse_and->() ];
		}
		return $node;
	};

	my $ast;
	my $parsed = eval {
		$ast = $parse_or->();
		if ( $pos != scalar(@tokens) ) {
			die( $where . ' has trailing tokens after "' . $tokens[$pos] . '"' );
		}
		1;
	};
	my $error = $@;
	# each of them holds the next, so they would never be freed of themselves, nor
	# would the selections they hold
	undef($_) foreach ( $parse_or, $parse_and, $parse_not, $parse_primary );
	if ( !$parsed ) {
		die($error);
	}

	return $ast;
} ## end sub compile_condition

# resolves a quantifier target to the list of selection names it covers...
# "them" is all, a trailing * is a name prefix, else a single named selection,
# dying when a plain target names no selection.
#
# args:
#   $target     :: the token after "of"... 'them', a prefix such as 'is_*',
#                  or a selection name
#   $selections :: hash ref keyed by selection name, only the keys read
#   $where      :: the lead in for the die message
#
# returns:
#   a list of selection names, sorted for them and a *-pattern... a
#   *-pattern matching nothing returns a empty list, which the caller dies on.
#
# example:
#   my @names = _cond_resolve( 'is_*', { is_alert => [], is_internal => [], other => [] }, $where );
#   # ( 'is_alert', 'is_internal' )
sub _cond_resolve {
	my ( $target, $selections, $where ) = @_;

	if ( lc($target) eq 'them' ) {
		my @names = sort( keys( %{$selections} ) );
		return @names;
	}
	if ( $target =~ /^(.*)\*$/ ) {
		my $prefix = $1;
		my @names  = grep { index( $_, $prefix ) == 0 } sort( keys( %{$selections} ) );
		return @names;
	}
	if ( !exists( $selections->{$target} ) ) {
		die( $where . ' has an "of" target "' . $target . '" that is not a selection or a *-pattern' );
	}
	return ($target);
} ## end sub _cond_resolve

=head2 eval_condition

Folds a condition AST into its verdict, asking for each selection's boolean
only as it is needed... the and/or arms short-circuit, and the count fold
bails as soon as the threshold is met or can no longer be.

    - ast :: The AST, as L</compile_condition> returns.

    - eval_sel :: A code ref taking a selection name and returning whether
          that selection holds for the line being judged.

Returns 1 when the condition holds, else 0.

    my $holds = eval_condition( $ast, sub { return predicates_pass( $selections{ $_[0] }, $data, $message ); } );

=cut

sub eval_condition {
	my ( $ast, $eval_sel ) = @_;

	my $op = $ast->[0];
	if ( $op eq 'sel' ) {
		return $eval_sel->( $ast->[1] ) ? 1 : 0;
	}
	if ( $op eq 'not' ) {
		return eval_condition( $ast->[1], $eval_sel ) ? 0 : 1;
	}
	if ( $op eq 'and' ) {
		return ( eval_condition( $ast->[1], $eval_sel ) && eval_condition( $ast->[2], $eval_sel ) )
			? 1
			: 0;
	}
	if ( $op eq 'or' ) {
		return ( eval_condition( $ast->[1], $eval_sel ) || eval_condition( $ast->[2], $eval_sel ) )
			? 1
			: 0;
	}
	# count... at least threshold of the named selections are true
	my ( $threshold, $names ) = ( $ast->[1], $ast->[2] );
	my $hits      = 0;
	my $remaining = scalar( @{$names} );
	foreach my $name ( @{$names} ) {
		$remaining--;
		if ( $eval_sel->($name) ) {
			$hits++;
			if ( $hits >= $threshold ) {
				return 1;
			}
		} elsif ( ( $hits + $remaining ) < $threshold ) {
			return 0;
		}
	} ## end foreach my $name ( @{$names} )
	return 0;
} ## end sub eval_condition

1;
