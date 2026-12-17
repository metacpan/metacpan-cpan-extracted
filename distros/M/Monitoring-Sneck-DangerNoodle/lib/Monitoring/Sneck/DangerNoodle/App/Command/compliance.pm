package Monitoring::Sneck::DangerNoodle::App::Command::compliance;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::compliance - show compliance results, scores, and waivers

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle compliance summary [<instance filter>] [-f <framework>]
    dangernoodle compliance list [<instance filter>] [-f <framework>]
    dangernoodle compliance show <full name> [-r]
    dangernoodle compliance failing [<instance filter>] [-f <framework>] [--severity <severity>]
    dangernoodle compliance control <control> [<instance filter>] [-f <framework>]
    dangernoodle compliance waived [<instance filter>] [--expiring <days>]
    dangernoodle compliance history <full name> [-c <check>]
    dangernoodle compliance scores <full name> [-f <framework>] [--limit <count>]

=head1 DESCRIPTION

Shows the results of sneck compliance checks across instances.

The instance filter is the same as for C<instance list>.

-f limits it to one framework. --severity, for failing, limits it to
checks of that severity. -r, for show, includes checks no longer
reported. -c, for history, limits it to one check. --limit, for scores,
is the most snapshots to show, default 100.

- summary :: Counts and scores across every matching instance, overall
and per framework.

- list :: Counts and score of each instance.

- show :: Every compliance check on one instance.

- failing :: Every check that is not ok and not waived.

- control :: The result of one control on each instance.

- waived :: Every waived check, whether by its sneck config or a central
waiver, with the reason and when it runs out. --expiring limits it to
ones running out within that many days.

- history :: Changes to the results of an instance.

- scores :: How the score of an instance changed over time.

The score is the percent of checks that are ok, leaving out waived ones.
For central waivers, see C<dangernoodle waiver>.

=cut

sub abstract { return 'show compliance results, scores, and waivers' }

sub usage_desc {
	return '%c compliance <summary|list|show|failing|control|waived|history|scores> [full name|control] %o';
}

sub opt_spec {
	my ($class) = @_;

	return (
		$class->filter_opt_spec,
		[ 'framework|f=s', 'framework' ],
		[ 'severity=s',    'severity, for failing' ],
		[ 'expiring=i',    'only waivers running out within this many days, for waived' ],
		[ 'removed|r',     'include checks no longer reported, for show' ],
		[ 'check|c=s',     'limit to one check, for history' ],
		[ 'limit=i',       'most score snapshots to show, for scores, default 100' ],
	);
} ## end sub opt_spec

sub actions {
	return {
		summary => 'action_summary',
		list    => 'action_list',
		show    => 'action_show',
		failing => 'action_failing',
		control => 'action_control',
		waived  => 'action_waived',
		history => 'action_history',
		scores  => 'action_scores',
	};
} ## end sub actions

# See option_actions in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_actions {
	my ($self) = @_;

	my %option_actions = (
		framework => [ 'summary', 'list', 'failing', 'control', 'scores' ],
		severity  => ['failing'],
		expiring  => ['waived'],
		removed   => ['show'],
		check     => ['history'],
		limit     => ['scores'],
	);
	foreach my $option ( $self->filter_options ) {
		$option_actions{$option} = [ 'summary', 'list', 'failing', 'control', 'waived' ];
	}

	return \%option_actions;
} ## end sub option_actions

# See arg_names in Monitoring::Sneck::DangerNoodle::App::Command.
sub arg_names {
	return {
		show    => 'full-name',
		history => 'full-name',
		scores  => 'full-name',
	};
}

# _filter
#
# Builds the instance pattern and framework args from the options.
#
# Args...
#   - opt :: The options.
#
# Returns what instance_filter in Monitoring::Sneck::DangerNoodle::App::Command
# returns, plus framework if given.
#
# Example...
#   $self->_filter($opt);
#   # { groups => ['web'], framework => 'CIS' }
sub _filter {
	my ( $self, $opt ) = @_;

	my %args = %{ $self->instance_filter($opt) };
	$args{framework} = $opt->{framework} if defined( $opt->{framework} );

	return \%args;
}

my @COUNTS = qw(ok warning critical unknown errored waived score);

