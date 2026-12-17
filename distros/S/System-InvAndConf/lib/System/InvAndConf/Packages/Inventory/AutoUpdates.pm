package System::InvAndConf::Packages::Inventory::AutoUpdates;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Type';
use System::InvAndConf::Services qw();
use System::InvAndConf::Target   qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::AutoUpdates - whether updates are installed automatically, and with what policy

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Packages::Inventory::AutoUpdates;

    my $auto = System::InvAndConf::Packages::Inventory::AutoUpdates->collect;
    # { tool => 'unattended-upgrades', enabled => 1, policy => 'security', apply => 'install',
    #   reboot => 'never', raw => { ... } }

=head1 DESCRIPTION

Reads how the host updates itself, for the host only, a C<jail> or
C<root> giving undef.

- Debian :: unattended-upgrades, via C<apt-config dump> and the
C<apt-daily> timers.

- RHEL :: dnf5-automatic, dnf-automatic, or yum-cron, from their configs
and timers or service.

FreeBSD and the other Linux families have no such tool known, so every
field is undef and C<raw> is empty.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Packages::Inventory::AutoUpdates::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Packages::Inventory::AutoUpdates::backends::Linux>, which
knows of none, with
L<System::InvAndConf::Packages::Inventory::AutoUpdates::backends::Linux::Debian> and
L<System::InvAndConf::Packages::Inventory::AutoUpdates::backends::Linux::RHEL>.

=head1 METHODS

=head2 collect

Returns a hash ref of the following, or undef for a target other than
the host, or if the settings can not be read.

- tool :: C<unattended-upgrades>, C<dnf5-automatic>, C<dnf-automatic>,
C<yum-cron>, or undef if none is installed or known of.

- enabled :: 1 if it runs, 0 if not or none is installed, or undef if
that can not be said.

- policy :: C<security> if only security updates are taken, C<all>, or
undef.

- apply :: C<install>, C<download>, or C<notify>, what it does with the
updates found, or undef.

- reboot :: C<never>, C<when_needed>, or C<when_changed>, or undef.

- raw :: Hash ref of the settings it went by.

Takes the options of L<System::InvAndConf::Packages::Type/collect>, and
C<init>, passed to L<System::InvAndConf::Services/status>.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	$opts{target} = System::InvAndConf::Target::normalize( $opts{target}, qw(root jail) );
	return undef if !System::InvAndConf::Target::is_host( $opts{target} );

	return $class->SUPER::collect(%opts);
}

=head1 FUNCTIONS

=head2 result

Returns the hash ref of L</collect>, with the fields given and the rest
undef, C<raw> an empty hash ref if not given.

    result( enabled => 0 );
    # { tool => undef, enabled => 0, policy => undef, apply => undef, reboot => undef, raw => {} }

=cut

sub result {
	my (%fields) = @_;

	my %result = map { $_ => $fields{$_} } qw(tool enabled policy apply reboot);
	$result{raw} = $fields{raw} // {};

	return \%result;
}

=head2 unit_states

Returns a hash ref of each unit or service that exists to 1 if it is
enabled, else 0, or undef if the services can not be checked. Takes an
array ref of names and the options of L</collect>.

    unit_states( [ 'apt-daily-upgrade.timer', 'apt-daily.timer' ] );
    # { 'apt-daily-upgrade.timer' => 1, 'apt-daily.timer' => 1 }

=cut

sub unit_states {
	my ( $names, %opts ) = @_;

	my %services_opts;
	foreach my $key (qw(os init)) {
		$services_opts{$key} = $opts{$key} if exists( $opts{$key} );
	}
	my $status = eval { System::InvAndConf::Services->status( %services_opts, services => $names ) };
	return undef if !defined($status);

	my %states;
	foreach my $name ( @{$names} ) {
		my $unit = $status->{$name};
		next if !defined($unit) || !$unit->{exists};
		$states{$name} = $unit->{enabled} ? 1 : 0;
	}

	return \%states;
} ## end sub unit_states

=head2 is_true

Returns 1 if a config value is true, C<yes>, C<true>, C<on>, or a
non-zero number, else 0.

    is_true('yes');    # 1
    is_true('0');      # 0

=cut

sub is_true {
	my ($value) = @_;

	return 0 if !defined($value);
	return 1 if $value =~ /\A\s*(?:yes|true|on)\s*\z/i;
	return 1 if $value =~ /\A\s*0*[1-9][0-9]*\s*\z/;

	return 0;
}

1;
