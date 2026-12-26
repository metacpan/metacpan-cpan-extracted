package Log::Gate::stages;

use v5.40;
# log data is raw bytes of unknown encoding... under unicode_strings \s, \w,
# lc, and /i would read a high byte as a Latin-1 character, so it stays off
no feature 'unicode_strings';
use parent 'Log::Gate';
use List::Util             qw( uniqstr );
use Log::Gate              qw( passage_envelope keep_harvest );
use Log::Gate::Shape       qw( check_hash check_entries );
use Log::Gate::Marks       qw( bound_expiring_store );
use Log::Gate::Correlation qw( correlation_key_components correlation_key );
use Log::Gate::Tokens      qw( compile_tokened_regexp match_tokened );

=head1 NAME

Log::Gate::stages - The stages gate, making a offense of a sequence of lines.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    rule_gates:
      - daemons: [ sshd ]
      - stages:
          per: SRC
          stages:
            - message_regexp: [ '^Connection from %%%%SRC%%%%' ]
            - message_regexp: [ '^Bad protocol version identification .* from %%%%SRC%%%%' ]
              count: 3
              within: 60

=head1 DESCRIPTION

Makes a offense when its stages have been hit in order, each as many times
as it asks, and of no line before the one that completes the last. The
offense's data is the captures of every hit, a later one winning, with the
fields of the completing line underneath, and its C<stages> is the hits that
made it. A line that completes nothing makes no offense of its own.

The sequences are kept apart by its C<per>, or with out one there is a
single sequence per log file, the stages having to be hit by lines that
follow one another. A line that hits the stage a
sequence is waiting on advances it. One that hits the first stage and has no
sequence under way opens one, never trampling one already in flight. A hit
that comes too late or too far on kills the sequence, and the line may then
open a fresh one. Sequences are held in memory only, and a restart forgets
them.

A gate above it that judges the line's fields has judged before it is asked,
so a line already refused does not feed a sequence. A gate that is to judge
the completed sequence goes below it.

It is told a hash of...

    - stages :: The array of stages, in the order they are to be hit.

    - per :: Optional. What the sequences are kept apart by, so the stages
          of one offender are never completed by the lines of another... a
          capture of the stages' regexps, or a array of them to join into
          one key. On a syslog rule a component may be one of the reserved
          C<syslog.daemon>, C<syslog.host>, and C<syslog.pid>. A line with
          out a value for all of it is part of no sequence.

Each stage is a hash of...

    - message_regexp :: A non-empty array of regexp strings, which may use
          the C<%%%%TOKEN%%%%> tokens. The stage is hit by a line any of
          them matches.

    - count :: Optional. How many hits complete the stage, 1 by default.

    - within :: Optional. The most seconds since the last hit of the
          sequence, 600 when a sequence is waiting on a stage with out one.

    - skip :: Optional. The most lines of the log that may come between the
          last hit of the sequence and this one. Lines are only counted with in
          the one file, so it does not bound a hit from another file of the
          scope, which is left to the C<within>.

It is the whole matcher, so a rule with one can have no C<message_regexp>,
C<capture_regexp>, or C<message_json>. Only a syslog or raw rule can have
one, and only one.

=head1 METHODS

=head2 compile

Vets and compiles the stages, and the key of the C<per> when there is one.

    $gate->compile( $args, $where, $rule );

=cut

sub compile {
	my ( $self, $args, $where, $rule ) = @_;

	$self->of_types( $rule, $where, 'syslog', 'raw' );
	check_hash( $args, { 'required' => { 'stages' => 'any' }, 'optional' => { 'per' => 'any' } }, $where );
	if ( defined( $args->{per} ) ) {
		( $self->{per_key}, $self->{wants_envelope} )
			= correlation_key_components( $args->{per}, $where . ' per', $rule->envelope_fields );
	}

	my $stages_where = $where . ' stages';
	check_entries(
		$args->{stages},
		{
			'required' => {
				'message_regexp' =>
					{ 'each' => 'scalar', 'min' => 1, 'says' => 'a non-empty array of regexp strings' },
			},
			'optional' => { 'count' => 'positive_int', 'within' => 'positive_int', 'skip' => 'positive_int' },
		},
		$stages_where
	);

	my @stages;
	foreach my ( $stage_int, $stage ) ( indexed @{ $args->{stages} } ) {
		my $stage_where = $stages_where . ' entry ' . $stage_int;

		my @matchers;
		foreach my ( $entry_int, $regexp ) ( indexed @{ $stage->{message_regexp} } ) {
			push( @matchers, compile_tokened_regexp( $regexp, $stage_where . ' message_regexp entry ' . $entry_int ) );
		}

		push(
			@stages,
			{
				'matchers' => \@matchers,
				'count'    => defined( $stage->{count} )  ? $stage->{count} + 0  : 1,
				'within'   => defined( $stage->{within} ) ? $stage->{within} + 0 : undef,
				'skip'     => defined( $stage->{skip} )   ? $stage->{skip} + 0   : undef,
			}
		);
	} ## end foreach my ( $stage_int, $stage ) ( indexed @{ ...})
	$self->{stages} = \@stages;

	# the sequences under way, by scope and then by what per keys them on
	$self->{sequences} = {};

	return;
} ## end sub compile

