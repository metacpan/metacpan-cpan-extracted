package System::InvAndConf::Services::Config;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English     qw(-no_match_vars);
use File::Slurp qw();
use System::InvAndConf::Services;
use System::InvAndConf::Services::Vars;
use System::InvAndConf::Steps qw();
use System::InvAndConf::Util  qw();

=head1 NAME

System::InvAndConf::Services::Config - setting services up as a config says, their vars, state, and resource limits

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Each state to the actions that get a service there, in order.
our %STATE_ACTIONS = (
	enabled          => ['enable'],
	enabled_started  => [ 'enable', 'start' ],
	started          => ['start'],
	stopped          => ['stop'],
	disabled         => ['disable'],
	disabled_stopped => [ 'stop', 'disable' ],
);

# States leaving a service stopped, so it is never restarted or reloaded
# after its vars change.
our %STOPPED_STATES = (
	stopped          => 1,
	disabled_stopped => 1,
);

# The resources a systemd unit may be limited on, to the property set.
our %SERVICE_RESOURCES = ( memory => 'MemoryMax', cpu => 'CPUQuota', tasks => 'TasksMax' );

# What each service resource counts in.
our %SERVICE_RESOURCE_UNITS = ( memory => 'bytes', cpu => 'percent', tasks => 'count' );

# The rctl resources a jail may be limited on, and what each counts in.
our %JAIL_RESOURCES = (
	cputime         => 'count',
	datasize        => 'bytes',
	stacksize       => 'bytes',
	coredumpsize    => 'bytes',
	memoryuse       => 'bytes',
	memorylocked    => 'bytes',
	maxproc         => 'count',
	openfiles       => 'count',
	vmemoryuse      => 'bytes',
	pseudoterminals => 'count',
	swapuse         => 'bytes',
	nthr            => 'count',
	msgqqueued      => 'count',
	msgqsize        => 'bytes',
	nmsgq           => 'count',
	nsem            => 'count',
	nsemop          => 'count',
	nshm            => 'count',
	shmsize         => 'bytes',
	wallclock       => 'count',
	pcpu            => 'percent',
	readbps         => 'bytes',
	writebps        => 'bytes',
	readiops        => 'count',
	writeiops       => 'count',
);

# Where rctl rules are kept across reboots.
our $RCTL_CONF = '/etc/rctl.conf';

=head1 SYNOPSIS

    use System::InvAndConf::Services::Config;

    my @errors = System::InvAndConf::Services::Config->check_config($config);
    my $plan   = System::InvAndConf::Services::Config->plan(
        config => {
            vars    => { nginx => { nginx_flags => '-q' } },
            state   => { nginx => 'enabled_started' },
            any_var => { mongod => 1 },
            on_change => 'reload',
        },
    );
    my $result = System::InvAndConf::Services::Config->apply($plan);
    print System::InvAndConf::Services::Config->changes($plan);

=head1 DESCRIPTION

Sets services up as a config says, each through
L<System::InvAndConf::Services>, in two steps, so what will be done can
be looked at or logged first:

- L</plan> :: Works out the plans of each service, in order. Nothing is
changed.

- L</apply> :: Does them.

Each service is done in turn: its vars are set, then those null unset,
then its state is reached, such as enable then start for
C<enabled_started>, or stop then disable for C<disabled_stopped>. Then,
if any of its vars changed and it was running and is not meant to be
stopped, it is restarted or reloaded as C<on_change> says. A service
just started already has its new vars. Its resource limits come last.
Anything already so is skipped, so a run that changes nothing says so.

A service that fails does not stop the rest.

=head2 Config

A hash ref of...

- vars :: Service names to hashes of var names to values. A value of
null unsets the var. Vars not given are left alone. On FreeBSD, only
the service's own vars, see L<System::InvAndConf::Services/Vars>,
unless C<any_var> says otherwise.

- state :: Service names to C<enabled>, C<enabled_started>,
C<started>, C<stopped>, C<disabled>, or C<disabled_stopped>. Null
leaves it alone.

- resources :: Service names to hashes of C<memory>, C<cpu>, and
C<tasks> to amounts, systemd's C<MemoryMax>, C<CPUQuota>, and
C<TasksMax>, set with C<systemctl set-property>, which applies at once
and persists. Memory is bytes or a size such as C<2g>, cpu a percent of
one CPU, and tasks a count, see L</parse_amount>. Null lifts a limit.
Needs systemd.

- jails :: Jail names to hashes with C<resources>, rctl resources such
as C<memoryuse>, C<maxproc>, or C<pcpu> to amounts, each a deny rule,
applied with C<rctl> and kept in C<$RCTL_CONF>. Deny rules without a
C</per> of a named jail that the config does not have are removed, as
nothing else is meant to manage them. Its other rules, such as C<log> or
C<throttle>, are left as they are. Needs FreeBSD with
C<kern.racct.enable=1>.

- any_var :: FreeBSD only. Service names to true to let their C<vars>
be any rc.conf var, not only the service's own. False or null is the
same as not given.

- on_change :: C<restart>, C<reload>, or C<none>, what is done to a
service left running whose vars changed. Default :: restart

