package Log::Gate;

use v5.40;
# log data is raw bytes of unknown encoding... under unicode_strings \s, \w,
# lc, and /i would read a high byte as a Latin-1 character, so it stays off
no feature 'unicode_strings';
use Exporter   qw( import );
use Ref::Util  qw( is_plain_arrayref is_plain_hashref );
use List::Util qw( uniqstr );

our @EXPORT_OK
	= qw( gate_class compile_rule_gates bind_rule_gates line_walk_of walk_offense stand passage_fields own_fields keep_harvest passage_envelope settle_offenders );

=head1 NAME

Log::Gate - A list of gates a log line goes down to be a match, each type a module that can be dropped in.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Log::Gate       qw( bind_rule_gates walk_offense );
    use Log::Gate::Rule ();
    use Log::Parser     ();

    my $rule = Log::Gate::Rule->new(
        'name'       => 'guesses',
        'type'       => 'syslog',
        'rule_gates' => [
            { 'daemons'        => ['sshd'] },
            { 'message_regexp' => ['^Invalid user (?<USER>\S+) from %%%%SRC%%%%'] },
            { 'country'        => { 'isnot' => ['US'], 'vars' => ['SRC'] } },
            { 'mark'           => { 'name' => 'guessed', 'ttl' => 21600, 'var' => 'SRC' } },
        ],
    );

    # once, with whatever the gates of the rule need
    my %marks;
    my %context = ( 'locator' => \&country_of, 'marks' => sub { return \%marks; } );
    my $bound   = bind_rule_gates( $rule->rule_gates, \%context, 'The rule "guesses"' );

    # for each line, then for each offense the line made
    my $parsed = Log::Parser::parse( 'syslog', $line );
    foreach my $offense ( @{ $rule->walk_line( $bound, $parsed ) } ) {
        if ( walk_offense( $bound, $offense ) ) {
            print $offense->{data}{USER} . ' from ' . $offense->{data}{SRC} . "\n";
        }
    }

=head1 DESCRIPTION

Everything a rule matches with is a gate, and a rule names its gates under
C<rule_gates>, a list, each entry a hash of one key, the gate type, over what
that gate is told. A type may be named more than once. As YAML the list of
the L</SYNOPSIS> is as below.

    rule_gates:
      - daemons: [ sshd ]
      - message_regexp:
          - '^Invalid user (?<USER>\S+) from %%%%SRC%%%%'
      - country: { isnot: [ US ], vars: [ SRC ] }
      - mark: { name: guessed, ttl: 21600, var: SRC }

This only gives the verdict. Reading the logs, keeping what is to outlive the
process, and acting on a offense are the caller's.

Each type is a class under this namespace named exactly as the type is
written... C<country> is L<Log::Gate::country>. A type is loaded the first
time a rule names it, so one from another dist, or of your own, is there to
use once its module is installed. See L</WRITING A TYPE>.

A gate is of one of two phases, going by what it reads, and each phase is
asked in the order the rule wrote it.

    - line :: Reads the line. Asked once per line, handed the line's
          L<passage|/THE PASSAGE>. It may turn the line away outright, lay
          fields down, make a offense, or refuse one. C<daemons>,
          C<message_regexp>, and C<gate> are of it.

    - offense :: Reads a offense the line made. Asked once per offense,
          handed the L<offense|/THE OFFENSE>. It may veto it, name its
          offenders, drop some of them, or brand them. C<country>
          and C<mark> are of it.

A gate has three stages to its life. It is compiled once when its rule
loads, where what it is told is vetted and a rule that can not have it is
refused. It is bound once for each place the rule is used, such as each log
it is run over, where the names it uses are resolved against that place's
lists and it is handed what it judges over. Then it is asked.

=head1 THE OFFENDERS

The offenders of a offense are the values it is held against, addresses most
often. A gate told no C<var> or C<vars> to read is asked of each of them, so
one of the list has to have named them above it. None of the types of this
dist do, as who a offense is held against is for what uses it to say. A type
that does is one whose L</naming> says so.

With out one, every gate has to be told the var it is to read, as those of
the L</SYNOPSIS> are.

=head1 THE PASSAGE

