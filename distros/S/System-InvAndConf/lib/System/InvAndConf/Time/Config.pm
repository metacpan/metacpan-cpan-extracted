package System::InvAndConf::Time::Config;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                             qw(-no_match_vars);
use System::InvAndConf::Steps                           qw();
use System::InvAndConf::Util                            qw();
use System::InvAndConf::Time::Inventory::Zone           qw();
use System::InvAndConf::Time::Inventory::Sync           qw();
use System::InvAndConf::Time::Inventory::Sync::Chrony   qw();
use System::InvAndConf::Time::Inventory::Sync::NTPd     qw();
use System::InvAndConf::Time::Inventory::Sync::OpenNTPD qw();

=head1 NAME

System::InvAndConf::Time::Config - setting the timezone, hardware clock, NTP daemon, and its servers up

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# What daemon may be given as, to the key of System::InvAndConf::Time::Inventory::Sync's
# daemons it is.
our %DAEMONS
	= ( chrony => 'chrony', ntpd => 'ntpd', ntpsec => 'ntpd', openntpd => 'openntpd', timesyncd => 'timesyncd' );

# FreeBSD rc.conf vars enabling each daemon's service.
our %RC_VARS = ( chronyd => 'chronyd_enable', ntpd => 'ntpd_enable', openntpd => 'openntpd_enable' );

# Where zones are.
our $ZONEINFO = '/usr/share/zoneinfo';

=head1 SYNOPSIS

    use System::InvAndConf::Time::Config;

    my @errors = System::InvAndConf::Time::Config->check_config($config);
    my $plan   = System::InvAndConf::Time::Config->plan(
        config => {
            timezone => 'America/Chicago',
            daemon   => 'chrony',
            servers  => [ 'ntp1.example.com', 'ntp2.example.com' ],
            pools    => ['pool.ntp.org'],
            allow_daemon_change => 1,
        },
    );
    my $result = System::InvAndConf::Time::Config->apply($plan);

=head1 DESCRIPTION

Sets how the host keeps time up as a config says, in two steps, so what
will be done can be looked at or logged first:

- L</plan> :: Works out the steps from what is there now. Nothing is
changed.

- L</apply> :: Does them.

Only the host is set up, not its jails or containers.

- Timezone :: Via C<timedatectl set-timezone> where systemd runs, else
C</etc/localtime> linked to the zone, and C</etc/timezone> written if
there. On FreeBSD, C</etc/localtime> written as a copy of the zone, as
tzsetup does, and C</var/db/zoneinfo>.

- Hardware clock :: Via C<timedatectl set-local-rtc> where systemd runs,
else the third line of C</etc/adjtime>. On FreeBSD,
C</etc/wall_cmos_clock> made or removed.

- Daemon :: The one wanted enabled and started, and the other time
daemons stopped and disabled, via C<systemctl> or FreeBSD's C<sysrc>
and C<service>. Needs C<allow_daemon_change> whenever the one wanted
would be started or enabled, or another stopped, even with nothing to
swap.

- Servers :: The daemon's servers and pools, together its sources, are
made exactly those given. For chrony, ntpd, ntpsec, and OpenNTPD, the
C<server>, C<pool>, C<servers>, and C<peer> lines of its config are
replaced by a block between the marks of
L<System::InvAndConf::Util/block_marks> for C<time servers>. Servers in
files it includes are left alone. For timesyncd, its own drop-in,
C</etc/systemd/timesyncd.conf.d/NAME.conf>, NAME being
L<System::InvAndConf::Util/tool_name>, clearing the servers of C<timesyncd.conf> and the
drop-ins before it, though not those of any after it. The daemon is then restarted if running.

Commands are run without a shell, with C<LC_ALL=C> and a PATH including
the sbin dirs. Files are written via
L<System::InvAndConf::Steps/apply_file_step>, to a temp file renamed
into place, an edit checked to still be what the plan was made from.
Anything but a dry-run plan needs root. Paths go through
L<System::InvAndConf::Util/root_path>, for tests.

=head2 Config

A hash ref of...

- timezone :: Such as C<America/Chicago>.

- rtc_local :: True if the hardware clock keeps local time, false for
UTC.

- daemon :: C<chrony>, C<ntpd>, C<ntpsec>, C<openntpd>, or
C<timesyncd>.

