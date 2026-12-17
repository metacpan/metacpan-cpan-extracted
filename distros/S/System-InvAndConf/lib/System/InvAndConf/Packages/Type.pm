package System::InvAndConf::Packages::Type;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Type';
use System::InvAndConf::Packages::Target qw();
use System::InvAndConf::Target           qw();

=head1 NAME

System::InvAndConf::Packages::Type - base class for package types, picking their backend by target

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    package System::InvAndConf::Packages::Inventory::Installed;
    use parent 'System::InvAndConf::Packages::Type';

    # then
    my $packages = System::InvAndConf::Packages::Inventory::Installed->collect( target => { root => '/proc/1234/root' } );

=head1 DESCRIPTION

Like L<System::InvAndConf::Type>, picking
C<$type::backends::$os_type::$distro>, the most specific that exists,
except the family goes by the C<target>, see
L<System::InvAndConf::Packages::Target>. So an Alpine container's root is listed by
the Alpine backend even on a Debian host.

=head1 METHODS

=head2 backend

Returns the backend class name, loaded. Takes the options of
L<System::InvAndConf::Type/backend>, plus C<target>. A C<family> given
wins over the target's.

    System::InvAndConf::Packages::Inventory::Installed->backend( target => { root => '/proc/1234/root' } );
    # 'System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Alpine'

=cut

sub backend {
	my ( $class, %opts ) = @_;

	if ( !exists( $opts{family} ) ) {
		$opts{family}
			= System::InvAndConf::Packages::Target::family(
				System::InvAndConf::Target::normalize( $opts{target}, qw(root jail) ),
				$opts{os} // $OSNAME );
	}

	return $class->SUPER::backend(%opts);
} ## end sub backend

=head2 collect

Collects via the backend, which gets the options with C<target>
normalized. See each type for what it returns. Returns undef if the
type has no backend for the OS, as L<System::InvAndConf::Type/collect>
does.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	$opts{target} = System::InvAndConf::Target::normalize( $opts{target}, qw(root jail) );

	return $class->SUPER::collect(%opts);
}

1;