What a gate of the line phase is handed, one per line per rule, made by
L<Log::Gate::Rule/walk_line>. A hash of...

    - parsed :: The parsed line. The only key there is for a L</early>
          gate asked ahead of the rest.

    - scope :: What walls the state kept for one log off from that of
          another, a name of the caller's choosing.

    - line_ctx :: The line context... C<now>, the line's C<seq> and
          C<source>, and the C<tracked> record store.

    - now :: The time of the line.

    - message :: The line's message, for the types that match on one.

    - fields :: The line's field space, when it has one... the fields of a
          json record, the fields of a access or error log line, or what
          C<message_json> and C<mungers> laid down. It may be shared between
          rules, so L</own_fields> is how a gate that writes to it gets a
          copy of its own.

    - rule :: What the rule is to a line, a hash of C<implicit>, true when
          the rule has no gate that makes the offense, so the line's fields
          are the offense once every gate has let them by, C<harvests>, true
          when it has a C<track> gate, and C<build_fields>, what builds the
          field space of a type whose parser hands none over.

    - own :: The line's own offense, once a gate has made it.

    - refused :: True once the line's own offense has been refused.

    - results :: Array ref of the offenses standing, the line's own first
          and then any a earlier line left waiting on this one.

    - harvest :: Array ref of the data of the offenses as they stood once
          the matcher was asked, for a rule with a C<track> gate, whatever a
          gate below then made of them. See L</keep_harvest>.

    - digested :: Hash of the vars a C<digest> gate has put a hash in, once
          one has.

=head1 THE OFFENSE

What a gate of the offense phase is handed. A hash of...

    - data :: The found data, every field and capture of the offense.

    - regexp :: Which entry of the matcher made it, or undef.

    - message :: The message of the line, for the types that match on one.

    - now :: The time of the line.

    - subjects :: Once named, array ref of what the offense counts against,
          each a hash of the C<var> that named it and its C<value>. Set by
          a gate whose L</naming> says it names them.

    - offenders :: Once settled, array ref of the values of the subjects, or
          a empty one when what named the subjects names no offenders.

    - scope :: What the offense is of, the scope of the passage it came
          from. A gate that keeps state of its own keeps it by this.

    - weight_times :: What the weigh gates have multiplied the weight of the
          offense by, undef for nothing. For the caller to read.

    - set / lifted :: Array refs of the brands set on and lifted from it,
          each a hash of C<name> and C<key>.

    - usedns :: A sub taking the subjects array ref and returning the
          subjects with any hostname among them handled as the caller wants
          it, such as resolved to its addresses. What L</settle_offenders>
          settles them through. undef when there is none.

    - judged :: True for a offense a earlier line left waiting that this
          line completed, as a capture gate's correlation does. Already
          judged by the gates of the rule that left it, it is let by the
          gates of this line rather than judged again.

    - digested :: The C<digested> of the passage it was left waiting by, for
          one that a earlier line left.

=head1 THE CONTEXT

What a gate is bound over, a hash the caller fills. Only what the gates of
the rule need has to be there, which the L</needs> of each says. The keys the
types of this dist read are as below, and a type from elsewhere documents its
own.

    - marks :: A sub returning the mark store.

    - locator :: A sub taking a address and returning its ISO 3166 country
          code upcased, or undef for one it can not place.

    - asn_locator :: A sub taking a address and returning the network it is
          on, a hash of C<number>, the AS number, and C<org>, the name of who
          runs it or undef, or undef for one it can not place.

    - city_locator :: A sub taking a address and returning where it is, a
          hash of C<lat> and C<lon>, in degrees, and C<radius>, the
          kilometres that is good to, or undef for one it can not place.

    - resolver :: A sub returning the resolver, or undef when there is none
          to ask. The resolver is a hash of C<reverse> and C<forward>, each a
          sub answering a array ref of names or addresses, a empty one for
          authoritative absence, or undef for a failure.

    - dnsbl :: A sub returning the blocklist asker, or undef when there is
          none to ask with. The asker is a sub taking a zone and a address
          and answering a array ref of the addresses the zone lists it
          under, a empty one when it does not, or undef for a failure.

    - accounts :: A sub taking a name and returning the account of the host
          it is, a hash of C<uid>, C<gid>, and C<shell>, or undef when it is
          none. Any of the three may be missing where it is not known.

    - uptime :: A sub returning how many seconds the program has been up, or
          undef for one there is no saying it of.

    - account_names :: A sub returning a array ref of the names of the
          accounts of the host.

    - groups :: A sub taking a group name and returning the group, a hash of
          C<gid> and C<members>, the last a hash keyed by the names the
          group lists, or undef when there is none.

    - digest_key :: The key a C<digest> gate hashes under, or undef for none.

    - country_codes :: Hash of the named country code lists.

    - asn_lists :: Hash of the named AS number lists, each number bare.

    - active_time :: Hash of the named time windows.

    - internal :: A sub taking a value and returning true when it is one of
          the operator's own hosts.

    - brandable :: A sub taking a offender and returning true when it may be
          branded.

    - on_set / on_unset :: Subs told of each brand set and lifted, or undef.

