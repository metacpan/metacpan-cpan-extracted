package System::InvAndConf::Packages::Inventory::AutoUpdates::backends::Linux::RHEL;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::AutoUpdates::backends::Linux';
use File::Slurp                                          qw(read_file);
use System::InvAndConf::Util                             qw();
use System::InvAndConf::Packages::Inventory::AutoUpdates qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::AutoUpdates::backends::Linux::RHEL - dnf5-automatic, dnf-automatic, and yum-cron on RHEL and derivatives

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The tools in the order looked for, with their configs, read in order
# with later ones winning, and the units that run them, to what that
# unit does with updates, undef for what the config says.
our @TOOLS = (
	{
		name    => 'dnf5-automatic',
		configs => [ '/usr/share/dnf5/dnf5-plugins/automatic.conf', '/etc/dnf/dnf5-plugins/automatic.conf' ],
		units   => [ [ 'dnf5-automatic.timer' => undef ] ],
	},
	{
		name    => 'dnf-automatic',
		configs => ['/etc/dnf/automatic.conf'],
		units   => [
			[ 'dnf-automatic.timer'            => undef ],
			[ 'dnf-automatic-install.timer'    => 'install' ],
			[ 'dnf-automatic-download.timer'   => 'download' ],
			[ 'dnf-automatic-notifyonly.timer' => 'notify' ],
		],
	},
	{
		name    => 'yum-cron',
		configs => ['/etc/yum/yum-cron.conf'],
		units   => [ [ 'yum-cron.service' => undef ] ],
	},
);

# What each apply does, the higher winning when more than one unit is on.
our %APPLY_RANK = ( notify => 1, download => 2, install => 3 );

=head1 DESCRIPTION

The tool is the first of dnf5-automatic, dnf-automatic, and yum-cron
with a config, C</etc/dnf/dnf5-plugins/automatic.conf> over
C</usr/share/dnf5/dnf5-plugins/automatic.conf>, C</etc/dnf/automatic.conf>,
or C</etc/yum/yum-cron.conf>.

- enabled :: Any of its units is enabled: C<dnf5-automatic.timer>,
the C<dnf-automatic*.timer>s, or C<yum-cron.service>.

- policy :: C<security> if C<upgrade_type>, or yum-cron's
C<update_cmd>, is for security updates, else C<all>.

- apply :: What the unit on does, the C<-install>, C<-download>, and
C<-notifyonly> timers saying, or else C<apply_updates> and
C<download_updates> in the config.

- reboot :: C<reboot> in the config, C<never> if not set, and always
C<never> for yum-cron, which has no such setting.

- raw :: C<settings>, the C<[commands]> section, and C<units>, the
units that exist to 1 if enabled.

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Packages::Inventory::AutoUpdates/collect>. Takes
C<units>, as from
L<System::InvAndConf::Packages::Inventory::AutoUpdates/unit_states>, for tests.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	foreach my $tool (@TOOLS) {
		my @texts;
		foreach my $config ( @{ $tool->{configs} } ) {
			my $path = System::InvAndConf::Util::root_path($config);
			next if !-e $path;
			my $text = read_file( $path, err_mode => 'quiet' );
			return undef if !defined($text);
			push( @texts, $text );
		}
		next if !@texts;

		my %commands;
		foreach my $text (@texts) {
			%commands = ( %commands, %{ parse_ini($text)->{commands} // {} } );
		}
		my $units
			= exists( $opts{units} )
			? $opts{units}
			: System::InvAndConf::Packages::Inventory::AutoUpdates::unit_states(
				[ map { $_->[0] } @{ $tool->{units} } ], %opts );

		return from_config( $tool, \%commands, $units );
	} ## end foreach my $tool (@TOOLS)

	return System::InvAndConf::Packages::Inventory::AutoUpdates::result( enabled => 0 );
} ## end sub collect

=head2 parse_ini

Parses an INI style config into a hash ref of sections to hash refs of
names to values, comments and blank lines left out.

    parse_ini("[commands]\nupgrade_type = security\n# apply_updates = yes\n");
    # { commands => { upgrade_type => 'security' } }

=cut

sub parse_ini {
	my ($text) = @_;

	my %sections;
	my $section = '';
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line =~ /\A\s*(?:[#;]|\z)/;
		if ( $line =~ /\A\s*\[\s*([^\]]+?)\s*\]/ ) {
			$section = $1;
			next;
		}
		$sections{$section}{$1} = $2 if $line =~ /\A\s*([A-Za-z0-9_.-]+)\s*=\s*(.*?)\s*\z/;
	}

	return \%sections;
} ## end sub parse_ini

=head2 from_config

Returns the hash ref of L</collect> for a tool, an entry of C<@TOOLS>,
from the C<[commands]> section of its config, and its unit states, or
undef if they can not be checked.

    System::InvAndConf::Packages::Inventory::AutoUpdates::backends::Linux::RHEL::from_config(
        $System::InvAndConf::Packages::Inventory::AutoUpdates::backends::Linux::RHEL::TOOLS[1],
        { upgrade_type => 'security', apply_updates => 'yes' },
        { 'dnf-automatic.timer' => 1 }
    );
    # { tool => 'dnf-automatic', enabled => 1, policy => 'security', apply => 'install', reboot => 'never', ... }

=cut

sub from_config {
	my ( $tool, $commands, $units ) = @_;

	my $is_true = \&System::InvAndConf::Packages::Inventory::AutoUpdates::is_true;
	my $yum     = $tool->{name} eq 'yum-cron';

	my $from_config = 'notify';
	if ( $is_true->( $commands->{apply_updates} ) ) {
		$from_config = 'install';
	} elsif ( $is_true->( $commands->{download_updates} ) ) {
		$from_config = 'download';
	}

	my ( $enabled, $apply );
	if ( defined($units) ) {
		$enabled = 0;
		foreach my $unit ( @{ $tool->{units} } ) {
			my ( $name, $does ) = @{$unit};
			next if !$units->{$name};
			$enabled = 1;
			$does //= $from_config;
			$apply = $does if !defined($apply) || $APPLY_RANK{$does} > $APPLY_RANK{$apply};
		}
	} ## end if ( defined($units) )
	$apply //= $from_config;

	my $type   = $yum ? $commands->{update_cmd} : $commands->{upgrade_type};
	my $reboot = 'never';
	if ( !$yum && defined( $commands->{reboot} ) && $commands->{reboot} =~ /\A(never|when-needed|when-changed)\z/ ) {
		$reboot = $1;
		$reboot =~ tr/-/_/;
	}

	return System::InvAndConf::Packages::Inventory::AutoUpdates::result(
		tool    => $tool->{name},
		enabled => $enabled,
		policy  => ( defined($type) && $type =~ /security/ ) ? 'security' : 'all',
		apply   => $apply,
		reboot  => $reboot,
		raw     => { settings => $commands, units => $units // {} },
	);
} ## end sub from_config

1;
