package System::Tasks::Type::boot_config;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use System::InvAndConf::Boot::Config;
use System::Tasks             qw(job_config);
use System::Tasks::UnitConfig ();

=head1 NAME

System::Tasks::Type::boot_config - setting the boot loader up from a config

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    my $tasks  = System::Tasks->new( tmp_dir => '/var/db/tasks/tmp' );
    my $result = $tasks->run(
        task => {
            id          => 4,
            job_type    => 'boot_config',
            job_details => { config => { kernel_params => { set => { mitigations => 'auto' }, flags => ['quiet'] } } },
        },
        output_dir => '/var/db/tasks/out/4',
    );

=head1 DESCRIPTION

Sets the host's boot loader up as the C<config> in the job details says,
see L<System::InvAndConf::Boot::Config/Config>: GRUB's or systemd-boot's kernel
params and settings on Linux, and C</boot/loader.conf> on FreeBSD. Nothing takes effect
until the next boot, which the report says when anything changed.

For GRUB, the edit is done first, then C<grub.cfg> made again, which is
not done if the edit failed, then C<grubby> where used. For
systemd-boot, the entries, C</etc/kernel/cmdline>, and C<loader.conf>
are edited, with nothing to make again.

Params that can keep the host from booting, such as C<root> or C<init>,
are refused unless the config has C<allow_boot_params>, as is a setting a
file read after the one edited also sets, failing the task. See
L<System::InvAndConf::Boot::Config/Refused>.

The job details are...

- config :: See L<System::InvAndConf::Boot::Config/Config>.

- dry_run :: Only say what would be done.

=head1 METHODS

=head2 run

Runs a boot_config task: plans it via L</plan>, then does the steps and
writes the report via L<System::Tasks::UnitConfig/run_plan>.

Takes and returns what a type's C<run> does, see
L<System::Tasks/TASK TYPES>. The task fails with exit 1 if it could not
be planned, such as not running as root, or with the first failed
step's state and exit. Dies if the config is not valid.

    my $result = System::Tasks::Type::boot_config->run( $tasks, { id => 4, job_type => 'boot_config', job_details => { config => $config } },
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

Works out what a boot_config task does. Dies if the config is not
valid, before anything is changed.

- details :: The job details, with C<config>.

- facts :: The facts, as from L<System::InvAndConf::Boot::Config/facts>, for tests.
Found if not given.

Returns a hash ref of C<dry_run>, C<missing>, 1 if there was no
config, C<error>, why it can not be done, if so, such as not
running as root, and C<plan>, the plan from
L<System::InvAndConf::Boot::Config/plan>, undef with a error.

    my $plan = plan( details => { config => $config } );

=cut

sub plan {
	my (%opts) = @_;

	my $details = ref( $opts{details} ) eq 'HASH' ? $opts{details} : {};
	my %plan    = ( dry_run => ( $details->{dry_run} ? 1 : 0 ), missing => 0, error => undef, plan => undef );

	my $config = job_config( $details, 'System::InvAndConf::Boot::Config' );
	if ( !defined($config) ) {
		$plan{missing} = 1;
		return \%plan;
	}

	my %manage = ( config => $config, dry_run => $plan{dry_run} );
	$manage{facts} = $opts{facts} if defined( $opts{facts} );
	$plan{plan}    = eval { System::InvAndConf::Boot::Config->plan(%manage) };
	if ( !defined( $plan{plan} ) ) {
		$plan{error} = $EVAL_ERROR || 'unknown error';
		$plan{error} =~ s/\s+\z//;
	}

	return \%plan;
} ## end sub plan

=head2 report

Says how a boot_config task went, what was done, what failed, and what
was skipped and why, or for a dry run what would have been done, and if
anything was changed, that it takes effect at the next boot.

- plan :: The plan from L</plan>.

- results :: Array ref of hash refs of C<summary> and C<state>, C<ok>,
or how the step ended, in the order run. Not needed for a dry run.

    print report( $plan, [ { summary => 'make grub.cfg again', state => 'ok' } ] );
    # did: make grub.cfg again
    # a reboot is needed for it to take effect

=cut

sub report {
	my ( $plan, $results ) = @_;

	return "no boot config given, nothing to do\n" if $plan->{missing};
	return 'not done, ' . $plan->{error} . "\n"    if defined( $plan->{error} );

	my @lines;
	push( @lines, 'dry run, nothing was changed' ) if $plan->{dry_run};
	foreach my $skipped ( @{ $plan->{plan}{skipped} } ) {
		push( @lines, $skipped->{kind} . ' ' . $skipped->{name} . ': ' . $skipped->{why} );
	}
	my $changed = 0;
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
				$changed = 1;
			} else {
				push( @lines, 'failed, ' . $result->{state} . ': ' . $step->{summary} );
			}
		} ## end foreach my $index ( 0 .. $#{ $plan->{plan}{steps...}})
	} ## end else [ if ( $plan->{dry_run} ) ]
	return "nothing changed\n"                                 if !defined( $lines[0] );
	push( @lines, 'a reboot is needed for it to take effect' ) if $changed;

	return join( '', map { $_ . "\n" } @lines );
} ## end sub report

1;
