package System::InvAndConf::Time::Inventory::Sync::BusyboxNTPd;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use System::InvAndConf::UCI qw();

=head1 NAME

System::InvAndConf::Time::Inventory::Sync::BusyboxNTPd - the servers of OpenWrt's busybox ntpd

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Time::Inventory::Sync::BusyboxNTPd;

    my $configured = System::InvAndConf::Time::Inventory::Sync::BusyboxNTPd->configured;

=head1 DESCRIPTION

OpenWrt runs busybox ntpd as the C<sysntpd> service, configured by the
C<server> list of the C<ntp> section of C</etc/config/system>.

busybox ntpd can not be asked what it is doing, so there is no C<live>,
and if it is in sync, its stratum, and the server it uses are not
known.

=head1 METHODS

=head2 configured

Returns the servers configured, as hash refs of C<name> and C<kind>,
always C<server>. Empty if C</etc/config/system> can not be read or has
no servers.

    my $servers = System::InvAndConf::Time::Inventory::Sync::BusyboxNTPd->configured;
    # [ { name => '0.openwrt.pool.ntp.org', kind => 'server' }, ... ]

=cut

sub configured {
	my ( $class, %opts ) = @_;

	my $ntp = System::InvAndConf::UCI::section( System::InvAndConf::UCI::read_config('system'), 'ntp' );
	return [] if !defined($ntp);

	my @servers;
	foreach my $name ( @{ $ntp->{lists}{server} // [] } ) {
		push( @servers, { name => $name, kind => 'server' } );
	}

	return \@servers;
} ## end sub configured

1;
