package System::InvAndConf::Services;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Type';
use System::InvAndConf::Area           qw();
use System::InvAndConf::Steps          qw();
use System::InvAndConf::Target         qw();
use System::InvAndConf::Util           qw();
use System::InvAndConf::Services::Vars qw();

=head1 NAME

System::InvAndConf::Services - listing, starting, stopping, enabling, and disabling services

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Its config units, see System::InvAndConf/Extending. Services go after
# the users unit, as a service may run as a user it makes, but are still
# changed if it failed.
our %AREA
	= ( configs => [ { key => 'services', module => 'System::InvAndConf::Services::Config', after => ['users'] } ] );

# The inventory sections this area gives, by name, see
# System::InvAndConf/Sections.
our %SECTIONS = (
	resource_limits => {
		path   => 'services.resource_limits',
		fields => {
			subject_kind => 'text',
			subject      => 'text',
			resource     => 'text',
			action       => 'text',
			amount       => 'bigint',
			per          => 'text',
			source       => 'text',
		},
		key => [qw(subject_kind subject resource action per)],
	},
	services => {
		unreported => ['pid'],
		index      => ['name'],
		path       => 'services.rows',
		oslvm      => { skipped_list => 'skipped_oslvm_services', max => 50000 },
		fields     => {
			name            => 'text',
			enabled         => 'boolean',
			default_enabled => 'boolean',
			rcvar           => 'text',
			running         => 'boolean',
			stale           => 'boolean',
			stale_files     => 'text',
			description     => 'text',
			vars            => 'hash',
			hidden_vars     => 'text',
			any_vars        => 'text',
		},
		key => ['name'],
	},
	stale_processes => {
		path   => 'services.stale_processes',
		fields => {
			pid      => 'bigint',
			command  => 'text',
			username => 'text',
			files    => 'text',
			service  => 'text',
			oslvm    => 'text',
		},
		key => [qw(oslvm service command username)],
		max => 10000,
	},
);

# What of the area is collected last, needing the services and processes
# of the host and its jails, see System::InvAndConf/Late parts.
our @LATE_PARTS = (
	{ key => 'stale_processes', module => 'System::InvAndConf::Services::Stale',  method => 'inventory' },
	{ key => 'resource_limits', module => 'System::InvAndConf::Services::Limits', method => 'inventory' },
);

# Globs of the var names left out of the vars of rows unless vars_hide
# says otherwise, as their values are likely secrets.
our @HIDE_VARS = ( '*pass*', '*secret*', '*token*', '*key*' );

# Init systems, as from detect_init, to the last part of a Linux backend
# name.
our %INITS = ( systemd => 'systemd', openrc => 'OpenRC', procd => 'procd' );

# What plan can do, to how it is said once done.
our %ACTIONS = (
	start   => 'started',
	stop    => 'stopped',
	restart => 'restarted',
	reload  => 'reloaded',
	enable  => 'enabled',
	disable => 'disabled',
	mask    => 'masked',
	unmask  => 'unmasked',
	set     => 'set',
	unset   => 'unset',
);

# Actions that can take a service away, or change how it runs, checked
# against protect.
our %DISRUPTIVE = (
	stop    => 1,
	restart => 1,
	disable => 1,
	mask    => 1,
	set     => 1,
	unset   => 1,
);

# Services protected by default, as for protect. Stopping sshd can cut
# off the only way in. Socket activated on Ubuntu, and openssh the port's
# on FreeBSD.
our %PROTECT = map { $_ => 'force' } qw(ssh sshd ssh.socket sshd.socket openssh);

# Skip reasons that mean what the action is for is already so, so do not
# fail a plan. Others, such as not found or masked, do.
our %SKIP_ALREADY_SO = map { $_ => 1 } (
	'already running',
	'not running',
	'already enabled',
	'already disabled',
	'already masked',
	'not masked',
	'already set',
	'not set',
);

=head1 SYNOPSIS

    use System::InvAndConf::Services;

    my $services = System::InvAndConf::Services->list;
    my $report   = System::InvAndConf::Services->collect;    # { init => 'systemd', services => [ ... ] }
    my $status   = System::InvAndConf::Services->status( services => [ 'nginx', 'sshd' ] );

    # changing them, planned first so the commands can be checked
    my $plan   = System::InvAndConf::Services->plan( action => 'restart', services => ['nginx'] );
    my $result = System::InvAndConf::Services->apply($plan);
    print System::InvAndConf::Services->changes( $plan, System::InvAndConf::Services->status( services => $plan->{services} ) );

    # inside a FreeBSD jail, or a systemd machine such as a nspawn container
    System::InvAndConf::Services->plan( action => 'enable', services => ['nginx'], target => { jail => 'www' } );
    System::InvAndConf::Services->plan( action => 'start', services => ['nginx'], target => { machine => 'web' } );

    # setting a service's vars, then restarting it
    my $set = System::InvAndConf::Services->plan(
        action   => 'set',
        services => ['nginx'],
        vars     => { nginx_flags => '-c /usr/local/etc/nginx/alt.conf' },
        then     => 'restart',
    );

=head1 DESCRIPTION

Manages services with the system's own service manager, in two steps,
so what will be run can be looked at, logged, or run some other way
first:

- L</plan> :: Works out the commands, checking names, what exists, and
what state each is in. Nothing is run.

- L</apply> :: Runs them.

It does an action, not a config, so is not a config unit, see
L<System::InvAndConf/Actions>. Services are set up from a config by
L<System::InvAndConf::Services::Config>, using these plans.

Commands are run without a shell, so service names can never be read as
anything else, with stdin on C</dev/null>, C<LC_ALL=C>, and a PATH
including the sbin dirs. Anything but a dry-run plan needs root.

=head2 Actions

- start, stop :: Skipped for services already in that state.

- restart :: Always done, starting a stopped service.

- reload :: Has the service reload its config. Skipped for services not
running.

- enable, disable :: Whether it starts at boot. Skipped for services
already so.

- mask, unmask :: systemd only. A masked unit can not be started at
all, by hand or as a dependency, until unmasked.

- set, unset :: Sets or removes vars of one service, its settings, see
L</Vars>. Vars already so are skipped.

Services that do not exist are skipped.

=head2 Vars

C<set> and C<unset> change a service's settings, kept where the system
keeps them, and L</vars> and L</vars_all> read them from the same
places:

- FreeBSD :: rc.conf vars, via C<sysrc>, and C<sysrc -j> for a jail.
Only the service's own vars, unless C<any_var> is given, as other
rc.conf vars, such as C<hostname> or C<ifconfig_em0>, are the whole
system's. Those are the vars starting with its rc name then C<_>, such
as C<mysql_> for C<mysql-server>, with its rcvar's, such as
C<firewall_> for C<ipfw>, or C<clear_tmp_> for C<cleartmp>, and those
its script reads that are rc.conf vars, such as C<dumpdev> for
C<savecore>, see
L<System::InvAndConf::Services::backends::FreeBSD/matcher>. A var more
than one service matches goes to the one matching it most specifically
in L</vars_all>.

- systemd :: The unit's own env file, if one of its C<EnvironmentFiles>
is under C</etc/default> or C</etc/sysconfig>, such as
C</etc/default/ssh>, else a drop-in,
C</etc/systemd/system/UNIT.d/NAME-vars.conf>, NAME being
L<System::InvAndConf::Util/tool_name>, with an
C<Environment=> line each, followed by C<systemctl daemon-reload>. A
drop-in left empty is deleted. Only vars in the drop-in can be unset,
not those in the unit itself. Machines are not supported.

- OpenRC :: C</etc/conf.d/NAME>, which its init script reads.

