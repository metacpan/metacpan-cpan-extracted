package System::InvAndConf::Packages::Names::backends::Linux::Alpine;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use parent 'System::InvAndConf::Packages::Names::backends::Linux';
use System::InvAndConf::Packages::Names qw();

=head1 NAME

System::InvAndConf::Packages::Names::backends::Linux::Alpine - Alpine package names of language modules

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

- perl :: C<perl-json-xs>.

- python :: C<py3-requests>, only for the release's own python3.

- php :: C<php83-intl>, versioned.

=head1 METHODS

=head2 module_name

See L<System::InvAndConf::Packages::Names::backends::FreeBSD/module_name>.

    System::InvAndConf::Packages::Names::backends::Linux::Alpine->module_name( 'php', 'intl', '8.3' );
    # 'php83-intl'

=cut

sub module_name {
	my ( $class, $language, $module, $version, $default ) = @_;

	if ( $language eq 'perl' ) {
		return 'perl-' . lc( System::InvAndConf::Packages::Names::perl_dist($module) );
	}
	if ( $language eq 'python' ) {
		System::InvAndConf::Packages::Names::same_version( 'python', $version, $default, 'alpine' );
		return 'py3-' . System::InvAndConf::Packages::Names::python_dist($module);
	}

	return 'php' . System::InvAndConf::Packages::Names::version_digits($version) . '-' . lc($module);
} ## end sub module_name

=head2 parse

See L<System::InvAndConf::Packages::Names::backends::FreeBSD/parse>.

    System::InvAndConf::Packages::Names::backends::Linux::Alpine->parse('py3-requests');
    # { language => 'python', language_version => undef, module => 'requests' }

=cut

sub parse {
	my ( $class, $name ) = @_;

	if ( $name =~ /\Aperl-(.+)\z/ ) {
		return { language => 'perl', language_version => undef, module => $1 };
	}
	if ( $name =~ /\Apy3-(.+)\z/ ) {
		return { language => 'python', language_version => undef, module => $1 };
	}
	if ( $name =~ /\Aphp([0-9])([0-9])-(.+)\z/ ) {
		return { language => 'php', language_version => $1 . '.' . $2, module => $3 };
	}

	return undef;
} ## end sub parse

1;
