package System::InvAndConf::BMC::Config;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                           qw(-no_match_vars);
use System::InvAndConf::Steps         qw();
use System::InvAndConf::Util          qw();
use System::InvAndConf::BMC::Detect   qw();
use System::InvAndConf::BMC::IPMItool qw();

=head1 NAME

System::InvAndConf::BMC::Config - setting up BMC users, cipher suites, and LAN settings via IPMI

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Privilege names to their IPMI levels.
our %PRIVILEGES = (
	callback      => 1,
	user          => 2,
	operator      => 3,
	administrator => 4,
	no_access     => 15,
);

# What a user may be wanted as.
our %USER_STATES = ( enabled => 1, disabled => 1 );

# The fields of a LAN channel that can be set.
our @LAN_FIELDS = qw(ip_source ip netmask gateway vlan_id);

=head1 SYNOPSIS

    use System::InvAndConf::BMC::Config;

    my @errors = System::InvAndConf::BMC::Config->check_config($config);
    my $plan   = System::InvAndConf::BMC::Config->plan(
        config => {
            users => {
                ADMIN => { state => 'disabled' },
                ops   => { privilege => 'administrator', password => '...', channels => [1] },
            },
            anonymous               => 'disabled',
            cipher_suite_privileges => { 1 => 'XaaaXXaaaXXaaXX' },
        },
    );
    my $result = System::InvAndConf::BMC::Config->apply($plan);

=head1 DESCRIPTION

Sets the host's BMC up as a config says, in band via its IPMI device and
ipmitool, so no BMC login is needed, only root. It is done in two
steps:

- L</plan> :: Works out the steps from what is there now. Nothing is
changed.

- L</apply> :: Does them.

Commands are run without a shell, with C<LC_ALL=C> and a PATH including
the sbin dirs. Passwords are never put on a command line, where any
user could see them, but in a mode 0600 temp file run via C<ipmitool
exec>, and removed after, via the C<arg_file> of
L<System::InvAndConf::Steps/run_step>.

=head2 Config

A hash ref of...

- users :: User names to hash refs of...

=over 4

- state :: C<enabled>, the default, or C<disabled>.

- privilege :: Its privilege on each of its channels, C<callback>,
C<user>, C<operator>, C<administrator>, or C<no_access>. Left alone if
not given.

- password :: Set if it differs, checked via C<ipmitool user test>. Up
to 20 characters, without whitespace, quotes, C<#>, or control
characters. Needed for a user that does not exist yet.

- channels :: Array ref of the LAN channels its privilege is set on.
Default :: every LAN channel

=back

- anonymous :: C<disabled> to disable user 1, the anonymous user, and
take its access away on every LAN channel.

- cipher_suite_privileges :: LAN channels to their C<Cipher Suite Priv
Max> string, 15 of C<X>, C<c>, C<u>, C<o>, C<a>, or C<O>, one per
cipher suite listed. Turning cipher 0 off, which needs no password, is
the reason to set it.

- lan :: LAN channels to hash refs of the settings below. Needs
C<allow_bmc_network>.

=over 4

- ip_source :: C<static> or C<dhcp>.

- ip, netmask, gateway :: For static.

- vlan_id :: 1 to 4094, or null for none.

=back

- allow_bmc_network :: Change LAN settings.

- force :: Leave no enabled administrator, if the config says so.

Users are found by name. A user not there yet goes in the lowest empty
user ID slot whose name is not fixed. Users left out are left alone, as are parts
of the config left out.

=head2 Refused

These are skipped and fail the plan...

- LAN changes without C<allow_bmc_network>, as a wrong one cuts off
remote access to the BMC. In band access is not lost, so a mistake can
be put right from the host.

- Leaving no enabled user with C<administrator> on a LAN channel,
without C<force>.

- A user not there yet without a password, or without an empty slot for
it.

- A channel in the config that is not a LAN channel.

=head2 Order

Names of new users, passwords, enabling, privileges, disabling, the
anonymous user, cipher suites, then LAN settings, so a user is ready
before others are taken away, and the network last.

=head1 METHODS

=head2 check_config

Checks a config, see L</Config>. Returns a list of what is wrong, empty
if it is fine.

    my @errors = System::InvAndConf::BMC::Config->check_config( { anonymous => 'enabled' } );
    # ( 'anonymous "enabled" is not disabled' )

=cut