C<marks>, C<resolver>, and C<dnsbl> hand the thing over when asked so a gate judges
over what is there at the time, not what was there when it was bound.

=head1 WRITING A TYPE

A type is a class under this namespace with this one as its parent, named
exactly as the type is written in a rule... C<my_gate> is
C<Log::Gate::my_gate>. It has to have L</compile> and either
L</ask> or, for a gate of the offense phase that only judges, L</holds>. The
rest have defaults. A gate is a blessed hash, of which the keys C<type>,
C<where>, and C<context> are this class's.

Any dist may ship one, and there is nothing to register. The below is the
whole of one, holding when the value of a var is longer than it is told.

    package Log::Gate::long_value;

    use v5.40;
    use parent 'Log::Gate';
    use Log::Gate::Shape qw( check_hash );

    sub compile {
        my ( $self, $args, $where ) = @_;

        check_hash( $args, { 'required' => { 'var' => 'string', 'over' => 'positive_int' } }, $where );
        $self->{var}  = $args->{var};
        $self->{over} = $args->{over};

        return;
    }

    sub holds {
        my ( $self, $data ) = @_;

        my $value = $data->{ $self->{var} };
        return ( defined($value) && length($value) > $self->{over} ) ? 1 : 0;
    }

    1;

A rule then has it as any other.

    - long_value: { var: USER, over: 64 }

The names are shared by everything that is installed, so give one a name that
another dist is not likely to want.

=head1 METHODS

=head2 new

Makes a gate out of one C<rule_gates> entry, at rule load, handing what it
was told to the type's L</compile>. Called by L</compile_rule_gates>.

    - type :: The type name, for the messages.

    - args :: What the entry tells the gate, as the author wrote it.

    - where :: The lead in for the die messages, naming the gate and its
          rule.

    - rule :: The rule object the gate is for. It is still being built, so
          only what its def and its type answer is there to ask.

    my $gate = Log::Gate::country->new(
        'type'  => 'country',
        'args'  => { 'isnot' => ['US'] },
        'where' => 'The country gate of the rule "syslog/sshd" (rule_gates entry 0)',
        'rule'  => $rule,
    );

=cut

sub new {
	my ( $class, %arg ) = @_;

	my $self = bless( { 'type' => $arg{type}, 'where' => $arg{where} }, $class );
	$self->compile( $arg{args}, $arg{where}, $arg{rule} );

	return $self;
}

=head2 compile

A type's own. Vets what the gate was told and keeps what it will judge by on
the object, dying on anything malformed, or on a rule that can not have the
gate, the passed C<$where> leading the message. Returns nothing.

    $gate->compile( $args, $where, $rule );

=head2 settle

Called once every gate of the rule is compiled, with the array ref of them
all in the order written, for what a gate can only check or take from the
gates beside it. Dies on a list the gate can not be in. Does nothing unless
the type says otherwise.

    $gate->settle( \@gates, $rule );

=cut

sub settle {
	return;
}

=head2 phase

Returns the phase the gate is of, C<line> or C<offense>. C<offense> unless
the type says otherwise.

    my $phase = $gate->phase;

=cut

sub phase {
	return 'offense';
}

=head2 ask

Asks the gate. One of the line phase is handed the L<passage|/THE PASSAGE>
and returns false to turn the line away outright, nothing below it then
being asked, else true. One of the offense phase is handed the
L<offense|/THE OFFENSE> and returns false to veto it, else true.

A gate of the offense phase that only judges need not have one. This one
asks its L</holds>, once of the offense for a gate of the result L</pass>,
and once of each offender for one of the offender pass, dropping the
offenders it does not hold for and vetoing a offense left with none of the
ones it had.

    if ( !$gate->ask($passage) ) { ... }

=cut

sub ask {
	my ( $self, $offense ) = @_;

	if ( $self->pass eq 'result' ) {
		return $self->holds( $offense->{data}, undef, $offense->{now} );
	}

	my $offenders = settle_offenders($offense);
	if ( !@{$offenders} ) {
		return 1;
	}
	my @survivors = grep { $self->holds( $offense->{data}, $_, $offense->{now} ) } @{$offenders};
	$offense->{offenders} = \@survivors;

	return @survivors ? 1 : 0;
} ## end sub ask

