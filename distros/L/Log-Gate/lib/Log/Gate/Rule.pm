package Log::Gate::Rule;

use v5.40;
# log data is raw bytes of unknown encoding... under unicode_strings \s, \w,
# lc, and /i would read a high byte as a Latin-1 character, so it stays off
no feature 'unicode_strings';
use Ref::Util              qw( is_plain_arrayref is_plain_hashref );
use List::Util             qw( any );
use Log::Gate              qw( compile_rule_gates line_walk_of stand );
use Log::Gate::Correlation qw( correlation_prune correlation_restore );

=head1 NAME

Log::Gate::Rule - A list of gates for a type of line, and what takes a line down it.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Log::Gate::Rule ();
    use Log::Parser     ();

    my $rule = Log::Gate::Rule->new(
        'name'       => 'guesses',
        'type'       => 'syslog',
        'rule_gates' => [
            { 'daemons'        => ['sshd'] },
            { 'message_regexp' => ['^Invalid user (?<USER>\S+) from %%%%SRC%%%%'] },
        ],
    );

    my $found = $rule->check( Log::Parser::parse( 'syslog', $line ) );
    if ( defined($found) ) {
        print $found->{data}{USER} . ' from ' . $found->{data}{SRC} . "\n";
    }

=head1 DESCRIPTION

Holds a list of L<gates|Log::Gate>, the type of the lines they are asked of,
and what the ones that correlate keep between lines. L</walk_line> takes a
line down the gates that read it, and L<Log::Gate/walk_offense> then takes
each offense that made down the ones that read a offense. L<Log::Gate> has
how the two go together.

The type is what a line has for a gate to read, and so what
L<Log::Parser> parser it comes from. A gate refuses a rule of a type that
does not have what it reads.

    - syslog :: A syslog line, its message matched by regexp. From the
          C<syslog>, C<bsd_syslog>, C<ietf_syslog>, C<json_syslog>, or
          C<journal> parser.

    - raw :: A line of no known format, the whole of it the message. From
          the C<raw> parser.

    - http :: A access log line, matched on its fields. From the
          C<http_access> parser.

    - http_error :: A apache or nginx error log line, matched on its message
          and fields. From the C<apache_error> or C<nginx_error> parser.

    - json :: A JSON record, matched on its flattened fields. From the
          C<json> parser.

It may be subclassed by a program with more to a rule than its gates. The
keys of the object C<name>, C<type>, C<rule_gates>, C<rule_gates_def>,
C<correlation>, C<lines>, C<line_walk>, and C<known_fields> are this
class's.

=head1 METHODS

=head2 new

Initiates the object, compiling the passed gates. Dies on a type that is not
one, on what L<Log::Gate/compile_rule_gates> refuses, on a list with no gate
that makes a offense of a line or judges one, and on a list for a type whose
lines are only a message with no gate that makes the offense or reads fields
out of it.

    - name :: The name of the rule, for the die messages.
        Default :: unnamed

    - type :: The type of its lines, one of the above.

    - rule_gates :: Array ref of the gates, each a hash ref of one key, the
          gate type, over what the gate is told.

    my $rule = Log::Gate::Rule->new( 'name' => 'guesses', 'type' => 'syslog', 'rule_gates' => \@rule_gates );

=cut

