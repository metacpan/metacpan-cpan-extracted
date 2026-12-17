package System::InvAndConf::Time::Inventory::Sync::Chrony;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                   qw(-no_match_vars);
use System::InvAndConf::Util                  qw();
use System::InvAndConf::Time::Inventory::Sync qw();

=head1 NAME

System::InvAndConf::Time::Inventory::Sync::Chrony - chrony's servers and state

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where chrony.conf may be on each OS, first found wins.
our %CONFIGS = (
	linux   => [ '/etc/chrony/chrony.conf', '/etc/chrony.conf' ],
	freebsd => ['/usr/local/etc/chrony.conf'],
);

# chronyc source modes to kinds, leaving servers and pools as configured.
our %MODE_KINDS = ( '=' => 'peer', '#' => 'refclock' );

=head1 SYNOPSIS

    use System::InvAndConf::Time::Inventory::Sync::Chrony;

    my $configured = System::InvAndConf::Time::Inventory::Sync::Chrony->configured;
    my $live       = System::InvAndConf::Time::Inventory::Sync::Chrony->live;

=head1 DESCRIPTION

The config is C<chrony.conf>, plus the files it pulls in via C<include>,
C<confdir>, C<*.conf>, and C<sourcedir>, C<*.sources>, such as those
written for DHCP servers.

The daemon is asked via C<chronyc -c>, once with C<-n> for addresses
and once with C<-N> for the names as configured, which needs chrony
4.0 or later. On older ones, sources are known by address only.

=head1 METHODS

=head2 configured

Returns the servers configured, as from
L<System::InvAndConf::Time::Inventory::Sync/parse_servers>.

Takes C<os>, as C<$OSNAME>, defaulting to this system's.

    my $servers = System::InvAndConf::Time::Inventory::Sync::Chrony->configured;

=cut