=head2 filter_line

What a gate of the line phase that only judges asks with, the type's own
L</passes> being the judgment. Every offense standing that the rule's own
gates have yet to judge is kept or dropped by it, one a earlier line left
already judged being let by. And while the line's own offense is still only
the fields it would be made of, those are judged, and the offense refused
when they do not pass. Always returns 1, as a gate that judges turns no line
away outright... a harvest below it still has its turn.

    sub ask { my ( $self, $passage ) = @_; return $self->filter_line($passage); }

=cut

sub filter_line {
	my ( $self, $passage ) = @_;

	my $results = $passage->{results};
	if ( defined($results) && @{$results} ) {
		my @kept;
		foreach my $offense ( @{$results} ) {
			if ( $offense->{judged} || $self->passes( $offense->{data}, $passage ) ) {
				push( @kept, $offense );
			} elsif ( defined( $passage->{own} ) && $offense == $passage->{own} ) {
				$passage->{refused} = 1;
			}
		}
		$passage->{results} = \@kept;
	} ## end if ( defined($results) && @{$results} )

	if ( !defined( $passage->{own} ) && !$passage->{refused} ) {
		my $fields = passage_fields($passage);
		if ( defined($fields) && !$self->passes( $fields, $passage ) ) {
			$passage->{refused} = 1;
		}
	}

	return 1;
} ## end sub filter_line

=head2 passes

A type's own, for a gate of the line phase that asks by L</filter_line>.
Judges one data hash, the fields of a offense or of the line, handed the
passage beside it. Returns true when it passes.

    if ( $gate->passes( $data, $passage ) ) { ... }

=head2 of_types

Dies, the passed C<$where> leading the message, unless the rule is of one of
the passed types... how a gate refuses a rule whose lines do not have what
it reads.

    $gate->of_types( $rule, $where, 'syslog', 'raw' );

=cut

sub of_types {
	my ( $self, $rule, $where, @types ) = @_;

	my $rule_type = $rule->type;
	if ( !grep { $_ eq $rule_type } @types ) {
		die( $where . ' is on a ' . $rule_type . ' rule, and only a ' . join( ' or ', @types ) . ' rule can have one' );
	}

	return;
} ## end sub of_types

=head2 holds

A type's own, for a gate of the offense phase that only judges. Judges one
offense, C<$data> being the found data and C<$now> the time of the line.
C<$ip> is the candidate offender for a gate of the offender pass, and undef
for one of the result pass. Returns 1 when the gate holds, else 0. What can
not be answered has to fail closed.

    if ( $gate->holds( $data, $ip, $now ) ) { ... }

=head2 pass

For a gate that judges by L</holds>, returns what it is asked of...
C<result> for one keyed by a C<var> or C<vars>, asked once of the offense,
and C<offender> for one keyed by neither, asked once of each offender. A
type that keys some other way overrides it.

    my $pass = $gate->pass;

=cut

sub pass {
	my ($self) = @_;

	return ( defined( $self->{var} ) || defined( $self->{vars} ) ) ? 'result' : 'offender';
}

=head2 reads_offenders

Returns true when the gate reads the offenders of a offense, and so has to
have a gate that names them above it. True for a gate of the offense phase whose
L</pass> is C<offender>, unless the type says otherwise.

    if ( $gate->reads_offenders ) { ... }

=cut

sub reads_offenders {
	my ($self) = @_;

	return ( $self->phase eq 'offense' && $self->pass eq 'offender' ) ? 1 : 0;
}

=head2 naming

Returns what the gate names of a offense... C<offender> for one that names
the subjects the offense counts against, each of them a offender, C<subject>
for one whose subjects are no offenders, so that nothing may be asked of
them, and undef for one that names nothing. undef unless the type says
otherwise. A rule can have the one gate that names anything.

One that names sets the C<subjects> of the offense, and one naming no
offenders its C<offenders> to a empty array ref as well.

    if ( defined( $gate->naming ) ) { ... }

=cut

sub naming {
	return undef;
}

=head2 offender_vars

Returns the list of the vars the gate takes the offenders from, for a gate
whose L</naming> is C<offender>, so one that would rewrite such a var can
refuse to. A empty list unless the type says otherwise.

    foreach my $var ( $gate->offender_vars ) { ... }

=cut

sub offender_vars {
	return ();
}

=head2 plain_vars

