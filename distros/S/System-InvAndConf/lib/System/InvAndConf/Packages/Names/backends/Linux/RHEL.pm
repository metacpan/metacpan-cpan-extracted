package System::InvAndConf::Packages::Names::backends::Linux::RHEL;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use parent 'System::InvAndConf::Packages::Names::backends::Linux';
use System::InvAndConf::Packages::Names qw();

=head1 NAME

System::InvAndConf::Packages::Names::backends::Linux::RHEL - RHEL, its rebuilds, Fedora, and Amazon Linux package names of language modules

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The platform python of each release, by major VERSION_ID, whose
# modules are python3-NAME. Fedora has only its own.
our %PLATFORM_PYTHON = (
	8    => '3.6',
	9    => '3.9',
	10   => '3.12',
	2023 => '3.9',
);

=head1 DESCRIPTION

- perl :: C<perl-JSON-XS>. Core modules are packages of their own,
such as C<perl-Data-Dumper>, so are never left out.

- python :: C<python3-requests> for the platform python, 3.6 on 8, 3.9
on 9, 3.12 on 10, and 3.9 on Amazon Linux 2023. The others are
C<python38-> and C<python39-> on 8, and C<python3.11-> and up. Fedora
only has its own, C<python3->.

- php :: C<php-intl>. The version is the module stream's, so is only
checked against the php installed.

=head1 METHODS

=head2 core_is_packaged

Returns 1.

=cut

sub core_is_packaged {
	return 1;
}

=head2 module_name

See L<System::InvAndConf::Packages::Names::backends::FreeBSD/module_name>.

    System::InvAndConf::Packages::Names::backends::Linux::RHEL->module_name( 'python', 'requests', '3.11', '3.9', { ID => 'rocky', VERSION_ID => '9.4' } );
    # 'python3.11-requests'

=cut

sub module_name {
	my ( $class, $language, $module, $version, $default, $release ) = @_;

	if ( $language eq 'perl' ) {
		return 'perl-' . System::InvAndConf::Packages::Names::perl_dist($module);
	}
	if ( $language eq 'php' ) {
		if ( defined($default) && $version ne $default ) {
			die( 'php ' . $default . ' is installed, the module stream picks the version' . "\n" );
		}
		return 'php-' . lc($module);
	}

	my $dist = System::InvAndConf::Packages::Names::python_dist($module);
	$release //= {};
	my $id = lc( $release->{ID} // '' );
	if ( $id eq 'fedora' ) {
		System::InvAndConf::Packages::Names::same_version( 'python', $version, $default, 'fedora' );
		return 'python3-' . $dist;
	}
	my $major = '';
	if ( ( $release->{VERSION_ID} // '' ) =~ /\A([0-9]+)/ ) {
		$major = $1;
	}
	my $platform = $PLATFORM_PYTHON{$major};
	die( 'the platform python of this release is not known, so ' . $version . ' can not be told from it' . "\n" )
		if !defined($platform);
	my $digits = System::InvAndConf::Packages::Names::version_digits($version);
	return 'python3-' . $dist if $version eq $platform;
	if ( $major eq '8' && ( $version eq '3.8' || $version eq '3.9' ) ) {
		return 'python' . $digits . '-' . $dist;
	}

	return 'python' . $version . '-' . $dist;
} ## end sub module_name

=head2 parse

See L<System::InvAndConf::Packages::Names::backends::FreeBSD/parse>.
C<python3-> names have no version in them, being the platform python's.

    System::InvAndConf::Packages::Names::backends::Linux::RHEL->parse('python3.11-requests');
    # { language => 'python', language_version => '3.11', module => 'requests' }

=cut

sub parse {
	my ( $class, $name ) = @_;

	if ( $name =~ /\Aperl-(.+)\z/ ) {
		return { language => 'perl', language_version => undef, module => $1 };
	}
	if ( $name =~ /\Apython3-(.+)\z/ ) {
		return { language => 'python', language_version => undef, module => $1 };
	}
	if ( $name =~ /\Apython(3\.[0-9]+)-(.+)\z/ ) {
		return { language => 'python', language_version => $1, module => $2 };
	}
	if ( $name =~ /\Apython3([89])-(.+)\z/ ) {
		return { language => 'python', language_version => '3.' . $1, module => $2 };
	}
	if ( $name =~ /\Aphp-(.+)\z/ ) {
		return { language => 'php', language_version => undef, module => $1 };
	}

	return undef;
} ## end sub parse

1;
