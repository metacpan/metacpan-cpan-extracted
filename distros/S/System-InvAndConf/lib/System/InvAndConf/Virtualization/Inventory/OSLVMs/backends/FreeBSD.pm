package System::InvAndConf::Virtualization::Inventory::OSLVMs::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use System::InvAndConf::Area                              qw();
use System::InvAndConf::Util                              qw();
use System::InvAndConf::Network::IP                       qw();
use System::InvAndConf::Network::Ifconfig                 qw();
use System::InvAndConf::Virtualization::Inventory::Docker qw();

=head1 NAME

System::InvAndConf::Virtualization::Inventory::OSLVMs::backends::FreeBSD - FreeBSD jails and containers

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

- jail :: C<jls>, with each one's userland from C<freebsd-version -j>,
and for VNET jails, its IPs from C<ifconfig -j>. jls only knows running
jails, so a stopped one is not listed until it starts again.

- podman :: See L<System::InvAndConf::Virtualization::Inventory::Docker>.

=head1 METHODS

=head2 collect

Returns a hash ref of C<oslvms>, the OSLVM items, C<oslvms_unread>, the
kinds whose tool is there but failed, and C<oslvms_unread_errors>, those
kinds to why, see L<System::InvAndConf::Area/read_sources>.

=cut

sub collect {
	my ($class) = @_;

	return System::InvAndConf::Area::read_sources(
		'oslvms',
		[
			[ jail   => sub { $class->jails } ],
			[ podman => sub { System::InvAndConf::Virtualization::Inventory::Docker::oslvms('podman') } ],
		]
	);
} ## end sub collect

=head2 jails

Returns an array ref of OSLVM items for the running jails. Empty if jls
is not installed.

=cut

sub jails {
	return [] if !defined( System::InvAndConf::Util::find_in_path('jls') );

	# Every parameter the kernel has, so one it lacks, such as vnet without
	# VIMAGE, is left out instead of jls failing.
	my $data = System::InvAndConf::Util::libxo_json( 'jls', '-n' );
	die( 'jls failed' . "\n" ) if !defined($data);

	my @oslvms;
	foreach my $jail ( @{ parse_jls($data) } ) {
		my $addresses = $jail->{ip_addresses};
		if ( $jail->{vnet} ) {
			my $ifconfig = System::InvAndConf::Util::run_command( 'ifconfig', '-j', $jail->{jid} );
			$addresses
				= [ map { $_->{address} } @{ System::InvAndConf::Network::Ifconfig::parse_addresses($ifconfig) } ];
		}
		my $userland = System::InvAndConf::Util::run_command( 'freebsd-version', '-j', $jail->{jid} );
		$userland =~ s/\s+\z// if defined($userland);
		my %oslvm = (
			name         => $jail->{name},
			kind         => 'jail',
			runtime_id   => $jail->{jid},
			hostname     => $jail->{hostname},
			path         => $jail->{path},
			os_release   => undef,
			ip_addresses => join( ',', sort( @{$addresses} ) ),
			managed_by   => jail_manager( $jail->{name}, $jail->{path} ),
			running      => 1,
		);
		if ( defined($userland) && $userland ne '' ) {
			$oslvm{os_release} = 'FreeBSD ' . $userland;
		}
		push( @oslvms, \%oslvm );
	} ## end foreach my $jail ( @{ parse_jls($data) } )

	return \@oslvms;
} ## end sub jails

=head2 parse_jls

Parses the decoded C<jls --libxo json -n>, every parameter of each running
jail, using C<jid>, C<name>, C<host.hostname>, C<path>, C<ip4.addr>,
C<ip6.addr>, and if the kernel has it, C<vnet>. Returns an array ref of
hash refs with C<jid>, C<name>, C<hostname>, C<path>, C<ip_addresses>, an
array ref, empty for a jail without any, and C<vnet>, 1 for a VNET jail.
Dies without C<jail-information>.

    my $jails = parse_jls( System::InvAndConf::Util::libxo_json( 'jls', '-n' ) );
    # [ { jid => 1, name => 'www', hostname => 'www.example.org', path => '/usr/local/bastille/jails/www/root',
    #     ip_addresses => ['192.0.2.20'], vnet => 0 } ]

=cut

sub parse_jls {
	my ($data) = @_;

	my $jails;
	if ( ref($data) eq 'HASH' && ref( $data->{'jail-information'} ) eq 'HASH' ) {
		$jails = $data->{'jail-information'}{jail};
	}
	die( 'jls did not return jail-information' . "\n" ) if ref($jails) ne 'ARRAY';

	my @parsed;
	foreach my $jail ( @{$jails} ) {
		next if ref($jail) ne 'HASH';
		next if !defined( $jail->{name} );
		next if !defined( $jail->{jid} );
		my %addresses;
		foreach my $key ( 'ip4.addr', 'ip6.addr' ) {
			my $value = $jail->{$key} // [];
			my @values;
			if ( ref($value) eq 'ARRAY' ) {
				@values = @{$value};
			} else {
				@values = split( /,/, $value );
			}
			foreach my $address (@values) {
				my $item = System::InvAndConf::Network::IP::address_item( undef, $address );
				$addresses{ $item->{address} } = 1 if defined($item);
			}
		} ## end foreach my $key ( 'ip4.addr', 'ip6.addr' )
		my %parsed_jail = (
			jid          => $jail->{jid},
			name         => $jail->{name},
			hostname     => $jail->{'host.hostname'},
			path         => $jail->{path},
			ip_addresses => [ sort( keys(%addresses) ) ],
			vnet         => 0,
		);
		if ( ( $jail->{vnet} // '' ) =~ /\A(?:1|new)\z/ ) {
			$parsed_jail{vnet} = 1;
		}
		push( @parsed, \%parsed_jail );
	} ## end foreach my $jail ( @{$jails} )

	return \@parsed;
} ## end sub parse_jls

=head2 jail_manager

Guesses what manages a jail from its name and root path. Returns
C<bastille>, C<iocage>, C<pot>, C<appjail>, C<ezjail>, or undef. The
first four go by where they keep jail roots, ezjail by its config dir.

    jail_manager( 'www', '/usr/local/bastille/jails/www/root' );    # 'bastille'
    jail_manager( 'www', '/jails/www' );                            # undef

=cut

sub jail_manager {
	my ( $name, $path ) = @_;

	$path //= '';
	return 'bastille' if $path =~ m{/bastille/jails/[^/]+/root/?\z};
	return 'iocage'   if $path =~ m{/iocage/jails/[^/]+/root/?\z};
	return 'pot'      if $path =~ m{/pot/jails/[^/]+/m/?\z};
	return 'appjail'  if $path =~ m{/appjail/jails/[^/]+/jail/?\z};
	return undef      if !defined($name);

	# ezjail names its config files after the jail, with dots as underscores.
	my $ezjail_name = $name;
	$ezjail_name =~ s/\./_/g;
	my $ezjail_config = System::InvAndConf::Util::root_path( '/usr/local/etc/ezjail/' . $ezjail_name );
	return 'ezjail' if -e $ezjail_config;

	return undef;
} ## end sub jail_manager

1;
