package Monitoring::Sneck::DangerNoodle::App::Command::extend;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use JSON;
use MIME::Base64       qw(encode_base64);
use IO::Compress::Gzip qw(gzip $GzipError);
use Monitoring::Sneck::DangerNoodle::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::extend - LibreNMS extend for DangerNoodle

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle extend [-c] [--hours <hours>] [--expiring <days>]

=head1 DESCRIPTION

Prints counts about the fleet as LibreNMS JSON app output, for use as a
SNMP extend, so LibreNMS can graph and alert on them. DangerNoodle does
no alerting itself.

The user it runs as needs the C<extend> permission, and only the
instances its ACL entries cover are counted. See
L<Monitoring::Sneck::DangerNoodle::ACL>.

-c compresses the output with gzip and encodes it as base64, which
LibreNMS understands, for when it is too large for SNMP.

--hours is how far back to count finished tasks, default 24. --expiring
is how many days ahead to count waivers as expiring, default 7.

If the management daemon cannot be reached or refuses, C<error> is 1,
C<errorString> says why, and it exits 1.

=head1 DATA

- instances :: C<total>, C<online>, C<offline>, C<never> (registered
but never polled), C<paused>, C<needs_reboot> (the inventory says a
reboot is needed), C<reboot_unknown> (the inventory has not said),
C<guests> (known to run on another instance), C<hosts> (with guests),
C<host_ambiguous> (more than one host claims them),
C<no_cmdb> (bound to no CMDB system), C<clones> (sharing a machine ID,
system UUID, SSH host key, MAC, or IP with another, see
L<Monitoring::Sneck::DangerNoodle::Inventory/CLONES>), C<stale_services>
(with a service running a binary or library an upgrade replaced), and
C<stale_processes> (with any process doing so).

- agent_versions :: Instance counts keyed by agent version, with
C<unknown> for agents that have not sent one.

- keyring :: C<newest> (the ID of the newest keyring_update job an agent
installed, or null), C<current> (instances with it), C<behind> (those
with an older one or none), and C<expired> (those whose keyring has run
out).

- sneck :: C<reporting> and C<no_results>, how many instances have and
have not sent sneck results. C<stale>, those nothing has arrived from
for longer than C<sneck_stale>. C<alert>, those with a check that is
warning, critical, or unknown. C<compliance_alert>, those with a
compliance check that is warning, critical, unknown, or errored.

- tasks :: C<pending> and C<picked_up> right now, and C<ok>, C<failed>,
C<errored>, C<pickup_timed_out>, C<run_timed_out>, C<lost>,
C<canceled>, and C<no_reboot> for tasks that finished within --hours.

- packages :: C<vulnerable> (instances with known vulnerabilities),
C<vulnerabilities> (how many), C<unchecked> (instances whose packages
have not been checked), C<pending_updates> and C<with_updates> (updates
waiting and instances with any), C<vuln_db_oldest> and
C<trivy_db_oldest> (the age in seconds of the oldest vulnerability and
Trivy databases), C<critical>, C<high>, C<medium>, C<low>, and
C<unknown> (how many of each severity), and C<fixable> (how many have a
fix). Findings a vulnerability exception covers are left out of those
and counted in C<accepted> and C<not_affected> instead; see
C<dangernoodle vuln-exception>. C<overdue> is how many are open past
their SLA, and C<overdue_critical>, C<overdue_high>, and so on, per
severity. C<mttr_critical>, C<mttr_high>, and so on are the mean seconds
findings of that severity fixed in the last 90 days were open, null if
none were; see C<vuln_sla_*> in
L<Monitoring::Sneck::DangerNoodle/VULNERABILITY SLAS>. All of those
count the host's own. C<oslvm_vulnerabilities> and C<oslvms_vulnerable>
are the findings inside OSLVMs, such as jails, and how many OSLVMs have
any.

- jobs :: C<halted>, staged jobs halted within --hours, C<staged>,
staged jobs still going, C<soaking>, those held by canaries still
soaking, C<chains>, job chains still going, and C<stale_chains>, those
going longer than C<chain_max_age> in the config.

- cmdb :: C<systems>, CMDB systems, and C<unmatched>, those bound to no
instance, counted only when the extend permission is not limited to some
instances.

- crons :: C<enabled>, C<disabled>, and C<failing>, enabled crons whose
last run failed.

- waivers :: C<active> and C<expiring> central waivers.

- health :: How the management side is doing. C<uptime>, C<sweep_ago>,
C<cron_ago>, and C<prune_ago>, seconds since each loop last ran, with
C<sweep_ok>, C<cron_ok>, and C<prune_ok> 1 if it worked. C<crons_overdue>
and C<cron_lag>, enabled crons over two minutes past due and how far.
C<last_poll_ago>, since any agent last polled, which shows the endpoint
is up. C<db_bytes>, the size of the database. C<results_bytes> and
C<results_tasks>, the size of the saved task output and how many tasks
it is for, worked out every 5 minutes. health is not limited by the
ACL.

- hours, expiring_days :: The windows used.

=head1 SNMPD

    extend dangernoodle /usr/local/bin/dangernoodle extend -c

=cut

sub abstract { return 'print fleet counts as a LibreNMS extend' }

sub usage_desc { return '%c extend %o' }

sub opt_spec {
	return (
		[ 'compress|c', 'gzip and base64 the output' ],
		[ 'hours=i',    'hours back to count finished tasks, default 24' ],
		[ 'expiring=i', 'days ahead to count waivers as expiring, default 7' ],
	);
}

sub validate_args {
	return;
}

sub execute {
	my ( $self, $opt, $args ) = @_;

	my %call_args;
	$call_args{hours}    = $opt->{hours}    if defined( $opt->{hours} );
	$call_args{expiring} = $opt->{expiring} if defined( $opt->{expiring} );

	my %output = ( version => 1, error => 0, errorString => '', data => {} );
	my $data   = eval { $self->call( 'extend', \%call_args ) };
	if ( defined($data) ) {
		$output{data} = $data;
	} else {
		my $error = $EVAL_ERROR // 'unknown error';
		chomp($error);
		$output{error}       = 1;
		$output{errorString} = $error;
	}

	# gzip takes the UTF-8 bytes, plain output is text the handle encodes.
	if ( $opt->{compress} ) {
		my $bytes = JSON->new->utf8->canonical(1)->encode( \%output );
		my $compressed;
		gzip( \$bytes => \$compressed ) or die( 'gzip failed: ' . $GzipError . "\n" );
		print encode_base64( $compressed, '' ) . "\n";
	} else {
		print JSON->new->canonical(1)->encode( \%output ) . "\n";
	}

	exit 1 if $output{error};

	return;
} ## end sub execute

1;