sub check_config {
	my ( $class, $config ) = @_;

	return ('it is not a hash') if ref($config) ne 'HASH';

	my @errors;
	push(
		@errors,
		System::InvAndConf::Util::unknown_keys(
			$config, undef, qw(users anonymous cipher_suite_privileges lan force allow_bmc_network)
		)
	);
	push( @errors, System::InvAndConf::Util::flag_errors( $config, qw(force allow_bmc_network) ) );

	my $users = $config->{users} // {};
	if ( ref($users) ne 'HASH' ) {
		push( @errors, 'users is not a hash of names to users' );
		$users = {};
	}
	foreach my $name ( sort( keys( %{$users} ) ) ) {
		push( @errors, check_user( $name, $users->{$name} ) );
	}

	if ( defined( $config->{anonymous} ) && ( ref( $config->{anonymous} ) || $config->{anonymous} ne 'disabled' ) ) {
		push( @errors, 'anonymous "' . $config->{anonymous} . '" is not disabled' );
	}

	my $ciphers = $config->{cipher_suite_privileges} // {};
	if ( ref($ciphers) ne 'HASH' ) {
		push( @errors, 'cipher_suite_privileges is not a hash of channels to strings' );
		$ciphers = {};
	}
	foreach my $channel ( sort( keys( %{$ciphers} ) ) ) {
		if ( !valid_channel($channel) ) {
			push( @errors, 'cipher_suite_privileges channel "' . $channel . '" is not 1 to 15' );
		} elsif ( !defined( $ciphers->{$channel} )
			|| ref( $ciphers->{$channel} )
			|| $ciphers->{$channel} !~ /\A[XcuoaO]{15}\z/ )
		{
			push( @errors, 'cipher_suite_privileges of channel ' . $channel . ' is not 15 of X, c, u, o, a, or O' );
		}
	} ## end foreach my $channel ( sort( keys( %{$ciphers} )...))

	my $lan = $config->{lan} // {};
	if ( ref($lan) ne 'HASH' ) {
		push( @errors, 'lan is not a hash of channels to settings' );
		$lan = {};
	}
	foreach my $channel ( sort( keys( %{$lan} ) ) ) {
		if ( !valid_channel($channel) ) {
			push( @errors, 'lan channel "' . $channel . '" is not 1 to 15' );
			next;
		}
		push( @errors, check_lan( $channel, $lan->{$channel} ) );
	}

	return @errors;
} ## end sub check_config

=head2 facts

Finds what L</plan> needs. Returns a hash ref of C<root>, true if
running as root, C<channels>, LAN channel numbers to hash refs of
C<lan>, as from L<System::InvAndConf::BMC::IPMItool/parse_lan>, and C<slots>, as
from L</parse_slots>, and C<password_ok>, user names to 1 or 0, if the
password in the config is theirs, for those there with one.

Takes C<config>, C<channels>, an array ref of channels to look for LAN
channels in, default 1 to 11, and C<timeout>, the seconds each password
test may take, default 60.

Dies if there is no IPMI device or ipmitool is not installed.

    my $facts = System::InvAndConf::BMC::Config->facts( config => $config );

=cut

