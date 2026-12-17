package Monitoring::Sneck::DangerNoodle::Sneck;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use List::Util qw(first);
use Monitoring::Sneck::DangerNoodle::Waivers;

=head1 NAME

Monitoring::Sneck::DangerNoodle::Sneck - stores sneck check and compliance results

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Sneck;

    my $sneck = Monitoring::Sneck::DangerNoodle::Sneck->new(
        schema => $schema,
        jobs   => $jobs,
    );

    # $cache is the decoded JSON of a sneck cache file
    my $changes = $sneck->apply( $instance_id, $cache, 'agent:www:web:web-01' );

=head1 DESCRIPTION

Takes the cache written by L<Monitoring::Sneck>, as pushed by the agent
or returned by a sneck_fetch job, and stores it in the tables below.

- sneck_status :: One row per instance. Holds the check state counts,
whether any alert, the same for compliance checks plus how many are
waived, the compliance score, and when it was received.

- sneck_checks :: One row per check. Debug checks are not stored.

- compliance_results :: One row per compliance check, with its control,
framework, severity, and waiver info.

- compliance_scores :: A row each time the counts or score of a
instance change, overall and per framework.

Checks and compliance checks no longer in the cache have C<present> set
to false and C<removed_at> set.

History for checks and compliance results only records changes that
matter, such as the state, not output or run time changing on their
own. Each history row still holds the whole row, so the output at the
time of a state change is kept.

=head1 STATES

The state comes from the exit code. 0 is ok, 1 warning, 2 critical, 3
unknown, and anything else, such as a timeout or signal death, is
errored.

=head1 WAIVERS

A compliance check that is warning, critical, or unknown is waived if
its sneck config waives it, C<waived_by> being C<sneck>, or if a
central waiver matches, C<waived_by> being C<central> and C<waiver_id>
its ID. Errored is never waived. See
L<Monitoring::Sneck::DangerNoodle::Waivers>.

=head1 SCORES

The score is the percent of compliance checks that are ok, leaving out
waived ones, to two decimal places, the same as sneck works it out. It
is undef if there are none to score. Scores are worked out from the
stored results, so central waivers count.

=head1 METHODS

=head2 new

- schema :: A connected L<Monitoring::Sneck::DangerNoodle::Schema>.

- jobs :: A L<Monitoring::Sneck::DangerNoodle::Jobs> object, for the
instance info waivers match against.

=cut

our @STATES = qw(ok warning critical unknown errored);

# Most checks of each type taken from one cache.
our $MAX_ITEMS = 4096;

# Longest output, error, or command kept, in characters.
our $MAX_TEXT = 4096;

# Longest control, framework, severity, or waiver kept, in characters.
our $MAX_LABEL = 256;

# Columns that are kept up to date but whose changes alone do not count
# as a change. History ignores them too.
my %QUIET = map { $_ => 1 } qw(output error command run_time last_ran cached last_seen);

sub new {
	my ( $blank, %opts ) = @_;

	foreach my $required (qw(schema jobs)) {
		if ( !defined( $opts{$required} ) ) {
			die( '"' . $required . '" not specified' );
		}
	}

	my $self = {
		schema  => $opts{schema},
		jobs    => $opts{jobs},
		waivers => Monitoring::Sneck::DangerNoodle::Waivers->new( schema => $opts{schema}, jobs => $opts{jobs} ),
	};
	bless $self;

	return $self;
} ## end sub new

=head2 normalize

Checks a decoded sneck cache and returns a hash ref with C<checks> and
C<compliance>, each a hash ref of check names to cleaned up results.
Dies if it is not a usable sneck cache.

Long text is truncated. Unknown keys are ignored. Caches from before
compliance checks were added to sneck simply have none.

    my $clean = $sneck->normalize($cache);

=cut