- force :: Allow stopping, disabling, or changing the vars of ssh or
sshd, as for L<System::InvAndConf::Services/plan>. Default :: 0

    {
        vars      => { nginx => { nginx_flags => '-q', nginx_profiles => undef } },
        state     => { nginx => 'enabled_started', telnetd => 'disabled_stopped' },
        resources => { nginx => { memory => '2g', cpu => '50%' } },
        jails     => { www => { resources => { memoryuse => '4g', maxproc => 200 } } },
        any_var   => { mongod => 1 },
    }


=head1 METHODS

=head2 check_config

Checks a config, see L</Config>. Returns a list of what is wrong, empty
if it is fine.

    my @errors = System::InvAndConf::Services::Config->check_config( { state => { nginx => 'running' } } );
    # ( 'state of nginx "running" is not one of disabled, disabled_stopped, enabled, enabled_started, started, stopped' )

=cut

sub check_config {
	my ( $class, $config ) = @_;

	return ('it is not a hash') if ref($config) ne 'HASH';
	my @errors;
	push(
		@errors,
		System::InvAndConf::Util::unknown_keys(
			$config, undef, qw(vars state resources jails any_var force on_change)
		)
	);
	push( @errors, System::InvAndConf::Util::flag_errors( $config, 'force' ) );
	my $on_change = $config->{on_change};
	if ( defined($on_change) && ( ref($on_change) || $on_change !~ /\A(?:restart|reload|none)\z/ ) ) {
		push( @errors, 'on_change "' . $on_change . '" is not restart, reload, or none' );
	}
	foreach my $key (qw(vars state resources jails any_var)) {
		next if !defined( $config->{$key} ) || ref( $config->{$key} ) eq 'HASH';
		push( @errors, $key . ' is not a hash' );
	}
	return @errors if defined( $errors[0] );

	my $bad_name = sub {
		my ($name) = @_;
		return 0 if System::InvAndConf::Services::valid_service_name($name);
		push( @errors, 'service name "' . $name . '" is not valid' );
		return 1;
	};
	my $vars = $config->{vars} // {};
	foreach my $name ( sort( keys( %{$vars} ) ) ) {
		next if $bad_name->($name);
		if ( ref( $vars->{$name} ) ne 'HASH' ) {
			push( @errors, 'vars of ' . $name . ' is not a hash' );
			next;
		}
		foreach my $var ( sort( keys( %{ $vars->{$name} } ) ) ) {
			my $value = $vars->{$name}{$var};
			if ( !System::InvAndConf::Services::Vars::valid_var_name($var) ) {
				push( @errors, 'var name "' . $var . '" of ' . $name . ' is not valid' );
			} elsif ( defined($value) && !System::InvAndConf::Services::Vars::valid_var_value($value) ) {
				push( @errors, $var . ' of ' . $name . ' is not a valid value' );
			}
		}
	} ## end foreach my $name ( sort( keys( %{$vars} ) ) )
	my $state = $config->{state} // {};
	foreach my $name ( sort( keys( %{$state} ) ) ) {
		next if $bad_name->($name);
		my $wanted = $state->{$name};
		next if !defined($wanted);
		next if !ref($wanted) && $STATE_ACTIONS{$wanted};
		push( @errors,
			'state of ' . $name . ' "' . $wanted . '" is not one of ' . join( ', ', sort( keys(%STATE_ACTIONS) ) ) );
	}
	my $any_var = $config->{any_var} // {};
	foreach my $name ( sort( keys( %{$any_var} ) ) ) {
		next if $bad_name->($name);
		my $value = $any_var->{$name};
		push( @errors, 'any_var of ' . $name . ' is not true or false' ) if !System::InvAndConf::Util::is_flag($value);
	}
	my $resources = $config->{resources} // {};
	foreach my $name ( sort( keys( %{$resources} ) ) ) {
		next if $bad_name->($name);
		push( @errors, _resource_errors( $resources->{$name}, \%SERVICE_RESOURCE_UNITS, $name ) );
	}
	my $jails = $config->{jails} // {};
	foreach my $jail ( sort( keys( %{$jails} ) ) ) {
		if ( !System::InvAndConf::Util::valid_jail_name($jail) ) {
			push( @errors, 'jail name "' . $jail . '" is not valid' );
			next;
		}
		my $entry = $jails->{$jail};
		if ( ref($entry) ne 'HASH' ) {
			push( @errors, 'jail ' . $jail . ' is not a hash' );
			next;
		}
		push( @errors, System::InvAndConf::Util::unknown_keys( $entry, 'jail ' . $jail, 'resources' ) );
		push( @errors, _resource_errors( $entry->{resources} // {}, \%JAIL_RESOURCES, 'jail ' . $jail ) );
	} ## end foreach my $jail ( sort( keys( %{$jails} ) ) )

	return @errors;
} ## end sub check_config

=head2 facts

Finds what L</plan> needs. Returns a hash ref of C<root>, 1 if running
as root, C<init>, C<systemd> if that is the service manager, C<other>
if another, or undef if the config names no services, and C<status>,
the services the config names, as from
L<System::InvAndConf::Services/status>.

- config :: See L</Config>.

- the options of L<System::InvAndConf::Services/backend> :: Such as
C<os> and C<init>.

    my $facts = System::InvAndConf::Services::Config->facts( config => { state => { nginx => 'enabled_started' } } );
    # { root => 1, init => 'systemd', status => { nginx => { enabled => 1, running => 0, ... } } }

=cut

sub facts {
	my ( $class, %opts ) = @_;

	my %backend = map { $_ => $opts{$_} } grep { exists( $opts{$_} ) } qw(os init);
	my $config  = ref( $opts{config} ) eq 'HASH' ? $opts{config} : {};
	my %names   = map { $_ => 1 }
		map { keys( %{ ref( $config->{$_} ) eq 'HASH' ? $config->{$_} : {} } ) } qw(vars state resources);
	my %facts = ( root => ( $EUID == 0 ? 1 : 0 ), init => undef, status => {} );
	return \%facts if !%names;

	# Only systemd has per unit limits, see _resources_plan.
	$facts{init}   = System::InvAndConf::Services->backend(%backend) =~ /systemd/i ? 'systemd' : 'other';
	$facts{status} = System::InvAndConf::Services->status( %backend, services => [ sort( keys(%names) ) ] );

	return \%facts;
} ## end sub facts

=head2 plan

Works out the plans of each service the config names, in order. Dies if
the config is not valid, the services can not be checked, or it is not
run as root unless a dry run, before anything is changed.

- config :: See L</Config>. Required.

- facts :: The hash ref from L</facts>, found if not given.

- dry_run :: Only say what would be done. Default :: 0

- protect :: Hash ref of more service names to C<refuse> or C<force>, as
for L<System::InvAndConf::Services/plan>, such as the service of
whatever runs this, which must not be stopped by it.

- rctl_conf :: The rctl.conf path, for tests. Default :: C<$RCTL_CONF>

- the options of L<System::InvAndConf::Services/backend> :: Such as
C<os> and C<init>.

Returns a plan as L<System::InvAndConf::Steps> says. The steps of each
service are in a group of its name, C<jail:NAME> for a jail, so a
failure stops only the rest of that service. A service that could not
be planned is skipped, failing the plan. Those skipped by
L<System::InvAndConf::Services/plan> are skipped as it skipped them,
failing the plan only where it said to, so not for already being so.
The plan also has...

- on_change :: As in the config, C<restart> if not given.

- services :: How each service was planned, for L</changes>, an array
ref, services then jails, each sorted by name, of hash refs of...

=over 4

- service :: The name, C<jail:NAME> for a jail.

- plans :: Array ref of plans from L<System::InvAndConf::Services/plan>,
in order, those for resource limits having the action C<resources> or
C<rctl>.

- error :: Why it could not be planned, or undef.

=back

    my $plan = System::InvAndConf::Services::Config->plan( config => { state => { nginx => 'enabled_started' } } );
    # { dry_run => 0, on_change => 'restart', skipped => [], not_run => [],
    #   steps => [ { name => 'enable', group => 'nginx', summary => 'enable nginx', ... },
    #              { name => 'start', group => 'nginx', summary => 'start nginx', ... } ],
    #   services => [ { service => 'nginx', error => undef, plans => [ $enable_plan, $start_plan ] } ] }

=cut

sub plan {
	my ( $class, %opts ) = @_;

	my ( $plan, $facts ) = System::InvAndConf::Steps::start_plan( $class, 'service', %opts );
	my $config    = normalize( $opts{config} );
	my $on_change = $config->{on_change};
	my %backend   = map { $_ => $opts{$_} } grep { exists( $opts{$_} ) } qw(os init);
	$plan->{on_change} = $on_change;
	$plan->{services}  = [];

	my %names = map { $_ => 1 }
		( keys( %{ $config->{vars} } ), keys( %{ $config->{state} } ), keys( %{ $config->{resources} } ) );
	my %common = (
		%backend,
		dry_run => $plan->{dry_run},
		force   => $config->{force},
		protect => { %{ $opts{protect} // {} } },
	);

	foreach my $name ( sort( keys(%names) ) ) {
		my %entry   = ( service => $name, plans => [], error => undef );
		my $planned = eval {
			$entry{plans} = _service_plans(
				name      => $name,
				vars      => $config->{vars}{$name} // {},
				state     => $config->{state}{$name},
				status    => $facts->{status}{$name} // {},
				common    => \%common,
				any_var   => $config->{any_var}{$name},
				on_change => $on_change,
			);
			if ( defined( $config->{resources}{$name} ) ) {
				push(
					@{ $entry{plans} },
					_resources_plan(
						name      => $name,
						resources => $config->{resources}{$name},
						dry_run   => $plan->{dry_run},
						init      => $facts->{init},
					)
				);
			} ## end if ( defined( $config->{resources}{$name} ...))
			1;
		};
		if ( !$planned ) {
			( $entry{error} = $EVAL_ERROR ) =~ s/\n+\z//;
		}
		push( @{ $plan->{services} }, \%entry );
	} ## end foreach my $name ( sort( keys(%names) ) )
	foreach my $jail ( sort( keys( %{ $config->{jails} } ) ) ) {
		my %entry   = ( service => 'jail:' . $jail, plans => [], error => undef );
		my $planned = eval {
			$entry{plans} = [
				_jail_plan(
					name      => $jail,
					resources => $config->{jails}{$jail}{resources},
					dry_run   => $plan->{dry_run},
					os        => $opts{os} // $OSNAME,
					rctl_conf => $opts{rctl_conf},
				)
			];
			1;
		};
		if ( !$planned ) {
			( $entry{error} = $EVAL_ERROR ) =~ s/\n+\z//;
		}
		push( @{ $plan->{services} }, \%entry );
	} ## end foreach my $jail ( sort( keys( %{ $config->{jails...}})))

	foreach my $entry ( @{ $plan->{services} } ) {
		my $service = $entry->{service};
		if ( defined( $entry->{error} ) ) {
			System::InvAndConf::Steps::skip( $plan, 'service', $service, $entry->{error}, 1 );
			next;
		}
		foreach my $service_plan ( @{ $entry->{plans} } ) {
			foreach my $skipped ( @{ $service_plan->{skipped} } ) {
				System::InvAndConf::Steps::skip( $plan, 'service', $skipped->{name}, $skipped->{why},
					$skipped->{fail} // 0 );
			}
			my @steps = ( @{ $service_plan->{steps} }, @{ $service_plan->{not_run} } );
			foreach my $step (@steps) {
				# a failure stops the rest of its service, so it is not started with vars that did not take
				$step->{group} = $service;
				$step->{summary} //= $step->{name} . ' ' . ( $step->{path} // $service );
			}
			System::InvAndConf::Steps::add_steps( $plan, @steps );
		} ## end foreach my $service_plan ( @{ $entry->{plans} })
	} ## end foreach my $entry ( @{ $plan->{services} } )

	return $plan;
} ## end sub plan

=head2 apply

Does the steps of a plan via L<System::InvAndConf::Steps/apply>, taking
the same options and returning the same. Each service's steps are a
group, so they stop at its first that fails, so it is not started with
vars that did not take, but the other services are still done.

- timeout :: Seconds all of it may take. Default :: 3600

    my $result = System::InvAndConf::Services::Config->apply( $plan, timeout => 600 );
    # { ok => 1, steps => [ { name => 'enable', group => 'nginx', state => 'done', exit => 0, ... } ] }

=cut

sub apply {
	my ( $class, $plan, %opts ) = @_;

	return System::InvAndConf::Steps::apply( $plan, timeout => 3600, %opts );
}

=head2 changes

Says how it went, a line per change, an error for each service that
could not be planned, and those skipped for a reason other than already
being so, such as not found. For a dry run, it says nothing was changed
and shows what would have been done. Reads the services and their vars
again to say if each change took. Returns the text, C<nothing changed>
if there is nothing to say.

- plan :: The plan from L</plan>.

Also takes the options of L<System::InvAndConf::Services/backend>.

    print System::InvAndConf::Services::Config->changes($plan);
    # set nginx_flags="-q" for nginx
    # enabled nginx
    # started nginx

=cut

sub changes {
	my ( $class, $plan, %opts ) = @_;

	my %backend;
	foreach my $key (qw(os init)) {
		$backend{$key} = $opts{$key} if exists( $opts{$key} );
	}

	my $text = '';
	$text .= "dry run, nothing was changed\n" if $plan->{dry_run};
	foreach my $service ( @{ $plan->{services} } ) {
		my $name = $service->{service};
		if ( defined( $service->{error} ) ) {
			$text .= $name . ': ' . $service->{error} . "\n";
			next;
		}
		my ( $after, $vars_after );
		if ( !$plan->{dry_run} && $name !~ /\Ajail:/ ) {
			$after      = eval { System::InvAndConf::Services->status( %backend, services => [$name] ) };
			$vars_after = eval { System::InvAndConf::Services->vars( %backend, service => $name, any_var => 1 ) };
		}
		foreach my $service_plan ( @{ $service->{plans} } ) {
			if ( $plan->{dry_run} ) {
				foreach my $step ( @{ $service_plan->{not_run} } ) {
					my $would = defined( $step->{command} ) ? 'would run: ' : 'would ';
					$text .= $would . System::InvAndConf::Steps::describe_step($step);
				}
			}
			if ( ( $service_plan->{action} // '' ) =~ /\A(?:resources|rctl)\z/ ) {
				$text .= _resource_changes($service_plan);
				next;
			}
			# Skips for already being so are left out, as most runs are all those.
			my @skipped = grep { $_->{why} !~ /\A(?:already |not set\z|not running\z|not masked\z)/ }
				@{ $service_plan->{skipped} };
			$text .= System::InvAndConf::Services->changes( { %{$service_plan}, skipped => \@skipped },
				$after, $vars_after );
		} ## end foreach my $service_plan ( @{ $service->{plans}...})
	} ## end foreach my $service ( @{ $plan->{services} } )

	return $text eq '' ? "nothing changed\n" : $text;
} ## end sub changes

=head1 FUNCTIONS

=head2 normalize

Gives a checked config, see L</check_config>, with every key, the
amounts of C<resources> and of each jail as numbers, see
L</parse_amount>, null kept as undef, C<any_var> and C<force> as 1 or 0,
and C<on_change> restart if not given.

    normalize( { resources => { nginx => { memory => '1k' } }, any_var => { mongod => JSON::true() } } );
    # { vars => {}, state => {}, resources => { nginx => { memory => 1024 } }, jails => {}, any_var => { mongod => 1 },
    #   force => 0, on_change => 'restart' }

=cut

sub normalize {
	my ($config) = @_;

	my %normal = (
		vars      => {},
		state     => {},
		resources => {},
		jails     => {},
		any_var   => {},
		force     => ( $config->{force} ? 1 : 0 ),
		on_change => $config->{on_change} // 'restart',
	);
	$normal{vars}  = { %{ $config->{vars}  // {} } };
	$normal{state} = { %{ $config->{state} // {} } };
	foreach my $name ( keys( %{ $config->{any_var} // {} } ) ) {
		$normal{any_var}{$name} = $config->{any_var}{$name} ? 1 : 0;
	}
	foreach my $name ( keys( %{ $config->{resources} // {} } ) ) {
		$normal{resources}{$name} = check_resources( $config->{resources}{$name}, \%SERVICE_RESOURCE_UNITS, $name );
	}
	foreach my $jail ( keys( %{ $config->{jails} // {} } ) ) {
		$normal{jails}{$jail} = { resources =>
				check_resources( $config->{jails}{$jail}{resources} // {}, \%JAIL_RESOURCES, 'jail ' . $jail ) };
	}

	return \%normal;
} ## end sub normalize

=head2 parse_amount

Turns a resource amount from the config into the number its resource
counts in. Bytes take a number or one with a C<k>, C<m>, C<g>, or C<t>
suffix, binary, such as C<2g>. A percent is a number with or without
C<%>, of one CPU, so C<150> is one and a half. A count is a plain
number. Dies saying why if it is not one.

    parse_amount( '2g', 'bytes' );      # 2147483648
    parse_amount( '50%', 'percent' );   # 50
    parse_amount( 512, 'count' );       # 512

=cut

sub parse_amount {
	my ( $value, $unit ) = @_;

	die("no amount\n") if !defined($value) || ref($value);
	my $text = "$value";
	$text =~ s/\A\s+|\s+\z//g;
	if ( $unit eq 'bytes' ) {
		if ( $text =~ /\A([0-9]+)\s*([kmgt])?b?\z/i ) {
			my %scale = ( k => 1024, m => 1024**2, g => 1024**3, t => 1024**4 );
			return $1 * ( defined($2) ? $scale{ lc($2) } : 1 );
		}
		die( '"' . $value . "\" is not a size, a number of bytes or one with k, m, g, or t\n" );
	}
	if ( $unit eq 'percent' ) {
		return $1 + 0 if $text =~ /\A([0-9]+)\s*%?\z/;
		die( '"' . $value . "\" is not a percent\n" );
	}
	return $text + 0 if $text =~ /\A[0-9]+\z/;
	die( '"' . $value . "\" is not a count\n" );
} ## end sub parse_amount

=head2 check_resources

Checks the C<resources> of a service or jail from the config, a hash ref
of resource names to amounts or null. Takes it, the hash ref of allowed
resources to their units, C<%SERVICE_RESOURCE_UNITS> or
C<%JAIL_RESOURCES>, and what it is for, for the errors. Returns a hash
ref of the resources to their amounts as numbers, null kept as undef.
Dies listing what is wrong.

    my $wanted = check_resources( { memory => '2g', cpu => undef }, \%SERVICE_RESOURCE_UNITS, 'nginx' );
    # { memory => 2147483648, cpu => undef }

=cut

sub check_resources {
	my ( $resources, $units, $what ) = @_;

	my @errors = _resource_errors( $resources, $units, $what );
	die( join( ', ', @errors ) . "\n" ) if defined( $errors[0] );

	my %wanted;
	foreach my $resource ( keys( %{$resources} ) ) {
		$wanted{$resource} = undef;
		next if !defined( $resources->{$resource} );
		$wanted{$resource} = parse_amount( $resources->{$resource}, $units->{$resource} );
	}

	return \%wanted;
} ## end sub check_resources

=head2 cpu_quota_percent

Turns a C<CPUQuotaPerSecUSec> value, such as C<500ms>, C<1.5s>,
C<2min>, or C<250000us>, into a percent of one CPU, 50 for C<500ms>.
Returns undef for C<infinity> or anything it can not read.

    cpu_quota_percent('500ms');    # 50

=cut

sub cpu_quota_percent {
	my ($value) = @_;

	return undef if !defined($value) || $value eq '' || $value eq 'infinity';
	my %to_usec = ( us => 1, ms => 1000, s => 1_000_000, min => 60_000_000, h => 3_600_000_000 );
	my $usec    = 0;
	my $rest    = $value;
	while ( $rest =~ s/\A\s*([0-9]+(?:\.[0-9]+)?)\s*(us|ms|s|min|h)\b// ) {
		$usec += $1 * $to_usec{$2};
	}
	return undef if $rest !~ /\A\s*\z/ || $usec == 0;

	return int( $usec / 10_000 + 0.5 );
} ## end sub cpu_quota_percent

=head2 parse_rctl

Parses the rules C<rctl> lists, one per line as
C<subject:id:resource:action=amount> or with C</per> on the end, into
limit items. Lines that are not rules are skipped.

    parse_rctl("jail:www:memoryuse:deny=2147483648\nuser:deploy:maxproc:deny=100/user\n");
    # [ { subject_kind => 'jail', subject => 'www', resource => 'memoryuse', action => 'deny', amount => 2147483648, per => undef, source => 'rctl' },
    #   { subject_kind => 'user', subject => 'deploy', resource => 'maxproc', action => 'deny', amount => 100, per => 'user', source => 'rctl' } ]

=cut

sub parse_rctl {
	my ($output) = @_;

	my @limits;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		$line =~ s/\A\s+|\s+\z//g;
		next if $line !~ /\A(process|user|loginclass|jail):([^:]+):([a-z]+):([a-z0-9]+)=([0-9]+)(?:\/([a-z]+))?\z/;
		push(
			@limits,
			{
				subject_kind => $1,
				subject      => $2,
				resource     => $3,
				action       => $4,
				amount       => $5 + 0,
				per          => $6,
				source       => 'rctl',
			}
		);
	} ## end foreach my $line ( split( /\n/, $output // '' ))

	return \@limits;
} ## end sub parse_rctl

# _resource_errors
#
# Checks the resources of a service or jail, for check_config and
# check_resources.
#
# Args...
#   - resources :: Hash ref of resource names to amounts or undef.
#   - units :: Hash ref of the allowed resources to their units.
#   - what :: What they are for, such as 'nginx' or 'jail www', for the
#     errors.
#
# Returns a list of what is wrong, empty if they are fine.
#
# Example...
#   _resource_errors( { disk => 1 }, \%SERVICE_RESOURCE_UNITS, 'nginx' );
#   # ( 'resource "disk" of nginx is not one of cpu, memory, tasks' )
sub _resource_errors {
	my ( $resources, $units, $what ) = @_;

	return ( 'resources of ' . $what . ' is not a hash' ) if ref($resources) ne 'HASH';
	my @errors;
	foreach my $resource ( sort( keys( %{$resources} ) ) ) {
		if ( !defined( $units->{$resource} ) ) {
			push( @errors,
					  'resource "'
					. $resource . '" of '
					. $what
					. ' is not one of '
					. join( ', ', sort( keys( %{$units} ) ) ) );
			next;
		}
		next if !defined( $resources->{$resource} );
		next if eval { parse_amount( $resources->{$resource}, $units->{$resource} ); 1 };
		( my $error = $EVAL_ERROR ) =~ s/\s+\z//;
		push( @errors, $resource . ' of ' . $what . ': ' . $error );
	} ## end foreach my $resource ( sort( keys( %{$resources...})))

	return @errors;
} ## end sub _resource_errors

# _service_plans
#
# Plans what one service needs: its vars set and unset, in one plan so
# a file is edited once, then the actions its state needs, then a
# restart or reload if its vars changed and it was running and stays so.
#
# Args...
#   - name :: The service.
#   - vars :: Hash ref of its vars from the config, undef to unset.
#   - state :: Its state from the config, or undef.
#   - status :: Its hash ref from System::InvAndConf::Services->status.
#   - common :: Hash ref of options every plan takes, the backend ones,
#     dry_run, force, and protect.
#   - any_var :: 1 to allow any rc.conf var.
#   - on_change :: restart, reload, or none.
#
# Returns an array ref of plans from System::InvAndConf::Services->plan,
# in order. Dies if one can not be made, such as for a protected service
# or a var not the service's own.
#
# Example...
#   _service_plans( name => 'nginx', vars => { nginx_flags => '-q' }, state => 'enabled_started',
#       status => { exists => 1, running => 0 }, common => \%common, any_var => 0, on_change => 'restart' );
#   # [ $set_plan, $enable_plan, $start_plan ]
sub _service_plans {
	my (%opts) = @_;

	my %common = ( %{ $opts{common} }, services => [ $opts{name} ] );
	my %set    = map { $_ => $opts{vars}{$_} } grep { defined( $opts{vars}{$_} ) } keys( %{ $opts{vars} } );
	my @unset  = sort( grep { !defined( $opts{vars}{$_} ) } keys( %{ $opts{vars} } ) );

	my @plans;
	my $changed = 0;
	# One plan, so a file is edited once.
	if ( %set || defined( $unset[0] ) ) {
		my $var_plan = System::InvAndConf::Services->plan(
			%common,
			action  => 'set',
			vars    => \%set,
			unset   => \@unset,
			any_var => $opts{any_var} ? 1 : 0
		);
		$changed = 1 if defined( $var_plan->{steps}[0] ) || defined( $var_plan->{not_run}[0] );
		push( @plans, $var_plan );
	} ## end if ( %set || defined( $unset[0] ) )

	my $state = $opts{state};
	if ( defined($state) ) {
		push( @plans, System::InvAndConf::Services->plan( %common, action => $_ ) ) foreach @{ $STATE_ACTIONS{$state} };
	}

	# A service not running is started with its new vars, if at all.
	my $stays_stopped = defined($state) && $STOPPED_STATES{$state};
	if ( $changed && $opts{on_change} ne 'none' && $opts{status}{running} && !$stays_stopped ) {
		push( @plans, System::InvAndConf::Services->plan( %common, action => $opts{on_change} ) );
	}

	return \@plans;
} ## end sub _service_plans

# _resources_plan
#
# Plans the systemd resource limits of a service, via systemctl
# set-property, which applies at once and persists.
#
# Args...
#   - name :: The service.
#   - resources :: Hash ref of memory, cpu, and tasks to their amounts
#     as numbers, bytes, a percent, and a count, or undef to lift.
#   - dry_run :: 1 to put the step in not_run.
#   - init :: 'systemd' or 'other'.
#
# Returns a plan hash ref like System::InvAndConf::Services->plan gives,
# with action "resources", one step setting every property that differs
# from what systemctl show says, or the service skipped as already so.
# Dies if the init system is not systemd or systemctl show fails.
#
# Example...
#   _resources_plan( name => 'nginx', resources => { memory => 2147483648, cpu => 50 }, dry_run => 0, init => 'systemd' );
#   # { action => 'resources', services => ['nginx'], steps => [ { name => 'resources', service => 'nginx',
#   #     command => [ 'systemctl', '--no-ask-password', 'set-property', '--', 'nginx', 'CPUQuota=50%', 'MemoryMax=2147483648' ] } ], ... }
sub _resources_plan {
	my (%opts) = @_;

	my $name = $opts{name};
	die("resources need systemd\n") if ( $opts{init} // '' ) ne 'systemd';
	my $output
		= System::InvAndConf::Util::run_command( 'systemctl', 'show', '-p', 'MemoryMax,CPUQuotaPerSecUSec,TasksMax',
			'--', $name );
	die( 'systemctl show failed for ' . $name . "\n" ) if !defined($output);
	my %current;
	foreach my $line ( split( /\n/, $output ) ) {
		$current{$1} = $2 if $line =~ /\A([A-Za-z]+)=(.*)\z/;
	}
	my %have = (
		memory => $current{MemoryMax},
		cpu    => cpu_quota_percent( $current{CPUQuotaPerSecUSec} ),
		tasks  => $current{TasksMax},
	);
	foreach my $resource (qw(memory tasks)) {
		$have{$resource} = undef if defined( $have{$resource} ) && $have{$resource} !~ /\A[0-9]+\z/;
	}

	my @settings;
	foreach my $resource ( sort( keys( %{ $opts{resources} } ) ) ) {
		my $wanted = $opts{resources}{$resource};
		next if ( $wanted // '' ) eq ( $have{$resource} // '' );
		my $value = 'infinity';
		if ( $resource eq 'cpu' ) {
			$value = defined($wanted) ? $wanted . '%' : '';
		} elsif ( defined($wanted) ) {
			$value = $wanted;
		}
		push( @settings, $SERVICE_RESOURCES{$resource} . '=' . $value );
	} ## end foreach my $resource ( sort( keys( %{ $opts{resources...}})))

	my %plan = (
		action   => 'resources',
		target   => {},
		dry_run  => $opts{dry_run} ? 1 : 0,
		services => [$name],
		skipped  => [],
		steps    => [],
		not_run  => [],
	);
	if ( !defined( $settings[0] ) ) {
		push( @{ $plan{skipped} }, { name => $name, why => 'already so' } );
		return \%plan;
	}
	my $step = {
		name    => 'resources',
		service => $name,
		env     => {},
		command => [ 'systemctl', '--no-ask-password', 'set-property', '--', $name, @settings ],
	};
	push( @{ $plan{ $plan{dry_run} ? 'not_run' : 'steps' } }, $step );

	return \%plan;
} ## end sub _resources_plan

# _jail_plan
#
# Plans the rctl rules of a jail, each resource a deny rule, applied
# with rctl -a and -r and kept in rctl.conf for the next boot. Its deny
# rules without a /per that the config does not name are removed, as
# nothing else is meant to manage those.
#
# Args...
#   - name :: The jail.
#   - resources :: Hash ref of rctl resources to their amounts as
#     numbers, or undef to lift.
#   - dry_run :: 1 to put the steps in not_run.
#   - os :: The OS, as $OSNAME.
#   - rctl_conf :: The rctl.conf path, for tests. Default $RCTL_CONF.
#
# Returns a plan hash ref like System::InvAndConf::Services->plan gives,
# with action "rctl", the service being "jail:NAME", rctl steps for the
# rules that differ, then a write or edit step for rctl.conf if it would
# change, or the jail skipped as already so. Dies if not on FreeBSD or
# rctl fails.
#
# Example...
#   _jail_plan( name => 'www', resources => { memoryuse => 2147483648 }, dry_run => 0, os => 'freebsd' );
#   # { action => 'rctl', services => ['jail:www'], steps => [ { name => 'rctl',
#   #     command => [ 'rctl', '-a', 'jail:www:memoryuse:deny=2147483648' ], ... }, { name => 'edit', path => '/etc/rctl.conf', ... } ], ... }
sub _jail_plan {
	my (%opts) = @_;

	my $name = $opts{name};
	die("jail resources need FreeBSD and rctl\n") if ( $opts{os} // '' ) ne 'freebsd';
	my $output = System::InvAndConf::Util::run_command( 'rctl', 'jail:' . $name . ':' );
	die( 'rctl failed for jail ' . $name . ", is kern.racct.enable set?\n" ) if !defined($output);
	my %have;
	foreach my $rule ( @{ parse_rctl($output) } ) {
		next if $rule->{subject} ne $name || $rule->{action} ne 'deny' || defined( $rule->{per} );
		$have{ $rule->{resource} } = $rule->{amount};
	}

	my @commands;
	my @rules;
	foreach my $resource ( sort( keys( %{ $opts{resources} } ) ) ) {
		my $wanted = $opts{resources}{$resource};
		if ( !defined($wanted) ) {
			push( @commands, [ 'rctl', '-r', 'jail:' . $name . ':' . $resource . ':deny' ] )
				if defined( $have{$resource} );
			next;
		}
		my $rule = 'jail:' . $name . ':' . $resource . ':deny=' . $wanted;
		push( @rules, $rule );
		next if defined( $have{$resource} ) && $have{$resource} == $wanted;
		push( @commands, [ 'rctl', '-a', $rule ] );
	} ## end foreach my $resource ( sort( keys( %{ $opts{resources...}})))
	foreach my $resource ( sort( keys(%have) ) ) {
		next if exists( $opts{resources}{$resource} );
		push( @commands, [ 'rctl', '-r', 'jail:' . $name . ':' . $resource . ':deny' ] );
	}

	my %plan = (
		action   => 'rctl',
		target   => {},
		dry_run  => $opts{dry_run} ? 1 : 0,
		services => [ 'jail:' . $name ],
		skipped  => [],
		steps    => [],
		not_run  => [],
	);
	my @steps = map { { name => 'rctl', service => 'jail:' . $name, env => {}, command => $_ } } @commands;

	# rctl.conf, the jail's deny rules without a /per replaced, as only those
	# are compared above, the rest, its other rules included, kept as they
	# are. Read untrimmed, as the edit step checks original against the file
	# as is.
	my $conf     = $opts{rctl_conf} // $RCTL_CONF;
	my $original = -e $conf ? File::Slurp::read_file( $conf, err_mode => 'quiet' ) : undef;
	my @kept     = grep { $_ !~ /\A\s*jail:\Q$name\E:[a-z]+:deny=[^\/\s]+\s*\z/ } split( /\n/, $original // '' );
	my $content  = join( '', map { $_ . "\n" } @kept, @rules );
	if ( ( $original // '' ) ne $content ) {
		push( @steps,
			map { +{ %{$_}, service => 'jail:' . $name } }
				System::InvAndConf::Steps::file_step( path => $conf, current => $original, content => $content ) );
	}
	if ( !defined( $steps[0] ) ) {
		push( @{ $plan{skipped} }, { name => 'jail:' . $name, why => 'already so' } );
		return \%plan;
	}
	push( @{ $plan{ $plan{dry_run} ? 'not_run' : 'steps' } }, @steps );

	return \%plan;
} ## end sub _jail_plan

# _resource_changes
#
# Says what a resources or rctl plan did, for changes, as
# System::InvAndConf::Services->changes does for the actions it knows.
#
# Args...
#   - plan :: A plan from _resources_plan or _jail_plan.
#
# Returns the text, a line per step and skip, or an empty string for a
# dry run, whose steps changes lists itself.
#
# Example...
#   _resource_changes($plan);    # "limited nginx: CPUQuota=50% MemoryMax=2147483648\n"
sub _resource_changes {
	my ($plan) = @_;

	my $text = '';
	if ( !$plan->{dry_run} ) {
		foreach my $step ( @{ $plan->{steps} } ) {
			if ( $step->{name} eq 'resources' ) {
				my @settings = @{ $step->{command} }[ 5 .. $#{ $step->{command} } ];
				$text .= 'limited ' . $step->{service} . ': ' . join( ' ', @settings ) . "\n";
			} elsif ( $step->{name} eq 'rctl' ) {
				$text .= join( ' ', @{ $step->{command} } ) . "\n";
			} else {
				$text .= $step->{name} . ' ' . $step->{path} . "\n";
			}
		} ## end foreach my $step ( @{ $plan->{steps} } )
	} ## end if ( !$plan->{dry_run} )
	foreach my $skipped ( @{ $plan->{skipped} } ) {
		$text .= 'skipped ' . $skipped->{name} . ', ' . $skipped->{why} . "\n";
	}

	return $text;
} ## end sub _resource_changes

1;
