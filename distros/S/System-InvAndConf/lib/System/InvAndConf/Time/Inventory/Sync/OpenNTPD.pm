package System::InvAndConf::Time::Inventory::Sync::OpenNTPD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                   qw(-no_match_vars);
use System::InvAndConf::Util                  qw();
use System::InvAndConf::Time::Inventory::Sync qw();

=head1 NAME

System::InvAndConf::Time::Inventory::Sync::OpenNTPD - OpenNTPD's servers and state

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where ntpd.conf may be on each OS, first found wins.
our %CONFIGS = (
	linux   => [ '/etc/openntpd/ntpd.conf', '/etc/ntpd.conf' ],
	freebsd => ['/usr/local/etc/ntpd.conf'],
);

=head1 SYNOPSIS

    use System::InvAndConf::Time::Inventory::Sync::OpenNTPD;

    my $configured = System::InvAndConf::Time::Inventory::Sync::OpenNTPD->configured;
    my $live       = System::InvAndConf::Time::Inventory::Sync::OpenNTPD->live;

=head1 DESCRIPTION

The config is C<ntpd.conf>, with C<servers> lines taken as pools. The
daemon is asked via C<ntpctl -s status> and C<ntpctl -s peers>, which
name the server or pool each address is for.

=head1 METHODS

=head2 configured

Returns the servers configured, as from
L<System::InvAndConf::Time::Inventory::Sync/parse_servers>.

Takes C<os>, as C<$OSNAME>, defaulting to this system's.

    my $servers = System::InvAndConf::Time::Inventory::Sync::OpenNTPD->configured;

=cut

sub configured {
	my ( $class, %opts ) = @_;

	my $os = $opts{os} // $OSNAME;
	foreach my $path ( @{ $CONFIGS{$os} // [] } ) {
		my $text = System::InvAndConf::Util::read_root($path);
		return System::InvAndConf::Time::Inventory::Sync::parse_servers($text) if defined($text);
	}

	return [];
} ## end sub configured

=head2 live

Asks OpenNTPD. Returns a hash ref as described in
L<System::InvAndConf::Time::Inventory::Sync/merge_servers> and L<System::InvAndConf::Time::Inventory::Sync/collect>,
of C<synced>, C<stratum>, C<reference>, C<reference_address>,
C<version>, always undef, C<named>, always 1, and C<sources>. Dies if
C<ntpctl -s status> fails.

    my $live = System::InvAndConf::Time::Inventory::Sync::OpenNTPD->live;

=cut

sub live {
	my ( $class, %opts ) = @_;

	my ( $status_text, $status_exit ) = System::InvAndConf::Util::run_command_status( 'ntpctl', '-s', 'status' );
	if ( !defined($status_text) || $status_exit != 0 ) {
		die("ntpctl -s status failed\n");
	}
	my $status  = parse_status($status_text);
	my $sources = parse_peers( System::InvAndConf::Util::run_command( 'ntpctl', '-s', 'peers' ) );

	my %live = (
		synced            => $status->{synced},
		stratum           => $status->{stratum},
		reference         => undef,
		reference_address => undef,
		version           => undef,
		named             => 1,
		sources           => $sources,
	);
	if ( $status->{synced} ) {
		foreach my $source ( @{$sources} ) {
			next if !$source->{selected};
			$live{reference}         = $source->{name};
			$live{reference_address} = $source->{address};
		}
	}

	return \%live;
} ## end sub live

=head2 parse_status

Parses C<ntpctl -s status> into a hash ref of C<synced>, 1 or 0, and
C<stratum>, or undef if not given.

    parse_status("4/4 peers valid, clock synced, stratum 3\n");    # { synced => 1, stratum => 3 }

=cut

sub parse_status {
	my ($text) = @_;

	my %status = ( synced => 0, stratum => undef );
	$text //= '';
	$status{synced}  = 1      if $text =~ /clock synced/;
	$status{stratum} = $1 + 0 if $text =~ /stratum\s+([0-9]+)/;

	return \%status;
} ## end sub parse_status

=head2 parse_peers

Parses C<ntpctl -s peers> into an array ref of hash refs of C<name>, the
server or pool it is for, else its address, C<address>, C<kind>, C<pool>
if from one, else undef, and C<selected>, 1 if marked with C<*>.

Each peer is a line of its address, as C<ADDRESS from pool NAME>,
C<ADDRESS (NAME)>, or C<ADDRESS>, followed by a line of its numbers,
starting with C<*> if it is the one synced to.

    parse_peers("peer\n   wt tl st ...\n192.0.2.1 from pool pool.ntp.org\n *  1 10  2 ...\n");
    # [ { name => 'pool.ntp.org', address => '192.0.2.1', kind => 'pool', selected => 1 } ]

=cut

sub parse_peers {
	my ($text) = @_;

	my @peers;
	my $peer;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line =~ /\A\s*(?:peer|wt\s+tl)/;
		if ( $line =~ /\A(\S+)\s+from\s+pool\s+(\S+)/ ) {
			$peer = { name => $2, address => $1, kind => 'pool', selected => 0 };
			push( @peers, $peer );
		} elsif ( $line =~ /\A(\S+)\s+\((\S+)\)/ ) {
			$peer = { name => $2, address => $1, kind => undef, selected => 0 };
			push( @peers, $peer );
		} elsif ( $line =~ /\A(\S+)\s*\z/ ) {
			$peer = { name => $1, address => $1, kind => undef, selected => 0 };
			push( @peers, $peer );
		} elsif ( defined($peer) && $line =~ /\A\s*\*/ ) {
			$peer->{selected} = 1;
		}
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \@peers;
} ## end sub parse_peers

1;
