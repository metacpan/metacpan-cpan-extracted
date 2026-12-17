package System::InvAndConf::Type;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                       qw(-no_match_vars);
use System::InvAndConf::OSRelease qw();
use System::InvAndConf::Util      qw();

=head1 NAME

System::InvAndConf::Type - base class for inventory types, picking their backend

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# $OSNAME to the OS part of a backend name.
our %OS_TYPES = ( linux => 'Linux', freebsd => 'FreeBSD' );

# Families, as from System::InvAndConf::OSRelease::family, to the distro
# part of a backend name, see @FAMILIES there.
our %FAMILIES = map { $_->{family} => $_->{backend} } @System::InvAndConf::OSRelease::FAMILIES;

# The families backend_variant has worked out, by OS and root, while this
# is a hash ref, which System::InvAndConf's collect makes it for as long
# as it runs, so os-release is read once a collect, not once a type.
# Undef otherwise, so nothing is kept between calls.
our $FAMILIES_FOUND;

=head1 SYNOPSIS

    package System::InvAndConf::CPU::Inventory::CPUs;
    use parent 'System::InvAndConf::Type';

    # then
    my $cpus    = System::InvAndConf::CPU::Inventory::CPUs->collect;
    my $backend = System::InvAndConf::CPU::Inventory::CPUs->backend;    # 'System::InvAndConf::CPU::Inventory::CPUs::backends::Linux'

=head1 DESCRIPTION

Each inventory type, such as L<System::InvAndConf::CPU::Inventory::CPUs>, is a subclass
of this, as is anything else picking a backend by OS, such as
L<System::InvAndConf::Services>. Collecting is done by its backend,
C<$type::backends::$os_type::$variant>, where the variant is the
distro unless L</backend_variant> says otherwise. A variant backend is
only needed where the type differs by variant.

The most specific backend that exists is used, so on Ubuntu,
C<System::InvAndConf::Host::Inventory::Host> tries
C<System::InvAndConf::Host::Inventory::Host::backends::Linux::Debian> and then
C<System::InvAndConf::Host::Inventory::Host::backends::Linux>. A variant backend
subclasses its OS one, overriding only what differs. So another distro
can add a backend for a type here by putting it at that name.

Backends are classes whose methods are called as class methods. Every
backend has C<collect>, taking the same options as L</collect>.

Make a type when Linux and FreeBSD share no code for something, as
with L<System::InvAndConf::CPU::Inventory::Power>, which reads sysfs on
one and sysctls on the other. When most of the code is shared and one OS
only adds or swaps a small piece, the part handles both in its own
C<collect>, as L<System::InvAndConf::Boot::Inventory::Loader> does. When
the code is the same on both, as for
L<System::InvAndConf::Memory::Inventory::Memory>, it needs neither.

=head1 METHODS

=head2 backend

Returns the name of the backend class to use, loaded. Dies if the OS is
not supported or there is no backend for it.

- missing_ok :: 1 to return undef rather than die when an OS that is
supported has no backend, as L</collect> does. Default :: 0

- os :: The OS, as C<$OSNAME>. Default :: C<$OSNAME>

- family :: The distro family, as from
L<System::InvAndConf::OSRelease/family>, or undef for none. Default ::
worked out from this system's os-release

    my $backend = System::InvAndConf::Host::Inventory::Host->backend( os => 'linux', family => 'rhel' );
    # 'System::InvAndConf::Host::Inventory::Host::backends::Linux::RHEL'

=cut

sub backend {
	my ( $class, %opts ) = @_;

	my $os      = $opts{os} // $OSNAME;
	my $os_type = $OS_TYPES{$os};
	die( $class . ' is not supported on ' . $os . "\n" ) if !defined($os_type);

	my @candidates = ( $class . '::backends::' . $os_type );
	my $variant    = $class->backend_variant( %opts, os => $os );
	unshift( @candidates, $candidates[0] . '::' . $variant ) if defined($variant);
	foreach my $candidate (@candidates) {
		return $candidate if System::InvAndConf::Util::load_module( $candidate, missing_ok => 1 );
	}

	return undef if $opts{missing_ok};
	die( $class . ' has no backend for ' . $os_type . "\n" );
} ## end sub backend

=head2 backend_variant

Returns the part of the backend name after the OS, such as C<Debian>,
or undef for none. Called by L</backend> with its options, C<os> always
set, so a subclass can override it to pick its backend by something
other than the distro, or by nothing past the OS.

By default it is the distro, from C<family> as for L</backend>, as
named in C<%FAMILIES>, or undef if it is not one there. Worked out
from os-release, it is kept for the rest of a
L<System::InvAndConf/collect>, so is read once for all its types.

A type with nothing differing by distro needs to say nothing, as
without a backend for the variant the one for the OS is used.

    # a type handled the same on every distro
    sub backend_variant { return undef }

    # one picked by init system, as System::InvAndConf::Services does
    sub backend_variant {
        my ( $class, %opts ) = @_;
        return $opts{os} eq 'linux' ? $INITS{ detect_init() // '' } : undef;
    }

=cut

sub backend_variant {
	my ( $class, %opts ) = @_;

	my $family;
	my $kept_as = $opts{os} . "\0" . ( $System::InvAndConf::Util::ROOT // '' );
	if ( exists( $opts{family} ) ) {
		$family = $opts{family};
	} elsif ( $FAMILIES_FOUND && exists( $FAMILIES_FOUND->{$kept_as} ) ) {
		$family = $FAMILIES_FOUND->{$kept_as};
	} else {
		$family = System::InvAndConf::OSRelease::family( $opts{os}, System::InvAndConf::OSRelease::read_os_release() );
		$FAMILIES_FOUND->{$kept_as} = $family if $FAMILIES_FOUND;
	}
	return undef if !defined($family);

	return $FAMILIES{$family};
} ## end sub backend_variant

=head2 collect

Collects this type via its backend. What is returned depends on the
type, see its docs. Returns undef if there is nothing to go by, such as
for memory modules without dmidecode, or if the type has no backend for
the OS, so a type only for Linux needs no FreeBSD backend and is
skipped there. Dies if a source that is there fails, or the OS is not
supported.

Takes the options of L</backend>, which are passed on to the backend
along with any others.

    my $cpus = System::InvAndConf::CPU::Inventory::CPUs->collect;

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $backend = $class->backend( %opts, missing_ok => 1 );
	return undef if !defined($backend);

	return $backend->collect(%opts);
} ## end sub collect

1;
