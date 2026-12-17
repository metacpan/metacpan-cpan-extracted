package System::InvAndConf::Time::Inventory::Sync::NTPd;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                   qw(-no_match_vars);
use System::InvAndConf::Util                  qw();
use System::InvAndConf::Time::Inventory::Sync qw();

=head1 NAME

System::InvAndConf::Time::Inventory::Sync::NTPd - the servers and state of ntpd, from ntp.org or ntpsec

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where ntp.conf may be on each OS, first found wins.
our %CONFIGS = (
	linux   => [ '/etc/ntpsec/ntp.conf', '/etc/ntp.conf' ],
	freebsd => ['/etc/ntp.conf'],
);

# ntpq peer types to kinds, leaving servers and pools as configured.
our %TYPE_KINDS = ( s => 'peer', l => 'refclock' );

=head1 SYNOPSIS

    use System::InvAndConf::Time::Inventory::Sync::NTPd;

    my $configured = System::InvAndConf::Time::Inventory::Sync::NTPd->configured;
    my $live       = System::InvAndConf::Time::Inventory::Sync::NTPd->live;

=head1 DESCRIPTION

The config is C<ntp.conf>, plus the files it pulls in via
C<includefile>. The daemon is asked via C<ntpq -c rv> and C<ntpq -pn>.

ntpq only gives the addresses of the servers in use, so a server
configured by name, such as a pool, can not be matched to them. Its
C<in_use> is undef, and the addresses go in C<sources>.

=head1 METHODS

=head2 configured

Returns the servers configured, as from
L<System::InvAndConf::Time::Inventory::Sync/parse_servers>.

Takes C<os>, as C<$OSNAME>, defaulting to this system's.

    my $servers = System::InvAndConf::Time::Inventory::Sync::NTPd->configured;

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
		if ( $line =~ /\A\s*includefile\s+(\S+)/ ) {
			push( @texts, System::InvAndConf::Time::Inventory::Sync::read_files($1) // '' );
		}
	}

	return System::InvAndConf::Time::Inventory::Sync::parse_servers( join( "\n", @texts ) );
} ## end sub configured

=head2 live

Asks ntpd. Returns a hash ref as described in
L<System::InvAndConf::Time::Inventory::Sync/merge_servers> and L<System::InvAndConf::Time::Inventory::Sync/collect>,
of C<synced>, C<stratum>, C<reference>, C<reference_address>,
C<version>, C<named>, always 0, and C<sources>. Dies if C<ntpq -c rv>
fails.

    my $live = System::InvAndConf::Time::Inventory::Sync::NTPd->live;

=cut

sub live {
	my ( $class, %opts ) = @_;

	my ( $rv_text, $rv_exit ) = System::InvAndConf::Util::run_command_status( 'ntpq', '-c', 'rv' );
	# ntpq may exit 0 when it can not reach ntpd, so its output is checked too.
	if ( !defined($rv_text) || $rv_exit != 0 || $rv_text !~ /associd=/ ) {
		die("ntpq -c rv failed\n");
	}
	my $variables = parse_variables($rv_text);
	my $sources   = parse_peers( System::InvAndConf::Util::run_command( 'ntpq', '-pn' ) );

	my $stratum;
	$stratum = $variables->{stratum} + 0 if ( $variables->{stratum} // '' ) =~ /\A[0-9]+\z/;
	my $leap   = $variables->{leap} // '';
	my $synced = ( $leap ne '' && $leap ne '11' && defined($stratum) && $stratum >= 1 && $stratum <= 15 ) ? 1 : 0;

	my $version;
	$version = $1 if ( $variables->{version} // '' ) =~ /\Antpd\s+(\S+)/;

	my $reference;
	if ($synced) {
		$reference = $variables->{refid};
		$reference =~ s/\A\.(.*)\.\z/$1/ if defined($reference);
	}

	return {
		synced            => $synced,
		stratum           => $stratum,
		reference         => $reference,
		reference_address => $reference,
		version           => $version,
		named             => 0,
		sources           => $sources,
	};
} ## end sub live

=head2 parse_variables

Parses C<ntpq -c rv> into a hash ref of its variables, with quotes
removed, such as C<leap>, C<stratum>, C<refid>, and C<version>.

    parse_variables(qq{associd=0 status=0615 leap_none,\nversion="ntpd 4.2.8p15", leap=00, stratum=2\n});
    # { associd => '0', status => '0615', version => 'ntpd 4.2.8p15', leap => '00', stratum => '2' }

=cut

sub parse_variables {
	my ($text) = @_;

	my %variables;
	while ( ( $text // '' ) =~ /([A-Za-z_][A-Za-z0-9_]*)=("[^"]*"|[^,\s]*)/g ) {
		my ( $name, $value ) = ( $1, $2 );
		$value =~ s/\A"(.*)"\z/$1/;
		$variables{$name} //= $value;
	}

	return \%variables;
} ## end sub parse_variables

=head2 parse_peers

Parses C<ntpq -pn> into an array ref of hash refs of C<name> and
C<address>, both the address, C<kind>, C<peer> or C<refclock>, or undef
for a server, C<tally>, the character before it, and C<selected>, 1 if
it is the one synced to. The rows ntpd lists for pools themselves are
left out. An address too long for its column, which ntpq puts on a line
of its own, is joined back up.

    parse_peers("     remote  refid  st t ...\n====\n*192.0.2.1  .GPS.  1 u ...\n");
    # [ { name => '192.0.2.1', address => '192.0.2.1', kind => undef, tally => '*', selected => 1 } ]

=cut

sub parse_peers {
	my ($text) = @_;

	my @lines = split( /\n/, $text // '' );
	my @peers;
	my $past_header = 0;
	while ( defined( my $line = shift(@lines) ) ) {
		if ( $line =~ /\A=+\s*\z/ ) {
			$past_header = 1;
			next;
		}
		next if !$past_header;
		if ( $line =~ /\A[ *+#o.x-]\S+\s*\z/ && defined( $lines[0] ) ) {
			$line .= ' ' . shift(@lines);
		}
		next if $line !~ /\A([ *+#o.x-])(\S+)\s+(\S+)\s+([0-9]+)\s+(\S)/;
		my ( $tally, $address, $refid, $type ) = ( $1, $2, $3, $5 );
		next if $refid eq '.POOL.' || $type eq 'p';
		push(
			@peers,
			{
				name     => $address,
				address  => $address,
				kind     => $TYPE_KINDS{$type},
				tally    => $tally,
				selected => ( $tally eq '*' || $tally eq 'o' ? 1 : 0 ),
			}
		);
	} ## end while ( defined( my $line = shift(@lines) ) )

	return \@peers;
} ## end sub parse_peers

1;
