package Monitoring::Sneck::DangerNoodle::App::Command::trust;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::trust - the keys agents trust for signed jobs

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle trust list [--key <fingerprint|user>] [--status <status>] [--source <source>] [<instance filter>]
    dangernoodle trust summary [--key <fingerprint|user>] [--status <status>] [--source <source>] [<instance filter>]

=head1 DESCRIPTION

Shows the keys each agent says it trusts when checking signed jobs,
from its C<allowed_signers> and the keyring it last took, as its
inventory reports them. The server hands out keyrings but never trust,
so a key removed from the key table is still trusted by every agent
that has it in C<allowed_signers>, or has not taken a newer keyring.
This is how to find them. It is only what the agents say of themselves.

Each key has a status...

- current :: It is in the key table and has not run out.

- removed :: It was in the key table, but was removed. What to fix.

- expired :: Its C<valid-before> has passed, or the key table's, or it
came in a keyring that ran out.

- unknown :: The key table never had it, such as a key put in
C<allowed_signers> by hand.

list shows each agent's keys. summary shows each key, how many agents
trust it and through what, removed keys first, followed by the agents
enforcing signing whose keyring is older than the newest one handed
out, and those not enforcing signing or that have not said.

--key takes patterns for the fingerprint, or with key.list, the user
the key is of. --status and --source, C<allowed_signers> or
C<keyring>, take values, each more than once or comma separated. The
user column needs key.list.

=head1 EXAMPLES

    dangernoodle trust summary
    dangernoodle trust list --status removed
    dangernoodle trust list --key jdoe -g web

=cut

sub abstract { return 'the keys agents trust for signed jobs' }

sub usage_desc { return '%c trust <list|summary> %o' }

sub opt_spec {
	my ($class) = @_;

	return (
		[ 'key=s@',    'fingerprint or user patterns' ],
		[ 'status=s@', 'statuses, current, removed, expired, or unknown' ],
		[ 'source=s@', 'sources, allowed_signers or keyring' ],
		$class->filter_opt_spec,
	);
} ## end sub opt_spec

sub actions {
	return {
		list    => 'action_list',
		summary => 'action_summary',
	};
}

# See option_values in Monitoring::Sneck::DangerNoodle::App::Command. The
# statuses are those of @TRUST_STATUSES in Monitoring::Sneck::DangerNoodle::Daemon,
# not loaded here as it is heavy.
sub option_values {
	return {
		status => [ 'current', 'removed', 'expired', 'unknown' ],
		source => [ 'allowed_signers', 'keyring' ],
	};
}

# _args
#
# Builds the args for trust.list and trust.summary.
#
# Args...
#   - opt :: The options.
#
# Returns a hash ref of the instance filter, keys, statuses, and
# sources.
#
# Example...
#   $self->_args($opt);    # { slugs => ['www'], statuses => ['removed'] }
sub _args {
	my ( $self, $opt ) = @_;

	my %args = %{ $self->instance_filter($opt) };
	foreach my $pair ( [ 'key', 'keys' ], [ 'status', 'statuses' ], [ 'source', 'sources' ] ) {
		my ( $option_name, $arg_name ) = @{$pair};
		$args{$arg_name} = $self->split_list( $opt->{$option_name} ) if defined( $opt->{$option_name} );
	}

	return \%args;
} ## end sub _args

sub action_list {
	my ( $self, $opt ) = @_;

	my $result = $self->call( 'trust.list', $self->_args($opt) );
	$self->print_table(
		columns => [qw(full_name source status user fingerprint principals namespaces valid_before active)],
		rows    => $result->{rows},
	);

	return;
} ## end sub action_list

sub action_summary {
	my ( $self, $opt ) = @_;

	my $result = $self->call( 'trust.summary', $self->_args($opt) );
	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}
	$self->print_table(
		columns => [qw(status fingerprint user instances allowed_signers keyring)],
		rows    => $result->{rows},
	);
	return if $self->csv_mode;

	if ( defined( $result->{keyring_behind}[0] ) ) {
		print "\nthese have a keyring older than "
			. ( $result->{newest_keyring} // 'the newest' )
			. ", so may still trust keys removed since...\n";
		$self->print_table( columns => [qw(full_name keyring_job_id)], rows => $result->{keyring_behind} );
	}
	foreach my $pair (
		[ 'not_enforced', 'these do not enforce signing, so trust nothing and run any job...' ],
		[ 'unreported',   'these have not said what they trust...' ],
		)
	{
		my ( $key, $text ) = @{$pair};
		next if !defined( $result->{$key}[0] );
		print "\n" . $text . "\n";
		$self->print_table( columns => ['full_name'], rows => [ map { { full_name => $_ } } @{ $result->{$key} } ] );
	} ## end foreach my $pair ( [ 'not_enforced', 'these do not enforce signing, so trust nothing and run any job...'...])

	return;
} ## end sub action_summary

1;
