package System::InvAndConf::Packages::Names::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use System::InvAndConf::Packages::Names qw();

=head1 NAME

System::InvAndConf::Packages::Names::backends::FreeBSD - FreeBSD package names of language modules

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Ports flavor python and php modules by version.

- perl :: C<p5-JSON-XS>.

- python :: C<py311-requests>, lower cased, as pkg matches names
ignoring case.

- php :: C<php83-intl>. PECL extensions are C<php83-pecl-NAME>, so need
naming as C<php:pecl-NAME> or a mapping.

=head1 METHODS

=head2 core_is_packaged

Returns 0, as perl's core modules come with perl.

=cut

sub core_is_packaged {
	return 0;
}

=head2 module_name

Gives the package of a language module. Takes the language, the
module, the version, the target's own version, and the os-release hash
ref. Dies saying why if it can not.

    System::InvAndConf::Packages::Names::backends::FreeBSD->module_name( 'python', 'requests', '3.11' );
    # 'py311-requests'

=cut

sub module_name {
	my ( $class, $language, $module, $version ) = @_;

	if ( $language eq 'perl' ) {
		return 'p5-' . System::InvAndConf::Packages::Names::perl_dist($module);
	}
	if ( $language eq 'python' ) {
		return
			  'py'
			. System::InvAndConf::Packages::Names::version_digits($version) . '-'
			. System::InvAndConf::Packages::Names::python_dist($module);
	}

	return 'php' . System::InvAndConf::Packages::Names::version_digits($version) . '-' . lc($module);
} ## end sub module_name

=head2 parse

Says which language module a package is, see
L<System::InvAndConf::Packages::Names/parse>.

    System::InvAndConf::Packages::Names::backends::FreeBSD->parse('py311-requests');
    # { language => 'python', language_version => '3.11', module => 'requests' }

=cut

sub parse {
	my ( $class, $name ) = @_;

	if ( $name =~ /\Ap5-(.+)\z/ ) {
		return { language => 'perl', language_version => undef, module => $1 };
	}
	if ( $name =~ /\Apy([0-9])([0-9]+)-(.+)\z/ ) {
		return { language => 'python', language_version => $1 . '.' . $2, module => $3 };
	}
	if ( $name =~ /\Aphp([0-9])([0-9])-(.+)\z/ ) {
		return { language => 'php', language_version => $1 . '.' . $2, module => $3 };
	}

	return undef;
} ## end sub parse

1;
