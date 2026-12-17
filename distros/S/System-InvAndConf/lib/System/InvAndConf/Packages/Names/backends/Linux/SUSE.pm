package System::InvAndConf::Packages::Names::backends::Linux::SUSE;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use parent 'System::InvAndConf::Packages::Names::backends::Linux';
use System::InvAndConf::Packages::Names qw();

=head1 NAME

System::InvAndConf::Packages::Names::backends::Linux::SUSE - openSUSE and SLES package names of language modules

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

- perl :: C<perl-JSON-XS>.

- python :: C<python311-requests>, flavored by version, and
C<python3-requests> for 3.6, Leap 15's own.

- php :: C<php8-intl>, only the major version being in the name.

=head1 METHODS

=head2 module_name

See L<System::InvAndConf::Packages::Names::backends::FreeBSD/module_name>.

    System::InvAndConf::Packages::Names::backends::Linux::SUSE->module_name( 'python', 'requests', '3.11' );
    # 'python311-requests'

=cut

sub module_name {
	my ( $class, $language, $module, $version ) = @_;

	if ( $language eq 'perl' ) {
		return 'perl-' . System::InvAndConf::Packages::Names::perl_dist($module);
	}
	if ( $language eq 'php' ) {
		die( 'version "' . $version . '" is not like 8.3' . "\n" ) if $version !~ /\A([0-9]+)/;
		return 'php' . $1 . '-' . lc($module);
	}
	my $dist   = System::InvAndConf::Packages::Names::python_dist($module);
	my $digits = System::InvAndConf::Packages::Names::version_digits($version);
	return 'python3-' . $dist if $version eq '3.6';

	return 'python' . $digits . '-' . $dist;
} ## end sub module_name

=head2 parse

See L<System::InvAndConf::Packages::Names::backends::FreeBSD/parse>.
php's version is only its major one, such as C<8>.

    System::InvAndConf::Packages::Names::backends::Linux::SUSE->parse('php8-intl');
    # { language => 'php', language_version => '8', module => 'intl' }

=cut

sub parse {
	my ( $class, $name ) = @_;

	if ( $name =~ /\Aperl-(.+)\z/ ) {
		return { language => 'perl', language_version => undef, module => $1 };
	}
	if ( $name =~ /\Apython3-(.+)\z/ ) {
		return { language => 'python', language_version => '3.6', module => $1 };
	}
	if ( $name =~ /\Apython([0-9])([0-9]+)-(.+)\z/ ) {
		return { language => 'python', language_version => $1 . '.' . $2, module => $3 };
	}
	if ( $name =~ /\Aphp([0-9])-(.+)\z/ ) {
		return { language => 'php', language_version => $1, module => $2 };
	}

	return undef;
} ## end sub parse

1;
