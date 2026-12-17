package System::InvAndConf::Packages::Names::backends::Linux::Debian;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use parent 'System::InvAndConf::Packages::Names::backends::Linux';
use System::InvAndConf::Packages::Names qw();

=head1 NAME

System::InvAndConf::Packages::Names::backends::Linux::Debian - Debian and Ubuntu package names of language modules

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

- perl :: C<libjson-xs-perl>.

- python :: C<python3-requests>, only for the release's own python3.

- php :: C<php8.3-intl>, versioned, as with the sury repo more than one
can be had.

=head1 METHODS

=head2 module_name

See L<System::InvAndConf::Packages::Names::backends::FreeBSD/module_name>.

    System::InvAndConf::Packages::Names::backends::Linux::Debian->module_name( 'php', 'intl', '8.3' );
    # 'php8.3-intl'

=cut

sub module_name {
	my ( $class, $language, $module, $version, $default ) = @_;

	if ( $language eq 'perl' ) {
		return 'lib' . lc( System::InvAndConf::Packages::Names::perl_dist($module) ) . '-perl';
	}
	if ( $language eq 'python' ) {
		System::InvAndConf::Packages::Names::same_version( 'python', $version, $default, 'debian' );
		return 'python3-' . System::InvAndConf::Packages::Names::python_dist($module);
	}
	System::InvAndConf::Packages::Names::version_digits($version);

	return 'php' . $version . '-' . lc($module);
} ## end sub module_name

=head2 parse

See L<System::InvAndConf::Packages::Names::backends::FreeBSD/parse>.

    System::InvAndConf::Packages::Names::backends::Linux::Debian->parse('php8.3-intl');
    # { language => 'php', language_version => '8.3', module => 'intl' }

=cut

sub parse {
	my ( $class, $name ) = @_;

	if ( $name =~ /\Alib(.+)-perl\z/ ) {
		return { language => 'perl', language_version => undef, module => $1 };
	}
	if ( $name =~ /\Apython3-(.+)\z/ ) {
		return { language => 'python', language_version => undef, module => $1 };
	}
	if ( $name =~ /\Aphp([0-9]+\.[0-9]+)-(.+)\z/ ) {
		return { language => 'php', language_version => $1, module => $2 };
	}

	return undef;
} ## end sub parse

1;
