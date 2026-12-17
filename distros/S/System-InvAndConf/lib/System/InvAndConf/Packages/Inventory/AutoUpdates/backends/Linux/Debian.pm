package System::InvAndConf::Packages::Inventory::AutoUpdates::backends::Linux::Debian;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::AutoUpdates::backends::Linux';
use System::InvAndConf::Util                             qw();
use System::InvAndConf::OSRelease                        qw();
use System::InvAndConf::Packages::Inventory::AutoUpdates qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::AutoUpdates::backends::Linux::Debian - unattended-upgrades on Debian and derivatives

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# What unattended-upgrades installs, relative to the root.
our $UNATTENDED_UPGRADE = '/usr/bin/unattended-upgrade';

# The timers that run it, installing and downloading.
our $UPGRADE_TIMER  = 'apt-daily-upgrade.timer';
our $DOWNLOAD_TIMER = 'apt-daily.timer';

=head1 DESCRIPTION

Goes by C<apt-config dump>, so every file under C</etc/apt/apt.conf.d>
counts, and the C<apt-daily> timers. Without systemd, or its timers,
C</etc/cron.daily/apt-compat> runs it, so only a timer that exists and
is disabled turns it off.

- enabled :: C<APT::Periodic::Enable> is not 0, C<apply> is set, and
the timer for it is enabled.

- policy :: C<security> if every C<Unattended-Upgrade::Origins-Pattern>
and C<Allowed-Origins> entry is for security updates. On Ubuntu and its
derivatives, the release pocket, as in C<${distro_id}:${distro_codename}>,
is left out, as it does not change after release.

- apply :: C<install> if C<APT::Periodic::Unattended-Upgrade> is set,
C<download> if only C<APT::Periodic::Download-Upgradeable-Packages> is.

- reboot :: C<when_needed> if C<Unattended-Upgrade::Automatic-Reboot>
is true, else C<never>.

- raw :: C<origins>, the entries, and C<settings>, the values above.

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Packages::Inventory::AutoUpdates/collect>. Takes
C<apt_config>, the dump, and C<units>, as from
L<System::InvAndConf::Packages::Inventory::AutoUpdates/unit_states>, for tests.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	if ( !-e System::InvAndConf::Util::root_path($UNATTENDED_UPGRADE) && !defined( $opts{apt_config} ) ) {
		return System::InvAndConf::Packages::Inventory::AutoUpdates::result( enabled => 0 );
	}
	my $dump = $opts{apt_config} // System::InvAndConf::Util::run_command( 'apt-config', 'dump' );
	return undef if !defined($dump);
	my $units
		= exists( $opts{units} )
		? $opts{units}
		: System::InvAndConf::Packages::Inventory::AutoUpdates::unit_states( [ $UPGRADE_TIMER, $DOWNLOAD_TIMER ],
			%opts );
	my $ubuntu
		= System::InvAndConf::OSRelease::is_like( System::InvAndConf::OSRelease::read_os_release() // {}, 'ubuntu' );

	return from_config( parse_apt_config($dump), $units, $ubuntu );
} ## end sub collect

=head2 parse_apt_config

Parses C<apt-config dump> into a hash ref of names to values, with
lists, the names ending in C<::>, as array refs under the name without
it.

    parse_apt_config(qq{APT::Periodic::Unattended-Upgrade "1";\nUnattended-Upgrade::Allowed-Origins:: "a:b-security";\n});
    # { 'APT::Periodic::Unattended-Upgrade' => '1', 'Unattended-Upgrade::Allowed-Origins' => ['a:b-security'] }

=cut

sub parse_apt_config {
	my ($dump) = @_;

	my %config;
	foreach my $line ( split( /\n/, $dump // '' ) ) {
		next if $line !~ /\A(\S+?)\s+"(.*)";\s*\z/;
		my ( $name, $value ) = ( $1, $2 );
		if ( $name =~ s/::\z// ) {
			$config{$name} = [] if ref( $config{$name} ) ne 'ARRAY';
			push( @{ $config{$name} }, $value );
		} elsif ( !ref( $config{$name} ) ) {
			$config{$name} = $value;
		}
	} ## end foreach my $line ( split( /\n/, $dump // '' ) )

	return \%config;
} ## end sub parse_apt_config

=head2 from_config

Returns the hash ref of L</collect> from the parsed config, as from
L</parse_apt_config>, the timer states, or undef if they can not be
checked, and 1 if the host is Ubuntu or a derivative.

    from_config( { 'APT::Periodic::Unattended-Upgrade' => '1' }, { 'apt-daily-upgrade.timer' => 1 }, 0 );
    # { tool => 'unattended-upgrades', enabled => 1, apply => 'install', policy => undef, reboot => 'never', ... }

=cut

sub from_config {
	my ( $config, $units, $ubuntu ) = @_;

	my $is_true = \&System::InvAndConf::Packages::Inventory::AutoUpdates::is_true;
	my %settings;
	foreach my $name (
		qw(APT::Periodic::Enable APT::Periodic::Unattended-Upgrade APT::Periodic::Download-Upgradeable-Packages
		Unattended-Upgrade::Automatic-Reboot)
		)
	{
		$settings{$name} = $config->{$name} if defined( $config->{$name} ) && !ref( $config->{$name} );
	}

	my ( $apply, $timer );
	if ( $is_true->( $settings{'APT::Periodic::Unattended-Upgrade'} ) ) {
		( $apply, $timer ) = ( 'install', $UPGRADE_TIMER );
	} elsif ( $is_true->( $settings{'APT::Periodic::Download-Upgradeable-Packages'} ) ) {
		( $apply, $timer ) = ( 'download', $DOWNLOAD_TIMER );
	}

	my $enabled = 0;
	if ( defined($apply) && ( $settings{'APT::Periodic::Enable'} // '1' ) !~ /\A\s*0*\s*\z/ ) {
		if ( !defined($units) ) {
			$enabled = undef;
		} elsif ( !defined( $units->{$timer} ) || $units->{$timer} ) {
			$enabled = 1;
		}
	}

	my @origins;
	foreach my $name (qw(Unattended-Upgrade::Origins-Pattern Unattended-Upgrade::Allowed-Origins)) {
		push( @origins, @{ $config->{$name} } ) if ref( $config->{$name} ) eq 'ARRAY';
	}
	my @counted = grep { $_ ne '' } @origins;
	@counted = grep { !/\A[^:,=]*:\$\{distro_codename\}\z/ } @counted if $ubuntu;
	my $policy;
	if (@counted) {
		$policy = ( grep { !/security/i } @counted ) ? 'all' : 'security';
	}

	return System::InvAndConf::Packages::Inventory::AutoUpdates::result(
		tool    => 'unattended-upgrades',
		enabled => $enabled,
		policy  => $policy,
		apply   => $apply,
		reboot  => $is_true->( $settings{'Unattended-Upgrade::Automatic-Reboot'} ) ? 'when_needed' : 'never',
		raw     => { origins => \@origins, settings => \%settings },
	);
} ## end sub from_config

1;