Returns the list of the vars the gate has to read the value of as it was
found, one that looks a name up being no use on a hash of it. A C<digest>
gate refuses to hash one of them in place. A empty list unless the type says
otherwise.

    foreach my $var ( $gate->plain_vars ) { ... }

=cut

sub plain_vars {
	return ();
}

=head2 makes

Returns true for a gate of the line phase that makes the offense, as
C<message_regexp> does. The fields of the line are the offense when nothing
in the list does. False unless the type says otherwise.

    if ( $gate->makes ) { ... }

=cut

sub makes {
	return 0;
}

=head2 judges

Returns true for a gate of the line phase that picks lines out well enough
for what is left to be a offense, as C<gate> and C<status> do. A rule has to
have one of these or one that L</makes> the offense. False unless the type
says otherwise.

    if ( $gate->judges ) { ... }

=cut

sub judges {
	return 0;
}

=head2 lays_fields

Returns true for a gate of the line phase that reads fields out of a message,
as C<message_json> does. A line that is only a message has none to judge with
out one. False unless the type says otherwise.

    if ( $gate->lays_fields ) { ... }

=cut

sub lays_fields {
	return 0;
}

=head2 idle

Returns true for a gate there is nothing to ask of, one that is only there
for a gate beside it to read, or one told to do nothing. It is then left out
when the rule is bound. False unless the type says otherwise.

    if ( $gate->idle ) { ... }

=cut

sub idle {
	return 0;
}

=head2 once

Returns true for a type a rule can name only once, as its one matcher is.
False unless the type says otherwise.

    if ( $gate->once ) { ... }

=cut

sub once {
	return 0;
}

=head2 early

Returns true for a gate of the line phase that reads nothing of the passage
but the parsed line and does nothing but turn the line away. The ones that
lead a rule's list are asked before the rest of the passage is made, which
most lines a rule is offered then never need. False unless the type says
otherwise.

    if ( $gate->early ) { ... }

=cut

sub early {
	return 0;
}

=head2 always

Returns true for a gate of the line phase that is asked though no offense
stands, as the harvest of a tracked record is. False unless the type says
otherwise.

    if ( $gate->always ) { ... }

=cut

sub always {
	return 0;
}

=head2 needs

Returns the list of the L<context|/THE CONTEXT> keys the gate can not judge
with out. A empty list unless the type says otherwise.

    foreach my $need ( $gate->needs ) { ... }

=cut

sub needs {
	return ();
}

=head2 wants

Returns the list of the L<context|/THE CONTEXT> keys the gate uses when they
are there and does with out when they are not. A empty list unless the type
says otherwise.

    foreach my $want ( $gate->wants ) { ... }

=cut

sub wants {
	return ();
}

=head2 bound

Returns the gate bound over a context... a copy holding the context keys it
L</needs> and L</wants> under its C<context> key, or the gate itself when it
names none. A type that resolves names against the lists of a context overrides
this to do so, dying on a name the context does not define, the passed
C<$where> leading the message.

    my $bound = $gate->bound( \%context, 'The rule "syslog/sshd"' );

=cut

sub bound {
	my ( $self, $context, $where ) = @_;

	my @held = ( $self->needs, $self->wants );
	if ( !@held ) {
		return $self;
	}

	return bless( { %{$self}, 'context' => { map { $_ => $context->{$_} } @held } }, ref($self) );
} ## end sub bound

=head2 sweep_state

Drops whatever state the gate holds that has expired as of the passed time.
Called from the rule's own sweep, so expiry does not depend on traffic.
Does nothing unless the type says otherwise.

    $gate->sweep_state($now);

=cut

sub sweep_state {
	return;
}

=head1 FUNCTIONS

=head2 gate_class

Returns the class of a gate type, loading it on first asking. Dies, the
passed C<$where> leading the message, on a name that is not a type name, on
a type there is no class for, and on a class that is not a
C<Log::Gate>. The name has to be lower case words joined by
C<_>, so nothing from outside this namespace can be named.

    my $class = gate_class( 'country', $where );    # Log::Gate::country

=cut

# the classes of the gate types loaded so far, by type name
my %loaded_class;

