package System::InvAndConf::BMC::IPMItool;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::BMC::IPMItool - reading the BMC via ipmitool

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# IP Address Source values to what is reported.
our %IP_SOURCES = (
	'Static Address'        => 'static',
	'DHCP Address'          => 'dhcp',
	'BIOS Assigned Address' => 'bios',
	'Other'                 => 'other',
);

=head1 SYNOPSIS

    use System::InvAndConf::BMC::IPMItool;

    my $mc    = System::InvAndConf::BMC::IPMItool::mc_info();
    my $lan   = System::InvAndConf::BMC::IPMItool::lan(1);
    my $users = System::InvAndConf::BMC::IPMItool::users(1);

=head1 DESCRIPTION

Runs ipmitool in band, via the IPMI device, which needs root, and
parses what it prints. Commands are run via
L<System::InvAndConf::Util/run_command_status>, so its C<$TIMEOUT>
applies.

The C<parse_*> functions take the text and do not run anything, for
tests.

=head1 FUNCTIONS

=head2 mc_info

Runs C<ipmitool mc info> and returns it as from L</parse_mc_info>. Dies
if it fails.

    my $mc = mc_info();

=cut

sub mc_info {
	my $text = _run_or_die( 'mc', 'info' );

	return parse_mc_info($text);
}

=head2 lan_channel

Runs C<ipmitool channel info $channel>. Returns 1 if it is a LAN
channel, else 0, including if there is no such channel.

    lan_channel(1);    # 1

=cut

sub lan_channel {
	my ($channel) = @_;

	my ( $text, $exit ) = System::InvAndConf::Util::run_command_status( 'ipmitool', 'channel', 'info', $channel );
	return 0 if !defined($text) || $exit != 0;

	return parse_lan_channel($text);
}

=head2 lan

Runs C<ipmitool lan print $channel> and returns it as from
L</parse_lan>. Dies if it fails.

    my $lan = lan(1);

=cut

sub lan {
	my ($channel) = @_;

	my $text = _run_or_die( 'lan', 'print', $channel );

	return parse_lan( $text, $channel );
}

=head2 users

Runs C<ipmitool channel getaccess $channel> and returns it as from
L</parse_users>. Dies if it fails.

    my $users = users(1);

=cut

sub users {
	my ($channel) = @_;

	my $text = _run_or_die( 'channel', 'getaccess', $channel );

	return parse_users( $text, $channel );
}

=head2 parse_fields

Parses C<Name : value> lines into a hash ref. Indented lines without a
name, such as the bytes under C<Aux Firmware Rev Info>, are added to the
value before them, joined by spaces. The first of a repeated name wins.

    parse_fields("Device ID : 32\nAux Firmware Rev Info :\n    0x01\n    0x00\n");
    # { 'Device ID' => '32', 'Aux Firmware Rev Info' => '0x01 0x00' }

=cut

sub parse_fields {
	my ($text) = @_;

	my %fields;
	my $last_name;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		if ( $line =~ /\A\s*([^:\s][^:]*?)\s*:\s*(.*?)\s*\z/ ) {
			my ( $name, $value ) = ( $1, $2 );
			if ( exists( $fields{$name} ) ) {
				$last_name = undef;
				next;
			}
			$fields{$name} = $value;
			$last_name = $name;
		} elsif ( defined($last_name) && $line =~ /\A\s+(\S.*?)\s*\z/ ) {
			my $more = $1;
			# Lines such as "  : User : MD5" go with the name above too.
			$more =~ s/\A:\s*//;
			$fields{$last_name} = join( ' ', grep { $_ ne '' } $fields{$last_name}, $more );
		}
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \%fields;
} ## end sub parse_fields

=head2 parse_mc_info

Parses C<ipmitool mc info> into a hash ref of...

- device_id, device_revision :: As given.

- firmware_revision :: Such as C<1.71>.

- aux_firmware :: The aux firmware bytes, such as C<0x01 0x00 0x00
0x00>, or undef. Some vendors put their build number here.

- ipmi_version :: Such as C<2.0>.

- manufacturer_id, product_id :: Decimal.

- manufacturer_name, product_name :: Or undef if ipmitool does not know
them.

    my $mc = parse_mc_info($text);
    # { firmware_revision => '1.71', manufacturer_name => 'Supermicro', ... }

=cut