Files are edited a line at a time, keeping comments, written to a temp
file and renamed into place, and an edit is refused if the file changed
since the plan was made. A file not there is written. Var names are
shell var names, and values may not have newlines, C<">, C<\>, C<$>, or
backticks. Set and unset count as stopping for L</Protected Services>,
so sshd vars need C<force>.

The service only sees the change once restarted or reloaded, which
C<then> does in the same plan.

C<set> can also append words to a var or remove them, treating its value
as a list of words split on whitespace, such as C<kld_list> or
C<nginx_flags>. Appending adds each word not already there, at the end,
setting the var if not set. Removing takes each word out, leaving the
var set, even if empty. The new value is worked out here and written
whole, so a dry run shows it.

=head2 Protected Services

Stopping, restarting, disabling, or masking some services can cut off
access to the machine, or kill whatever is doing the managing. The
C<protect> option of L</plan> names them, each either:

- refuse :: Never done.

- force :: Only done with C<force>.

By default, C<ssh>, C<sshd>, their C<.socket> units, as socket activated
ssh is on Ubuntu, and C<openssh>, the FreeBSD port's, are C<force>.
Names are matched with any C<.service> suffix removed.

=head2 Backends

The backend is C<System::InvAndConf::Services::backends::$os_type::$init>, with the
init system only for Linux, as that is what decides how services are
managed, not the distro.

- FreeBSD :: L<System::InvAndConf::Services::backends::FreeBSD>, rc.d via
C<service>, with C<onestart> and the like so it works whether or not the
service is enabled, and C<service enable> and C<disable>, which set its
rc.conf var. Targets jails via C<service -j>.

- Linux::systemd :: L<System::InvAndConf::Services::backends::Linux::systemd>, via
C<systemctl>. Targets machines, such as nspawn containers, via
C<systemctl -M>.

- Linux::OpenRC :: L<System::InvAndConf::Services::backends::Linux::OpenRC>, as on
Alpine and Gentoo, via C<rc-service> and C<rc-update>.

- Linux::procd :: L<System::InvAndConf::Services::backends::Linux::procd>, as on
OpenWrt, via C</etc/init.d>, C</etc/rc.d>, and C<ubus>. Can list services, but
not yet change them.

- Linux :: L<System::InvAndConf::Services::backends::Linux>, used for any other
init system, which can not manage any.

=head1 METHODS

=head2 backend

Returns the backend class name, loaded, as from
L<System::InvAndConf::Type/backend>. Dies if the OS is not supported.

- os :: The OS, as C<$OSNAME>. Default :: C<$OSNAME>

- init :: The init system, C<systemd>, C<openrc>, C<procd>, or undef for
another.
Linux only. Default :: from L</detect_init>

    System::InvAndConf::Services->backend;    # 'System::InvAndConf::Services::backends::Linux::systemd' on Debian

=head2 backend_variant

Returns the part of the backend name after the OS, the init system as
named in C<%INITS>, or undef if it is not one there or the OS is not
Linux. Takes the options of L</backend>, C<os> always set. See
L<System::InvAndConf::Type/backend_variant>.

    System::InvAndConf::Services->backend_variant( os => 'linux', init => 'openrc' );    # 'OpenRC'

=cut

sub backend_variant {
	my ( $class, %opts ) = @_;

	return undef if $opts{os} ne 'linux';
	my $init = exists( $opts{init} ) ? $opts{init} : detect_init();
	return undef if !defined($init);

	return $INITS{$init};
}

=head2 list

Lists the services of a target. Returns an array ref of hash refs, sorted
by name, or undef if they can not be listed, such as for a jail that is
not running.

- name :: The service name, such as C<sshd>, or for systemd, the unit,
such as C<sshd.service>.

- enabled :: 1 if it starts at boot, 0 if not, or undef if that can not
be said, such as for a systemd unit that is C<static>.

- default_enabled :: 1 if it starts at boot on a fresh install, 0 if not,
or undef if that can not be said. From the vendor preset for systemd,
C</etc/defaults/rc.conf> for FreeBSD, and always undef for OpenRC,
which has no defaults.

- running :: 1 or 0, or undef where it is not checked. On FreeBSD only
those C<service -e> lists are checked, see L</running>, so the rest,
including scripts without a rcvar, are undef.

- description :: systemd only, else undef.

- pid :: FreeBSD, the pid a running service's status gave, and procd, that
of its first running instance, else undef.

- rcvar :: FreeBSD only, the var that enables it, such as C<zfs_enable>,
which several services may share, C<''> for one without, which always
runs, else undef. See
L<System::InvAndConf::Services::backends::FreeBSD/rcvars>.

Takes C<target> and the options of L</backend>.

    my $services = System::InvAndConf::Services->list( target => { jail => 'www' } );

=cut

sub list {
	my ( $class, %opts ) = @_;

	my $target  = System::InvAndConf::Target::normalize( $opts{target}, qw(jail machine) );
	my $backend = $class->backend(%opts);
	_check_target( $backend, $target );

	return $backend->list($target);
}

=head2 collect

Collects the services of a target, for an inventory. Returns undef if
they can not be listed, as for L</list>, else a hash ref of...

- init :: The backend's last part, such as C<systemd>, C<OpenRC>, or
C<FreeBSD>, or C<Linux> for a Linux init it does not know.

- services :: As from L</list>.

- rows :: Those as the rows of an inventory, see L</rows>.

Takes C<target>, the options of L</backend>, and those of L</rows>.

    my $inventory = System::InvAndConf::Services->collect( target => { jail => 'www' } );
    # { init => 'FreeBSD', services => [ { name => 'nginx', enabled => 1, running => 1, ... }, ... ],
    #   rows => [ { name => 'nginx', enabled => 1, running => 1, vars => { nginx_enable => 'YES' }, ... } ] }

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $target  = System::InvAndConf::Target::normalize( $opts{target}, qw(jail machine) );
	my $backend = $class->backend(%opts);
	_check_target( $backend, $target );

	my $services = $backend->list($target);
	return undef if !defined($services);

	return { init => _init_name($backend), services => $services, rows => $class->rows( $services, %opts ) };
} ## end sub collect

=head2 rows

Returns services as the rows of an inventory, an array ref of those that
are enabled, running, or enabled by default, so one turned off by hand
is still seen, each a hash ref of C<name>, C<enabled>,
C<default_enabled>, C<rcvar>, C<running>, C<pid>, and C<description>,
plus...

- vars :: Hash ref of its vars, as L</vars_all> reads them, all at
once, less those hidden and those that are not strings. Left out if
they can not be read.

- hidden_vars :: The names of the vars hidden, sorted and comma
separated. Left out if none are.

- any_vars :: With C<vars_config>, for a service its C<any_var> is true
for, the names of the vars its C<vars> name that are set and not hidden,
sorted and comma separated. Left out if none are.

Takes the services, as from L</list>, then...

- vars :: If false, the vars are not read. Default :: 1

- vars_hide :: Array ref of globs, with C<*> and C<?>, matched case
insensitively against the whole var name, the vars matching being
hidden, as their values are likely secrets. Default :: C<@HIDE_VARS>,
C<*pass*>, C<*secret*>, C<*token*>, and C<*key*>

- vars_config :: A services config, as
L<System::InvAndConf::Services::Config> takes, given to L</vars_all> as
its C<config>, so the vars it sets through C<any_var> are read too.
Default :: none

- target, and the options of L</backend> :: For reading the vars.

    my $rows = System::InvAndConf::Services->rows( $services, vars_hide => [ '*pass*', 'nginx_api_?' ] );
    # [ { name => 'nginx', enabled => 1, running => 1, pid => 812, vars => { nginx_enable => 'YES' },
    #     hidden_vars => 'nginx_api_1', ... } ]

=cut