sub gate_class {
	my ( $type, $where ) = @_;

	if ( defined( $loaded_class{$type} ) ) {
		return $loaded_class{$type};
	}

	if ( $type !~ /^[a-z][a-z0-9]*(?:_[a-z0-9]+)*$/ ) {
		die( $where . ' names the gate "' . $type . '", which is not a gate type name' );
	}
	my $class = 'Log::Gate::' . $type;
	my $file  = $class . '.pm';
	$file =~ s{::}{/}g;

	try {
		require $file;
	} catch ($caught) {
		# a class that is not there is a type that does not exist, which reads
		# better said so than as the search of @INC perl reports it as
		if ( $caught =~ /^Can't locate \Q$file\E / ) {
			die( $where . ' names the gate "' . $type . '", which is not a known gate type' );
		}
		die( $where . ' names the gate "' . $type . '", whose class ' . $class . ' did not load... ' . $caught );
	}
	if ( !$class->isa(__PACKAGE__) ) {
		die( $where . ' names the gate "' . $type . '", whose class ' . $class . ' is not a ' . __PACKAGE__ );
	}

	$loaded_class{$type} = $class;
	return $class;
} ## end sub gate_class

=head2 compile_rule_gates

Compiles a rule's C<rule_gates> list into its gates, in the order written,
at rule load. Dies on a list that is not a non-empty array, a entry that is
not a hash of one key, a type that does not load, a gate whose phase is
neither line nor offense, a type with nothing to be asked by, whatever a
type's own L</compile> or L</settle> refuses, a second gate of a type a rule
can name L</once>, a second gate that L<names|/naming> anything, a gate that
reads the offenders of a offense with nothing above it to name them, and such
a gate under one that names no offenders.

    - rule_gates :: The list as the author wrote it, or undef for a rule
          with out any.

    - rule :: The rule object, handed on to each gate. A L<Log::Gate::Rule>,
          or anything with the C<type>, C<known_fields>,
          C<envelope_fields>, and C<correlation> of one.

    - rule_name :: The rule's name, for the die messages.

Returns a array ref of the gates, a empty one for a rule with out any.

    my $gates = compile_rule_gates( $def->{rule_gates}, $rule, 'syslog/sshd' );

=cut

sub compile_rule_gates {
	my ( $rule_gates, $rule, $rule_name ) = @_;

	if ( !defined($rule_gates) ) {
		return [];
	}

	my $list_where = 'The rule_gates of the rule "' . $rule_name . '"';
	if ( !is_plain_arrayref($rule_gates) || !@{$rule_gates} ) {
		die( $list_where . ' is not a non-empty array' );
	}

	my @gates;
	# the gate that has named who a offense counts against by this point in
	# the list, or undef while nothing has
	my $named_by;
	foreach my ( $entry_int, $entry ) ( indexed @{$rule_gates} ) {
		my $entry_where = $list_where . ' entry ' . $entry_int;
		if ( !is_plain_hashref($entry) || scalar( keys( %{$entry} ) ) != 1 ) {
			die( $entry_where . ' is not a hash of one key, the gate type' );
		}
		my ($type) = keys( %{$entry} );

		my $where = 'The ' . $type . ' gate of the rule "' . $rule_name . '" (rule_gates entry ' . $entry_int . ')';
		my $gate  = gate_class( $type, $entry_where )->new(
			'type'  => $type,
			'args'  => $entry->{$type},
			'where' => $where,
			'rule'  => $rule,
		);

		# a phase that is neither would leave the gate in a list nothing
		# asks, so a rule the author gated would count ungated... better
		# found now than never
		my $phase = $gate->phase;
		if ( $phase ne 'line' && $phase ne 'offense' ) {
			die( $where . ' is of the phase "' . $phase . '", which is neither line nor offense' );
		}

		# a gate that is asked has to have something to be asked by... a ask
		# of its own or, for one of the offense phase, the holds this class's
		# ask judges by. found now, as it is otherwise found by the first
		# line to reach the gate
		if ( !$gate->idle && $gate->can('ask') == \&ask && ( $phase ne 'offense' || !$gate->can('holds') ) ) {
			die(      $where
					. ' is of a type with no '
					. ( $phase eq 'offense' ? 'ask or holds' : 'ask' )
					. ' method, so it can not be asked' );
		}

		# a gate that reads the offenders has to have them named above it, and
		# one that names no offenders leaves it nobody, so such a gate would
		# never be asked of anyone
		if ( $gate->reads_offenders ) {
			if ( !defined($named_by) ) {
				die( $where . ' keys on the offender, and no gate above it names one' );
			}
			if ( $named_by->naming ne 'offender' ) {
				die(      $where
						. ' keys on the offender, which a rule with a '
						. $named_by->{type}
						. ' does not have... name a var for it to check' );
			}
		} ## end if ( $gate->reads_offenders )
		if ( defined( $gate->naming ) ) {
			if ( defined($named_by) ) {
				die( $where . ' comes after a ' . $named_by->{type} . ', and a rule names who it counts against once' );
			}
			$named_by = $gate;
		}
		if ( $gate->once && grep { $_->{type} eq $type } @gates ) {
			die( $where . ' is the second ' . $type . ' gate of the rule, which can have the one' );
		}

		push( @gates, $gate );
	} ## end foreach my ( $entry_int, $entry ) ( indexed @{$rule_gates...})

	foreach my $gate (@gates) {
		$gate->settle( \@gates, $rule );
	}

	return \@gates;
} ## end sub compile_rule_gates

