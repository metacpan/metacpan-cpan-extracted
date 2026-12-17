package System::Tasks::Type::network_config;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use System::InvAndConf::Network::Config;
use File::Path    qw(remove_tree);
use Time::HiRes   qw(time);
use System::Tasks qw(write_output plan_failed job_config);

=head1 NAME

System::Tasks::Type::network_config - setting interfaces, addresses, and routes up from a config

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    my $tasks  = System::Tasks->new( tmp_dir => '/var/db/tasks/tmp' );
    my $result = $tasks->run(
        task => {
            id          => 4,
            job_type    => 'network_config',
            job_details => { config => { interfaces => { em0 => { addresses => ['192.0.2.10/24'], gateway => '192.0.2.1' } } } },
        },
        output_dir => '/var/db/tasks/out/4',
    );

=head1 DESCRIPTION

Sets the host's interfaces, addresses, and routes up as the C<config> in the job details says, see L<System::InvAndConf::Network::Config/Config>,
through rc.conf on FreeBSD, and on Linux, netplan, NetworkManager, or
ifupdown, the first found. Only the host is set
up, and only the interfaces named are touched.

A bad change cuts the host off, so a task that is not a dry run must
have a confirm window, see L<System::Tasks/CONFIRM>.
L<System::Tasks> copies the files the plan edits before anything is
changed, and if the task is not confirmed within the window, puts them
back and runs the plan's C<reapply> commands, such as C<service netif
restart> or C<netplan apply>, so the host comes back.

The job details are...

- dry_run :: Only say what would be done.

=head1 METHODS

=head2 run

Runs the task, see L<System::Tasks/TASK TYPES>.
The task fails with the first failed step's state and exit, or with exit
1 if it could not be planned, such as not running as root, or a change
was refused, in which case no step is run. Dies if there is no confirm
window, unless it is a dry run, no config was given, or it could not be
planned, which L<System::Tasks/run> turns into errored. So one with a
change refused, or with nothing to change, needs a window too.

=cut

sub run {
	my ( $class, $tasks, $task, $out, $opts ) = @_;

	my $start_time = time;
	my $plan       = plan( details => $task->{job_details} );
	# One that could not be planned fails saying why, confirm window or not.
	my $can_change = !$plan->{dry_run} && !$plan->{missing} && !defined( $plan->{error} );
	if ( $can_change && !defined( $tasks->{confirm} ) ) {
		die("network_config tasks need a confirm window, so a change that cuts the host off is put back\n");
	}

	my @results;
	my $failed;
	if ( plan_failed($plan) ) {
		$failed = { state => 'failed', exit => 1 };
	}
	my @steps = ( defined( $plan->{plan} ) && !$failed ) ? @{ $plan->{plan}{steps} } : ();
	# Copied before the task's dir is made, so a copy failing leaves nothing behind.
	if ( defined( $steps[0] ) && defined( $tasks->{confirm} ) ) {
		my $store = $tasks->{confirm};
		foreach my $path ( @{ $plan->{plan}{rollback_paths} } ) {
			$store->backup($path);
		}
		$store->reapply( $plan->{plan}{reapply} );
	}

	my $dir       = $tasks->task_dir($task);
	my $deadline  = $start_time + ( $task->{run_timeout} // 3600 );
	my %step_opts = %{$opts};
	my $applied   = $tasks->apply_steps( $task, $dir, $out, \%step_opts, $deadline, \@steps );
	push( @results, @{ $applied->{results} } );
	$failed //= $applied->{failed};
	remove_tree($dir);

	write_output( $out, 'stdout', "\n" . report( $plan, \@results ) );

	my $result = $failed // { state => 'ok', exit => 0 };

	return { %{$result}, start_time => $start_time, end_time => time };
} ## end sub run

=head1 FUNCTIONS

These are what L</run> is made of, for planning or reporting a task
without running it.

=head2 plan

Works out what a network_config task does. Dies if the config is
not valid, before anything is changed.

- details :: The job details, with C<config>.

- facts :: The facts, as from L<System::InvAndConf::Network::Config/facts>, for
tests. Found if not given.

Returns a hash ref of C<dry_run>, C<missing>, 1 if there was no
config, C<error>, why it can not be done, if so, such as not
running as root, and C<plan>, the plan from
L<System::InvAndConf::Network::Config/plan>, undef with a error.

    my $plan = plan( details => { config => $config } );

=cut

sub plan {
	my (%opts) = @_;

	my $details = ref( $opts{details} ) eq 'HASH' ? $opts{details} : {};
	my %plan    = ( dry_run => ( $details->{dry_run} ? 1 : 0 ), missing => 0, error => undef, plan => undef );

	my $config = job_config( $details, 'System::InvAndConf::Network::Config' );
	if ( !defined($config) ) {
		$plan{missing} = 1;
		return \%plan;
	}

	my %manage = ( config => $config, dry_run => $plan{dry_run} );
	$manage{facts} = $opts{facts} if defined( $opts{facts} );
	$plan{plan}    = eval { System::InvAndConf::Network::Config->plan(%manage) };
	if ( !defined( $plan{plan} ) ) {
		$plan{error} = $EVAL_ERROR || 'unknown error';
		$plan{error} =~ s/\s+\z//;
	}

	return \%plan;
} ## end sub plan

=head2 report

Says how a network_config task went, what was done, what failed, and
what was skipped and why, or for a dry run what would have been done,
with which interfaces it touches and whether the one the host is
reached over is among them.

- plan :: The plan from L</plan>.

- results :: Array ref of hash refs of C<summary> and C<state>, C<ok>,
or how the step ended, in the order run. Not needed for a dry run.

    print report( $plan, [ { summary => 'set the network vars in /etc/rc.conf', state => 'ok' } ] );

=cut

sub report {
	my ( $plan, $results ) = @_;

	return "no network config given, nothing to do\n" if $plan->{missing};
	return 'not done, ' . $plan->{error} . "\n"       if defined( $plan->{error} );

	my @lines;
	push( @lines, 'dry run, nothing was changed' ) if $plan->{dry_run};
	foreach my $skipped ( @{ $plan->{plan}{skipped} } ) {
		push( @lines, $skipped->{kind} . ' ' . $skipped->{name} . ': ' . $skipped->{why} );
	}
	if ( defined( $plan->{plan}{touches}[0] ) ) {
		push( @lines, 'touches ' . join( ', ', @{ $plan->{plan}{touches} } ) );
		if ( $plan->{plan}{touches_management} ) {
			push( @lines, 'that includes the management interface' );
		}
	}
	if ( $plan->{dry_run} ) {
		push( @lines, map { 'would ' . $_->{summary} } @{ $plan->{plan}{not_run} } );
	} else {
		my @done = @{ $results // [] };
		foreach my $index ( 0 .. $#{ $plan->{plan}{steps} } ) {
			my $step   = $plan->{plan}{steps}[$index];
			my $result = $done[$index];
			# not run, as one before it failed or the rest were stopped
			if ( !defined($result) || $result->{state} eq 'not_run' ) {
				push( @lines, 'not done: ' . $step->{summary} );
			} elsif ( $result->{state} eq 'ok' ) {
				push( @lines, 'did: ' . $step->{summary} );
			} else {
				push( @lines, 'failed, ' . $result->{state} . ': ' . $step->{summary} );
			}
		} ## end foreach my $index ( 0 .. $#{ $plan->{plan}{steps...}})
	} ## end else [ if ( $plan->{dry_run} ) ]
	return "nothing changed\n" if !defined( $lines[0] );

	return join( '', map { $_ . "\n" } @lines );
} ## end sub report

1;