=head2 settle

Dies when the rule has another matcher beside the stages.

=cut

sub settle {
	my ( $self, $gates ) = @_;

	my @beside = uniqstr(
		map { $_->{type} }
		grep {
				   $_->{type} eq 'message_regexp'
				|| $_->{type} eq 'capture_regexp'
				|| ( $_->{type} eq 'message_json' && !$_->idle )
		} @{$gates}
	);
	if (@beside) {
		die( $self->{where} . ' is beside ' . join( ', ', @beside ) . '... stages are the whole matcher' );
	}

	return;
} ## end sub settle

=head2 phase

Returns C<line>.

=cut

sub phase {
	return 'line';
}

=head2 makes

Returns 1. It makes the offense.

=cut

sub makes {
	return 1;
}

=head2 once

Returns 1, a rule having the one matcher.

=cut

sub once {
	return 1;
}

=head2 sweep_state

Drops the sequences nothing has fed since the within of the stage they wait
on, or the default hold.

    $gate->sweep_state($now);

=cut

sub sweep_state {
	my ( $self, $now ) = @_;

	my $sequences = $self->{sequences};
	foreach my $scope ( keys( %{$sequences} ) ) {
		foreach my $key ( keys( %{ $sequences->{$scope} } ) ) {
			if ( $sequences->{$scope}{$key}{expires} <= $now ) {
				delete( $sequences->{$scope}{$key} );
			}
		}
		if ( !%{ $sequences->{$scope} } ) {
			delete( $sequences->{$scope} );
		}
	} ## end foreach my $scope ( keys( %{$sequences} ) )

	return;
} ## end sub sweep_state

# how long, in seconds, a sequence waits for its next stage when that stage
# names no within of its own... also the life of one just opened. a hit exactly
# that long after the last is still in time, as it is at a within, so a sequence
# expires the second after
my $DEFAULT_WITHIN = 600;

=head2 ask

Feeds the line to the sequences, making the line's own offense when it
completes one and refusing it when it does not. Always returns 1.

    $gate->ask($passage);

=cut