- servers, pools :: Array refs of names or addresses. Given either, the
daemon's sources are made exactly these, the other being taken as none.
timesyncd does not tell pools apart, so gets both as its servers.

- allow_daemon_change :: Start or enable the daemon wanted, and stop
the others.

Anything left out is left alone.

=head2 Refused

These are skipped and fail the plan...

- A timezone not in C</usr/share/zoneinfo>.

- A daemon not installed. Install it via
L<System::InvAndConf::Packages::Config>.

- Starting or enabling the daemon wanted, or stopping the others,
without C<allow_daemon_change>.

- Servers with no time daemon to give them to.

- Services on Linux without systemd.

=head2 Order

The timezone, the hardware clock, the daemon's config, starting the
wanted daemon, or restarting it for its new servers, then stopping the
others, so the host is never left without a daemon longer than it has
to be.

=head1 METHODS

=head2 check_config

Checks a config, see L</Config>. Returns a list of what is wrong, empty
if it is fine.

    my @errors = System::InvAndConf::Time::Config->check_config( { daemon => 'ntpdate' } );
    # ( 'daemon "ntpdate" is not chrony, ntpd, ntpsec, openntpd, or timesyncd' )

=cut

sub check_config {
	my ( $class, $config ) = @_;

	return ('it is not a hash') if ref($config) ne 'HASH';

	my @errors;
	push(
		@errors,
		System::InvAndConf::Util::unknown_keys(
			$config, undef, qw(timezone rtc_local daemon servers pools allow_daemon_change)
		)
	);
	# rtc_local as a flag too, as a string such as 'no' would be true
	push( @errors, System::InvAndConf::Util::flag_errors( $config, 'allow_daemon_change', 'rtc_local' ) );
	if ( defined( $config->{timezone} ) && !valid_zone( $config->{timezone} ) ) {
		push( @errors, 'timezone "' . $config->{timezone} . '" is not a zone name, such as America/Chicago' );
	}
	if ( defined( $config->{daemon} ) && ( ref( $config->{daemon} ) || !$DAEMONS{ $config->{daemon} } ) ) {
		push( @errors, 'daemon "' . $config->{daemon} . '" is not chrony, ntpd, ntpsec, openntpd, or timesyncd' );
	}
	my $sources = 0;
	my $given   = 0;
	foreach my $list (qw(servers pools)) {
		next if !exists( $config->{$list} );
		$given = 1;
		if ( ref( $config->{$list} ) ne 'ARRAY' ) {
			push( @errors, $list . ' is not an array of names' );
			next;
		}
		foreach my $name ( @{ $config->{$list} } ) {
			if ( !valid_server($name) ) {
				push( @errors,
						  ( $list eq 'servers' ? 'server' : 'pool' ) . ' "'
						. ( $name // '' )
						. '" is not a host name or address' );
			}
			$sources++;
		}
	} ## end foreach my $list (qw(servers pools))
	push( @errors, 'servers and pools are empty, leaving nothing to sync from' ) if $given && !$sources;

	return @errors;
} ## end sub check_config

=head2 facts

Finds what L</plan> needs. Returns a hash ref of...

- os :: The OS.

- root :: True if running as root.

- systemd :: True if systemd runs.

- zone :: As from L<System::InvAndConf::Time::Inventory::Zone/collect>.

- daemon :: The daemon in use, a key of C<states>, the first running or
else the first enabled, so C<ntpd> for ntpsec too.

- states :: As from
L<System::InvAndConf::Time::Inventory::Sync/daemon_states>.

- configs :: Daemons to hash refs of C<path> and C<text> of their
config, or for timesyncd its drop-in, the text undef if not there.

Takes C<os>, as C<$OSNAME>, defaulting to this system's, and the options
of L<System::InvAndConf::Services/backend>.

    my $facts = System::InvAndConf::Time::Config->facts;

=cut

sub facts {
	my ( $class, %opts ) = @_;

	my $os     = $opts{os} // $OSNAME;
	my $states = System::InvAndConf::Time::Inventory::Sync::daemon_states( %opts, os => $os );
	# A daemon not installed has no state. Checked for first, as
	# $states->{$_}{running} would make an empty one for it, and plan would then
	# take it as installed.
	my ($in_use)
		= grep { defined( $states->{$_} ) && $states->{$_}{running} }
		@System::InvAndConf::Time::Inventory::Sync::DAEMONS;
	($in_use)
		= grep { defined( $states->{$_} ) && $states->{$_}{enabled} }
		@System::InvAndConf::Time::Inventory::Sync::DAEMONS
		if !defined($in_use);

	my %configs;
	foreach my $pair (
		[ 'chrony',   \%System::InvAndConf::Time::Inventory::Sync::Chrony::CONFIGS ],
		[ 'ntpd',     \%System::InvAndConf::Time::Inventory::Sync::NTPd::CONFIGS ],
		[ 'openntpd', \%System::InvAndConf::Time::Inventory::Sync::OpenNTPD::CONFIGS ]
		)
	{
		my ( $daemon, $paths ) = @{$pair};
		my @candidates = @{ $paths->{$os} // [] };
		next if !@candidates;
		my ($path) = grep { -e System::InvAndConf::Util::root_path($_) } @candidates;
		$path //= $candidates[0];
		$configs{$daemon} = { path => $path, text => System::InvAndConf::Util::read_raw($path) };
	} ## end foreach my $pair ( [ 'chrony', \%System::InvAndConf::Time::Inventory::Sync::Chrony::CONFIGS...])
	if ( $os eq 'linux' ) {
		my $timesyncd_dropin = '/etc/systemd/timesyncd.conf.d/' . System::InvAndConf::Util::tool_name() . '.conf';
		$configs{timesyncd}
			= { path => $timesyncd_dropin, text => System::InvAndConf::Util::read_raw($timesyncd_dropin) };
	}

	return {
		os      => $os,
		root    => ( $EUID == 0                                                    ? 1 : 0 ),
		systemd => ( -d System::InvAndConf::Util::root_path('/run/systemd/system') ? 1 : 0 ),
		zone    => System::InvAndConf::Time::Inventory::Zone->collect( os => $os ),
		daemon  => $in_use,
		states  => $states,
		configs => \%configs,
	};
} ## end sub facts

=head2 plan

Works out how to set the host up as a config says. Nothing is changed.
Dies saying why if it can not be done at all, such as a config that is
not valid.

- config :: See L</Config>. Required.

- dry_run :: Only say what would be done. The steps are put in
C<not_run>. Dry runs do not need root.

- facts :: The hash ref from L</facts>, found if not given.

Returns a hash ref of...

- dry_run :: As given.

- skipped :: See L<System::InvAndConf::Steps/DESCRIPTION>.
C<kind> is C<timezone>, C<rtc>, C<daemon>, or
C<servers>.

- steps :: See L<System::InvAndConf::Steps/DESCRIPTION>.
Commands are C<timedatectl>, for the timezone or RTC,
or C<enable_start>, C<enable>, C<restart>, or C<stop_disable>, for a
daemon. Files are C<write>, C<edit>, C<delete>, or C<symlink> steps.

The file with the daemon's servers is in the C<servers> group. The
commands that start or restart the daemon are in the C<daemon> group and
need C<servers>, so they are not run if writing it failed. Stopping the
daemon being replaced needs C<daemon>, so the old one is left running if
the new one did not start.

- not_run :: For a dry run, the steps.

    my $plan = System::InvAndConf::Time::Config->plan( config => { timezone => 'UTC' } );

=cut

sub plan {
	my ( $class, %opts ) = @_;

	my ( $plan, $facts ) = System::InvAndConf::Steps::start_plan( $class, 'time', %opts );
	my $config = $opts{config};
	my %state  = ( plan => $plan, facts => $facts, opts => \%opts, config => $config, steps => {} );
	_plan_timezone( \%state, $config->{timezone} ) if defined( $config->{timezone} );
	_plan_rtc( \%state, $config->{rtc_local} ? 1 : 0 )
		if exists( $config->{rtc_local} ) && defined( $config->{rtc_local} );
	_plan_daemon( \%state, $config );

	foreach my $group (qw(timezone rtc config start restart stop)) {
		System::InvAndConf::Steps::add_steps( $plan, @{ $state{steps}{$group} // [] } );
	}

	return $plan;
} ## end sub plan

=head2 apply

Does the steps of a plan via L<System::InvAndConf::Steps/apply>, taking
the same options and returning the same. The daemon is not started or
restarted if writing its config failed, as those steps need the
C<servers> group.

    my $result = System::InvAndConf::Time::Config->apply( $plan, timeout => 300 );

=cut

sub apply {
	my ( $class, $plan, %opts ) = @_;

	return System::InvAndConf::Steps::apply( $plan, %opts );
}

=head1 FUNCTIONS

=head2 valid_zone

Returns 1 if a timezone looks like a zone name, one to four parts of
letters, digits, C<_>, C<+>, and C<->, split by C</>, without C<..>,
else 0.

    valid_zone('America/Argentina/Buenos_Aires');    # 1

=cut

sub valid_zone {
	my ($zone) = @_;

	return 0 if !defined($zone) || ref($zone) || $zone =~ /\.\./;

	return $zone =~ m{\A[A-Za-z0-9_+\-]+(?:/[A-Za-z0-9_+\-]+){0,3}\z} ? 1 : 0;
}

=head2 valid_server

Returns 1 if a server is a host name, IPv4 address, or IPv6 address,
else 0.

    valid_server('pool.ntp.org');    # 1

=cut

sub valid_server {
	my ($name) = @_;

	return 0 if !defined($name) || ref($name) || length($name) > 253;

	return ( $name
			=~ /\A[A-Za-z0-9](?:[A-Za-z0-9\-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9\-]{0,61}[A-Za-z0-9])?)*\.?\z/
			|| $name =~ /\A[0-9A-Fa-f:]+:[0-9A-Fa-f:.]*\z/ ) ? 1 : 0;
}

=head2 sources_block

Returns the lines a daemon's config gets for its servers and pools,
between the marks of L<System::InvAndConf::Util/block_marks> for
C<time servers>, C<server NAME iburst> and
C<pool NAME iburst> for chrony and ntpd, or C<server NAME> and C<servers
NAME> for OpenNTPD.

    sources_block( 'chrony', ['ntp1.example.com'], ['pool.ntp.org'] );
    # "# BEGIN DangerNoodle ...\nserver ntp1.example.com iburst\npool pool.ntp.org iburst\n# END DangerNoodle time servers\n"

=cut

sub sources_block {
	my ( $daemon, $servers, $pools ) = @_;

	my ( $begin_mark, $end_mark ) = System::InvAndConf::Util::block_marks('time servers');
	my @lines = ($begin_mark);
	if ( $daemon eq 'openntpd' ) {
		push( @lines, map { 'server ' . $_ } @{$servers} );
		push( @lines, map { 'servers ' . $_ } @{$pools} );
	} else {
		push( @lines, map { 'server ' . $_ . ' iburst' } @{$servers} );
		push( @lines, map { 'pool ' . $_ . ' iburst' } @{$pools} );
	}
	push( @lines, $end_mark );

	return join( '', map { $_ . "\n" } @lines );
} ## end sub sources_block

=head2 replace_sources

Takes a daemon's config and the block from L</sources_block>, and
returns the config with every C<server>, C<servers>, C<pool>, and
C<peer> line, and any block written before, taken out, and the block
put where the first of them was, or at the end.

    replace_sources( "driftfile /x\npool 2.debian.pool.ntp.org iburst\n", $block );
    # "driftfile /x\n# BEGIN ...\nserver ...\n# END ...\n"

=cut

sub replace_sources {
	my ( $text, $block ) = @_;

	my ( $begin_mark, $end_mark ) = System::InvAndConf::Util::block_marks('time servers');
	my @lines = split( /\n/, $text // '', -1 );
	pop(@lines) if @lines && $lines[-1] eq '';
	my @kept;
	my $placed   = 0;
	my $in_block = 0;
	foreach my $line (@lines) {
		if ( $line eq $begin_mark ) {
			$in_block = 1;
		}
		my $source = $in_block || $line =~ /\A\s*(?:server|servers|pool|peer)\s+\S/;
		$in_block = 0 if $line eq $end_mark;
		if ($source) {
			if ( !$placed ) {
				push( @kept, $block );
				$placed = 1;
			}
			next;
		}
		push( @kept, $line . "\n" );
	} ## end foreach my $line (@lines)
	push( @kept, $block ) if !$placed;

	return join( '', @kept );
} ## end sub replace_sources

# _plan_timezone
#
# Plans the timezone, for plan.
#
# Args...
#   - state :: The planning state hash ref, as plan makes it, of plan,
#     facts, opts, config, and steps, a hash ref of step groups to array refs of
#     steps.
#   - zone :: The zone wanted, such as 'America/Chicago'.
#
# Returns nothing. Adds to the steps and the plan's skipped.
#
# Example...
#   _plan_timezone( \%state, 'America/Chicago' );
sub _plan_timezone {
	my ( $state, $zone ) = @_;

	my $facts = $state->{facts};
	return if ( $facts->{zone}{timezone} // '' ) eq $zone;
	my $zone_file = $ZONEINFO . '/' . $zone;
	if ( !-f System::InvAndConf::Util::root_path($zone_file) ) {
		System::InvAndConf::Steps::skip( $state->{plan}, 'timezone', $zone, 'not in ' . $ZONEINFO, 1 );
		return;
	}
	my $summary = 'set the timezone to ' . $zone;

	if ( $facts->{os} eq 'freebsd' ) {
		my $content = System::InvAndConf::Util::read_raw($zone_file);
		push(
			@{ $state->{steps}{timezone} },
			{
				name    => 'write',
				kind    => 'timezone',
				item    => $zone,
				path    => '/etc/localtime',
				content => $content,
				summary => $summary
			}
		);
		push(
			@{ $state->{steps}{timezone} },
			{
				name    => 'write',
				kind    => 'timezone',
				item    => $zone,
				path    => '/var/db/zoneinfo',
				content => $zone . "\n",
				summary => 'note the timezone in /var/db/zoneinfo'
			}
		);
		return;
	} ## end if ( $facts->{os} eq 'freebsd' )

	if ( $facts->{systemd} ) {
		push(
			@{ $state->{steps}{timezone} },
			{
				name    => 'timedatectl',
				kind    => 'timezone',
				item    => $zone,
				summary => $summary,
				command => [ 'timedatectl', 'set-timezone', $zone ]
			}
		);
		return;
	} ## end if ( $facts->{systemd} )
	push(
		@{ $state->{steps}{timezone} },
		{
			name    => 'symlink',
			kind    => 'timezone',
			item    => $zone,
			path    => '/etc/localtime',
			target  => $zone_file,
			summary => $summary
		}
	);
	if ( defined( System::InvAndConf::Util::read_raw('/etc/timezone') ) ) {
		push(
			@{ $state->{steps}{timezone} },
			{
				name    => 'write',
				kind    => 'timezone',
				item    => $zone,
				path    => '/etc/timezone',
				content => $zone . "\n",
				summary => 'note the timezone in /etc/timezone'
			}
		);
	} ## end if ( defined( System::InvAndConf::Util::read_raw...))

	return;
} ## end sub _plan_timezone

# _plan_rtc
#
# Plans if the hardware clock keeps local time, for plan.
#
# Args...
#   - state :: The planning state hash ref.
#   - local :: 1 for local time, 0 for UTC.
#
# Returns nothing. Adds to the steps.
#
# Example...
#   _plan_rtc( \%state, 0 );
sub _plan_rtc {
	my ( $state, $local ) = @_;

	my $facts = $state->{facts};
	my $now   = $facts->{zone}{rtc_local};
	return if defined($now) && $now == $local;
	my $summary = 'keep the hardware clock in ' . ( $local ? 'local time' : 'UTC' );

	if ( $facts->{os} eq 'freebsd' ) {
		push(
			@{ $state->{steps}{rtc} },
			$local
			? {
				name    => 'write',
				kind    => 'rtc',
				item    => 'rtc',
				path    => '/etc/wall_cmos_clock',
				content => '',
				summary => $summary
				}
			: {
				name    => 'delete',
				kind    => 'rtc',
				item    => 'rtc',
				path    => '/etc/wall_cmos_clock',
				summary => $summary
			}
		);
		return;
	} ## end if ( $facts->{os} eq 'freebsd' )
	if ( $facts->{systemd} ) {
		push(
			@{ $state->{steps}{rtc} },
			{
				name    => 'timedatectl',
				kind    => 'rtc',
				item    => 'rtc',
				summary => $summary,
				command => [ 'timedatectl', 'set-local-rtc', $local ]
			}
		);
		return;
	} ## end if ( $facts->{systemd} )
	my $adjtime = System::InvAndConf::Util::read_raw('/etc/adjtime');
	my @lines   = split( /\n/, $adjtime // "0.0 0 0.0\n0\nUTC\n" );
	# the drift line, then the last calibration, each only if missing
	$lines[0] //= '0.0 0 0.0';
	$lines[1] //= '0';
	$lines[2] = $local ? 'LOCAL' : 'UTC';
	my $content = join( '', map { $_ . "\n" } @lines );
	push(
		@{ $state->{steps}{rtc} },
		map { +{ %{$_}, kind => 'rtc', item => 'rtc', summary => $summary } }
			System::InvAndConf::Steps::file_step( path => '/etc/adjtime', current => $adjtime, content => $content )
	);

	return;
} ## end sub _plan_rtc

# _plan_daemon
#
# Plans which daemon runs and its servers, for plan.
#
# Args...
#   - state :: The planning state hash ref.
#   - config :: The config hash ref.
#
# Returns nothing. Adds to the steps and the plan's skipped.
#
# Example...
#   _plan_daemon( \%state, { daemon => 'chrony', pools => ['pool.ntp.org'] } );
sub _plan_daemon {
	my ( $state, $config ) = @_;

	my $facts        = $state->{facts};
	my $states       = $facts->{states} // {};
	my $sets_servers = exists( $config->{servers} ) || exists( $config->{pools} );
	return if !defined( $config->{daemon} ) && !$sets_servers;
	if ( $facts->{os} ne 'freebsd' && !$facts->{systemd} ) {
		System::InvAndConf::Steps::skip(
			$state->{plan}, 'daemon',
			$config->{daemon} // 'servers',
			'only systemd and FreeBSD services are set up', 1
		);
		return;
	}

	my $daemon = defined( $config->{daemon} ) ? $DAEMONS{ $config->{daemon} } : $facts->{daemon};
	if ( !defined($daemon) ) {
		System::InvAndConf::Steps::skip( $state->{plan}, 'servers', 'servers',
			'no time daemon to give them to, set daemon', 1 );
		return;
	}
	my $wanted = $states->{$daemon};
	if ( !defined($wanted) ) {
		System::InvAndConf::Steps::skip(
			$state->{plan}, 'daemon',
			$config->{daemon} // $daemon,
			'not installed, install it via System::InvAndConf::Packages::Config', 1
		);
		return;
	}
	if ( defined( $config->{daemon} ) && $config->{daemon} eq 'ntpsec' && $wanted->{name} ne 'ntpsec' ) {
		System::InvAndConf::Steps::skip( $state->{plan}, 'daemon', 'ntpsec',
			'not installed, ntpd from ntp.org is, install it via System::InvAndConf::Packages::Config', 1 );
		return;
	}
	if ( defined( $config->{daemon} ) && $config->{daemon} eq 'ntpd' && $wanted->{name} eq 'ntpsec' ) {
		System::InvAndConf::Steps::skip( $state->{plan}, 'daemon', 'ntpd',
			'not installed, ntpsec is, set daemon to ntpsec or install it via System::InvAndConf::Packages::Config', 1 );
		return;
	}

	# Starting the one wanted and stopping the rest, only with allow_daemon_change.
	my @others
		= grep { $_ ne $daemon && ( $states->{$_}{running} || $states->{$_}{enabled} ) } sort( keys( %{$states} ) );
	my $start  = defined( $config->{daemon} ) && ( !$wanted->{running} || !$wanted->{enabled} );
	my $change = defined( $config->{daemon} ) && ( $start              || @others );
	if ( $change && !$state->{config}{allow_daemon_change} ) {
		my @what;
		push( @what, 'start ' . $wanted->{service} )                                  if $start;
		push( @what, 'stop ' . join( ', ', map { $states->{$_}{service} } @others ) ) if @others;
		System::InvAndConf::Steps::skip( $state->{plan}, 'daemon', $config->{daemon},
			'would ' . join( ' and ', @what ) . ', which needs allow_daemon_change', 1 );
		( $start, @others ) = ( 0, () );
		$change = 0;
	}

	my $config_changed = 0;
	if ($sets_servers) {
		my $servers = $config->{servers} // [];
		my $pools   = $config->{pools}   // [];
		my $file    = $facts->{configs}{$daemon};
		if ( !defined($file) ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'servers', $daemon, 'no config file known for it here',
				1 );
		} else {
			my $content;
			if ( $daemon eq 'timesyncd' ) {
				# NTP= empty first, as each NTP= adds to those of the files before
				$content
					= System::InvAndConf::Util::managed_header('#')
					. "\n[Time]\nNTP=\nNTP="
					. join( ' ', @{$servers}, @{$pools} ) . "\n";
			} else {
				$content = replace_sources( $file->{text}, sources_block( $daemon, $servers, $pools ) );
			}
			my ($step) = System::InvAndConf::Steps::file_step(
				path    => $file->{path},
				current => $file->{text},
				content => $content
			);
			if ( defined($step) ) {
				$config_changed = 1;
				push(
					@{ $state->{steps}{config} },
					{
						%{$step},
						kind    => 'servers',
						item    => $daemon,
						group   => 'servers',
						summary => 'set the servers in ' . $file->{path},
					}
				);
			} ## end if ( defined($step) )
		} ## end else [ if ( !defined($file) ) ]
	} ## end if ($sets_servers)

	my $service = $wanted->{service};
	# The new one's steps are the daemon group, so the old is stopped only
	# if it came up. One running but not enabled is enabled, and restarted
	# if its servers changed, as a start would not load the new servers,
	# and fails on FreeBSD.
	my @actions;
	if ( $start && !$wanted->{running} ) {
		@actions = ('enable_start');
	} else {
		push( @actions, 'enable' )  if $start;
		push( @actions, 'restart' ) if $config_changed && $wanted->{running};
	}
	foreach my $action (@actions) {
		my $phase = $action eq 'restart' ? 'restart' : 'start';
		push( @{ $state->{steps}{$phase} }, { %{$_}, group => 'daemon', needs => 'servers' } )
			foreach _service_steps( $facts->{os}, $service, $action );
	}
	foreach my $other (@others) {
		push( @{ $state->{steps}{stop} }, { %{$_}, needs => 'daemon' } )
			foreach _service_steps( $facts->{os}, $states->{$other}{service}, 'stop_disable' );
	}

	return;
} ## end sub _plan_daemon

# _service_steps
#
# Returns the steps enabling and starting, enabling, restarting, or
# stopping and disabling a service, via systemctl, or FreeBSD's sysrc and service.
#
# Args...
#   - os :: 'linux' or 'freebsd'.
#   - service :: The service name, such as 'chrony.service' or 'ntpd'.
#   - action :: 'enable_start', 'enable', 'restart', or 'stop_disable'.
#
# Returns a list of command step hash refs.
#
# Example...
#   _service_steps( 'freebsd', 'ntpd', 'stop_disable' );
#   # ( { command => [ 'service', 'ntpd', 'onestop' ], ... }, { command => [ 'sysrc', 'ntpd_enable=NO' ], ... } )
sub _service_steps {
	my ( $os, $service, $action ) = @_;

	my %summaries = (
		enable_start => 'enable and start ',
		enable       => 'enable ',
		restart      => 'restart ',
		stop_disable => 'stop and disable '
	);
	my $step = sub {
		my (@command) = @_;
		return {
			name    => $action,
			kind    => 'daemon',
			item    => $service,
			summary => $summaries{$action} . $service,
			command => \@command
		};
	}; ## end $step = sub
	if ( $os eq 'freebsd' ) {
		my $rc_var = $RC_VARS{$service} // $service . '_enable';
		return ( $step->( 'sysrc', $rc_var . '=YES' ), $step->( 'service', $service, 'start' ) )
			if $action eq 'enable_start';
		return ( $step->( 'sysrc',   $rc_var . '=YES' ) ) if $action eq 'enable';
		return ( $step->( 'service', $service, 'restart' ) ) if $action eq 'restart';
		return ( $step->( 'service', $service, 'onestop' ), $step->( 'sysrc', $rc_var . '=NO' ) );
	}
	return ( $step->( 'systemctl', 'enable', '--now', $service ) ) if $action eq 'enable_start';
	return ( $step->( 'systemctl', 'enable',  $service ) ) if $action eq 'enable';
	return ( $step->( 'systemctl', 'restart', $service ) ) if $action eq 'restart';

	return ( $step->( 'systemctl', 'disable', '--now', $service ) );
} ## end sub _service_steps

1;
