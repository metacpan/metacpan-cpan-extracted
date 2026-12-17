package System::InvAndConf::Packages::Inventory::Installed;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Type';

=head1 NAME

System::InvAndConf::Packages::Inventory::Installed - installed packages

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Packages::Inventory::Installed;

    my $packages = System::InvAndConf::Packages::Inventory::Installed->collect;
    my $packages = System::InvAndConf::Packages::Inventory::Installed->collect( target => { root => '/proc/1234/root' } );
    my $packages = System::InvAndConf::Packages::Inventory::Installed->collect( target => { jail => 'www', root => '/jails/www' } );

=head1 DESCRIPTION

Collects an array ref of the installed packages, as hash refs, or undef
if they can not be listed, such as when there is no backend for the
family or its tool is not installed. Fields that are not known are
undef.

- name :: The package name. On Gentoo, C<category/name>.

- version :: The version, with any epoch.

- arch :: Such as C<amd64>, C<x86_64>, or C<FreeBSD:14:amd64>.

- origin :: The port origin, or the source package.

- manager :: What manages it, C<pkg>, C<dpkg>, C<rpm>, C<pacman>,
C<apk>, or C<portage>.

- repo :: The repo it came from, as the package manager names it, such
as C<FreeBSD>, C<baseos>, C<deb.debian.org/debian trixie/main>, or
C<core>. Undef where it is not known, as for one installed from a file,
one whose version is no longer in any repo, or on Alpine and OpenWrt, where apk
does not record it. Each backend says where it gets it.

- automatic :: 1 if it was only installed as a dependency, 0 if it was
asked for by name, undef where that can not be told.

- language, language_version, module :: Only on packages of perl, python,
or php modules, which language, the version in the name, undef if it has
none, and the module, lower cased, as from
L<System::InvAndConf::Packages::Names/parse>, so C<py311-requests> is
python 3.11 C<requests>.

Every backend can do the host and a C<root>. FreeBSD can do a C<jail>
too.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Packages::Inventory::Installed::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Packages::Inventory::Installed::backends::Linux>, which knows
none, with
L<System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Debian>,
L<System::InvAndConf::Packages::Inventory::Installed::backends::Linux::RHEL>,
L<System::InvAndConf::Packages::Inventory::Installed::backends::Linux::SUSE>,
L<System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Arch>,
L<System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Alpine>,
L<System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Gentoo>, and
L<System::InvAndConf::Packages::Inventory::Installed::backends::Linux::OpenWrt>.

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Packages::Type/collect>. Each package of a
language module is marked as from
L<System::InvAndConf::Packages::Names/annotate>.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $packages = $class->SUPER::collect(%opts);
	return undef if !defined($packages);
	require System::InvAndConf::Packages::Names;
	System::InvAndConf::Packages::Names->annotate( $packages, %opts );

	return $packages;
} ## end sub collect

=head2 inventory

Returns the installed packages as the rows of an inventory, as
C<packages.installed> of the report, taking the same options as
L</collect>. Each row is what L</collect> gives plus C<update_version>,
the version a pending update would bring...

- '' :: None is pending.

- unknown :: One is, but the tool does not say to what.

- undef :: Updates can not be told, as when C<packages.updates> is not
in C<collected>, the report so far.

Returns undef if the packages can not be listed.

    my $installed = System::InvAndConf::Packages::Inventory::Installed->inventory( collected => $report );
    # [ { name => 'curl', version => '8.9.0', update_version => '8.9.1', ... }, ... ]

=cut

sub inventory {
	my ( $class, %opts ) = @_;

	my $packages = $class->collect(%opts) // return undef;

	my $updates = System::InvAndConf::Area::found( $opts{collected}, 'packages.updates' );
	my %new_version;
	foreach my $update ( @{ $updates // [] } ) {
		$new_version{ $update->{name} } = $update->{new_version} // 'unknown' if defined( $update->{name} );
	}
	foreach my $package ( @{$packages} ) {
		$package->{update_version} = undef;
		next if !defined($updates);
		$package->{update_version} = $new_version{ $package->{name} // '' } // '';
	}

	return $packages;
} ## end sub inventory

=head2 versions

Turns an array ref of packages into a hash ref of names to versions.

    System::InvAndConf::Packages::Inventory::Installed->versions($packages);    # { openssl => '3.5.1-1', ... }

=cut

sub versions {
	my ( $class, $packages ) = @_;

	my %versions;
	if ( defined($packages) ) {
		foreach my $package ( @{$packages} ) {
			$versions{ $package->{name} } = $package->{version};
		}
	}

	return \%versions;
} ## end sub versions

=head2 aliases

Turns an array ref of packages into a hash ref of every name the package
manager of a family takes for one, to an array ref of the names of those
it is, as listed, sorted. Each name is its own. Debian's apt also takes
C<name:arch>, such as C<libssl3t64:amd64>, and Gentoo's emerge a name
without its category, such as C<openssl> for C<dev-libs/openssl>, which
may be more than one, in different categories.

    System::InvAndConf::Packages::Inventory::Installed->aliases( $packages, 'gentoo' );
    # { 'dev-libs/openssl' => ['dev-libs/openssl'], openssl => ['dev-libs/openssl'], ... }

=cut

sub aliases {
	my ( $class, $packages, $family ) = @_;

	$family //= '';
	my %names_of;
	foreach my $package ( @{ $packages // [] } ) {
		my $name     = $package->{name};
		my @taken_as = ($name);
		if ( $family eq 'debian' && defined( $package->{arch} ) ) {
			push( @taken_as, $name . ':' . $package->{arch} );
		}
		if ( $family eq 'gentoo' && $name =~ m{\A[^/]+/(.+)\z} ) {
			push( @taken_as, $1 );
		}
		foreach my $alias (@taken_as) {
			$names_of{$alias}{$name} = 1;
		}
	} ## end foreach my $package ( @{ $packages // [] } )

	return { map { $_ => [ sort( keys( %{ $names_of{$_} } ) ) ] } keys(%names_of) };
} ## end sub aliases

1;