sub parse_mc_info {
	my ($text) = @_;

	my $fields = parse_fields($text);
	my %mc     = (
		device_id         => _value( $fields->{'Device ID'} ),
		device_revision   => _value( $fields->{'Device Revision'} ),
		firmware_revision => _value( $fields->{'Firmware Revision'} ),
		aux_firmware      => _value( $fields->{'Aux Firmware Rev Info'} ),
		ipmi_version      => _value( $fields->{'IPMI Version'} ),
		manufacturer_id   => _number( $fields->{'Manufacturer ID'} ),
		manufacturer_name => _known( $fields->{'Manufacturer Name'} ),
		product_id        => _number( $fields->{'Product ID'} ),
		product_name      => _known( $fields->{'Product Name'} ),
	);

	return \%mc;
} ## end sub parse_mc_info

=head2 parse_lan_channel

Returns 1 if C<ipmitool channel info> says the channel's medium is
C<802.3 LAN>, else 0.

    parse_lan_channel("Channel 0x1 info:\n  Channel Medium Type   : 802.3 LAN\n");    # 1

=cut

sub parse_lan_channel {
	my ($text) = @_;

	my $medium = parse_fields($text)->{'Channel Medium Type'} // '';

	return $medium eq '802.3 LAN' ? 1 : 0;
}

=head2 parse_lan

Parses C<ipmitool lan print> into a hash ref of...

- channel :: The channel number.

- ip_source :: C<static>, C<dhcp>, C<bios>, C<other>, or undef.

- ip, netmask, gateway :: IPv4, or undef if unset, C<0.0.0.0>.

- mac :: Lower case, or undef if all zeros.

- vlan_id :: The 802.1q VLAN ID, or undef if disabled.

- raw :: Hash ref of C<gateway_mac>, C<auth_types>, and
C<cipher_suites>, as given, C<backup_gateway>, as C<gateway>,
and C<cipher_suite_privileges>, the first word of what is given, each
undef if not given.

Takes the text and the channel.

    my $lan = parse_lan( $text, 1 );
    # { channel => 1, ip_source => 'static', ip => '192.0.2.10', ... }

=cut

sub parse_lan {
	my ( $text, $channel ) = @_;

	my $fields    = parse_fields($text);
	my $ip_source = _value( $fields->{'IP Address Source'} );
	if ( defined($ip_source) ) {
		$ip_source = $IP_SOURCES{$ip_source} // lc($ip_source);
	}
	my $mac = _value( $fields->{'MAC Address'} );
	if ( defined($mac) ) {
		$mac = lc($mac);
		$mac = undef if $mac =~ /\A[0:]+\z/;
	}
	my $vlan_id = _value( $fields->{'802.1q VLAN ID'} );
	$vlan_id = undef if defined($vlan_id) && $vlan_id !~ /\A[0-9]+\z/;
	# Its legend, "X=Cipher Suite Unused" and so on, follows on lines of
	# their own, so only the first word is it.
	my $cipher_suite_privileges = _value( $fields->{'Cipher Suite Priv Max'} );
	$cipher_suite_privileges = ( split( /\s+/, $cipher_suite_privileges ) )[0] if defined($cipher_suite_privileges);

	my %lan = (
		channel   => $channel,
		ip_source => $ip_source,
		ip        => _ip( $fields->{'IP Address'} ),
		netmask   => _ip( $fields->{'Subnet Mask'} ),
		gateway   => _ip( $fields->{'Default Gateway IP'} ),
		mac       => $mac,
		vlan_id   => $vlan_id,
		raw       => {
			gateway_mac             => _value( $fields->{'Default Gateway MAC'} ),
			backup_gateway          => _ip( $fields->{'Backup Gateway IP'} ),
			auth_types              => _value( $fields->{'Auth Type Support'} ),
			cipher_suites           => _value( $fields->{'RMCP+ Cipher Suites'} ),
			cipher_suite_privileges => $cipher_suite_privileges,
		},
	);

	return \%lan;
} ## end sub parse_lan

=head2 parse_users

Parses C<ipmitool channel getaccess> into an array ref of users, as hash
refs of...

- channel :: The channel number.

- user_id :: The user ID, the slot.

- name :: Or undef for none, as with user 1, the anonymous user.

- enabled :: 1 or 0, or undef if ipmitool does not say, as before
1.8.18.

- privilege :: The privilege limit on this channel, lower case with
underscores, such as C<administrator> or C<no_access>.

- ipmi_messaging, link_auth :: 1 or 0.

- callin :: 1 if it may call in, 0 if only callback.

Empty slots, without a name, not enabled, and without access, are left
out. Passwords are never read.