sub facts {
	my ( $class, %opts ) = @_;

	if ( !defined( System::InvAndConf::BMC::Detect::device() ) ) {
		die("no IPMI device, so the BMC can not be reached\n");
	}
	if ( !defined( System::InvAndConf::Util::find_in_path('ipmitool') ) ) {
		die("ipmitool is not installed\n");
	}

	my %channels;
	foreach my $channel ( @{ $opts{channels} // [ 1 .. 11 ] } ) {
		next if !System::InvAndConf::BMC::IPMItool::lan_channel($channel);
		my ( $access, $exit )
			= System::InvAndConf::Util::run_command_status( 'ipmitool', 'channel', 'getaccess', $channel );
		if ( !defined($access) || $exit != 0 ) {
			die( 'ipmitool channel getaccess ' . $channel . " failed\n" );
		}
		$channels{$channel}
			= { lan => System::InvAndConf::BMC::IPMItool::lan($channel), slots => parse_slots($access) };
	} ## end foreach my $channel ( @{ $opts{channels} // [ 1...]})

	my %password_ok;
	my $users = ( $opts{config} // {} )->{users} // {};
	my $slots = _slot_names( \%channels );
	foreach my $name ( sort( keys( %{$users} ) ) ) {
		my $password = $users->{$name}{password};
		next if !defined($password) || !defined( $slots->{$name} );
		# Via a file, so the password is never on a command line. A short one
		# set as 20 bytes elsewhere only tests as 20, so that is tried too.
		$password_ok{$name} = 0;
		foreach my $size ( _password_size($password) == 16 ? ( 16, 20 ) : (20) ) {
			my ($exit) = System::InvAndConf::Steps::run_step(
				{
					command  => [ 'ipmitool', 'exec' ],
					arg_file => join( ' ',
						'user', 'test', $slots->{$name}, $size, System::InvAndConf::Steps::secret($password) )
						. "\n",
					env => System::InvAndConf::Steps::command_env(),
				},
				$opts{timeout} // 60
			);
			if ( $exit == 0 ) {
				$password_ok{$name} = 1;
				last;
			}
		} ## end foreach my $size ( _password_size($password) ==...)
	} ## end foreach my $name ( sort( keys( %{$users} ) ) )

	return { root => ( $EUID == 0 ? 1 : 0 ), channels => \%channels, password_ok => \%password_ok };
} ## end sub facts

=head2 plan

Works out how to set the BMC up as a config says. Nothing is changed.
Dies saying why if it can not be done at all, such as a config that is
not valid.

- config :: See L</Config>. Required.

- dry_run :: Only say what would be done. The steps are put in
C<not_run>. Dry runs do not need root, but without it ipmitool can not
usually reach the BMC, so no LAN channels are found, and users, cipher
suites, and LAN settings are skipped for reasons that only follow from
that, such as no empty user slot. A dry run as root gives the real
answer.

- facts :: The hash ref from L</facts>, found if not given.

- the options of L</facts> :: Used to find the facts when C<facts> is
not given.

Returns a hash ref of...

- dry_run :: As given.

- skipped :: See L<System::InvAndConf::Steps/DESCRIPTION>.
C<kind> is C<user>, C<cipher_suites>, or C<lan>.

- steps :: See L<System::InvAndConf::Steps/DESCRIPTION>.
All are commands. One setting a password runs
C<ipmitool exec> and has C<arg_file>, its lines, which are never shown,
see L<System::InvAndConf::Steps/run_step>.

- not_run :: For a dry run, the steps.

    my $plan = System::InvAndConf::BMC::Config->plan( config => { anonymous => 'disabled' } );

=cut

sub plan {
	my ( $class, %opts ) = @_;

	my ( $plan, $facts ) = System::InvAndConf::Steps::start_plan( $class, 'BMC', %opts );
	my $config = $opts{config};
	my %state  = ( plan => $plan, facts => $facts, opts => \%opts, config => $config, steps => {} );
	_plan_users( \%state, $config->{users} ) if defined( $config->{users} );
	_plan_anonymous( \%state )               if ( $config->{anonymous} // '' ) eq 'disabled';
	_plan_cipher_suites( \%state, $config->{cipher_suite_privileges} )
		if defined( $config->{cipher_suite_privileges} );
	_plan_lan( \%state, $config->{lan} ) if defined( $config->{lan} );

	foreach my $group (qw(names passwords enable privileges disable anonymous cipher_suites lan)) {
		System::InvAndConf::Steps::add_steps( $plan, @{ $state{steps}{$group} // [] } );
	}

	return $plan;
} ## end sub plan

=head2 apply

Does the steps of a plan via L<System::InvAndConf::Steps/apply>, taking
the same options and returning the same. Each user's steps are a
group, so a failure stops only the rest of that user's, and disabling a
user or taking its administrator away needs every other user's, so the
one it is replaced by is set up first. The other steps are each their
own.

    my $result = System::InvAndConf::BMC::Config->apply( $plan, timeout => 300 );

=cut

sub apply {
	my ( $class, $plan, %opts ) = @_;

	return System::InvAndConf::Steps::apply( $plan, %opts );
}

=head1 FUNCTIONS

=head2 check_user

Checks one user of a config. Returns a list of what is wrong.

    my @errors = check_user( 'ops', { privilege => 'root' } );

=cut

sub check_user {
	my ( $name, $user ) = @_;

	return ( 'user name "' . $name . '" is not 1 to 16 letters, digits, ., _, -, or @' ) if !valid_user_name($name);
	return ( 'user ' . $name . ' is not a hash' )                                        if ref($user) ne 'HASH';

	my @errors;
	push( @errors,
		System::InvAndConf::Util::unknown_keys( $user, 'user ' . $name, qw(state privilege password channels) ) );
	if ( defined( $user->{state} ) && ( ref( $user->{state} ) || !$USER_STATES{ $user->{state} } ) ) {
		push( @errors, 'state of user ' . $name . ' is not enabled or disabled' );
	}
	if ( defined( $user->{privilege} )
		&& ( ref( $user->{privilege} ) || !defined( $PRIVILEGES{ $user->{privilege} } ) ) )
	{
		push( @errors, 'privilege of user ' . $name . ' is not ' . join( ', ', sort( keys(%PRIVILEGES) ) ) );
	}
	if ( defined( $user->{password} ) && !valid_password( $user->{password} ) ) {
		push( @errors,
				  'password of user '
				. $name
				. ' is not 1 to 20 characters without whitespace, quotes, #, or control characters' );
	}
	if ( defined( $user->{channels} ) ) {
		if ( ref( $user->{channels} ) ne 'ARRAY' || grep { !valid_channel($_) } @{ $user->{channels} } ) {
			push( @errors, 'channels of user ' . $name . ' is not an array of channels, 1 to 15' );
		}
	}

	return @errors;
} ## end sub check_user

=head2 check_lan

Checks the settings of one LAN channel of a config. Returns a list of
what is wrong.

    my @errors = check_lan( 1, { ip_source => 'static' } );
    # ( 'lan channel 1 is static, so needs ip and netmask' )

=cut

sub check_lan {
	my ( $channel, $settings ) = @_;

	return ( 'lan channel ' . $channel . ' is not a hash' ) if ref($settings) ne 'HASH';

	my @errors;
	push( @errors, System::InvAndConf::Util::unknown_keys( $settings, 'lan channel ' . $channel, @LAN_FIELDS ) );
	my $source = $settings->{ip_source};
	if ( defined($source) && ( ref($source) || $source !~ /\A(?:static|dhcp)\z/ ) ) {
		push( @errors, 'ip_source of lan channel ' . $channel . ' is not static or dhcp' );
	}
	foreach my $field (qw(ip netmask gateway)) {
		next if !defined( $settings->{$field} );
		if ( !valid_ipv4( $settings->{$field} ) ) {
			push( @errors, $field . ' of lan channel ' . $channel . ' is not an IPv4 address' );
		} elsif ( ( $source // '' ) ne 'static' ) {
			push( @errors, $field . ' of lan channel ' . $channel . ' needs ip_source static' );
		}
	}
	if ( ( $source // '' ) eq 'static' && ( !defined( $settings->{ip} ) || !defined( $settings->{netmask} ) ) ) {
		push( @errors, 'lan channel ' . $channel . ' is static, so needs ip and netmask' );
	}
	if ( exists( $settings->{vlan_id} ) && defined( $settings->{vlan_id} ) ) {
		my $vlan_id = $settings->{vlan_id};
		if ( ref($vlan_id) || $vlan_id !~ /\A[0-9]+\z/ || $vlan_id < 1 || $vlan_id > 4094 ) {
			push( @errors, 'vlan_id of lan channel ' . $channel . ' is not 1 to 4094 or null' );
		}
	}

	return @errors;
} ## end sub check_lan

=head2 valid_user_name

Returns 1 if a BMC user name is 1 to 16 letters, digits, C<.>, C<_>,
C<->, or C<@>, else 0.

    valid_user_name('ops');    # 1

=cut

sub valid_user_name {
	my ($name) = @_;

	return ( defined($name) && !ref($name) && $name =~ /\A[A-Za-z0-9._\-@]{1,16}\z/ ) ? 1 : 0;
}

=head2 valid_password

Returns 1 if a password is 1 to 20 printable characters without
whitespace, quotes, or C<#>, as C<ipmitool exec> splits its lines on
the first two and may take the last as starting a comment, else 0.

    valid_password('s3cret!');    # 1

=cut

sub valid_password {
	my ($password) = @_;

	return ( defined($password) && !ref($password) && $password =~ /\A[!\$-&(-~]{1,20}\z/ ) ? 1 : 0;
}

=head2 valid_channel

Returns 1 if a channel is a number from 1 to 15, else 0.

    valid_channel(1);    # 1

=cut

sub valid_channel {
	my ($channel) = @_;

	return ( defined($channel) && !ref($channel) && $channel =~ /\A[0-9]{1,2}\z/ && $channel >= 1 && $channel <= 15 )
		? 1
		: 0;
}

=head2 valid_ipv4

Returns 1 if a string is a dotted quad IPv4 address, else 0.

    valid_ipv4('192.0.2.10');    # 1

=cut

sub valid_ipv4 {
	my ($address) = @_;

	return 0
		if !defined($address)
		|| ref($address)
		|| $address !~ /\A([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\z/;
	foreach my $octet ( $1, $2, $3, $4 ) {
		return 0 if $octet > 255;
	}

	return 1;
} ## end sub valid_ipv4

=head2 parse_slots

Parses C<ipmitool channel getaccess> into a hash ref of C<max>, the
number of user IDs, and C<slots>, user IDs to hash refs of C<name>, or
undef if empty, C<fixed>, 1 if its name can not be changed, C<enabled>,
1, 0, or undef if not said, C<privilege>, such as C<administrator> or C<no_access>, and
C<ipmi_messaging>, 1 or 0. Every slot is listed, empty ones too.

    my $slots = parse_slots($text);
    # { max => 10, slots => { 2 => { name => 'ADMIN', fixed => 1, enabled => 1, privilege => 'administrator', ... } } }

=cut

sub parse_slots {
	my ($text) = @_;

	my %parsed = ( max => undef, slots => {} );
	foreach my $block ( split( /\n\s*\n/, $text // '' ) ) {
		my $fields = System::InvAndConf::BMC::IPMItool::parse_fields($block);
		if ( ( $fields->{'Maximum User IDs'} // '' ) =~ /\A([0-9]+)/ ) {
			$parsed{max} = $1 + 0;
		}
		next if ( $fields->{'User ID'} // '' ) !~ /\A([0-9]+)/;
		my $user_id = $1 + 0;
		my $name    = $fields->{'User Name'} // '';
		my $enabled;
		$enabled = 1 if ( $fields->{'Enable Status'} // '' ) eq 'enabled';
		$enabled = 0 if ( $fields->{'Enable Status'} // '' ) eq 'disabled';
		my $privilege = lc( $fields->{'Privilege Level'} // '' );
		$privilege =~ s/\s+/_/g;
		$parsed{slots}{$user_id} = {
			name           => ( $name eq ''                                   ? undef : $name ),
			fixed          => ( ( $fields->{'Fixed Name'} // '' ) =~ /\AYes/i ? 1     : 0 ),
			enabled        => $enabled,
			privilege      => ( $privilege eq ''                                   ? undef : $privilege ),
			ipmi_messaging => ( ( $fields->{'IPMI Messaging'} // '' ) eq 'enabled' ? 1     : 0 ),
		};
	} ## end foreach my $block ( split( /\n\s*\n/, $text // ...))

	return \%parsed;
} ## end sub parse_slots

# _plan_users
#
# Plans the users of a config, for plan.
#
# Args...
#   - state :: The planning state hash ref, as plan makes it, of plan,
#     facts, opts, config, and steps, a hash ref of step groups to array refs of
#     steps.
#   - users :: The config's users hash ref.
#
# Returns nothing. Adds to the steps and the plan's skipped.
#
# Example...
#   _plan_users( \%state, { ops => { privilege => 'administrator', password => '...' } } );
sub _plan_users {
	my ( $state, $users ) = @_;

	my $channels = $state->{facts}{channels};
	my @lan      = sort { $a <=> $b } keys( %{$channels} );
	my $names    = _slot_names($channels);
	my $first    = defined( $lan[0] ) ? $channels->{ $lan[0] }{slots} : { max => 0, slots => {} };

	# Slots free for new users, lowest first, not the anonymous user's
	# and not those with a fixed name.
	my @free;
	foreach my $user_id ( 2 .. ( $first->{max} // 0 ) ) {
		my $slot = $first->{slots}{$user_id};
		next if defined($slot) && ( defined( $slot->{name} ) || $slot->{fixed} );
		push( @free, $user_id );
	}

	# What the users will be after, for the last administrator check,
	# user IDs to enabled, and to the privilege on each channel.
	my %enabled_after;
	my %privilege_after;
	foreach my $channel (@lan) {
		foreach my $user_id ( keys( %{ $channels->{$channel}{slots}{slots} } ) ) {
			my $slot = $channels->{$channel}{slots}{slots}{$user_id};
			$enabled_after{$user_id} //= $slot->{enabled};
			$privilege_after{$user_id}{$channel} = $slot->{privilege};
		}
	}
	my @reducing;

	foreach my $name ( sort( keys( %{$users} ) ) ) {
		my $user     = $users->{$name};
		my $wanted   = $user->{state} // 'enabled';
		my $user_id  = $names->{$name};
		my $is_new   = defined($user_id) ? 0 : 1;
		my @channels = @{ $user->{channels} // \@lan };
		my @not_lan  = grep { !defined( $channels->{$_} ) } @channels;
		if ( defined( $not_lan[0] ) ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'user', $name,
				'channel ' . join( ', ', @not_lan ) . ' is not a LAN channel', 1 );
			next;
		}
		if ( !defined($user_id) ) {
			if ( $wanted eq 'disabled' ) {
				next;
			}
			if ( !defined( $user->{password} ) ) {
				System::InvAndConf::Steps::skip( $state->{plan}, 'user', $name, 'not there yet, so needs a password',
					1 );
				next;
			}
			$user_id = shift(@free);
			if ( !defined($user_id) ) {
				System::InvAndConf::Steps::skip( $state->{plan}, 'user', $name, 'no empty user slot for it', 1 );
				next;
			}
			push(
				@{ $state->{steps}{names} },
				{
					name    => 'name',
					kind    => 'user',
					item    => $name,
					summary => 'name user ' . $user_id . ' ' . $name,
					command => [ 'ipmitool', 'user', 'set', 'name', $user_id, $name ]
				}
			);
		} ## end if ( !defined($user_id) )

		if ( defined( $user->{password} ) && !$state->{facts}{password_ok}{$name} ) {
			push(
				@{ $state->{steps}{passwords} },
				{
					name    => 'password',
					kind    => 'user',
					item    => $name,
					summary => 'set the password of user ' . $name,
					command => [ 'ipmitool', 'exec' ],
					# the password itself kept out of the plan
					arg_file => join( ' ',
						'user', 'set', 'password', $user_id,
						System::InvAndConf::Steps::secret( $user->{password} ),
						_password_size( $user->{password} ) )
						. "\n",
				}
			);
		} ## end if ( defined( $user->{password} ) && !$state...)

		my $enabled_now = $enabled_after{$user_id};
		# ipmitool before 1.8.19 does not say, so a user there is taken as
		# enabled, as the last administrator check does, else it is
		# enabled again every run
		$enabled_now //= 1 if !$is_new;
		if ( $wanted eq 'enabled' && !( $enabled_now // 0 ) ) {
			push(
				@{ $state->{steps}{enable} },
				{
					name    => 'enable',
					kind    => 'user',
					item    => $name,
					summary => 'enable user ' . $name,
					command => [ 'ipmitool', 'user', 'enable', $user_id ]
				}
			);
		} elsif ( $wanted eq 'disabled' && ( !defined($enabled_now) || $enabled_now ) ) {
			push( @reducing, $user_id );
			push(
				@{ $state->{steps}{disable} },
				{
					name    => 'disable',
					kind    => 'user',
					item    => $name,
					summary => 'disable user ' . $name,
					reduces => 1,
					command => [ 'ipmitool', 'user', 'disable', $user_id ]
				}
			);
		} ## end elsif ( $wanted eq 'disabled' && ( !defined($enabled_now...)))
		$enabled_after{$user_id} = $wanted eq 'enabled' ? 1 : 0;

		next if !defined( $user->{privilege} );
		my $level = $PRIVILEGES{ $user->{privilege} };
		foreach my $channel (@channels) {
			my $now = $channels->{$channel}{slots}{slots}{$user_id};
			# no_access has IPMI messaging off, as set below
			my $messaging = $user->{privilege} eq 'no_access' ? 0 : 1;
			next
				if defined($now)
				&& ( $now->{privilege}      // '' ) eq $user->{privilege}
				&& ( $now->{ipmi_messaging} // 0 ) == $messaging;
			my $reduces = 0;
			if ( ( $now->{privilege} // '' ) eq 'administrator' && $user->{privilege} ne 'administrator' ) {
				push( @reducing, $user_id );
				$reduces = 1;
			}
			my $on = $user->{privilege} eq 'no_access' ? 'off' : 'on';
			push(
				@{ $state->{steps}{privileges} },
				{
					name    => 'privilege',
					kind    => 'user',
					item    => $name,
					summary => 'give user ' . $name . ' ' . $user->{privilege} . ' on channel ' . $channel,
					reduces => $reduces,
					command => [
						'ipmitool', 'channel',       'setaccess',   $channel,
						$user_id,   'callin=' . $on, 'ipmi=' . $on, 'link=' . $on,
						'privilege=' . $level
					]
				}
			);
			$privilege_after{$user_id}{$channel} = $user->{privilege};
		} ## end foreach my $channel (@channels)
	} ## end foreach my $name ( sort( keys( %{$users} ) ) )

	# Taking the last administrator away needs force.
	my $admins_before = grep { _is_admin( $channels, \%enabled_after, \%privilege_after, $_, 1 ) } keys(%enabled_after);
	my $admins_after  = grep { _is_admin( $channels, \%enabled_after, \%privilege_after, $_, 0 ) } keys(%enabled_after);
	if ( $admins_before && !$admins_after && defined( $reducing[0] ) && !$state->{config}{force} ) {
		my %reducing = map { $_ => 1 } @reducing;
		foreach my $group (qw(disable privileges)) {
			my @kept;
			foreach my $step ( @{ $state->{steps}{$group} // [] } ) {
				my $step_user_id = $names->{ $step->{item} };
				if ( defined($step_user_id) && $reducing{$step_user_id} ) {
					System::InvAndConf::Steps::skip( $state->{plan}, 'user', $step->{item},
						'would leave no enabled administrator on a LAN channel, so needs force', 1 );
					next;
				}
				push( @kept, $step );
			}
			$state->{steps}{$group} = \@kept;
		} ## end foreach my $group (qw(disable privileges))
	} ## end if ( $admins_before && !$admins_after && defined...)

	# What takes administrator away goes after the other privileges, so the
	# one replacing it has had its own given, and failed or not, first.
	$state->{steps}{privileges} = [
		( grep { !$_->{reduces} } @{ $state->{steps}{privileges} // [] } ),
		( grep { $_->{reduces} } @{ $state->{steps}{privileges}  // [] } )
	];

	# Each user's steps are its own, so a failure stops only the rest of
	# its own, and what takes a user or its rights away needs every other
	# user's, so ADMIN is not disabled if the one taking its place failed.
	my @user_steps = map { @{ $state->{steps}{$_} // [] } } qw(names passwords enable privileges disable);
	$_->{group} = 'user ' . $_->{item} foreach @user_steps;
	foreach my $step ( grep { delete( $_->{reduces} ) } @user_steps ) {
		my %others = map { $_->{group} => 1 } grep { $_->{item} ne $step->{item} } @user_steps;
		$step->{needs} = [ sort( keys(%others) ) ] if %others;
	}

	return;
} ## end sub _plan_users

# _is_admin
#
# Says if a user is an enabled administrator on a LAN channel, before or
# after the plan, for the last administrator check in _plan_users. The
# anonymous user, ID 1, never counts.
#
# Args...
#   - channels :: The facts' channels hash ref.
#   - enabled_after :: User IDs to enabled after the plan.
#   - privilege_after :: User IDs to channels to privileges after.
#   - user_id :: The user ID.
#   - before :: 1 to check what is there now, 0 for after the plan.
#
# Returns 1 or 0.
#
# Example...
#   _is_admin( $channels, \%enabled_after, \%privilege_after, 2, 1 );    # 1
sub _is_admin {
	my ( $channels, $enabled_after, $privilege_after, $user_id, $before ) = @_;

	return 0 if $user_id == 1;
	foreach my $channel ( keys( %{$channels} ) ) {
		my $slot = $channels->{$channel}{slots}{slots}{$user_id};
		my ( $enabled, $privilege );
		if ($before) {
			next if !defined($slot);
			( $enabled, $privilege ) = ( $slot->{enabled}, $slot->{privilege} );
		} else {
			( $enabled, $privilege ) = ( $enabled_after->{$user_id}, $privilege_after->{$user_id}{$channel} );
		}
		# An unknown enable status counts as enabled, as old ipmitool does not say.
		return 1 if ( $enabled // 1 ) && ( $privilege // '' ) eq 'administrator';
	} ## end foreach my $channel ( keys( %{$channels} ) )

	return 0;
} ## end sub _is_admin

# _plan_anonymous
#
# Plans disabling user 1, the anonymous user, and taking its access away
# on every LAN channel, for plan.
#
# Args...
#   - state :: The planning state hash ref.
#
# Returns nothing. Adds to the steps.
#
# Example...
#   _plan_anonymous( \%state );
sub _plan_anonymous {
	my ($state) = @_;

	my $channels = $state->{facts}{channels};
	my $disable  = 0;
	foreach my $channel ( sort { $a <=> $b } keys( %{$channels} ) ) {
		my $slot = $channels->{$channel}{slots}{slots}{1};
		next         if !defined($slot);
		$disable = 1 if !defined( $slot->{enabled} ) || $slot->{enabled};
		next         if ( $slot->{privilege} // 'no_access' ) eq 'no_access' && !$slot->{ipmi_messaging};
		push(
			@{ $state->{steps}{anonymous} },
			{
				name    => 'privilege',
				kind    => 'anonymous',
				item    => 'anonymous',
				summary => 'take the anonymous user\'s access away on channel ' . $channel,
				command => [
					'ipmitool', 'channel',  'setaccess', $channel, 1, 'callin=off',
					'ipmi=off', 'link=off', 'privilege=15'
				]
			}
		);
	} ## end foreach my $channel ( sort { $a <=> $b } keys( ...))
	if ($disable) {
		unshift(
			@{ $state->{steps}{anonymous} },
			{
				name    => 'disable',
				kind    => 'anonymous',
				item    => 'anonymous',
				summary => 'disable the anonymous user',
				command => [ 'ipmitool', 'user', 'disable', 1 ],
			}
		);
	} ## end if ($disable)

	return;
} ## end sub _plan_anonymous

# _plan_cipher_suites
#
# Plans the cipher suite privileges of each channel given, for plan.
#
# Args...
#   - state :: The planning state hash ref.
#   - ciphers :: The config's cipher_suite_privileges hash ref.
#
# Returns nothing. Adds to the steps and the plan's skipped.
#
# Example...
#   _plan_cipher_suites( \%state, { 1 => 'XaaaXXaaaXXaaXX' } );
sub _plan_cipher_suites {
	my ( $state, $ciphers ) = @_;

	my $channels = $state->{facts}{channels};
	foreach my $channel ( sort { $a <=> $b } keys( %{$ciphers} ) ) {
		if ( !defined( $channels->{$channel} ) ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'cipher_suites', $channel, 'not a LAN channel', 1 );
			next;
		}
		my $now = $channels->{$channel}{lan}{raw}{cipher_suite_privileges} // '';
		next if $now eq $ciphers->{$channel};
		push(
			@{ $state->{steps}{cipher_suites} },
			{
				name    => 'cipher_privs',
				kind    => 'cipher_suites',
				item    => $channel,
				summary => 'set the cipher suite privileges of channel ' . $channel . ' to ' . $ciphers->{$channel},
				command => [ 'ipmitool', 'lan', 'set', $channel, 'cipher_privs', $ciphers->{$channel} ]
			}
		);
	} ## end foreach my $channel ( sort { $a <=> $b } keys( ...))

	return;
} ## end sub _plan_cipher_suites

# _plan_lan
#
# Plans the LAN settings of each channel given, for plan. Refused without
# allow_bmc_network.
#
# Args...
#   - state :: The planning state hash ref.
#   - lan :: The config's lan hash ref.
#
# Returns nothing. Adds to the steps and the plan's skipped.
#
# Example...
#   _plan_lan( \%state, { 1 => { ip_source => 'dhcp' } } );
sub _plan_lan {
	my ( $state, $lan ) = @_;

	my $channels = $state->{facts}{channels};
	foreach my $channel ( sort { $a <=> $b } keys( %{$lan} ) ) {
		if ( !defined( $channels->{$channel} ) ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'lan', $channel, 'not a LAN channel', 1 );
			next;
		}
		my $wanted = $lan->{$channel};
		my $now    = $channels->{$channel}{lan};
		my @steps;
		my $add = sub {
			my ( $summary, @args ) = @_;
			push(
				@steps,
				{
					name    => 'lan',
					kind    => 'lan',
					item    => $channel,
					summary => $summary . ' on channel ' . $channel,
					command => [ 'ipmitool', 'lan', 'set', $channel, @args ],
				}
			);
		}; ## end $add = sub
		my $source = $wanted->{ip_source};
		if ( defined($source) && ( $now->{ip_source} // '' ) ne $source ) {
			$add->( 'set the IP source to ' . $source, 'ipsrc', $source );
		}
		if ( ( $source // $now->{ip_source} // '' ) eq 'static' ) {
			foreach my $pair ( [ 'ip', 'ipaddr' ], [ 'netmask', 'netmask' ] ) {
				my ( $field, $setting ) = @{$pair};
				next if !defined( $wanted->{$field} ) || ( $now->{$field} // '' ) eq $wanted->{$field};
				$add->( 'set the ' . $field . ' to ' . $wanted->{$field}, $setting, $wanted->{$field} );
			}
			if ( defined( $wanted->{gateway} ) && ( $now->{gateway} // '' ) ne $wanted->{gateway} ) {
				$add->( 'set the gateway to ' . $wanted->{gateway}, 'defgw', 'ipaddr', $wanted->{gateway} );
			}
		} ## end if ( ( $source // $now->{ip_source} // '' ...))
		if ( exists( $wanted->{vlan_id} ) ) {
			my $vlan_now = $now->{vlan_id}    // 'off';
			my $vlan     = $wanted->{vlan_id} // 'off';
			$add->( 'set the VLAN to ' . $vlan, 'vlan', 'id', $vlan ) if "$vlan_now" ne "$vlan";
		}
		next if !defined( $steps[0] );
		if ( !$state->{config}{allow_bmc_network} ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'lan', $channel,
				'changing LAN settings needs allow_bmc_network', 1 );
			next;
		}
		push( @{ $state->{steps}{lan} }, @steps );
	} ## end foreach my $channel ( sort { $a <=> $b } keys( ...))

	return;
} ## end sub _plan_lan

# _slot_names
#
# Maps user names to their slots, across the LAN channels, as names are
# the same on every channel.
#
# Args...
#   - channels :: The facts' channels hash ref.
#
# Returns a hash ref of names to user IDs.
#
# Example...
#   _slot_names($channels);    # { ADMIN => 2, ops => 3 }
sub _slot_names {
	my ($channels) = @_;

	my %names;
	foreach my $channel ( keys( %{$channels} ) ) {
		my $slots = $channels->{$channel}{slots}{slots} // {};
		foreach my $user_id ( keys( %{$slots} ) ) {
			my $name = $slots->{$user_id}{name};
			$names{$name} //= $user_id if defined($name);
		}
	}

	return \%names;
} ## end sub _slot_names

# _password_size
#
# Returns the password size ipmitool is told to use, 16 for those that
# fit, as IPMI 1.5 BMCs only take 16, else 20.
#
# Args...
#   - password :: The password.
#
# Returns 16 or 20.
#
# Example...
#   _password_size('short');    # 16
sub _password_size {
	my ($password) = @_;

	return length($password) > 16 ? 20 : 16;
}

1;