sub normalize {
	my ( $self, $cache ) = @_;

	if ( ref($cache) ne 'HASH' ) {
		die('the sneck cache must be a JSON object');
	}
	if ( !defined( $cache->{version} ) || $cache->{version} ne '1' ) {
		die( 'unsupported sneck cache version "' . ( $cache->{version} // 'undef' ) . '"' );
	}
	if ( ref( $cache->{data} ) ne 'HASH' ) {
		die('the sneck cache has no data');
	}

	my %clean;
	foreach my $type (qw(checks compliance)) {
		my $items = $cache->{data}{$type} // {};
		if ( ref($items) ne 'HASH' ) {
			die( '"' . $type . '" must be a object' );
		}
		if ( scalar( keys( %{$items} ) ) > $MAX_ITEMS ) {
			die( 'more than ' . $MAX_ITEMS . ' ' . $type );
		}

		foreach my $name ( keys( %{$items} ) ) {
			if ( $name !~ /\A[A-Za-z0-9_]+\z/ ) {
				die( 'bad ' . $type . ' name "' . $name . '"' );
			}
			my $item = $items->{$name};
			if ( ref($item) ne 'HASH' ) {
				die( $type . ' "' . $name . '" must be a object' );
			}

			my $exit = $item->{exit};
			if ( defined($exit) ) {
				if ( ref($exit) || $exit !~ /\A-?[0-9]{1,9}\z/ ) {
					$exit = undef;
				}
			}
			my %result = (
				state    => state_of($exit),
				exit     => $exit,
				output   => _text( $item->{output},                $MAX_TEXT ),
				error    => _text( $item->{error},                 $MAX_TEXT ),
				command  => _text( $item->{ran} // $item->{check}, $MAX_TEXT ),
				run_time => _number( $item->{run_time} ),
			);

			if ( $type eq 'compliance' ) {
				foreach my $label (qw(control framework severity waiver)) {
					$result{$label} = _text( $item->{$label}, $MAX_LABEL );
					if ( defined( $result{$label} ) && $result{$label} eq '' ) {
						$result{$label} = undef;
					}
				}
				my $last_ran = _number( $item->{last_ran} );
				$result{last_ran}     = undef;
				$result{cached}       = 0;
				$result{sneck_waived} = 0;
				$result{waived_until} = undef;
				if ( defined($last_ran) ) {
					$result{last_ran} = int($last_ran);
				}
				if ( $item->{cached} ) {
					$result{cached} = 1;
				}
				if ( $item->{waived} ) {
					$result{sneck_waived} = 1;
				}
				if (   defined( $item->{waived_until} )
					&& !ref( $item->{waived_until} )
					&& $item->{waived_until} =~ /\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z/ )
				{
					$result{waived_until} = $item->{waived_until};
				}
			} ## end if ( $type eq 'compliance' )

			$clean{$type}{$name} = \%result;
		} ## end foreach my $name ( keys( %{$items} ) )
		$clean{$type} //= {};
	} ## end foreach my $type (qw(checks compliance))

	return \%clean;
} ## end sub normalize

=head2 apply

Stores a sneck cache for an instance, applying central waivers and
updating the status and scores, in one transaction.

- instance_id :: The instance ID.

- cache :: The decoded sneck cache.

- changed_by :: Who it is from, for history.

Returns a hash ref with C<checks> and C<compliance>, each a hash ref
of the counts added, changed, removed, and unchanged. Dies if the cache
is not valid.

    my $changes = $sneck->apply( 4, $cache, 'agent:www:web:web-01' );
    # { checks => { added => 2, changed => 0, removed => 0, unchanged => 3 }, compliance => { ... } }

=cut

sub apply {
	my ( $self, $instance_id, $cache, $changed_by ) = @_;

	my $clean    = $self->normalize($cache);
	my $schema   = $self->{schema};
	my $active   = $self->{waivers}->active;
	my $instance = first { $_->{id} == $instance_id } @{ $self->{jobs}->instances };
	if ( !defined($instance) ) {
		die( 'no instance with the ID ' . $instance_id );
	}
	my %changes;

	$schema->txn_by(
		$changed_by,
		sub {

			$changes{checks}     = $self->_apply_type( $instance_id, 'SneckCheck', $clean->{checks}, sub { } );
			$changes{compliance} = $self->_apply_type(
				$instance_id,
				'ComplianceResult',
				$clean->{compliance},
				sub {
					my ( $name, $values ) = @_;
					my $last_ran = delete( $values->{last_ran} );
					$values->{last_ran} = undef;
					if ( defined($last_ran) ) {
						$values->{last_ran} = \[ 'to_timestamp(?)', $last_ran ];
					}
					my %waiver_input = %{$values};
					$waiver_input{name} = $name;
					my %waived = _waived( $active, $instance, \%waiver_input );
					foreach my $waived_key ( keys(%waived) ) {
						$values->{$waived_key} = $waived{$waived_key};
					}
				}
			);

			$self->_refresh( $instance_id, 1 );
		}
	);

	return \%changes;
} ## end sub apply

=head2 reapply_waivers

Works out the waivers of the present compliance results again, such as
after a waiver is created, edited, deleted, or expires, then updates the
status and scores of each instance that changed.

Takes an optional array ref of instance IDs to limit it to. Returns the
number of results whose waiver changed.

    my $changed = $sneck->reapply_waivers;

=cut

sub reapply_waivers {
	my ( $self, $instance_ids, $changed_by ) = @_;

	my $schema = $self->{schema};
	my $active = $self->{waivers}->active;
	my %instances;
	foreach my $instance ( @{ $self->{jobs}->instances } ) {
		$instances{ $instance->{id} } = $instance;
	}
	my %search = ( present => 1 );
	$search{instance_id} = { -in => $instance_ids } if defined($instance_ids);

	my $changed = 0;
	my %affected;
	$schema->txn_by(
		$changed_by // 'waivers',
		sub {
			foreach my $row ( $schema->resultset('ComplianceResult')->search( \%search )->all ) {
				my $instance = $instances{ $row->instance_id };
				next if !defined($instance);
				my %row_columns = $row->get_columns;
				my %waived      = _waived( $active, $instance, \%row_columns );

				my $old_waived_by = $row->waived_by    // '';
				my $new_waived_by = $waived{waived_by} // '';
				my $old_waiver_id = $row->waiver_id    // 0;
				my $new_waiver_id = $waived{waiver_id} // 0;
				if ( $old_waived_by eq $new_waived_by && $old_waiver_id == $new_waiver_id ) {
					next;
				}
				$row->update( \%waived );
				$changed++;
				$affected{ $row->instance_id } = 1;
			} ## end foreach my $row ( $schema->resultset('ComplianceResult'...))

			foreach my $instance_id ( sort( keys(%affected) ) ) {
				$self->_refresh( $instance_id, 0 );
			}
		}
	);

	return $changed;
} ## end sub reapply_waivers

=head2 expire_waivers

Reapplies waivers for instances with results waived by a waiver that
has expired, so they stop being waived. Called by the sweeper. Takes
nothing. Returns the number of results whose waiver changed.

    my $changed = $sneck->expire_waivers;

=cut

sub expire_waivers {
	my ($self) = @_;

	my @instance_ids = $self->{schema}->resultset('ComplianceResult')->search(
		{
			present   => 1,
			waiver_id => {
				-in => $self->{schema}->resultset('ComplianceWaiver')
					->search( { until => { '<=' => \'now()' } } )
					->get_column('id')
					->as_query
			},
		},
		{ columns => ['instance_id'], distinct => 1 }
	)->get_column('instance_id')->all;
	return 0 if !defined( $instance_ids[0] );

	return $self->reapply_waivers( \@instance_ids, 'sweeper' );
} ## end sub expire_waivers

=head1 FUNCTIONS

=head2 state_of

Returns the state for an exit code, as described under L</STATES>.

    state_of(2);        # 'critical'
    state_of(-1);       # 'errored'
    state_of(undef);    # 'errored'

=cut

sub state_of {
	my ($exit) = @_;

	if ( !defined($exit) || $exit !~ /\A[0-3]\z/ ) {
		return 'errored';
	}

	return $STATES[$exit];
}

=head2 score

Returns the score for a hash ref of counts, as described under
L</SCORES>.

    score( { ok => 3, warning => 1, critical => 0, unknown => 0, errored => 0, waived => 2 } );    # 75

=cut

sub score {
	my ($counts) = @_;

	my $scored = 0;
	foreach my $state (@STATES) {
		$scored += $counts->{$state} // 0;
	}
	return undef if $scored == 0;

	my $ok_count = $counts->{ok} // 0;
	my $score    = sprintf( '%.2f', $ok_count / $scored * 100 );

	# + 0 turns '75.00' into 75 and makes it a JSON number.
	return $score + 0;
} ## end sub score

# _apply_type
#
# Stores the checks or compliance results of a instance. Must be called
# inside a transaction.
#
# Args...
#   - instance_id :: The instance ID.
#   - source :: 'SneckCheck' or 'ComplianceResult'.
#   - items :: Hash ref of names to normalized results.
#   - prepare :: Code ref called with the name and a hash ref of the
#     values to store, which it may change, such as adding waiver info.
#
# Returns a hash ref with the counts added, changed, removed, and
# unchanged.
#
# Example...
#   $self->_apply_type( 4, 'SneckCheck', { http => { state => 'ok', exit => 0, ... } }, sub { } );
#   # { added => 1, changed => 0, removed => 0, unchanged => 0 }
sub _apply_type {
	my ( $self, $instance_id, $source, $items, $prepare ) = @_;

	my $result_rows = $self->{schema}->resultset($source);
	my %existing;
	my $existing_rows = $result_rows->search( { instance_id => $instance_id } );
	while ( my $existing_row = $existing_rows->next ) {
		$existing{ $existing_row->name } = $existing_row;
	}

	my %counts = ( added => 0, changed => 0, removed => 0, unchanged => 0 );
	foreach my $name ( sort( keys( %{$items} ) ) ) {
		my %values = ( %{ $items->{$name} }, present => 1, removed_at => undef, last_seen => \'now()' );
		$prepare->( $name, \%values );

		my $row = delete( $existing{$name} );
		if ( defined($row) ) {
			if ( _update_row( $row, \%values ) ) {
				$counts{changed}++;
			} else {
				$counts{unchanged}++;
			}
		} else {
			$result_rows->create( { %values, instance_id => $instance_id, name => $name } );
			$counts{added}++;
		}
	} ## end foreach my $name ( sort( keys( %{$items} ) ) )

	foreach my $row ( values(%existing) ) {
		next if !$row->present;
		$row->update( { present => 0, removed_at => \'now()' } );
		$counts{removed}++;
	}

	return \%counts;
} ## end sub _apply_type

# _update_row
#
# Updates a row with only the values that really differ. Columns in
# %QUIET and literal SQL, such as \'now()', are always set but never count
# as a change.
#
# Args...
#   - row :: A DBIx::Class row.
#   - values :: Hash ref of column names to new values.
#
# Returns 1 if anything outside of %QUIET changed, otherwise 0.
#
# Example...
#   _update_row( $row, { state => 'critical', exit => 2, output => 'down', last_seen => \'now()' } );    # 1
sub _update_row {
	my ( $row, $values ) = @_;

	my $changed = 0;
	foreach my $column ( sort( keys( %{$values} ) ) ) {
		my $new = $values->{$column};
		if ( ref($new) ) {
			$row->set_column( $column => $new );
			next;
		}
		my $old = $row->get_column($column);
		if ( !defined($old) && !defined($new) ) {
			next;
		}
		if ( defined($old) && defined($new) ) {
			next if $old eq $new;
		}
		$row->set_column( $column => $new );
		$changed = 1 if !$QUIET{$column};
	} ## end foreach my $column ( sort( keys( %{$values} ) ))

	$row->update if $row->is_changed;

	return $changed;
} ## end sub _update_row

# _waived
#
# Works out how a compliance result is waived.
#
# Args...
#   - active :: Array ref from Monitoring::Sneck::DangerNoodle::Waivers->active.
#   - instance :: The instance hash ref, as from
#     Monitoring::Sneck::DangerNoodle::Jobs->instances.
#   - result :: Hash ref with name, state, sneck_waived, and optionally
#     control and framework.
#
# Returns a list of waived_by and waiver_id as key value pairs. Both are
# undef if it is not waived.
#
# Example...
#   _waived( $active, $instance, { name => 'telnet_off', state => 'critical', sneck_waived => 0, control => 'CIS-2.2.18' } );
#   # ( waived_by => 'central', waiver_id => 3 )
sub _waived {
	my ( $active, $instance, $result ) = @_;

	if ( $result->{state} eq 'ok' || $result->{state} eq 'errored' ) {
		return ( waived_by => undef, waiver_id => undef );
	}
	if ( $result->{sneck_waived} ) {
		return ( waived_by => 'sneck', waiver_id => undef );
	}
	my $waiver_id = Monitoring::Sneck::DangerNoodle::Waivers::match( $active, $instance, $result );
	if ( defined($waiver_id) ) {
		return ( waived_by => 'central', waiver_id => $waiver_id );
	}

	return ( waived_by => undef, waiver_id => undef );
} ## end sub _waived

# _refresh
#
# Works out the counts and scores of a instance from its stored results,
# updates its sneck_status row, and adds compliance_scores rows for any
# that changed. Must be called inside a transaction.
#
# Args...
#   - instance_id :: The instance ID.
#   - received :: If true, received_at is set to now, as a new cache was
#     stored.
#
# Returns nothing.
#
# Example...
#   $self->_refresh( 4, 1 );
sub _refresh {
	my ( $self, $instance_id, $received ) = @_;

	my $schema = $self->{schema};

	my %checks;
	foreach my $state (@STATES) {
		$checks{$state} = 0;
	}
	foreach my $row ( $schema->resultset('SneckCheck')->search( { instance_id => $instance_id, present => 1 } )->all ) {
		$checks{ $row->state }++;
	}

	my %totals;
	foreach my $bucket ( @STATES, 'waived' ) {
		$totals{$bucket} = 0;
	}
	my %frameworks;
	foreach
		my $row ( $schema->resultset('ComplianceResult')->search( { instance_id => $instance_id, present => 1 } )->all )
	{
		my $bucket = 'waived';
		if ( !defined( $row->waived_by ) ) {
			$bucket = $row->state;
		}
		$totals{$bucket}++;
		if ( defined( $row->framework ) ) {
			if ( !defined( $frameworks{ $row->framework } ) ) {
				my %framework_counts;
				foreach my $framework_bucket ( @STATES, 'waived' ) {
					$framework_counts{$framework_bucket} = 0;
				}
				$frameworks{ $row->framework } = \%framework_counts;
			}
			$frameworks{ $row->framework }{$bucket}++;
		} ## end if ( defined( $row->framework ) )
	} ## end foreach my $row ( $schema->resultset('ComplianceResult'...))

	my %status;
	foreach my $state (@STATES) {
		$status{$state} = $checks{$state};
	}
	$status{alert} = 0;
	foreach my $bucket ( @STATES, 'waived' ) {
		$status{ 'compliance_' . $bucket } = $totals{$bucket};
	}
	$status{compliance_alert} = 0;
	$status{compliance_score} = score( \%totals );
	if ( ( $checks{warning} + $checks{critical} + $checks{unknown} ) > 0 ) {
		$status{alert} = 1;
	}
	if ( ( $totals{warning} + $totals{critical} + $totals{unknown} + $totals{errored} ) > 0 ) {
		$status{compliance_alert} = 1;
	}
	$status{received_at} = \'now()' if $received;

	my $status_row = $schema->resultset('SneckStatus')->find( { instance_id => $instance_id } );
	if ( defined($status_row) ) {
		$status_row->update( \%status );
	} else {
		$schema->resultset('SneckStatus')->create( { %status, instance_id => $instance_id } );
	}

	$self->_snapshot( $instance_id, undef, \%totals );
	foreach my $framework ( sort( keys(%frameworks) ) ) {
		$self->_snapshot( $instance_id, $framework, $frameworks{$framework} );
	}

	return;
} ## end sub _refresh

# _snapshot
#
# Adds a compliance_scores row if the counts or score differ from the
# last one for the instance and framework. Nothing is added for a
# instance that has never had compliance checks.
#
# Args...
#   - instance_id :: The instance ID.
#   - framework :: The framework, or undef for the overall score.
#   - counts :: Hash ref of counts for each state plus waived.
#
# Returns 1 if a row was added, otherwise 0.
#
# Example...
#   $self->_snapshot( 4, 'CIS', { ok => 9, warning => 0, critical => 1, unknown => 0, errored => 0, waived => 0 } );
sub _snapshot {
	my ( $self, $instance_id, $framework, $counts ) = @_;

	my %row;
	foreach my $bucket ( @STATES, 'waived' ) {
		$row{$bucket} = $counts->{$bucket} // 0;
	}
	$row{score} = score($counts);

	my $last
		= $self->{schema}->resultset('ComplianceScore')
		->search( { instance_id => $instance_id, framework => $framework },
			{ order_by => { -desc => 'id' }, rows => 1 } )
		->single;

	if ( !defined($last) ) {
		my $total = 0;
		foreach my $bucket ( @STATES, 'waived' ) {
			$total += $row{$bucket};
		}
		return 0 if $total == 0;
	} else {
		my $same = 1;
		foreach my $key ( @STATES, 'waived', 'score' ) {
			my $old = $last->get_column($key);
			my $new = $row{$key};
			if ( !defined($old) && !defined($new) ) {
				next;
			}
			if ( !defined($old) || !defined($new) ) {
				$same = 0;
			} elsif ( $old != $new ) {
				$same = 0;
			}
		} ## end foreach my $key ( @STATES, 'waived', 'score' )
		return 0 if $same;
	} ## end else [ if ( !defined($last) ) ]

	$self->{schema}->resultset('ComplianceScore')
		->create( { %row, instance_id => $instance_id, framework => $framework } );

	return 1;
} ## end sub _snapshot

# _text
#
# Cleans up a string value from the cache.
#
# Args...
#   - value :: The value, which may be undef or not a string.
#   - max :: The most characters to keep.
#
# Returns the string, truncated to max, or undef if it is not a string.
#
# Example...
#   _text( "OK - fine\n", 4096 );    # "OK - fine\n"
sub _text {
	my ( $value, $max ) = @_;

	if ( !defined($value) || ref($value) ) {
		return undef;
	}

	return substr( $value, 0, $max ) if length($value) > $max;
	return $value;
} ## end sub _text

# _number
#
# Cleans up a numeric value from the cache.
#
# Args...
#   - value :: The value.
#
# Returns the number, or undef if it is not one.
#
# Example...
#   _number('0.25');    # 0.25
#   _number('soon');    # undef
sub _number {
	my ($value) = @_;

	if ( !defined($value) || ref($value) ) {
		return undef;
	}
	if ( $value !~ /\A-?[0-9]+(?:\.[0-9]+)?(?:[eE][-+]?[0-9]+)?\z/ ) {
		return undef;
	}

	return $value + 0;
} ## end sub _number

1;