Takes the text and the channel.

    my $users = parse_users( $text, 1 );
    # [ { channel => 1, user_id => 2, name => 'ADMIN', enabled => 1, privilege => 'administrator', ... } ]

=cut

sub parse_users {
	my ( $text, $channel ) = @_;

	my @users;
	foreach my $block ( split( /\n\s*\n/, $text // '' ) ) {
		my $fields  = parse_fields($block);
		my $user_id = _number( $fields->{'User ID'} );
		next if !defined($user_id);

		my $enabled;
		my $enable_status = $fields->{'Enable Status'} // '';
		$enabled = 1 if $enable_status eq 'enabled';
		$enabled = 0 if $enable_status eq 'disabled';
		my $privilege = _value( $fields->{'Privilege Level'} );
		if ( defined($privilege) ) {
			$privilege = lc($privilege);
			$privilege =~ s/\s+/_/g;
		}
		my %user = (
			channel        => $channel,
			user_id        => $user_id,
			name           => _value( $fields->{'User Name'} ),
			enabled        => $enabled,
			privilege      => $privilege,
			ipmi_messaging => ( ( $fields->{'IPMI Messaging'} // '' ) eq 'enabled' ? 1 : 0 ),
			link_auth      => ( ( $fields->{'Link Authentication'} // '' ) eq 'enabled' ? 1 : 0 ),
			callin         => ( ( $fields->{'Access Available'} // '' ) =~ /call-in/ ? 1 : 0 ),
		);

		my $has_access = $user{ipmi_messaging} && ( $privilege // 'no_access' ) ne 'no_access';
		next if !defined( $user{name} ) && !$enabled && !$has_access;
		push( @users, \%user );
	} ## end foreach my $block ( split( /\n\s*\n/, $text // ...))

	return \@users;
} ## end sub parse_users

# _run_or_die
#
# Runs ipmitool with the args given and returns its stdout, for the
# commands whose failure means the BMC could not be read.
#
# Args...
#   - args :: List of ipmitool args, such as ( 'lan', 'print', 1 ).
#
# Returns the stdout as a string. Dies with "ipmitool $args failed" if
# it could not be run, timed out, or exited non-zero.
#
# Example...
#   my $text = _run_or_die( 'mc', 'info' );
sub _run_or_die {
	my (@args) = @_;

	my ( $text, $exit ) = System::InvAndConf::Util::run_command_status( 'ipmitool', @args );
	if ( !defined($text) || $exit != 0 ) {
		die( 'ipmitool ' . join( ' ', @args ) . " failed\n" );
	}

	return $text;
} ## end sub _run_or_die

# _value
#
# Cleans up a field value.
#
# Args...
#   - value :: The value as parsed, or undef.
#
# Returns the value, or undef if it is undef or empty.
#
# Example...
#   _value('');        # undef
#   _value('1.71');    # '1.71'
sub _value {
	my ($value) = @_;

	return undef if !defined($value) || $value eq '';

	return $value;
}

# _number
#
# Takes the decimal number a field starts with, as ipmitool often
# follows it with the hex, such as "2167 (0x0877)".
#
# Args...
#   - value :: The value as parsed, or undef.
#
# Returns the number as a string, or undef if it does not start with one.
#
# Example...
#   _number('2167 (0x0877)');    # '2167'
sub _number {
	my ($value) = @_;

	return $1 if defined($value) && $value =~ /\A([0-9]+)/;

	return undef;
}

# _known
#
# Cleans up a name ipmitool may not know, which it prints as "Unknown",
# sometimes followed by the ID, such as "Unknown (0x877)".
#
# Args...
#   - value :: The value as parsed, or undef.
#
# Returns the name, or undef if empty or unknown.
#
# Example...
#   _known('Unknown (0x877)');    # undef
#   _known('Supermicro');         # 'Supermicro'
sub _known {
	my ($value) = @_;

	$value = _value($value);
	return undef if !defined($value) || $value =~ /\AUnknown\b/i;

	return $value;
}

# _ip
#
# Cleans up an IPv4 field, as unset ones are printed as 0.0.0.0.
#
# Args...
#   - value :: The value as parsed, or undef.
#
# Returns the address, or undef if empty or 0.0.0.0.
#
# Example...
#   _ip('0.0.0.0');       # undef
#   _ip('192.0.2.10');    # '192.0.2.10'
sub _ip {
	my ($value) = @_;

	$value = _value($value);
	return undef if !defined($value) || $value eq '0.0.0.0';

	return $value;
}

1;