=head2 bind_rule_gates

Binds a rule's gates over a context and sorts them by phase, each phase
keeping the order of the list. Dies, the passed C<$where> leading the
message, on a gate that L</needs> something the context does not have, and
on whatever a gate's own L</bound> refuses. A L</idle> gate is left out, and
nothing else ever is, as a gate left out is a rule counting what its author
gated off.

    - gates :: Array ref of the gates, as L</compile_rule_gates> returns.

    - context :: The L<context|/THE CONTEXT>.

    - where :: The lead in for the die messages, naming the rule and what it
          is being bound for.

Returns a hash ref of C<line> and C<offense>, each a array ref of the bound
gates of that phase, either possibly empty, C<early>, how many of the gates
leading C<line> are L</early> ones, and C<last_always>, the place in C<line>
of the last gate that is asked though no offense stands, -1 when there is
none.

    my $bound = bind_rule_gates( $gates, \%context, 'The rule "syslog/sshd"' );

=cut

sub bind_rule_gates {
	my ( $gates, $context, $where ) = @_;

	my %bound = ( 'line' => [], 'offense' => [], 'early' => 0, 'last_always' => -1 );
	foreach my $gate ( @{$gates} ) {
		if ( $gate->idle ) {
			next;
		}
		my @unmet = grep { !defined( $context->{$_} ) } $gate->needs;
		if (@unmet) {
			die(      $where
					. ' has a '
					. $gate->{type}
					. ' gate, which can not judge with out '
					. join( ', ', @unmet )
					. ', and there is none here' );
		}
		my $phase = $gate->phase;
		push( @{ $bound{$phase} }, $gate->bound( $context, $where ) );
		if ( $phase eq 'line' && $gate->always ) {
			$bound{last_always} = $#{ $bound{line} };
		}
		if ( $phase eq 'line' && $gate->early && $bound{early} == $#{ $bound{line} } ) {
			$bound{early}++;
		}
	} ## end foreach my $gate ( @{$gates} )

	return \%bound;
} ## end sub bind_rule_gates

=head2 line_walk_of

Returns what L<Log::Gate::Rule/walk_line> takes for a rule's
gates as they are, unbound... the gates of the line phase, which need
nothing of a context, in the order of the list, a L</idle> one left out,
with C<early> and C<last_always> as L</bind_rule_gates> gives them. For
checking a line against a rule with no context to bind it over.

    my $line_walk = line_walk_of($gates);
    my $offenses  = $rule->walk_line( $line_walk, $parsed, $scope, $line_ctx );

=cut

sub line_walk_of {
	my ($gates) = @_;

	my %line_walk = ( 'line' => [], 'early' => 0, 'last_always' => -1 );
	foreach my $gate ( @{$gates} ) {
		if ( $gate->idle || $gate->phase ne 'line' ) {
			next;
		}
		push( @{ $line_walk{line} }, $gate );
		if ( $gate->always ) {
			$line_walk{last_always} = $#{ $line_walk{line} };
		}
		if ( $gate->early && $line_walk{early} == $#{ $line_walk{line} } ) {
			$line_walk{early}++;
		}
	} ## end foreach my $gate ( @{$gates} )

	return \%line_walk;
} ## end sub line_walk_of

=head2 walk_offense

Takes one offense down the gates of the offense phase, in order. Returns 1
when it is left standing, 0 when a gate vetoed it, the gates below that one
not being asked.

    if ( walk_offense( $bound, $offense ) ) { ... }

=cut

sub walk_offense {
	my ( $bound, $offense ) = @_;

	foreach my $gate ( @{ $bound->{offense} } ) {
		if ( !$gate->ask($offense) ) {
			return 0;
		}
	}

	return 1;
} ## end sub walk_offense

=head2 stand

