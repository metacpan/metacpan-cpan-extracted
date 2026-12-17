package System::InvAndConf::Time::Inventory::Zone;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use System::InvAndConf::Util qw();
use System::InvAndConf::UCI  qw();

=head1 NAME

System::InvAndConf::Time::Inventory::Zone - the timezone and if the hardware clock keeps local time

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Time::Inventory::Zone;

    my $zone = System::InvAndConf::Time::Inventory::Zone->collect;
    # { timezone => 'America/Chicago', rtc_local => 0 }

=head1 DESCRIPTION

- Linux :: C<timedatectl show>, then where C</etc/localtime> links to,
then C</etc/timezone>, then C<ZONE> in C</etc/sysconfig/clock>, then
C<zonename> in C</etc/config/system>, for OpenWrt, whose
C</etc/localtime> links into C</tmp>. The
hardware clock from C<timedatectl>, else the third line of
C</etc/adjtime>.

- FreeBSD :: C</var/db/zoneinfo>, written by tzsetup, then where
C</etc/localtime> links to. The hardware clock keeps local time if
C</etc/wall_cmos_clock> exists.

Without C</etc/localtime>, the timezone is C<UTC>, as that is what libc
uses then.

Paths go through L<System::InvAndConf::Util/root_path>, and
C<timedatectl> is skipped when C<$System::InvAndConf::Util::ROOT> is set,
for tests.

=head1 METHODS

=head2 collect

Returns a hash ref of...

- timezone :: Such as C<America/Chicago>, or undef if it can not be
told, such as for a copied file not from tzsetup.

- rtc_local :: 1 if the hardware clock keeps local time, 0 if UTC, or
undef if it can not be told.

Takes C<os>, as C<$OSNAME>. Default :: C<$OSNAME>

    my $zone = System::InvAndConf::Time::Inventory::Zone->collect( os => 'freebsd' );

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $os = $opts{os} // $OSNAME;

	my %zone = ( timezone => undef, rtc_local => undef );
	if ( $os eq 'freebsd' ) {
		$zone{timezone} = _first_line( System::InvAndConf::Util::read_root('/var/db/zoneinfo') );
		$zone{timezone} //= localtime_zone();
		$zone{rtc_local} = ( -e System::InvAndConf::Util::root_path('/etc/wall_cmos_clock') ) ? 1 : 0;
		return \%zone;
	}

	my $timedatectl = {};
	if ( $System::InvAndConf::Util::ROOT eq '' ) {
		$timedatectl = parse_properties( System::InvAndConf::Util::run_command( 'timedatectl', 'show' ) );
	}
	$zone{timezone} = _value( $timedatectl->{Timezone} );
	$zone{timezone} //= localtime_zone();
	$zone{timezone} //= _first_line( System::InvAndConf::Util::read_root('/etc/timezone') );
	if ( !defined( $zone{timezone} ) ) {
		my $clock = parse_properties( System::InvAndConf::Util::read_root('/etc/sysconfig/clock') );
		$zone{timezone} = _value( $clock->{ZONE} );
	}
	if ( !defined( $zone{timezone} ) ) {
		$zone{timezone} = uci_zone();
	}

	my $local_rtc = $timedatectl->{LocalRTC} // '';
	if ( $local_rtc eq 'yes' ) {
		$zone{rtc_local} = 1;
	} elsif ( $local_rtc eq 'no' ) {
		$zone{rtc_local} = 0;
	} else {
		$zone{rtc_local} = parse_adjtime( System::InvAndConf::Util::read_root('/etc/adjtime') );
	}

	return \%zone;
} ## end sub collect

=head1 FUNCTIONS

=head2 localtime_zone

Returns the zone C</etc/localtime> links to, the part after
C<zoneinfo/>, C<UTC> if it does not exist, or undef if it is not a link
into a zoneinfo dir.

    localtime_zone();    # 'America/Chicago'

=cut

sub localtime_zone {
	my $path = System::InvAndConf::Util::root_path('/etc/localtime');

	return 'UTC' if !-e $path && !-l $path;
	my $target = readlink($path);
	return undef if !defined($target);
	return $1    if $target =~ m{zoneinfo/(?:posix/|right/)?(.+)\z};

	return undef;
} ## end sub localtime_zone

=head2 uci_zone

Returns C<zonename> from the first C<system> section of
C</etc/config/system>, as OpenWrt keeps it, such as C<America/Chicago>,
or undef if it is not set or the file can not be read. OpenWrt also
sets C<timezone>, the POSIX TZ string, such as C<CST6CDT,M3.2.0,M11.1.0>,
which is not a zone name, so is not used. LuCI writes zone names with
spaces, such as C<America/New York>, which are turned into the
underscores of the zoneinfo name.

    uci_zone();    # 'UTC'

=cut

sub uci_zone {
	my $systems = System::InvAndConf::UCI::sections_of_type( System::InvAndConf::UCI::read_config('system'), 'system' );
	return undef if !defined( $systems->[0] );

	my $zonename = _value( $systems->[0]{options}{zonename} );
	return undef if !defined($zonename);
	$zonename =~ s/ /_/g;

	return $zonename;
}

=head2 parse_properties

Parses C<NAME=value> lines, as from C<timedatectl show> or
C</etc/sysconfig/clock>, into a hash ref, removing quotes around values.

    parse_properties(qq{Timezone=UTC\nLocalRTC=no\n});    # { Timezone => 'UTC', LocalRTC => 'no' }

=cut

sub parse_properties {
	my ($text) = @_;

	my %properties;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ /\A\s*([A-Za-z_][A-Za-z0-9_]*)=(.*?)\s*\z/;
		my ( $name, $value ) = ( $1, $2 );
		$value =~ s/\A(["'])(.*)\1\z/$2/;
		$properties{$name} = $value;
	}

	return \%properties;
} ## end sub parse_properties

=head2 parse_adjtime

Returns 1 if C</etc/adjtime> says the hardware clock keeps local time,
0 for UTC, or undef if it does not say.

    parse_adjtime("0.0 0 0.0\n0\nLOCAL\n");    # 1

=cut

sub parse_adjtime {
	my ($text) = @_;

	my @lines = split( /\n/, $text // '' );
	my $mode  = $lines[2] // '';
	$mode =~ s/\s+//g;
	return 1 if $mode eq 'LOCAL';
	return 0 if $mode eq 'UTC';

	return undef;
} ## end sub parse_adjtime

# _first_line
#
# Takes the first line of a file's text, for files holding one value.
#
# Args...
#   - text :: The text, or undef.
#
# Returns the first line trimmed, or undef if there is none.
#
# Example...
#   _first_line("America/Chicago\n");    # 'America/Chicago'
sub _first_line {
	my ($text) = @_;

	return undef if !defined($text);
	my ($line) = split( /\n/, $text );

	return _value($line);
}

# _value
#
# Cleans up a value.
#
# Args...
#   - value :: The value, or undef.
#
# Returns the value trimmed, or undef if undef or empty.
#
# Example...
#   _value(' UTC ');    # 'UTC'
sub _value {
	my ($value) = @_;

	return undef if !defined($value);
	$value =~ s/\A\s+//;
	$value =~ s/\s+\z//;
	return undef if $value eq '';

	return $value;
} ## end sub _value

1;