sub ask {
	my ( $self, $passage ) = @_;

	if ( $passage->{refused} ) {
		return 1;
	}
	# nothing is made of a line unless it completes a sequence
	$passage->{refused} = 1;

	my $message  = $passage->{message};
	my $now      = $passage->{now};
	my $seq      = $passage->{line_ctx}{seq};
	my $stages   = $self->{stages};
	my $envelope = $self->{wants_envelope} ? passage_envelope($passage) : undef;
	my $store    = $self->{sequences}{ $passage->{scope} } //= {};

	# which stages this line hits, tried as asked for and remembered
	my @stage_caps;
	my $stage_match = sub {
		my ($stage_int) = @_;
		if ( !exists( $stage_caps[$stage_int] ) ) {
			my $caps;
			foreach my $matcher ( @{ $stages->[$stage_int]{matchers} } ) {
				$caps = match_tokened( $matcher, $message );
				if ( defined($caps) ) {
					last;
				}
			}
			$stage_caps[$stage_int] = $caps;
		} ## end if ( !exists( $stage_caps[$stage_int] ) )
		return $stage_caps[$stage_int];
	}; ## end $stage_match = sub

	# what a hit's sequence is kept under... the per components off this
	# line's captures and the envelope, or the log file when there is no per
	my $sequence_key = sub {
		my ($caps) = @_;
		if ( !defined( $self->{per_key} ) ) {
			return $passage->{line_ctx}{source} // '';
		}
		return correlation_key( $self->{per_key}, $caps, $envelope );
	};

	# a hit on the stage a sequence is waiting on advances it, the gap bounds
	# permitting... too late or too far kills the sequence, and the line may
	# then open a fresh one below
	foreach my ( $stage_int, $stage ) ( indexed @{$stages} ) {
		my $caps = $stage_match->($stage_int);
		if ( !defined($caps) ) {
			next;
		}
		my $key_value = $sequence_key->($caps);
		if ( !defined($key_value) ) {
			next;
		}
		my $sequence = $store->{$key_value};
		if ( !defined($sequence) || $sequence->{stage} != $stage_int ) {
			next;
		}
		# one past its expiry is dead even if the sweep has not gotten to it
		# yet, same as the context and the waiting offenses are judged at read
		if ( $sequence->{expires} <= $now ) {
			delete( $store->{$key_value} );
			next;
		}

		my $gap_ok = 1;
		if ( defined( $stage->{within} ) && ( $now - $sequence->{last_time} ) > $stage->{within} ) {
			$gap_ok = 0;
		}
		if (   $gap_ok
			&& defined( $stage->{skip} )
			&& defined($seq)
			&& defined( $sequence->{last_seq} )
			&& ( $passage->{line_ctx}{source} // '' ) eq ( $sequence->{last_source} // '' )
			&& ( $seq - $sequence->{last_seq} - 1 ) > $stage->{skip} )
		{
			$gap_ok = 0;
		}
		if ( !$gap_ok ) {
			delete( $store->{$key_value} );
			last;
		}

		$self->_hit( $passage, $store, $key_value, $stage_int, $caps );
		return 1;
	} ## end foreach my ( $stage_int, $stage ) ( indexed @{$stages...})

	# no sequence advanced... a line hitting the first stage opens a fresh one,
	# but never tramples one already in flight for its key
	my $caps = $stage_match->(0);
	if ( !defined($caps) ) {
		return 1;
	}
	my $key_value = $sequence_key->($caps);
	if ( !defined($key_value) || defined( $store->{$key_value} ) ) {
		return 1;
	}
	# the count of sequences per scope is bounded the way the correlation
	# context is
	bound_expiring_store( $store, $key_value, $now );
	$store->{$key_value} = {
		'stage'     => 0,
		'count'     => 0,
		'data'      => {},
		'hits'      => [],
		'last_time' => $now,
		'last_seq'  => undef,
		'expires'   => $now + $DEFAULT_WITHIN + 1,
	};
	$self->_hit( $passage, $store, $key_value, 0, $caps );

	return 1;
} ## end sub ask

# lands a hit on the stage a sequence is waiting on... counts it, merges its
# captures in, later ones winning, and moves the sequence on to the next stage
# once this one has its count. The hit that completes the last stage makes
# the line's own offense, of the sequence's captures with the completing
# line's fields underneath, and ends the sequence.
#
# args:
#   $passage   :: the passage of the line that hit
#   $store     :: the sequences of the passage's scope, hash ref of key to
#                 sequence
#   $key_value :: the key the hit sequence is under in that store
#   $stage_int :: which stage was hit, the one the sequence is waiting on
#   $caps      :: hash ref of the captures of the hit
#
# returns nothing. On completion the passage's own is set, standing first in
# its results, and its refused is cleared.
#
#   $self->_hit( $passage, $store, $key_value, $stage_int, $caps );
sub _hit {
	my ( $self, $passage, $store, $key_value, $stage_int, $caps ) = @_;

	my $sequence = $store->{$key_value};
	my $stage    = $self->{stages}[$stage_int];
	my $now      = $passage->{now};

	$sequence->{count}++;
	$sequence->{data} = { %{ $sequence->{data} }, %{$caps} };
	push( @{ $sequence->{hits} }, { 'stage' => $stage_int, 'time' => $now, 'line' => $passage->{message} } );
	$sequence->{last_time} = $now;
	$sequence->{last_seq}  = $passage->{line_ctx}{seq};
	# the seq is a count of the lines of the one file
	$sequence->{last_source} = $passage->{line_ctx}{source};

	if ( $sequence->{count} < $stage->{count} ) {
		$sequence->{expires} = $now + ( $stage->{within} // $DEFAULT_WITHIN ) + 1;
		return;
	}

	if ( $stage_int < $#{ $self->{stages} } ) {
		$sequence->{stage}++;
		$sequence->{count}   = 0;
		$sequence->{expires} = $now + ( $self->{stages}[ $sequence->{stage} ]{within} // $DEFAULT_WITHIN ) + 1;
		return;
	}

	# the last stage complete... what the mungers made of the completing line
	# goes under the sequence's captures, which win on a clash, the same as
	# for a rule that is not staged
	delete( $store->{$key_value} );
	my $data = $sequence->{data};
	if ( defined( $passage->{fields} ) ) {
		$data = { %{ $passage->{fields} }, %{$data} };
	}
	$passage->{own}     = { 'data' => $data, 'regexp' => undef, 'stages' => $sequence->{hits} };
	$passage->{refused} = 0;
	unshift( @{ $passage->{results} //= [] }, $passage->{own} );
	keep_harvest($passage);

	return;
} ## end sub _hit

1;