sub action_summary {
	my ( $self, $opt ) = @_;

	my $result = $self->call( 'compliance.summary', $self->_filter($opt) );
	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}

	my $stale = '';
	if ( $result->{stale} ) {
		$stale = ', ' . $result->{stale} . ' stale';
	}
	print $result->{instances} . ' instance(s)' . $stale . "\n";
	my @rows = ( { framework => 'overall', %{ $result->{overall} } } );
	foreach my $framework ( sort( keys( %{ $result->{frameworks} } ) ) ) {
		push( @rows, { framework => $framework, %{ $result->{frameworks}{$framework} } } );
	}
	$self->print_table( columns => [ 'framework', @COUNTS ], rows => \@rows );

	return;
} ## end sub action_summary

sub action_list {
	my ( $self, $opt ) = @_;

	my $result = $self->call( 'compliance.list', $self->_filter($opt) );
	$self->print_table( columns => [ 'full_name', @COUNTS, 'received_at', 'stale' ], rows => $result->{rows} );

	return;
}

sub action_show {
	my ( $self, $opt, $name ) = @_;

	my %show_args = ( name => $self->need_arg( $name, 'full name' ), removed => 0 );
	if ( $opt->{removed} ) {
		$show_args{removed} = 1;
	}
	my $result = $self->call( 'compliance.show', \%show_args );
	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}

	if ( !defined( $result->{status} ) ) {
		print 'no sneck results for ' . $result->{full_name} . "\n";
		return;
	}
	my $status = $result->{status};
	my $stale  = '';
	if ( $status->{stale} ) {
		$stale = ', stale';
	}
	print $result->{full_name}
		. ', score '
		. $self->format_value( $status->{compliance_score} )
		. ', received '
		. $self->format_value( $status->{received_at} )
		. $stale . "\n";
	$self->print_table(
		columns => [ 'name', 'control', 'framework', 'severity', 'state', 'waived_by', 'output', 'present' ],
		rows    => $result->{results},
	);

	return;
} ## end sub action_show

sub action_failing {
	my ( $self, $opt ) = @_;

	my $args = $self->_filter($opt);
	$args->{severity} = $opt->{severity} if defined( $opt->{severity} );
	my $result = $self->call( 'compliance.failing', $args );
	$self->print_table(
		columns => [ 'full_name', 'name', 'control', 'framework', 'severity', 'state', 'output' ],
		rows    => $result->{rows},
	);

	return;
} ## end sub action_failing

sub action_control {
	my ( $self, $opt, $control ) = @_;

	my $args = $self->_filter($opt);
	$args->{control} = $self->need_arg( $control, 'control' );
	my $result = $self->call( 'compliance.control', $args );
	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}

	my @count_parts;
	foreach my $count_name (@COUNTS) {
		next if $count_name eq 'score';
		push( @count_parts, $count_name . ' ' . $result->{counts}{$count_name} );
	}
	my $score = $self->format_value( $result->{counts}{score} );
	print $result->{control} . ', score ' . $score . ', ' . join( ', ', @count_parts ) . "\n";
	$self->print_table(
		columns => [ 'full_name', 'name', 'state', 'waived_by', 'output', 'last_seen' ],
		rows    => $result->{rows},
	);

	return;
} ## end sub action_control

sub action_waived {
	my ( $self, $opt ) = @_;

	my $args = $self->_filter($opt);
	$args->{expiring} = $opt->{expiring} if defined( $opt->{expiring} );
	my $result = $self->call( 'compliance.waived', $args );
	$self->print_table(
		columns => [ 'full_name', 'name', 'control', 'state', 'waived_by', 'waiver_id', 'until', 'reason' ],
		rows    => $result->{rows},
	);

	return;
} ## end sub action_waived

sub action_history {
	my ( $self, $opt, $name ) = @_;

	my %args = ( name => $self->need_arg( $name, 'full name' ) );
	$args{check} = $opt->{check} if defined( $opt->{check} );
	$self->print_history( $self->call( 'compliance.history', \%args ), extra => ['check'] );

	return;
}

sub action_scores {
	my ( $self, $opt, $name ) = @_;

	my %args = ( name => $self->need_arg( $name, 'full name' ) );
	$args{framework} = $opt->{framework} if defined( $opt->{framework} );
	$args{limit}     = $opt->{limit}     if defined( $opt->{limit} );
	my $result = $self->call( 'compliance.scores', \%args );
	$self->print_table( columns => [ 'time', @COUNTS ], rows => $result->{rows} );

	return;
} ## end sub action_scores

1;
