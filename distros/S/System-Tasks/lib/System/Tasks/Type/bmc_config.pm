package System::Tasks::Type::bmc_config;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use System::InvAndConf::BMC::Config;
use System::Tasks             qw(job_config);
use System::Tasks::UnitConfig ();

=head1 NAME

System::Tasks::Type::bmc_config - setting the BMC up from a config

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    my $tasks  = System::Tasks->new( tmp_dir => '/var/db/tasks/tmp' );
    my $result = $tasks->run(
        task => {
            id          => 4,
            job_type    => 'bmc_config',
            job_details => { config => { users => { admin => { privilege => 'administrator', password => $password } } } },
        },
        output_dir => '/var/db/tasks/out/4',
    );

=head1 DESCRIPTION

Sets the host's BMC up, in band via ipmitool, as the C<config> in the job details says, see
L<System::InvAndConf::BMC::Config/Config>.

Steps are done in turn, a step failing the task. Each user's steps are
a group, so one failing stops only the rest of that user's, and those
that need them, such as disabling a user, which needs every other
user's, see L<System::InvAndConf::BMC::Config/apply>. Passwords are set via C<ipmitool exec> and a mode 0600
file, so are never on a command line.

Leaving no enabled administrator is refused unless the config has
C<force>, and LAN changes unless it has C<allow_bmc_network>, failing
the task. See L<System::InvAndConf::BMC::Config/Refused>.

The job details are...

- config :: See L<System::InvAndConf::BMC::Config/Config>.

- dry_run :: Only say what would be done.

=head1 METHODS

=head2 run

Runs a bmc_config task: plans it via L</plan>, then does the steps and
writes the report via L<System::Tasks::UnitConfig/run_plan>.

Takes and returns what a type's C<run> does, see
L<System::Tasks/TASK TYPES>. The task fails with exit 1 if it could not
be planned, such as not running as root, or with the first failed
step's state and exit. Dies if the config is not valid.

    my $result = System::Tasks::Type::bmc_config->run( $tasks, { id => 4, job_type => 'bmc_config', job_details => { config => $config } },
        $out, $opts );
    # { state => 'ok', exit => 0, start_time => ..., end_time => ... }

=cut

sub run {
	my ( $class, $tasks, $task, $out, $opts ) = @_;

	my $plan = plan( details => $task->{job_details} );

	return System::Tasks::UnitConfig->run_plan( $tasks, $task, $out, $opts, $plan, \&report );
}

=head1 FUNCTIONS

These are what L</run> is made of, for planning or reporting a task
without running it.

=head2 plan

Works out what a bmc_config task does. Dies if the config is not
valid, before anything is changed. A user not there yet without a
password is skipped, failing the task.

- details :: The job details, with C<config>.

- facts :: The facts, as from L<System::InvAndConf::BMC::Config/facts>, for tests.
Found if not given.

Returns a hash ref of C<dry_run>, C<missing>, 1 if there was no
config, C<error>, why it can not be done, if so, such as there
being no IPMI device, and C<plan>, the plan from
L<System::InvAndConf::BMC::Config/plan>, undef with a error.

    my $plan = plan( details => { config => $config } );

=cut

sub plan {
	my (%opts) = @_;

	my $details = ref( $opts{details} ) eq 'HASH' ? $opts{details} : {};
	my %plan    = ( dry_run => ( $details->{dry_run} ? 1 : 0 ), missing => 0, error => undef, plan => undef );

	my $config = job_config( $details, 'System::InvAndConf::BMC::Config' );
	if ( !defined($config) ) {
		$plan{missing} = 1;
		return \%plan;
	}

	my %manage = ( config => $config, dry_run => $plan{dry_run} );
	$manage{facts} = $opts{facts} if defined( $opts{facts} );
	$plan{plan}    = eval { System::InvAndConf::BMC::Config->plan(%manage) };
	if ( !defined( $plan{plan} ) ) {
		$plan{error} = $EVAL_ERROR || 'unknown error';
		$plan{error} =~ s/\s+\z//;
	}

	return \%plan;
} ## end sub plan

=head2 report

Says how a bmc_config task went, what was done, what failed, and what
was skipped and why, or for a dry run what would have been done. Only
step summaries are shown, never passwords.

- plan :: The plan from L</plan>.

- results :: Array ref of hash refs of C<summary> and C<state>, C<ok>,
or how the step ended, in the order run. Not needed for a dry run.

    print report( $plan, [ { summary => 'disable user ADMIN', state => 'ok' } ] );
    # did: disable user ADMIN

=cut

sub report {
	my ( $plan, $results ) = @_;

	return "no bmc config given, nothing to do\n" if $plan->{missing};
	return 'not done, ' . $plan->{error} . "\n"   if defined( $plan->{error} );

	my @lines;
	push( @lines, 'dry run, nothing was changed' ) if $plan->{dry_run};
	foreach my $skipped ( @{ $plan->{plan}{skipped} } ) {
		push( @lines, $skipped->{kind} . ' ' . $skipped->{name} . ': ' . $skipped->{why} );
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