sub configured {
	my ( $class, %opts ) = @_;

	my $os = $opts{os} // $OSNAME;
	my $main_text;
	foreach my $path ( @{ $CONFIGS{$os} // [] } ) {
		$main_text = System::InvAndConf::Util::read_root($path);
		last if defined($main_text);
	}
	return [] if !defined($main_text);

	my @texts = ($main_text);
	foreach my $line ( split( /\n/, $main_text ) ) {
		$line =~ s/#.*\z//;
		if ( $line =~ /\A\s*include\s+(\S+)/ ) {
			my $pattern = System::InvAndConf::Util::root_path($1);
			my $root    = $System::InvAndConf::Util::ROOT;
			foreach my $path ( sort( glob($pattern) ) ) {
				$path = substr( $path, length($root) ) if $root ne '';
				push( @texts, System::InvAndConf::Time::Inventory::Sync::read_files($path) // '' );
			}
		} elsif ( $line =~ /\A\s*(confdir|sourcedir)\s+(.+?)\s*\z/ ) {
			my ( $directive, $dirs ) = ( $1, $2 );
			my $suffix = $directive eq 'confdir' ? '.conf' : '.sources';
			foreach my $dir ( split( /\s+/, $dirs ) ) {
				foreach my $path ( System::InvAndConf::Time::Inventory::Sync::dir_files( $dir, $suffix ) ) {
					push( @texts, System::InvAndConf::Time::Inventory::Sync::read_files($path) // '' );
				}
			}
		}
	} ## end foreach my $line ( split( /\n/, $main_text ) )

	return System::InvAndConf::Time::Inventory::Sync::parse_servers( join( "\n", @texts ) );
} ## end sub configured

=head2 live

Asks chronyd. Returns a hash ref as described in
L<System::InvAndConf::Time::Inventory::Sync/merge_servers> and L<System::InvAndConf::Time::Inventory::Sync/collect>,
of C<synced>, C<stratum>, C<reference>, C<reference_address>,
C<version>, C<named>, and C<sources>. Dies if C<chronyc tracking> fails.

    my $live = System::InvAndConf::Time::Inventory::Sync::Chrony->live;

=cut

sub live {
	my ( $class, %opts ) = @_;

	my ( $tracking_text, $tracking_exit )
		= System::InvAndConf::Util::run_command_status( 'chronyc', '-c', '-n', 'tracking' );
	if ( !defined($tracking_text) || $tracking_exit != 0 ) {
		die("chronyc tracking failed\n");
	}
	my $tracking       = parse_tracking($tracking_text);
	my $named_tracking = parse_tracking( System::InvAndConf::Util::run_command( 'chronyc', '-c', '-N', 'tracking' ) );

	my $sources = parse_sources( System::InvAndConf::Util::run_command( 'chronyc', '-c', '-n', 'sources' ) );
	my $names   = parse_sources( System::InvAndConf::Util::run_command( 'chronyc', '-c', '-N', 'sources' ) );
	my $named   = ( @{$names} && @{$names} == @{$sources} ) ? 1 : 0;
	foreach my $index ( 0 .. $#{$sources} ) {
		$sources->[$index]{address} = $sources->[$index]{name};
		$sources->[$index]{name}    = $named ? $names->[$index]{name} : $sources->[$index]{address};
	}

	my %live = (
		synced            => $tracking->{synced},
		stratum           => $tracking->{stratum},
		reference         => undef,
		reference_address => undef,
		version           => parse_version( System::InvAndConf::Util::run_command( 'chronyc', '-v' ) ),
		named             => $named,
		sources           => $sources,
	);
	if ( $tracking->{synced} ) {
		$live{reference_address} = $tracking->{reference};
		$live{reference}         = $named_tracking->{reference} // $tracking->{reference};
	}

	return \%live;
} ## end sub live

=head2 parse_tracking

Parses C<chronyc -c tracking> into a hash ref of C<reference_id>, as
hex, C<reference>, the name or address, C<stratum>, C<leap>, such as
C<Normal> or C<Not synchronised>, and C<synced>, 1 if the leap status is
not C<Not synchronised>, the stratum is 1 to 15, and there is a
reference, else 0. Returns an empty hash ref for empty text.

    parse_tracking("6B8D86A8,107.141.134.168,2,...,Normal\n");
    # { reference_id => '6B8D86A8', reference => '107.141.134.168', stratum => 2, leap => 'Normal', synced => 1 }

=cut

sub parse_tracking {
	my ($text) = @_;

	my ($line) = split( /\n/, $text // '' );
	return {} if !defined($line) || $line eq '';
	my @fields = split( /,/, $line );

	my %tracking = (
		reference_id => $fields[0],
		reference    => $fields[1],
		stratum      => ( defined( $fields[2] ) && $fields[2] =~ /\A[0-9]+\z/ ? $fields[2] + 0 : undef ),
		leap         => $fields[13],
		synced       => 0,
	);
	$tracking{reference} = undef if defined( $tracking{reference} ) && $tracking{reference} eq '';
	if (   ( $tracking{leap} // '' ) ne 'Not synchronised'
		&& defined( $tracking{stratum} )
		&& $tracking{stratum} >= 1
		&& $tracking{stratum} <= 15
		&& ( $tracking{reference_id} // '00000000' ) ne '00000000' )
	{
		$tracking{synced} = 1;
	}

	return \%tracking;
} ## end sub parse_tracking

=head2 parse_sources

Parses C<chronyc -c sources> into an array ref of hash refs of C<name>,
the name or address as listed, C<kind>, C<peer> or C<refclock>, or
undef for a server or pool, C<state>, the state character, and
C<selected>, 1 if it is the one synced to.

    parse_sources("^,*,107.141.134.168,1,10,377,1014,...\n");
    # [ { name => '107.141.134.168', kind => undef, state => '*', selected => 1 } ]

=cut

sub parse_sources {
	my ($text) = @_;

	my @sources;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		my @fields = split( /,/, $line );
		next if @fields < 3 || $fields[2] eq '';
		push(
			@sources,
			{
				name     => $fields[2],
				kind     => $MODE_KINDS{ $fields[0] },
				state    => $fields[1],
				selected => ( $fields[1] eq '*' ? 1 : 0 ),
			}
		);
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \@sources;
} ## end sub parse_sources

=head2 parse_version

Takes the version from C<chronyc -v>, or undef.

    parse_version("chronyc (chrony) version 4.6.1 (+READLINE)\n");    # '4.6.1'

=cut

sub parse_version {
	my ($text) = @_;

	return $1 if defined($text) && $text =~ /version\s+(\S+)/;

	return undef;
}

1;