Returns the array ref of the offenses standing in a passage, first making
the line's own out of its fields when the rule leaves that to them... a
rule with no gate that makes the offense, whose every gate let the fields
by.

    foreach my $offense ( @{ stand($passage) } ) { ... }

=cut

sub stand {
	my ($passage) = @_;

	if ( $passage->{rule}{implicit} && !defined( $passage->{own} ) && !$passage->{refused} ) {
		my $fields = passage_fields($passage);
		if ( defined($fields) ) {
			$passage->{own} = { 'data' => { %{$fields} }, 'regexp' => undef };
			unshift( @{ $passage->{results} //= [] }, $passage->{own} );
		} else {
			$passage->{refused} = 1;
		}
	}

	return $passage->{results} // [];
} ## end sub stand

=head2 passage_fields

Returns the field space of a passage's line, building it on first asking for
a type whose parser hands none over. undef for a line with none.

    my $fields = passage_fields($passage);

=cut

sub passage_fields {
	my ($passage) = @_;

	if ( !defined( $passage->{fields} ) && defined( $passage->{rule}{build_fields} ) ) {
		$passage->{fields}       = $passage->{rule}{build_fields}->( $passage->{parsed} );
		$passage->{fields_owned} = 1;
	}

	return $passage->{fields};
} ## end sub passage_fields

=head2 keep_harvest

Keeps the data of the offenses standing as the C<harvest> of a passage, when
the rule has a C<track> gate. For a matcher to call once it has been asked, as
a tracked record is of the transaction and not of the offenses, and is to have
what the line made though a gate below refuse it. One a earlier line left
waiting that is judged already is not of this line, so is left out.

    keep_harvest($passage);

=cut

sub keep_harvest {
	my ($passage) = @_;

	if ( $passage->{rule}{harvests} ) {
		$passage->{harvest} = [ map { $_->{data} } grep { !$_->{judged} } @{ $passage->{results} // [] } ];
	}

	return;
}

=head2 own_fields

Returns the field space of a passage's line as a hash the rule alone holds,
copying it first when it is one every rule on the line shares. For a gate
that writes to the fields, as a tracked record lifted into them is. undef
for a line with none.

    my $fields = own_fields($passage);

=cut

sub own_fields {
	my ($passage) = @_;

	my $fields = passage_fields($passage);
	if ( defined($fields) && !$passage->{fields_owned} ) {
		$fields                  = { %{$fields} };
		$passage->{fields}       = $fields;
		$passage->{fields_owned} = 1;
	}

	return $fields;
} ## end sub own_fields

=head2 passage_envelope

Returns the syslog envelope of a passage's line, the reserved C<syslog.*>
fields a correlation key may name beside the captures, building it on first
asking.

    my $envelope = passage_envelope($passage);

=cut

sub passage_envelope {
	my ($passage) = @_;

	my $parsed = $passage->{parsed};
	$passage->{envelope} //= {
		'syslog.daemon' => $parsed->{daemon},
		'syslog.host'   => $parsed->{hostname},
		'syslog.pid'    => $parsed->{pid},
	};

	return $passage->{envelope};
} ## end sub passage_envelope

=head2 settle_offenders

Returns the array ref of a offense's offenders, settling them out of its
subjects on first asking... any hostname among them handled as the offense's
C<usedns> sub has it, when it has one, and each value kept once however many
vars named it. A empty one for a offense with out subjects.

    my $offenders = settle_offenders($offense);

=cut

sub settle_offenders {
	my ($offense) = @_;

	if ( !defined( $offense->{offenders} ) ) {
		my $subjects = $offense->{subjects} // [];
		if ( defined( $offense->{usedns} ) && @{$subjects} ) {
			$subjects = [ $offense->{usedns}->($subjects) ];
			$offense->{subjects} = $subjects;
		}
		$offense->{offenders} = [ uniqstr( map { $_->{value} } @{$subjects} ) ];
	}

	return $offense->{offenders};
} ## end sub settle_offenders

=head1 AUTHOR

Zane C. Bowers-Hadley, C<< <vvelox at vvelox.net> >>

=head1 BUGS

Please report any bugs or feature requests at
L<https://github.com/LilithSec/Log-Gate/issues>.

=head1 SUPPORT

You can find documentation for this module with the perldoc command.

    perldoc Log::Gate

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by Zane C. Bowers-Hadley.

This is free software, licensed under:

  The GNU General Public License, Version 2, June 1991, or (at your
  option) any later version.

=cut

1;    # End of Log::Gate
