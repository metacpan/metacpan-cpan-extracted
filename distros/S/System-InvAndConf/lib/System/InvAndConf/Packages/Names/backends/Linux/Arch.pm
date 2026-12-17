package System::InvAndConf::Packages::Names::backends::Linux::Arch;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use parent 'System::InvAndConf::Packages::Names::backends::Linux';
use System::InvAndConf::Packages::Names qw();

=head1 NAME

System::InvAndConf::Packages::Names::backends::Linux::Arch - Arch package names of language modules

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Arch has one python and one php, so neither is versioned.

- perl :: C<perl-json-xs>.

- python :: C<python-requests>.

- php :: C<php-intl>.

=head1 METHODS

=head2 module_name

See L<System::InvAndConf::Packages::Names::backends::FreeBSD/module_name>.

    System::InvAndConf::Packages::Names::backends::Linux::Arch->module_name( 'perl', 'JSON::XS' );
    # 'perl-json-xs'

=cut

sub module_name {
	my ( $class, $language, $module, $version, $default ) = @_;

	if ( $language eq 'perl' ) {
		return 'perl-' . lc( System::InvAndConf::Packages::Names::perl_dist($module) );
	}
	System::InvAndConf::Packages::Names::same_version( $language, $version, $default, 'arch' );
	if ( $language eq 'python' ) {
		return 'python-' . System::InvAndConf::Packages::Names::python_dist($module);
	}

	return 'php-' . lc($module);
} ## end sub module_name

=head2 parse

See L<System::InvAndConf::Packages::Names::backends::FreeBSD/parse>.

    System::InvAndConf::Packages::Names::backends::Linux::Arch->parse('python-requests');
    # { language => 'python', language_version => undef, module => 'requests' }

=cut

sub parse {
	my ( $class, $name ) = @_;

	if ( $name =~ /\Aperl-(.+)\z/ ) {
		return { language => 'perl', language_version => undef, module => $1 };
	}
	if ( $name =~ /\Apython-(.+)\z/ ) {
		return { language => 'python', language_version => undef, module => $1 };
	}
	if ( $name =~ /\Aphp-(.+)\z/ ) {
		return { language => 'php', language_version => undef, module => $1 };
	}

	return undef;
} ## end sub parse

1;