# what a line of each type is...
#   must_have       :: the parsed fields a line has to have to be of the type
#   message         :: true when the gates read its message
#   fields          :: true when its parser hands over the field space
#   build_fields    :: what builds the field space of a type whose parser
#                      does not, handed the parsed line
#   known_fields    :: the fields a line can have, for a type with a fixed set
#   envelope_fields :: the envelope fields a correlation key may name
my %HTTP_FIELDS = map { $_ => 1 } (
	'host',   'ident', 'user',    'time',       'request', 'method', 'path', 'protocol',
	'status', 'bytes', 'referer', 'user_agent', 'format'
);
my %TYPES = (
	'syslog' => {
		'must_have'       => ['message'],
		'message'         => 1,
		'envelope_fields' => { 'syslog.daemon' => 1, 'syslog.host' => 1, 'syslog.pid' => 1 },
	},
	'raw'  => { 'must_have' => ['message'], 'message' => 1 },
	'http' => {
		'must_have' => [ 'host', 'status' ],
		# the parsed access log fields the type knows, those the line has
		'build_fields' => sub {
			my ($parsed) = @_;
			return { map { $_ => $parsed->{$_} } grep { defined( $parsed->{$_} ) } keys(%HTTP_FIELDS) };
		},
		'known_fields' => \%HTTP_FIELDS,
	},
	'http_error' => {
		'must_have' => [ 'client', 'message' ],
		# every defined scalar field the parser gave the line, the message
		# included
		'build_fields' => sub {
			my ($parsed) = @_;
			return {
				map  { $_ => $parsed->{$_} }
				grep { defined( $parsed->{$_} ) && ref( $parsed->{$_} ) eq '' } keys( %{$parsed} )
			};
		},
	},
	'json' => { 'must_have' => ['fields'], 'fields' => 1 },
);

sub new {
	my ( $class, %opts ) = @_;

	my $name  = $opts{name} // 'unnamed';
	my $type  = $opts{type};
	my $where = 'The rule "' . $name . '"';
	if ( !defined($type) ) {
		die( $where . ' has no type' );
	}
	if ( !defined( $TYPES{$type} ) ) {
		die( $where . ' is of the type "' . $type . '", which is not a rule type' );
	}

	my $self = bless(
		{
			'name' => $name,
			'type' => $type,
			# the list as it was written, known_fields reading what the gates
			# lift off it while they are still being compiled
			'rule_gates_def' => $opts{rule_gates},
			# the correlation store, context and deferred offenses per scope...
			# what the gates that correlate keep between lines, and what
			# dump_state hands over to be kept
			'correlation' => { 'context' => {}, 'pending' => {} },
		},
		$class
	);
	$self->{rule_gates} = compile_rule_gates( $opts{rule_gates}, $self, $name );

	# what only the list as a whole can be asked... a gate told to do nothing
	# is not counted as there
	my @asked = grep { !$_->idle } @{ $self->{rule_gates} };
	my $makes = any { $_->makes } @asked;
	if ( !$makes && !any { $_->judges } @asked ) {
		die( $where . ' has no gate that makes a offense of a line or judges one, so every line would be a offense' );
	}
	# a message has no fields till something reads them out of it
	if ( !$makes && $TYPES{$type}{message} && !any { $_->lays_fields } @asked ) {
		die(      $where
				. ' has no message_regexp or stages gate, and no message_json or mungers gate to give the others'
				. ' fields to judge' );
	}

	# what the rule is to a line, the passage's rule... the type's line and
	# if the line's fields are the offense, nothing in the list making one,
	# and if anything in the list harvests
	$self->{lines} = {
		%{ $TYPES{$type} },
		'implicit' => $makes                                   ? 0 : 1,
		'harvests' => ( any { $_->{type} eq 'track' } @asked ) ? 1 : 0,
	};
	$self->{line_walk} = line_walk_of( $self->{rule_gates} );

	return $self;
} ## end sub new

=head2 type

Returns the rule's type... C<syslog>, C<raw>, C<http>, C<http_error>, or
C<json>. It is what parser feeds the rule, and so what its lines have for a
gate to read.

    my $type = $rule->type;

=cut

sub type {
	my ($self) = @_;

	return $self->{type};
}

=head2 rule_gates

Returns the rule's gates, a array ref of L<Log::Gate> objects in the order
they were passed, compiled but not yet bound. L<Log::Gate/bind_rule_gates>
is what binds them.

    my $bound = bind_rule_gates( $rule->rule_gates, \%context, $where );

=cut

sub rule_gates {
	my ($self) = @_;

	return $self->{rule_gates};
}

=head2 known_fields

Returns a hash ref of the fields a line of the rule's type can have, for a
gate that names one to be checked against, or undef for a type whose lines
have whatever fields they have. The fields the rule's own gates lift are
among them... what a gate is told to lift C<into>, one or a list, under any
key ending so, and the named captures of a C<extract> gate.

    my $known_fields = $rule->known_fields;

=cut

