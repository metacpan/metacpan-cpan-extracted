package Monitoring::Sneck::DangerNoodle::Agent::App::Command::deploy;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Cwd     qw(abs_path);
use Monitoring::Sneck::DangerNoodle::Agent::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::Agent::App::Command::deploy - installs, enables, and starts the agent's service

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    agent_dangernoodle [-b <base dir>] deploy [-n] [-f] [--rc <rc>] [--bin <path>]
        [--no-enable] [--no-start] [--keep-signed-jobs] [--keep-cron-runs]
        [--keep-template-runs]

=head1 DESCRIPTION

Installs the service file for the init system, with the agent's path
and base dir in it, then enables and starts it. If it is already
running and its file or vars changed, it is restarted. Register first,
as it refuses to without C<agent.json> in the base dir. Needs root,
unless a dry run.

--rc picks the service file, freebsd, openrc, openwrt, or systemd,
rather than going by the OS and init system.

--bin is the agent the service runs. Defaults to this one.

-f replaces a service file there that differs. Without it, the
differences are shown and nothing is done.

A masked systemd unit is refused, even with -f. Unmask it first.

It exits 1 if a step failed, or something it needed was skipped, such as
the service not being startable or its vars not readable. A dry run
exits 1 if the deploy would for a skip.

On OpenWrt, the base dir is on tmpfs, and the script links agent.json and
keyring.json into it from /etc/dangernoodle_agent, where it must be
registered. --keep-signed-jobs, --keep-cron-runs, and
--keep-template-runs link signed_jobs.json, cron_runs.json, or
template_runs.json too, so they survive a reboot. Each is off unless
given. /etc/sysupgrade.conf is made to list /etc/dangernoodle_agent, the
agent, and the script, so a firmware upgrade keeps them.

See L<Monitoring::Sneck::DangerNoodle::Agent::Deploy>.

=cut

sub abstract { return 'install, enable, and start the service' }

sub usage_desc { return '%c deploy %o' }

sub opt_spec {
	return (
		[ 'dry-run|n',          'only say what would be done' ],
		[ 'force|f',            'replace a service file that differs' ],
		[ 'rc=s',               'service file, freebsd, openrc, openwrt, or systemd' ],
		[ 'bin=s',              'the agent the service runs, default this one' ],
		[ 'no-enable',          'do not enable it' ],
		[ 'no-start',           'do not start or restart it' ],
		[ 'keep-signed-jobs',   'OpenWrt, keep signed_jobs.json over reboots' ],
		[ 'keep-cron-runs',     'OpenWrt, keep cron_runs.json over reboots' ],
		[ 'keep-template-runs', 'OpenWrt, keep template_runs.json over reboots' ],
	);
} ## end sub opt_spec

sub validate_args {
	my ( $self, $opt, $args ) = @_;

	$self->usage_error('takes no args') if defined( $args->[0] );

	return;
}

sub execute {
	my ( $self, $opt, $args ) = @_;

	require Monitoring::Sneck::DangerNoodle::Agent;
	require Monitoring::Sneck::DangerNoodle::Agent::Deploy;
	require System::InvAndConf::Steps;

	my $bin = $opt->{bin};
	if ( !defined($bin) ) {
		$bin = abs_path($PROGRAM_NAME);
	}

	my %plan_opts = (
		base_dir => $self->app->global_options->{base_dir}
			// $Monitoring::Sneck::DangerNoodle::Agent::DEFAULT_BASE_DIR,
		bin                => $bin,
		force              => $opt->{force},
		dry_run            => $opt->{dry_run},
		no_enable          => $opt->{no_enable},
		no_start           => $opt->{no_start},
		keep_signed_jobs   => $opt->{keep_signed_jobs},
		keep_cron_runs     => $opt->{keep_cron_runs},
		keep_template_runs => $opt->{keep_template_runs},
	);
	if ( defined( $opt->{rc} ) ) {
		$plan_opts{rc} = $opt->{rc};
	}

	my $plan = eval { Monitoring::Sneck::DangerNoodle::Agent::Deploy::plan(%plan_opts) };
	if ( !defined($plan) ) {
		print STDERR $EVAL_ERROR;
		exit 1;
	}

	my $result;
	if ( !$plan->{dry_run} ) {
		$result = System::InvAndConf::Steps::apply($plan);
	}
	print Monitoring::Sneck::DangerNoodle::Agent::Deploy::report( $plan, $result );

	if ( defined($result) && !$result->{ok} ) {
		exit 1;
	}
	# A dry run fails as the deploy would, so it can be used as a check.
	if ( !defined($result) && System::InvAndConf::Steps::plan_failed($plan) ) {
		exit 1;
	}

	return;
} ## end sub execute

1;
