package System::Tasks::Type::user_config;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use System::InvAndConf::Users::Config;
use System::Tasks             qw(job_config);
use System::Tasks::UnitConfig ();

=head1 NAME

System::Tasks::Type::user_config - setting local users and groups up from a config

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    my $tasks  = System::Tasks->new( tmp_dir => '/var/db/tasks/tmp' );
    my $result = $tasks->run(
        task => {
            id          => 4,
            job_type    => 'user_config',
            job_details => { config => { users => { deploy => { uid => 2001, group => 'deploy', groups => ['wheel'] } } } },
        },
        output_dir => '/var/db/tasks/out/4',
    );

=head1 DESCRIPTION

Sets local users and groups up as the C<config> in the job details says,
a hash of C<groups>, C<users>, and C<jails>, see
L<System::InvAndConf::Users::Config/Config>. Passwords are given as
each user's C<password_hash>, already hashed.

The host is done first, then each jail, from inside it via C<jexec>.
For each, groups are added or changed, then users, their passwords,
keys, and locks, then users and groups wanted absent are removed. A
failed step stops the rest of that host or jail, but not the others,
and fails the task. A jail whose users can not be read, such as one not
running, is skipped, failing the task, and the rest still done. Jails
are only managed on FreeBSD; elsewhere a config with them is not done
at all.

Removing or locking root, toor, the user the task runs as, and system
users and groups, changing a UID or GID, names NSS has but the local
files do not, and removing every key of a user, are refused unless the
config has C<force>, failing the task. See
L<System::InvAndConf::Users::Config/Refused Without force>.

The job details are...

- config :: See above. Its flags, C<force>, C<allow_remove>,
C<remove_home>, and C<allow_move_home>, are for the host, and each jail's
config has its own.

- dry_run :: Only say what would be done.

=head1 METHODS

=head2 run

Runs a user_config task: plans it via L</plan>, then does the steps and
writes the report via L<System::Tasks::UnitConfig/run_plan>.

Takes and returns what a type's C<run> does, see
L<System::Tasks/TASK TYPES>. The task fails with exit 1 if it could not
be planned, such as not running as root, or a change was refused or a
jail skipped, else with the first failed step's state and exit. A
timeout or cancel stops the rest. Dies if the config is not valid.

    my $result = System::Tasks::Type::user_config->run( $tasks, { id => 4, job_type => 'user_config', job_details => { config => $config } },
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

Works out what a user_config task does, the host and every jail in one
plan. The user the task runs as is protected, as if in C<protect>, see
L<System::InvAndConf::Users::Config/plan>. Dies if the config is not
valid, before anything is changed.

- details :: The job details, with C<config>.

- facts :: The facts, as from L<System::InvAndConf::Users::Config/facts>,
with the jails' in C<jails>, for tests. Found if not given.

- os :: The OS, for tests. Default :: C<$OSNAME>

Returns a hash ref of C<dry_run>, C<missing>, 1 if there was no
config, C<error>, why it can not be done, if so, such as not running as
root or jails off FreeBSD, and C<plan>, the plan from
L<System::InvAndConf::Users::Config/plan>, undef with a error.

    my $plan = plan( details => { config => { %{$config}, allow_remove => 1 } } );

=cut

sub plan {
	my (%opts) = @_;

	my $details = ref( $opts{details} ) eq 'HASH' ? $opts{details} : {};
	my %plan    = ( dry_run => ( $details->{dry_run} ? 1 : 0 ), missing => 0, error => undef, plan => undef );

	my $config = job_config( $details, 'System::InvAndConf::Users::Config' );
	if ( !defined($config) ) {
		$plan{missing} = 1;
		return \%plan;
	}

	my %manage = ( config => $config, dry_run => $plan{dry_run}, os => $opts{os} // $OSNAME, protect => [] );
	my $running_user = getpwuid($UID);
	push( @{ $manage{protect} }, $running_user ) if defined($running_user);
	$manage{facts} = $opts{facts} if defined( $opts{facts} );
	$plan{plan} = eval { System::InvAndConf::Users::Config->plan(%manage) };
	if ( !defined( $plan{plan} ) ) {
		$plan{error} = $EVAL_ERROR || 'unknown error';
		$plan{error} =~ s/\s+\z//;
	}

	return \%plan;
} ## end sub plan

=head2 report

Says how a user_config task went, what was done, what failed, and what
was skipped and why, or for a dry run what would have been done. A skip
in a jail starts with C<jail NAME: >. A step of a jail says so in its
summary.

- plan :: The plan from L</plan>.

- results :: Array ref of hash refs of C<summary> and C<state>, C<ok>,
or how the step ended, in the order run. Not needed for a dry run.

    print report( $plan, [ { summary => 'add user jdoe', state => 'ok' } ] );
    # did: add user jdoe

=cut

sub report {
	my ( $plan, $results ) = @_;

	return "no users given, nothing to do\n"    if $plan->{missing};
	return 'not done, ' . $plan->{error} . "\n" if defined( $plan->{error} );

	my @lines;
	push( @lines, 'dry run, nothing was changed' ) if $plan->{dry_run};
	foreach my $skipped ( @{ $plan->{plan}{skipped} } ) {
		my $where = defined( $skipped->{jail} ) ? 'jail ' . $skipped->{jail} . ': ' : '';
		push( @lines, $where . $skipped->{kind} . ' ' . $skipped->{name} . ': ' . $skipped->{why} );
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
