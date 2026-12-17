package System::InvAndConf::Packages::Names::backends::Linux::Gentoo;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use parent 'System::InvAndConf::Packages::Names::backends::Linux';
use System::InvAndConf::Packages::Names qw();

=head1 NAME

System::InvAndConf::Packages::Names::backends::Linux::Gentoo - Gentoo package names of language modules

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

- perl :: C<dev-perl/JSON-XS>.

- python :: C<dev-python/requests>, built for every python in
C<PYTHON_TARGETS>, so any version is taken.

- php :: Refused, as extensions are USE flags of C<dev-lang/php>.

=head1 METHODS

=head2 module_name

See L<System::InvAndConf::Packages::Names::backends::FreeBSD/module_name>.

    System::InvAndConf::Packages::Names::backends::Linux::Gentoo->module_name( 'perl', 'JSON::XS' );
    # 'dev-perl/JSON-XS'

=cut

sub module_name {
	my ( $class, $language, $module ) = @_;

	if ( $language eq 'perl' ) {
		return 'dev-perl/' . System::InvAndConf::Packages::Names::perl_dist($module);
	}
	if ( $language eq 'python' ) {
		return 'dev-python/' . System::InvAndConf::Packages::Names::python_dist($module);
	}

	die( 'php extensions are USE flags of dev-lang/php on gentoo' . "\n" );
} ## end sub module_name

=head2 parse

See L<System::InvAndConf::Packages::Names::backends::FreeBSD/parse>.

    System::InvAndConf::Packages::Names::backends::Linux::Gentoo->parse('dev-perl/JSON-XS');
    # { language => 'perl', language_version => undef, module => 'JSON-XS' }

=cut

sub parse {
	my ( $class, $name ) = @_;

	if ( $name =~ m{\Adev-perl/(.+)\z} ) {
		return { language => 'perl', language_version => undef, module => $1 };
	}
	if ( $name =~ m{\Adev-python/(.+)\z} ) {
		return { language => 'python', language_version => undef, module => $1 };
	}

	return undef;
} ## end sub parse

1;