sub rows {
	my ( $class, $services, %opts ) = @_;

	my $vars_wanted = delete( $opts{vars} )        // 1;
	my $hide_globs  = delete( $opts{vars_hide} )   // \@HIDE_VARS;
	my $config      = delete( $opts{vars_config} ) // {};

	my @rows;
	foreach my $service ( @{$services} ) {
		next if !$service->{enabled} && !$service->{running} && !$service->{default_enabled};
		push( @rows, { map { $_ => $service->{$_} } qw(name enabled default_enabled rcvar running pid description) } );
	}
	return \@rows if !$vars_wanted || !@rows;

	my $vars_of = eval {
		$class->vars_all( %opts, services => [ map { $_->{name} } @rows ], config => $config );
	};
	return \@rows if ref($vars_of) ne 'HASH';

	# The globs as one regex, * being any run of characters and ? any one.
	my @patterns;
	foreach my $glob ( grep { defined($_) && $_ ne '' } ( ref($hide_globs) eq 'ARRAY' ? @{$hide_globs} : $hide_globs ) )
	{
		my $pattern = quotemeta($glob);
		$pattern =~ s/\\\*/.*/g;
		$pattern =~ s/\\\?/./g;
		push( @patterns, $pattern );
	}
	my $hidden_regex = join( '|', @patterns );

	foreach my $row (@rows) {
		my $vars = $vars_of->{ $row->{name} };
		next if ref($vars) ne 'HASH';
		my @names     = sort( grep { defined( $vars->{$_} ) && !ref( $vars->{$_} ) } keys( %{$vars} ) );
		my @hidden    = grep { @patterns && /\A(?:$hidden_regex)\z/i } @names;
		my %is_hidden = map  { $_ => 1 } @hidden;
		$row->{vars}        = { map { $_ => $vars->{$_} } grep { !$is_hidden{$_} } @names };
		$row->{hidden_vars} = join( ',', @hidden ) if @hidden;
		next if !$config->{any_var}{ $row->{name} };
		my @any_vars = sort( grep { exists( $row->{vars}{$_} ) } keys( %{ $config->{vars}{ $row->{name} } // {} } ) );
		$row->{any_vars} = join( ',', @any_vars ) if @any_vars;
	} ## end foreach my $row (@rows)

	return \@rows;
} ## end sub rows

=head2 oslvm_options

Returns the options to collect inside an OSLVM with, see
L<System::InvAndConf/OSLVMs>, C<target> for a running jail, by
C<service -j>, or nspawn container, by C<systemctl -M>, or undef for
any other.

    System::InvAndConf::Services->oslvm_options( { kind => 'nspawn', name => 'shell', running => 1 } );
    # { target => { machine => 'shell' } }

=cut

sub oslvm_options {
	my ( $class, $oslvm ) = @_;

	return undef if !$oslvm->{running};
	my $kind = $oslvm->{kind} // '';
	return { target => { jail    => $oslvm->{name} } } if $kind eq 'jail';
	return { target => { machine => $oslvm->{name} } } if $kind eq 'nspawn';

	return undef;
} ## end sub oslvm_options

=head2 status

Returns a hash ref of each service named to undef if it could not be
checked, such as for a jail that is not running, else a hash ref of...

- exists :: 1 or 0.

- enabled, running :: As for L</list>, except C<running> is checked.
undef where the service can not say, such as a FreeBSD rc.d script
without a status command.

- masked :: 1 if a systemd unit is masked, else 0.

- enable_state :: systemd only, the raw unit file state, such as
C<static>.

- runlevels :: OpenRC only, an array ref of the runlevels it is in, empty
if none.

Takes C<services>, an array ref of names, C<target>, and the options of
L</backend>.

    my $status = System::InvAndConf::Services->status( services => ['sshd'] );
    # { sshd => { exists => 1, enabled => 1, running => 1, masked => 0 } }

=cut

sub status {
	my ( $class, %opts ) = @_;

	my $target  = System::InvAndConf::Target::normalize( $opts{target}, qw(jail machine) );
	my $backend = $class->backend(%opts);
	_check_target( $backend, $target );
	my @names = @{ $opts{services} // [] };
	foreach my $name (@names) {
		die( 'service name "' . ( $name // '' ) . "\" is not valid\n" ) if !valid_service_name($name);
	}

	return $backend->status( $target, \@names );
} ## end sub status

=head2 enabled

Returns an array ref of the names of the services that start at boot,
sorted, or undef if they can not be listed, such as for a jail that is
not running. Takes C<target> and the options of L</backend>.

- FreeBSD :: C<service -e>.

- systemd :: Units whose unit file is C<enabled> or C<enabled-runtime>,
leaving out templates.

- OpenRC :: Services in any runlevel.

    my $enabled = System::InvAndConf::Services->enabled( target => { jail => 'www' } );
    # [ 'nginx', 'sshd' ]

=cut

sub enabled {
	my ( $class, %opts ) = @_;

	my $target  = System::InvAndConf::Target::normalize( $opts{target}, qw(jail machine) );
	my $backend = $class->backend(%opts);
	_check_target( $backend, $target );

	return $backend->enabled($target);
}

=head2 running

Returns an array ref of the names of the running services, sorted, or
undef if they can not be listed. Takes C<target>, the options of
L</backend>, and C<all>.

- FreeBSD :: rc.d keeps no record of what is running, so each script is
asked via C<service $name onestatus>. Only enabled ones are, unless
C<all> is true, as there are often over a hundred scripts. Scripts
without a status command are left out.

- systemd :: Units whose state is C<running>, which leaves out oneshot
units that ran and exited.

- OpenRC :: The services in C</run/openrc/started>.

    my $running = System::InvAndConf::Services->running( all => 1 );

=cut

sub running {
	my ( $class, %opts ) = @_;

	my $target  = System::InvAndConf::Target::normalize( $opts{target}, qw(jail machine) );
	my $backend = $class->backend(%opts);
	_check_target( $backend, $target );

	my $all = 0;
	if ( $opts{all} ) {
		$all = 1;
	}

	return $backend->running( $target, all => $all );
} ## end sub running

=head2 facts

Finds what L</plan> needs. Returns a hash ref of C<init>, the backend's
last part, such as C<systemd> or C<FreeBSD>, C<root>, true if running as
root, and C<services>, as from L</status>. Takes the options of
L</status>.

    my $facts = System::InvAndConf::Services->facts( services => ['nginx'], target => { jail => 'www' } );

=cut

sub facts {
	my ( $class, %opts ) = @_;

	my $backend = $class->backend(%opts);
	# The init system, the last part of the backend's name.
	my $init = $backend;
	$init =~ s/\A.*:://;

	# 1 if running as root, as changes need it.
	my $root = 0;
	if ( $EUID == 0 ) {
		$root = 1;
	}

	return {
		init     => $init,
		root     => $root,
		services => $class->status(%opts),
	};
} ## end sub facts

=head2 plan

Works out how to do an action. Nothing is run. Dies saying why if it can
not be done.

- action :: One of the L</Actions>. Required.

- services :: Array ref of service names. Required.

- dry_run :: If true, the commands are worked out but none are run, and
they are listed in C<not_run> instead of C<steps>. Service managers have
no way to show what a start or stop would do, so this is as close as it
gets.

- protect :: Hash ref of service names to C<refuse> or C<force>, added
to the defaults, see L</Protected Services>. A value of undef removes a
default.

- force :: If true, protected services set to C<force> are acted on.

- vars :: For set, a hash ref of var names to values, which may be left
out when C<append>, C<remove>, or C<unset> are given. For unset, an array
ref of var names.

- append, remove :: For set, hash refs of var names to the words to add
to the var, or take out of it, space separated.

- unset :: For set, an array ref of var names to unset too, so a file
is edited once rather than by a set then an unset. A var may only be in
one of vars, append, remove, and unset.

- any_var :: For set and unset on FreeBSD, allow any rc.conf var, not
only the service's own, see L</Vars>.

- then :: For set and unset, C<restart> or C<reload> the service after,
if anything changed. A reload is left out for a service not running.

- target :: A jail or machine, see L<System::InvAndConf::Target>. A jail is
reached via C<service -j>, a machine via C<systemctl -M>. Default :: the
host

- facts :: The hash ref from L</facts>, found if not given. For set and
unset without C<vars> in it, the service's vars are read and added to
it, so a hash given is changed.

Also takes the options of L</backend>. Returns a hash ref of...

- action, target, dry_run :: As given.

- services :: Array ref of the names acted on.

- skipped :: Array ref of hash refs of C<name>, C<why>, and C<fail>, the
names not acted on, such as C<already running> or C<not found>. C<fail>
is 1 if it could not be done, such as a service to start not found,
masked, or its status not read, and 0 if there was nothing to do, such
as one to stop not running or not there at all.

- vars :: For set and unset, a hash ref of the changes, leaving out
those already so...

=over 4

- set :: The vars being set, with their new values, those appended to
or removed from included.

- unset :: The vars being removed.

- appended, removed :: Var names to array refs of the words being added
or taken out.

=back

- then :: For set and unset, the restart or reload done after, if any.

- steps :: Array ref of hash refs of C<name>, the action, C<service>,
C<command>, an array ref of the command and its args, and C<env>, a hash
ref of environment variables to set. Empty if there is nothing to do.
For set and unset, a step may instead be a file step, see
L<System::InvAndConf::Steps/DESCRIPTION> and
L<System::InvAndConf::Services::Vars>.

- not_run :: For a dry run, the steps that would have been run.

    my $plan = System::InvAndConf::Services->plan( action => 'start', services => [ 'nginx', 'redis' ] );
    # { action => 'start', dry_run => 0, target => {}, services => ['nginx'],
    #   skipped => [ { name => 'redis', why => 'already running', fail => 0 } ],
    #   steps => [ { name => 'start', service => 'nginx', env => { ... },
    #                command => [ 'systemctl', '--no-ask-password', 'start', '--', 'nginx' ] } ],
    #   not_run => [] }

=cut

sub plan {
	my ( $class, %opts ) = @_;

	my $action = $opts{action} // '';
	if ( !$ACTIONS{$action} ) {
		my @known_actions = sort( keys(%ACTIONS) );
		die( 'action "' . $action . '" is not ' . _or_list(@known_actions) . "\n" );
	}
	my $target  = System::InvAndConf::Target::normalize( $opts{target}, qw(jail machine) );
	my $backend = $class->backend(%opts);
	_check_target( $backend, $target );
	die("no supported service manager found\n") if !$backend->can_manage;
	my $action_supported = 0;
	foreach my $backend_action ( $backend->actions ) {
		if ( $backend_action eq $action ) {
			$action_supported = 1;
			last;
		}
	}
	if ( !$action_supported ) {
		my $init = _init_name($backend);
		die( $action . ' is not supported by ' . $init . "\n" );
	}

	my $names = [];
	if ( ref( $opts{services} ) eq 'ARRAY' ) {
		$names = $opts{services};
	}
	die( 'no services given to ' . $action . "\n" ) if !defined( $names->[0] );
	foreach my $name ( @{$names} ) {
		die( 'service name "' . ( $name // '' ) . "\" is not valid\n" ) if !valid_service_name($name);
	}

	# set and unset act on the vars of one service.
	my $setting = 0;
	my $wanted;
	if ( $action eq 'set' || $action eq 'unset' ) {
		$setting = 1;
		die( $action . " takes one service\n" ) if defined( $names->[1] );
		my %var_target_supported;
		foreach my $kind ( $backend->var_targets ) {
			$var_target_supported{$kind} = 1;
		}
		foreach my $kind ( keys( %{$target} ) ) {
			die( 'vars can not be ' . $action . ' in ' . $kind . " targets\n" ) if !$var_target_supported{$kind};
		}
		$wanted = _check_vars(
			action  => $action,
			vars    => $opts{vars},
			append  => $opts{append},
			remove  => $opts{remove},
			unset   => $opts{unset},
			matcher => $backend->var_matchers( $target, [ $names->[0] ] )->{ $names->[0] },
			any_var => $opts{any_var},
		);
	} ## end if ( $action eq 'set' || $action eq 'unset')
	my $then = $opts{then};
	if ( defined($then) ) {
		die("then is only for set and unset\n") if !$setting;
		if ( $then ne 'restart' && $then ne 'reload' ) {
			die("then must be restart or reload\n");
		}
	}

	if ( $DISRUPTIVE{$action} ) {
		# The defaults, with those given added on top.
		my %protect = %PROTECT;
		if ( defined( $opts{protect} ) ) {
			foreach my $protected_name ( keys( %{ $opts{protect} } ) ) {
				$protect{$protected_name} = $opts{protect}{$protected_name};
			}
		}
		foreach my $name ( @{$names} ) {
			my $bare_name = $name;
			$bare_name =~ s/\.service\z//;
			my $protection = $protect{$bare_name};
			next                                                                  if !defined($protection);
			die( 'refusing to ' . $action . ' ' . $name . ", it is protected\n" ) if $protection eq 'refuse';
			if ( $protection eq 'force' && !$opts{force} ) {
				die( $action . ' of ' . $name . " can cut off access, so it needs force\n" );
			}
		} ## end foreach my $name ( @{$names} )
	} ## end if ( $DISRUPTIVE{$action} )

	my $facts = $opts{facts} // $class->facts( %opts, target => $target, services => $names );
	if ( $setting && !exists( $facts->{vars} ) ) {
		$facts->{vars} = $backend->var_facts( $target, $names->[0] );
	}
	my $dry_run = 0;
	if ( $opts{dry_run} ) {
		$dry_run = 1;
	}
	if ( !$facts->{root} && !$dry_run ) {
		die("service changes need to run as root\n");
	}

	my %plan = (
		action   => $action,
		target   => $target,
		dry_run  => $dry_run,
		services => [],
		skipped  => [],
		steps    => [],
		not_run  => [],
	);
	my %seen;
	foreach my $name ( @{$names} ) {
		next if $seen{$name};
		$seen{$name} = 1;
		my $why = _skip_why( $action, $facts->{services}{$name}, $target );
		if ( $setting && !defined($why) ) {
			$plan{vars} = _vars_to_change( $action, $wanted, $facts->{vars} );
			if ( !defined( $facts->{vars} ) ) {
				$why = 'its vars could not be read';
			} elsif ( $action eq 'set' && !%{ $plan{vars}{set} } && !defined( $plan{vars}{unset}[0] ) ) {
				$why = 'already set';
			} elsif ( $action eq 'unset' && !defined( $plan{vars}{unset}[0] ) ) {
				$why = 'not set';
			}
		} ## end if ( $setting && !defined($why) )
		if ( defined($why) ) {
			push( @{ $plan{skipped} }, { name => $name, why => $why, fail => _skip_fails( $action, $why ) } );
		} else {
			push( @{ $plan{services} }, $name );
		}
	} ## end foreach my $name ( @{$names} )

	my $step_list = 'steps';
	if ($dry_run) {
		$step_list = 'not_run';
	}
	foreach my $name ( @{ $plan{services} } ) {
		my @steps;
		if ($setting) {
			@steps = $backend->var_steps( $target, $name, $facts->{vars}, $plan{vars}{set}, $plan{vars}{unset} );
			my $running = $facts->{services}{$name}{running};
			# A reload of a service not running would fail, and is not needed.
			if ( defined($then) && ( $then eq 'restart' || !defined($running) || $running ) ) {
				$plan{then} = $then;
				foreach my $step ( $backend->steps( $then, $name, $target, $facts->{services}{$name} ) ) {
					push( @steps, { %{$step}, name => $then } );
				}
			}
		} else {
			foreach my $step ( $backend->steps( $action, $name, $target, $facts->{services}{$name} ) ) {
				push( @steps, { %{$step}, name => $action } );
			}
		}
		foreach my $step (@steps) {
			my %step = ( %{$step}, service => $name );
			# a restart after a failed change of its vars is not done
			$step{group} = $name if $action =~ /\A(?:set|unset)\z/;
			if ( defined( $step{command} ) ) {
				$step{name} //= $action;
				$step{env} = System::InvAndConf::Steps::command_env( $step->{env} );
			}
			push( @{ $plan{$step_list} }, \%step );
		} ## end foreach my $step (@steps)
	} ## end foreach my $name ( @{ $plan{services} } )

	return \%plan;
} ## end sub plan

=head2 apply

Does the steps of a plan via L<System::InvAndConf::Steps/apply>, taking
the same options and returning the same. For C<set> and C<unset>, each
service is a group, so it is not restarted after a failed change of its
vars. Otherwise each step is its own.

    my $result = System::InvAndConf::Services->apply( $plan, timeout => 300 );

=cut

sub apply {
	my ( $class, $plan, %opts ) = @_;

	return System::InvAndConf::Steps::apply( $plan, %opts );
}

=head2 vars

Returns a hash ref of the vars set for a service, or undef if they can
not be read, as on FreeBSD when C<sysrc> fails, or in a target the
backend can not reach vars in, such as a systemd machine. On Linux a
file that can not be read is taken as empty. On FreeBSD, only its own
are given unless C<any_var> is, see L</Vars>. Unlike L</vars_all>, a
var another service also matches is given too, as the others are not
looked at.

- service :: The service name. Required.

- any_var :: On FreeBSD, every rc.conf var.

Also takes C<target> and the options of L</backend>.

    my $vars = System::InvAndConf::Services->vars( service => 'nginx' );    # { nginx_enable => 'YES' }

=cut

sub vars {
	my ( $class, %opts ) = @_;

	my $target  = System::InvAndConf::Target::normalize( $opts{target}, qw(jail machine) );
	my $backend = $class->backend(%opts);
	_check_target( $backend, $target );
	die( 'service name "' . ( $opts{service} // '' ) . "\" is not valid\n" ) if !valid_service_name( $opts{service} );

	# Vars are read where they are set, so not in a target, such as a
	# systemd machine, whose files are inside it.
	my %var_target_supported;
	foreach my $kind ( $backend->var_targets ) {
		$var_target_supported{$kind} = 1;
	}
	foreach my $kind ( keys( %{$target} ) ) {
		return undef if !$var_target_supported{$kind};
	}

	my $facts = $backend->var_facts( $target, $opts{service} );
	return undef if !defined($facts);

	return $facts->{vars} if $opts{any_var};
	my $matcher = $backend->var_matchers( $target, [ $opts{service} ] )->{ $opts{service} };

	return _service_vars( $matcher, $facts->{vars} );
} ## end sub vars

=head2 vars_all

Returns a hash ref of each service named to a hash ref of its vars, as
L</vars> gives them, or to undef for one whose vars can not be read. In a
target the backend can not reach vars in, such as a systemd machine,
each is undef. It reads as little as it can...

- FreeBSD :: rc.conf once, via C<sysrc -a -e>.

- OpenRC :: C</etc/conf.d/NAME> per service.

- systemd :: One C<systemctl show> for all the units, then their env
files.

On FreeBSD, a var that more than one of the services named matches only
goes to the one it matches most specifically, such as C<zfs_*> to
C<zfs>, whose rc name it is, rather than to C<zvol>, whose rcvar is
C<zfs_enable>, see
L<System::InvAndConf::Services::backends::FreeBSD/matcher>. A var that
two or more only read in their scripts, with nothing more specific, goes
to none of them, as it is most likely the whole system's, such as
C<hostname>.

- services :: Array ref of service names. Required.

- any_var :: On FreeBSD, every rc.conf var.

- config :: Optional, a services config, see
L<System::InvAndConf::Services::Config/Config>. For each service its
C<any_var> is true for, the vars its C<vars> name are given too, those
set, even if not the service's own, so what was set through it is seen.

Also takes C<target> and the options of L</backend>.

    my $vars = System::InvAndConf::Services->vars_all( services => [ 'nginx', 'sshd' ] );
    # { nginx => { nginx_enable => 'YES' }, sshd => { sshd_enable => 'YES', sshd_flags => '-4' } }

=cut

sub vars_all {
	my ( $class, %opts ) = @_;

	my $target  = System::InvAndConf::Target::normalize( $opts{target}, qw(jail machine) );
	my $backend = $class->backend(%opts);
	_check_target( $backend, $target );
	my @names = @{ $opts{services} // [] };
	foreach my $name (@names) {
		die( 'service name "' . ( $name // '' ) . "\" is not valid\n" ) if !valid_service_name($name);
	}

	my %vars;
	return \%vars if !defined( $names[0] );

	# Vars are read where they are set, so not in a systemd machine, whose
	# files are inside it.
	my %var_target_supported;
	foreach my $kind ( $backend->var_targets ) {
		$var_target_supported{$kind} = 1;
	}
	my $reachable = 1;
	foreach my $kind ( keys( %{$target} ) ) {
		if ( !$var_target_supported{$kind} ) {
			$reachable = 0;
		}
	}
	my $all_vars = {};
	my $matchers = {};
	if ($reachable) {
		$all_vars = $backend->vars( $target, \@names );
		$matchers = $backend->var_matchers( $target, \@names ) if !$opts{any_var};
	}

	foreach my $name (@names) {
		$vars{$name} = $opts{any_var} ? $all_vars->{$name} : _service_vars( $matchers->{$name}, $all_vars->{$name} );
	}

	# A var more than one service matches goes to the one matching it most
	# specifically, such as zfs_* to zfs over zvol.
	my %best;
	my @matched = grep { defined( $matchers->{$_} ) && defined( $vars{$_} ) } @names;
	foreach my $name (@matched) {
		foreach my $var ( keys( %{ $vars{$name} } ) ) {
			my $score = _var_score( $matchers->{$name}, $var );
			$best{$var} = $score if $score > ( $best{$var} // 0 );
		}
	}
	# A var two or more only read, with nothing more specific, is given to
	# none, as it is most likely the whole system's, such as hostname.
	my %read_by;
	foreach my $name (@matched) {
		foreach my $var ( keys( %{ $vars{$name} } ) ) {
			$read_by{$var}++ if $best{$var} == 1;
		}
	}
	foreach my $name (@matched) {
		foreach my $var ( keys( %{ $vars{$name} } ) ) {
			my $shared_read = $best{$var} == 1 && $read_by{$var} > 1;
			delete( $vars{$name}{$var} ) if $shared_read || _var_score( $matchers->{$name}, $var ) < $best{$var};
		}
	}

	# Vars a config lets a service set though not its own, see config.
	my $config = $opts{config} // {};
	foreach my $name (@names) {
		next if !$config->{any_var}{$name} || !defined( $vars{$name} ) || ref( $all_vars->{$name} ) ne 'HASH';
		foreach my $var ( keys( %{ $config->{vars}{$name} // {} } ) ) {
			$vars{$name}{$var} = $all_vars->{$name}{$var} if exists( $all_vars->{$name}{$var} );
		}
	}

	return \%vars;
} ## end sub vars_all

=head2 changes

Says how it went, comparing what was asked with the status after.
Returns the text, a line per service, or an empty string if there is
nothing to say. Takes, in order...

- plan :: The plan from L</plan>.

- after :: The hash ref from L</status> for the services acted on, may
be undef if it could not be read.

- vars_after :: For set and unset, the hash ref from L</vars> after, to
say if each took. It may be undef, in which case each is assumed to have
taken effect.

    print System::InvAndConf::Services->changes( $plan, System::InvAndConf::Services->status( services => $plan->{services} ) );
    # started nginx
    # skipped redis, already running

    my $plan = System::InvAndConf::Services->plan( action => 'set', services => ['nginx'], vars => { nginx_flags => '-g' } );
    System::InvAndConf::Services->apply($plan);
    print System::InvAndConf::Services->changes( $plan, undef, System::InvAndConf::Services->vars( service => 'nginx' ) );
    # set nginx_flags="-g" for nginx

=cut

sub changes {
	my ( $class, $plan, $after, $vars_after ) = @_;

	my $action = $plan->{action} // '';
	if ( $action eq 'set' || $action eq 'unset' ) {
		return _var_changes( $plan, $vars_after );
	}

	my $done   = $ACTIONS{$action} // $action;
	my %wanted = (
		start   => { field => 'running', want => 1, why => 'it is not running' },
		restart => { field => 'running', want => 1, why => 'it is not running' },
		stop    => { field => 'running', want => 0, why => 'it is still running' },
		enable  => { field => 'enabled', want => 1, why => 'it is not enabled' },
		disable => { field => 'enabled', want => 0, why => 'it is still enabled' },
		mask    => { field => 'masked',  want => 1, why => 'it is not masked' },
		unmask  => { field => 'masked',  want => 0, why => 'it is still masked' },
	);

	my $text = '';
	foreach my $name ( @{ $plan->{services} // [] } ) {
		if ( $plan->{dry_run} ) {
			$text .= 'would have ';
		}
		$text .= $done . ' ' . $name;
		my $check = $wanted{$action};
		my $state;
		if ( defined($after) && defined($check) ) {
			$state = $after->{$name}{ $check->{field} };
		}
		if ( !$plan->{dry_run} && defined($state) ) {
			if ( $state != $check->{want} ) {
				$text .= ', but ' . $check->{why};
			}
		}
		$text .= "\n";
	} ## end foreach my $name ( @{ $plan->{services} // [] })
	foreach my $skipped ( @{ $plan->{skipped} // [] } ) {
		$text .= 'skipped ' . $skipped->{name} . ', ' . $skipped->{why} . "\n";
	}

	return $text;
} ## end sub changes

=head1 FUNCTIONS

=head2 rows_in

Returns the rows of the services of a report's host and of each of its
jails, see L</rows>, as an array ref of hash refs of C<row>, the row
itself, so it can be added to, and C<jail>, the name of the jail it is
in, undef for the host. Only jails, as their processes are the host's
own, so can be told from it.

- collected :: The report, with C<oslvm>, see
L<System::InvAndConf/OSLVMs>, for those of its jails.

    my $rows = System::InvAndConf::Services::rows_in($report);
    # [ { row => { name => 'sshd', pid => 812, ... }, jail => undef },
    #   { row => { name => 'nginx', pid => 2204, ... }, jail => 'www' } ]

=cut

sub rows_in {
	my ($collected) = @_;

	my @rows = map { { row => $_, jail => undef } }
		@{ System::InvAndConf::Area::found( $collected, 'services.rows' ) // [] };
	my $inside = ref($collected) eq 'HASH' ? $collected->{oslvm} // {} : {};
	foreach my $oslvm ( sort( keys( %{$inside} ) ) ) {
		my ($jail) = $oslvm =~ m{\Ajail/(.+)\z};
		next if !defined($jail);
		my $jail_rows = System::InvAndConf::Area::found( $inside->{$oslvm}, 'services.rows' ) // [];
		push( @rows, map { { row => $_, jail => $jail } } @{$jail_rows} );
	}

	return \@rows;
} ## end sub rows_in

=head2 detect_init

Returns the init system of this Linux host, C<systemd> if
C</run/systemd/system> exists, C<openrc> if C</run/openrc> does or
C<openrc-run> is installed, C<procd> if C</sbin/procd> is installed, as on
OpenWrt, else undef.

    my $init = System::InvAndConf::Services::detect_init();    # 'systemd'

=cut

sub detect_init {
	return 'systemd' if -d System::InvAndConf::Util::root_path('/run/systemd/system');
	return 'openrc'  if -d System::InvAndConf::Util::root_path('/run/openrc');
	return 'openrc'  if -x System::InvAndConf::Util::root_path('/sbin/openrc-run');
	return 'procd'   if -x System::InvAndConf::Util::root_path('/sbin/procd');

	return undef;
}

=head2 valid_service_name

Returns 1 if a service name is safe to hand to the service manager,
otherwise 0. Letters, digits, and C<_ . @ : + -> are allowed, not
starting with C<.>, C<@>, C<:>, C<+>, or C<->, so it can never be read
as an option. So C<sshd>, C<nginx.service>, and C<getty@tty1.service>
are fine.

    valid_service_name('getty@tty1.service');    # 1
    valid_service_name('--now');                 # 0

=cut

sub valid_service_name {
	my ($name) = @_;

	return 0 if !defined($name);
	return 0 if ref($name);
	return 0 if length($name) > 200;

	return 1 if $name =~ /\A[A-Za-z0-9_][A-Za-z0-9_.\@:+\-]*\z/;

	return 0;
} ## end sub valid_service_name

# _check_target
#
# Dies if a backend can not reach a target, such as a jail on Linux or
# a machine without systemd.
#
# Args...
#   - backend :: The backend class name.
#   - target :: A normalized target hash ref.
#
# Returns nothing.
#
# Example...
#   _check_target( 'System::InvAndConf::Services::backends::FreeBSD', { machine => 'web' } );    # dies
sub _check_target {
	my ( $backend, $target ) = @_;

	my %target_supported;
	foreach my $kind ( $backend->targets ) {
		$target_supported{$kind} = 1;
	}
	foreach my $kind ( sort( keys( %{$target} ) ) ) {
		if ( !$target_supported{$kind} ) {
			my $init = _init_name($backend);
			die( $kind . ' targets are not supported by ' . $init . "\n" );
		}
	}

	return;
} ## end sub _check_target

# _skip_why
#
# Says why a service is skipped for an action, going by its status.
#
# Args...
#   - action :: The action, such as 'start'.
#   - status :: The service's hash ref from status, may be undef.
#   - target :: The normalized target, for saying why it could not be
#     checked.
#
# Returns the reason as a string, or undef if the action should be done.
# A state that is not known never skips.
#
# Example...
#   _skip_why( 'start', { exists => 1, running => 1, masked => 0 }, {} );    # 'already running'
sub _skip_why {
	my ( $action, $status, $target ) = @_;

	if ( !defined($status) || !defined( $status->{exists} ) ) {
		return 'jail not running'      if defined( $target->{jail} );
		return 'machine not reachable' if defined( $target->{machine} );
		return 'status could not be read';
	}
	return 'not found' if !$status->{exists};

	my $running = $status->{running};
	my $enabled = $status->{enabled};
	my $masked  = $status->{masked} // 0;
	if ( $action =~ /\A(?:start|restart|reload|enable)\z/ && $masked ) {
		return 'masked';
	}
	if ( $action eq 'start' ) {
		return 'already running' if $running;
	} elsif ( $action eq 'stop' ) {
		if ( defined($running) && !$running ) {
			return 'not running';
		}
	} elsif ( $action eq 'reload' ) {
		if ( defined($running) && !$running ) {
			return 'not running';
		}
	} elsif ( $action eq 'enable' || $action eq 'disable' ) {
		if ( !defined($enabled) ) {
			return 'can not be ' . $ACTIONS{$action} . ', its unit file is ' . ( $status->{enable_state} // 'unknown' );
		}
		if ( $action eq 'enable' && $enabled ) {
			return 'already enabled';
		}
		if ( $action eq 'disable' && !$enabled ) {
			return 'already disabled';
		}
	} elsif ( $action eq 'mask' ) {
		return 'already masked' if $masked;
	} elsif ( $action eq 'unmask' ) {
		return 'not masked' if !$masked;
	}

	return undef;
} ## end sub _skip_why

# _skip_fails
#
# Says if a skip from _skip_why, or of vars, means the action could not be
# done, as opposed to there being nothing to do.
#
# Args...
#   - action :: The action, such as 'start'.
#   - why :: The reason it was skipped, as _skip_why or plan gave it.
#
# Returns 0 if what the action is for is already so, such as 'already
# running', or a service not there being stopped or disabled, else 1,
# such as 'not found' for a start, 'masked', or a status not read.
#
# Example...
#   _skip_fails( 'start', 'already running' );    # 0
#   _skip_fails( 'start', 'not found' );          # 1
#   _skip_fails( 'stop',  'not found' );          # 0
sub _skip_fails {
	my ( $action, $why ) = @_;

	return 0 if $SKIP_ALREADY_SO{$why};
	return 0 if $why eq 'not found' && $action =~ /\A(?:stop|disable)\z/;

	return 1;
}

# _check_vars
#
# Checks the vars given to set or unset, and that each belongs to the
# service.
#
# Args...
#   - action :: 'set' or 'unset'.
#   - vars :: For set, a hash ref of names to values, may be empty if
#     append or remove are given. For unset, an array ref of names.
#   - append, remove :: For set, hash refs of names to words to add to,
#     or take out of, the var's list of words. Optional.
#   - unset :: For set, an array ref of names to unset in the same plan,
#     so a file is edited once. Optional.
#   - matcher :: What the service's vars look like, from the backend's
#     var_matchers, see _var_score, or undef if any is the service's own.
#   - any_var :: If true, the matcher is not checked.
#
# Returns a hash ref of set, a hash ref of names to values, unset, a
# array ref of names, and append and remove, hash refs of names to array
# refs of words. Dies saying what is wrong.
#
# Example...
#   _check_vars( action => 'set', vars => {}, append => { nginx_flags => '-g x' },
#       matcher => { prefixes => { nginx_ => 3 }, names => {} } );
#   # { set => {}, unset => [], append => { nginx_flags => [ '-g', 'x' ] }, remove => {} }
sub _check_vars {
	my (%opts) = @_;

	my %wanted = ( set => {}, unset => [], append => {}, remove => {} );
	my $vars   = $opts{vars};
	my @names;
	if ( $opts{action} eq 'unset' ) {
		die("unset needs an array ref of var names\n") if ref($vars) ne 'ARRAY';
		die("unset needs an array ref of var names\n") if !defined( $vars->[0] );
		if ( defined( $opts{append} ) || defined( $opts{remove} ) || defined( $opts{unset} ) ) {
			die("append, remove, and unset are only for set\n");
		}
		@names = @{$vars};
		$wanted{unset} = [@names];
	} else {
		$vars //= {};
		die("set needs a hash ref of vars\n") if ref($vars) ne 'HASH';
		foreach my $name ( sort( keys( %{$vars} ) ) ) {
			if ( !System::InvAndConf::Services::Vars::valid_var_value( $vars->{$name} ) ) {
				die( 'the value of ' . $name . " is not valid, it may not have newlines, \", \\, \$, or backticks\n" );
			}
			$wanted{set}{$name} = $vars->{$name};
			push( @names, $name );
		}
		my %seen;
		foreach my $name (@names) {
			$seen{$name} = 1;
		}
		foreach my $kind (qw(append remove)) {
			my $words = $opts{$kind} // {};
			die( $kind . " needs a hash ref of var names to words\n" ) if ref($words) ne 'HASH';
			foreach my $name ( sort( keys( %{$words} ) ) ) {
				die( $name . " can only be set, appended to, or removed from once\n" ) if $seen{$name};
				$seen{$name} = 1;
				my @list = split( ' ', $words->{$name} // '' );
				if ( !defined( $list[0] ) || !System::InvAndConf::Services::Vars::valid_var_value( $words->{$name} ) ) {
					die(      'the words to '
							. $kind . ' for '
							. $name
							. " are not valid, there must be some, without newlines, \", \\, \$, or backticks\n" );
				}
				$wanted{$kind}{$name} = \@list;
				push( @names, $name );
			} ## end foreach my $name ( sort( keys( %{$words} ) ) )
		} ## end foreach my $kind (qw(append remove))
		# Unsetting in the same plan, so a file is edited once.
		my $unset = $opts{unset} // [];
		die("unset needs an array ref of var names\n") if ref($unset) ne 'ARRAY';
		foreach my $name ( @{$unset} ) {
			my $seen_key = $name // '';
			die( $seen_key . " can only be set, appended to, removed from, or unset once\n" ) if $seen{$seen_key};
			$seen{$seen_key} = 1;
			push( @{ $wanted{unset} }, $name );
			push( @names,              $name );
		}
		die("set needs vars to set, append to, remove from, or unset\n") if !defined( $names[0] );
	} ## end else [ if ( $opts{action} eq 'unset' ) ]

	foreach my $name (@names) {
		die( 'var name "' . ( $name // '' ) . "\" is not valid\n" )
			if !System::InvAndConf::Services::Vars::valid_var_name($name);
		next if !defined( $opts{matcher} );
		next if $opts{any_var};
		if ( _var_score( $opts{matcher}, $name ) == 0 ) {
			my @could = ( sort( keys( %{ $opts{matcher}{prefixes} } ) ), sort( keys( %{ $opts{matcher}{names} } ) ) );
			die( $name . ' does not start with ' . join( ' or ', @could ) . ", setting other vars needs any_var\n" );
		}
	} ## end foreach my $name (@names)

	return \%wanted;
} ## end sub _check_vars

# _vars_to_change
#
# Works out which of the vars asked for need changing, going by those
# already set. Appending adds each word not already in the var, at the
# end, setting it if not set. Removing takes each word out, leaving the
# var set even if empty.
#
# Args...
#   - action :: 'set' or 'unset'.
#   - wanted :: The hash ref from _check_vars.
#   - facts :: The service's hash ref from the backend's var_facts, may
#     be undef if they could not be read.
#
# Returns a hash ref of set, names to the values to write, those
# appended to or removed from included, unset, the names set to remove,
# and appended and removed, names to array refs of the words actually
# added or taken out, all empty if facts is undef.
#
# Example...
#   _vars_to_change( 'set', { set => {}, unset => [], append => { kld_list => ['if_bridge'] }, remove => {} },
#       { vars => { kld_list => 'vmm' } } );
#   # { set => { kld_list => 'vmm if_bridge' }, unset => [], appended => { kld_list => ['if_bridge'] }, removed => {} }
sub _vars_to_change {
	my ( $action, $wanted, $facts ) = @_;

	my %change = ( set => {}, unset => [], appended => {}, removed => {} );
	return \%change if !defined($facts);

	my $current = $facts->{vars} // {};
	foreach my $name ( sort( keys( %{ $wanted->{set} } ) ) ) {
		if ( !defined( $current->{$name} ) || $current->{$name} ne $wanted->{set}{$name} ) {
			$change{set}{$name} = $wanted->{set}{$name};
		}
	}
	foreach my $name ( @{ $wanted->{unset} } ) {
		if ( exists( $current->{$name} ) ) {
			push( @{ $change{unset} }, $name );
		}
	}

	foreach my $name ( sort( keys( %{ $wanted->{append} // {} } ) ) ) {
		my @words = split( ' ', $current->{$name} // '' );
		my %have;
		foreach my $word (@words) {
			$have{$word} = 1;
		}
		my @added;
		foreach my $word ( @{ $wanted->{append}{$name} } ) {
			next if $have{$word};
			$have{$word} = 1;
			push( @words, $word );
			push( @added, $word );
		}
		next if !defined( $added[0] );
		$change{set}{$name}      = join( ' ', @words );
		$change{appended}{$name} = \@added;
	} ## end foreach my $name ( sort( keys( %{ $wanted->{append...}})))
	foreach my $name ( sort( keys( %{ $wanted->{remove} // {} } ) ) ) {
		next if !defined( $current->{$name} );
		my %drop;
		foreach my $word ( @{ $wanted->{remove}{$name} } ) {
			$drop{$word} = 1;
		}
		my @kept;
		my @removed;
		foreach my $word ( split( ' ', $current->{$name} ) ) {
			if ( $drop{$word} ) {
				push( @removed, $word );
			} else {
				push( @kept, $word );
			}
		}
		next if !defined( $removed[0] );
		$change{set}{$name}     = join( ' ', @kept );
		$change{removed}{$name} = \@removed;
	} ## end foreach my $name ( sort( keys( %{ $wanted->{remove...}})))

	return \%change;
} ## end sub _vars_to_change

# _var_score
#
# Says how specifically a service's matcher matches a var, for giving a
# var several services match to the most specific one. An exact name
# beats any prefix, a longer prefix beats a shorter one, and between
# those of one length, the rank the matcher gives it decides. A var it
# only reads, in reads, says the least, below any prefix.
#
# Args...
#   - matcher :: Hash ref of prefixes and names, each a hash ref of them
#     to their rank, and reads, a hash ref of var names, as from the
#     backend's var_matchers.
#   - var :: The var name.
#
# Returns a number, 0 if it does not match, higher the more specific.
#
# Example...
#   _var_score( { prefixes => { nfsd_ => 3, nfs_server_ => 1 }, names => {}, reads => {} }, 'nfs_server_flags' );    # 111
#   _var_score( { prefixes => { nfsd_ => 3 }, names => {}, reads => { nfsv4_server_enable => 1 } }, 'nfsv4_server_enable' );    # 1
sub _var_score {
	my ( $matcher, $var ) = @_;

	my $score = 0;
	my $rank  = $matcher->{names}{$var};
	if ( defined($rank) ) {
		$score = 1_000_000 + $rank;
	}
	foreach my $prefix ( keys( %{ $matcher->{prefixes} } ) ) {
		next if index( $var, $prefix ) != 0;
		my $prefix_score = length($prefix) * 10 + $matcher->{prefixes}{$prefix};
		$score = $prefix_score if $prefix_score > $score;
	}
	$score = 1 if $score == 0 && $matcher->{reads}{$var};

	return $score;
} ## end sub _var_score

# _service_vars
#
# Picks a service's own vars out of all those read for it, those its
# matcher matches, as from the backend's var_matchers. Callers wanting
# any_var skip this. vars_all then gives a var several services match to
# the most specific one.
#
# Args...
#   - matcher :: What its vars look like, see _var_score, or undef if
#     every var read is its own, as where each service has a file of its
#     own.
#   - vars :: Hash ref of every var read for it, may be undef if they
#     could not be read.
#
# Returns a hash ref of var names to values, or undef if vars is undef.
#
# Example...
#   _service_vars( { prefixes => { mysql_ => 3 }, names => {} }, { mysql_enable => 'YES', hostname => 'db-01' } );
#   # { mysql_enable => 'YES' }
sub _service_vars {
	my ( $matcher, $vars ) = @_;

	return undef if !defined($vars);
	return $vars if !defined($matcher);

	my %own;
	foreach my $var_name ( keys( %{$vars} ) ) {
		$own{$var_name} = $vars->{$var_name} if _var_score( $matcher, $var_name ) > 0;
	}

	return \%own;
} ## end sub _service_vars

# _var_changes
#
# Says how a set or unset went, a line per var, then the restart or
# reload done after, then those skipped.
#
# Args...
#   - plan :: The plan from plan.
#   - vars_after :: Hash ref of the vars set after, as from vars, may be
#     undef, in which case each is taken to have worked.
#
# Returns the text.
#
# Example...
#   _var_changes( $plan, { nginx_flags => '-q' } );    # "set nginx_flags=\"-q\" for nginx\n"
sub _var_changes {
	my ( $plan, $vars_after ) = @_;

	my $text = '';
	foreach my $name ( @{ $plan->{services} // [] } ) {
		my $vars   = $plan->{vars} // {};
		my $prefix = '';
		if ( $plan->{dry_run} ) {
			$prefix = 'would have ';
		}
		foreach my $var ( sort( keys( %{ $vars->{set} // {} } ) ) ) {
			my $value = $vars->{set}{$var};
			if ( defined( $vars->{appended}{$var} ) ) {
				$text .= $prefix . 'appended ' . join( ' ', @{ $vars->{appended}{$var} } ) . ' to ' . $var;
				$text .= ' for ' . $name . ', now "' . $value . '"';
			} elsif ( defined( $vars->{removed}{$var} ) ) {
				$text .= $prefix . 'removed ' . join( ' ', @{ $vars->{removed}{$var} } ) . ' from ' . $var;
				$text .= ' for ' . $name . ', now "' . $value . '"';
			} else {
				$text .= $prefix . 'set ' . $var . '="' . $value . '" for ' . $name;
			}
			if ( !$plan->{dry_run} && defined($vars_after) ) {
				if ( !defined( $vars_after->{$var} ) ) {
					$text .= ', but it is not set';
				} elsif ( $vars_after->{$var} ne $value ) {
					$text .= ', but it is "' . $vars_after->{$var} . '"';
				}
			}
			$text .= "\n";
		} ## end foreach my $var ( sort( keys( %{ $vars->{set} //...})))
		foreach my $var ( @{ $vars->{unset} // [] } ) {
			$text .= $prefix . 'unset ' . $var . ' for ' . $name;
			if ( !$plan->{dry_run} && defined($vars_after) && defined( $vars_after->{$var} ) ) {
				$text .= ', but it is still set';
			}
			$text .= "\n";
		}
		if ( defined( $plan->{then} ) ) {
			$text .= $prefix . $ACTIONS{ $plan->{then} } . ' ' . $name . "\n";
		}
	} ## end foreach my $name ( @{ $plan->{services} // [] })
	foreach my $skipped ( @{ $plan->{skipped} // [] } ) {
		$text .= 'skipped ' . $skipped->{name} . ', ' . $skipped->{why} . "\n";
	}

	return $text;
} ## end sub _var_changes

# _init_name
#
# Gets the short name of a backend, the last part of its class name, for
# saying what does not support something.
#
# Args...
#   - backend :: The backend class name.
#
# Returns the last part of the class name as a string.
#
# Example...
#   _init_name('System::InvAndConf::Services::backends::Linux::systemd');    # 'systemd'
sub _init_name {
	my ($backend) = @_;

	my $init = $backend;
	$init =~ s/\A.*:://;

	return $init;
}

# _or_list
#
# Joins words into an English list ending in "or".
#
# Args...
#   - words :: The words.
#
# Returns the string.
#
# Example...
#   _or_list( 'start', 'stop', 'restart' );    # 'start, stop, or restart'
sub _or_list {
	my (@words) = @_;

	return $words[0] if @words < 2;
	my $last = pop(@words);

	return join( ', ', @words ) . ', or ' . $last;
}

1;