sub known_fields {
	my ($self) = @_;

	my $fixed = $TYPES{ $self->{type} }{known_fields};
	if ( !defined($fixed) ) {
		return undef;
	}
	if ( defined( $self->{known_fields} ) ) {
		return $self->{known_fields};
	}

	# the list as written is all there is to read while the rule is still being
	# built, so the lifts are read off it
	my %known   = %{$fixed};
	my $entries = $self->{rule_gates_def};
	foreach my $entry ( is_plain_arrayref($entries) ? @{$entries} : () ) {
		if ( !is_plain_hashref($entry) || keys( %{$entry} ) != 1 ) {
			next;
		}
		my ( $type, $args ) = %{$entry};
		if ( !is_plain_hashref($args) ) {
			next;
		}
		foreach my ( $key, $value ) ( %{$args} ) {
			if ( $key =~ /(?:^|_)into$/ ) {
				foreach my $name ( is_plain_arrayref($value) ? @{$value} : ($value) ) {
					if ( defined($name) && ref($name) eq '' ) {
						$known{$name} = 1;
					}
				}
			}
		}
		if ( $type eq 'extract' && defined( $args->{regexp} ) && ref( $args->{regexp} ) eq '' ) {
			# a capture is named (?<NAME>...), (?'NAME'...), or (?P<NAME>...), or
			# by a token
			while ( $args->{regexp}
				=~ /\(\?(?:P?<([A-Za-z_][A-Za-z0-9_]*)>|'([A-Za-z_][A-Za-z0-9_]*)')|%%%%([A-Za-z_][A-Za-z0-9_]*)%%%%/g
				)
			{
				$known{ $1 // $2 // $3 } = 1;
			}
		} ## end if ( $type eq 'extract' && defined( $args->...))
	} ## end foreach my $entry ( is_plain_arrayref($entries)...)
	$self->{known_fields} = \%known;

	return \%known;
} ## end sub known_fields

=head2 envelope_fields

Returns a hash ref of the envelope fields a correlation key of the rule may
name beside the captures, the reserved C<syslog.*> ones of a syslog rule, or
undef for a type whose lines have no envelope.

    my $envelope_fields = $rule->envelope_fields;

=cut

sub envelope_fields {
	my ($self) = @_;

	return $TYPES{ $self->{type} }{envelope_fields};
}

=head2 correlation

Returns the rule's correlation store, the context and the deferred offenses
its gates keep between lines.

    my $store = $rule->correlation;

=cut

sub correlation {
	my ($self) = @_;

	return $self->{correlation};
}

=head2 walk_line

Takes a line down the rule's gates of the line phase, in the order the rule
wrote them, making the L<passage|Log::Gate/THE PASSAGE> each is
handed. Returns the array ref of the offenses left standing, the line's own
first and then any a earlier line left waiting on this one. A empty one for
a line that is not of the rule's type, one a gate turned away outright, and
one that made no offense.

    - bound :: The rule's gates bound over a context, as
          L<Log::Gate/bind_rule_gates> returns, or as they are,
          as L<Log::Gate/line_walk_of> returns.

    - parsed :: The parsed line, as L<Log::Parser> returns.

    - scope :: Optional. What walls the state kept for one log off from that
          of another, a name of the caller's choosing.

    - line_ctx :: Hash ref of the line context, the clock, the line's
          sequence and source, and the tracked store, or undef. What it
          may have is under L<Log::Gate/THE PASSAGE>.

    foreach my $offense ( @{ $rule->walk_line( $bound, $parsed, $scope, $line_ctx ) } ) { ... }

=cut

sub walk_line {
	my ( $self, $bound, $parsed, $scope, $line_ctx ) = @_;

	# a line that is not of the rule's type makes no offense
	if ( !is_plain_hashref($parsed) ) {
		return [];
	}
	my $lines = $self->{lines};
	foreach my $must_have ( @{ $lines->{must_have} } ) {
		if ( !defined( $parsed->{$must_have} ) ) {
			return [];
		}
	}

	# the gates leading the list that read nothing but the parsed line and
	# only turn it away are asked of a passage holding only that... most
	# lines a rule is offered go no further, and need no more made for them
	my $gates = $bound->{line};
	my $early = $bound->{early};
	if ($early) {
		my $glimpse = { 'parsed' => $parsed };
		foreach my $gate_int ( 0 .. $early - 1 ) {
			if ( !$gates->[$gate_int]->ask($glimpse) ) {
				return [];
			}
		}
	}

	# a missing line context reads as a empty one
	if ( !is_plain_hashref($line_ctx) ) {
		$line_ctx = {};
	}
	my $passage = {
		'parsed'   => $parsed,
		'scope'    => $scope // '',
		'line_ctx' => $line_ctx,
		'now'      => $line_ctx->{now} // time,
		'rule'     => $lines,
	};
	if ( $lines->{message} ) {
		$passage->{message} = $parsed->{message};
	} elsif ( $lines->{fields} ) {
		$passage->{fields} = $parsed->{fields};
	}

	my $last_always = $bound->{last_always};
	foreach my $gate_int ( $early .. $#{$gates} ) {
		if ( !$gates->[$gate_int]->ask($passage) ) {
			return [];
		}
		# nothing standing and nothing to come, so only a gate that is asked
		# regardless is worth going on for
		if (   $passage->{refused}
			&& $gate_int >= $last_always
			&& !( defined( $passage->{results} ) && @{ $passage->{results} } ) )
		{
			return [];
		}
	} ## end foreach my $gate_int ( $early .. $#{$gates} )

	# what a gate of the offense phase reads of the line... the time and scope it
	# keeps state by, and the message for one that tests the MESSAGE
	my $offenses = stand($passage);
	foreach my $offense ( @{$offenses} ) {
		$offense->{now}   = $passage->{now};
		$offense->{scope} = $passage->{scope};
		if ( defined( $passage->{message} ) ) {
			$offense->{message} = $passage->{message};
		}
	}

	return $offenses;
} ## end sub walk_line

=head2 check

Checks a parsed line against the rule with no context behind it, taking it
down the gates of the line phase as L</walk_line> does. Returns undef for no
match. For a match, returns the offense the line made, a hash as below, with
any further offenses a earlier line left waiting on this one under C<more>.
The gates of the offense phase are not asked.

    { 'data' => { 'SRC' => '1.2.3.4' }, 'regexp' => 0 }

    my $found = $rule->check( $parsed, $scope, $line_ctx );

=cut

sub check {
	my ( $self, $parsed, $scope, $line_ctx ) = @_;

	my ( $found, @more ) = @{ $self->walk_line( $self->{line_walk}, $parsed, $scope, $line_ctx ) };
	if ( defined($found) && @more ) {
		$found->{more} = \@more;
	}

	return $found;
} ## end sub check

=head2 sweep_state

Drops expired correlation context and pending deferred offenses. A no-op
for rules with out any. Call it every so often, so expiry does not depend on
traffic.

    $rule->sweep_state($now);

=cut

sub sweep_state {
	my ( $self, $now ) = @_;

	$now //= time;
	correlation_prune( $self->{correlation}, $now );
	foreach my $gate ( @{ $self->{rule_gates} } ) {
		$gate->sweep_state($now);
	}

	return;
} ## end sub sweep_state

=head2 dump_state

Returns the live correlation state, context and pendings, as a plain data
structure for persisting... undef when there is none. Kept somewhere, a
restart need not forget a half correlated offense.

    my $state = $rule->dump_state;

=cut

sub dump_state {
	my ($self) = @_;

	my $store = $self->{correlation};
	if ( !%{ $store->{context} } && !%{ $store->{pending} } ) {
		return undef;
	}

	# a copy of the top level, so nothing a caller adds to what it was handed
	# lands in the live store
	return { %{$store} };
} ## end sub dump_state

=head2 restore_state

Restores correlation state from what L</dump_state> returned, dropping
anything already expired as of $now. Merges into whatever is present
rather than replacing, so it is safe to call at start.

    $rule->restore_state( $state, $now );

=cut

sub restore_state {
	my ( $self, $state, $now ) = @_;

	correlation_restore( $self->{correlation}, $state, $now // time );

	return;
}

1;
