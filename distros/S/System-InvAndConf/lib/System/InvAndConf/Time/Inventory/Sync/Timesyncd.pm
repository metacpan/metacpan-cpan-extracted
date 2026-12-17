package System::InvAndConf::Time::Inventory::Sync::Timesyncd;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                   qw(-no_match_vars);
use File::Basename                            qw(basename);
use System::InvAndConf::Util                  qw();
use System::InvAndConf::Time::Inventory::Sync qw();
use System::InvAndConf::Time::Inventory::Zone qw();

=head1 NAME

System::InvAndConf::Time::Inventory::Sync::Timesyncd - systemd-timesyncd's servers and state

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Drop-in dirs, lowest priority first. A file in a later dir replaces
# one of the same name in an earlier.
our @DROPIN_DIRS = qw(
	/usr/lib/systemd/timesyncd.conf.d
	/usr/local/lib/systemd/timesyncd.conf.d
	/run/systemd/timesyncd.conf.d
	/etc/systemd/timesyncd.conf.d
);

=head1 SYNOPSIS

    use System::InvAndConf::Time::Inventory::Sync::Timesyncd;

    my $configured = System::InvAndConf::Time::Inventory::Sync::Timesyncd->configured;
    my $live       = System::InvAndConf::Time::Inventory::Sync::Timesyncd->live;

=head1 DESCRIPTION

The config is C<NTP> and C<FallbackNTP> in the C<[Time]> section of
C</etc/systemd/timesyncd.conf> and its drop-ins, read in order of their
file names, each line adding to the list, one set empty resetting it.

The daemon is asked via C<timedatectl show-timesync --all>, which needs
systemd 239 or later, and C<timedatectl show> for if it is in sync. It
also gives servers from DHCP, C<dhcp>, and the fallback servers built
in, C<fallback>, which are listed as not in use unless being used.

=head1 METHODS

=head2 configured

Returns the servers configured, as hash refs of C<name> and C<kind>,
C<server> for C<NTP> or C<fallback> for C<FallbackNTP>.

    my $servers = System::InvAndConf::Time::Inventory::Sync::Timesyncd->configured;

=cut

sub configured {
	my ( $class, %opts ) = @_;

	my %dropins;
	foreach my $dir (@DROPIN_DIRS) {
		foreach my $path ( System::InvAndConf::Time::Inventory::Sync::dir_files( $dir, '.conf' ) ) {
			$dropins{ basename($path) } = $path;
		}
	}
	my @paths = ( '/etc/systemd/timesyncd.conf', map { $dropins{$_} } sort( keys(%dropins) ) );

	my $lists = { NTP => [], FallbackNTP => [] };
	foreach my $path (@paths) {
		$lists = parse_config( System::InvAndConf::Util::read_root($path), $lists );
	}

	my @servers;
	push( @servers, map { { name => $_, kind => 'server' } } @{ $lists->{NTP} } );
	push( @servers, map { { name => $_, kind => 'fallback' } } @{ $lists->{FallbackNTP} } );

	return \@servers;
} ## end sub configured

=head2 live

Asks timesyncd. Returns a hash ref as described in
L<System::InvAndConf::Time::Inventory::Sync/merge_servers> and L<System::InvAndConf::Time::Inventory::Sync/collect>,
of C<synced>, C<stratum>, C<reference>, C<reference_address>,
C<version>, always undef, C<named>, always 1, and C<sources>. Dies if
C<timedatectl show-timesync> fails.

    my $live = System::InvAndConf::Time::Inventory::Sync::Timesyncd->live;

=cut

sub live {
	my ( $class, %opts ) = @_;

	my ( $timesync_text, $timesync_exit )
		= System::InvAndConf::Util::run_command_status( 'timedatectl', 'show-timesync', '--all' );
	if ( !defined($timesync_text) || $timesync_exit != 0 ) {
		die("timedatectl show-timesync failed\n");
	}
	my $timesync = System::InvAndConf::Time::Inventory::Zone::parse_properties($timesync_text);
	my $show     = System::InvAndConf::Time::Inventory::Zone::parse_properties(
		System::InvAndConf::Util::run_command( 'timedatectl', 'show' ) );

	my $synced;
	$synced = 1 if ( $show->{NTPSynchronized} // '' ) eq 'yes';
	$synced = 0 if ( $show->{NTPSynchronized} // '' ) eq 'no';
	my $stratum;
	$stratum = $1 + 0 if ( $timesync->{NTPMessage} // '' ) =~ /\bStratum=([0-9]+)/;

	# empty when there is none
	my ( $server_name, $server_address )
		= map { defined($_) && $_ ne '' ? $_ : undef } @{$timesync}{qw(ServerName ServerAddress)};
	my @sources;
	if ( defined($server_name) ) {
		push( @sources, { name => $server_name, address => $server_address, selected => $synced ? 1 : 0 } );
	}
	# The rest it knows of, but is not using.
	foreach my $list ( [ 'LinkNTPServers', 'dhcp' ], [ 'FallbackNTPServers', 'fallback' ] ) {
		my ( $property, $kind ) = @{$list};
		foreach my $name ( split( /\s+/, $timesync->{$property} // '' ) ) {
			next if $name eq '';
			push( @sources, { name => $name, kind => $kind, in_use => 0, selected => 0 } );
		}
	}

	return {
		synced            => $synced,
		stratum           => $stratum,
		reference         => ( $synced ? $server_name    : undef ),
		reference_address => ( $synced ? $server_address : undef ),
		version           => undef,
		named             => 1,
		sources           => \@sources,
	};
} ## end sub live

=head2 parse_config

Parses a timesyncd config into a hash ref of C<NTP> and C<FallbackNTP>,
each an array ref of names, from the C<[Time]> section. Each line adds to
the list, as timesyncd does, and one set empty resets it. Optionally
takes the lists from the files before, which are added to, not changed.
A key not set, here or before, is left out.

    parse_config("[Time]\nNTP=ntp1.example.com ntp2.example.com\n");
    # { NTP => [ 'ntp1.example.com', 'ntp2.example.com' ] }
    parse_config( "[Time]\nNTP=\nNTP=ntp3.example.com\n", { NTP => ['ntp1.example.com'] } );
    # { NTP => ['ntp3.example.com'] }

=cut

sub parse_config {
	my ( $text, $before ) = @_;

	my %settings = map { $_ => [ @{ $before->{$_} } ] } keys( %{ $before // {} } );
	my $section  = '';
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line =~ /\A\s*[#;]/;
		if ( $line =~ /\A\s*\[([^\]]+)\]/ ) {
			$section = $1;
			next;
		}
		next if $section ne 'Time';
		next if $line !~ /\A\s*(NTP|FallbackNTP)\s*=\s*(.*?)\s*\z/;
		my ( $key, $value ) = ( $1, $2 );
		my @names = grep { $_ ne '' } split( /\s+/, $value );
		if (@names) {
			push( @{ $settings{$key} }, @names );
		} else {
			$settings{$key} = [];
		}
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \%settings;
} ## end sub parse_config

1;
