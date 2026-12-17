package System::InvAndConf::Locale::Families;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;

=head1 NAME

System::InvAndConf::Locale::Families - how locales are set up on each distro family

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Locale::Families;

    my $how = System::InvAndConf::Locale::Families::lookup( 'linux', 'debian' );
    # { default_file => '/etc/default/locale', locale_gen => 1, ... }

=head1 DESCRIPTION

Where the default locale is set, and how locales are added and removed,
differ by distro family. C<%FAMILIES> holds this for each, keyed by the
family, as from L<System::InvAndConf::OSRelease/family>, and
C<$FREEBSD> for FreeBSD. A family left out gets the defaults, and is
added by adding it there. Each is a hash ref of...

- default_file :: Where the default locale is set. Default ::
C</etc/locale.conf>

- default_file_openrc :: Where it is set instead without systemd, if
that differs.

- export :: 1 if the default file is sourced by a shell, so its lines
need C<export>.

- locale_gen :: 1 if locales are made by C<locale-gen> from
C</etc/locale.gen>.

- locale_gen_package :: The package C<locale-gen> is in, named when it
is not installed.

- locales_all :: A file there if a package with every locale made is
installed, so none can be removed.

- any_name :: 1 if the libc takes any locale name, so none are added,
and a default is not checked against those there.

- add_why :: A sub given a locale name, giving why it can not be added.

- remove_why :: Why locales can not be removed.

=cut

our $FREEBSD = {
	default_file => '/etc/login.conf',
	add_why      => sub { 'not in /usr/share/locale' },
	remove_why   => 'the base system has them all, so one can not be removed',
};

our %FAMILIES = (
	debian => {
		default_file       => '/etc/default/locale',
		locale_gen         => 1,
		locale_gen_package => 'locales',
		locales_all        => '/var/lib/dpkg/info/locales-all.list',
	},
	arch   => { locale_gen          => 1 },
	gentoo => { default_file_openrc => '/etc/env.d/02locale', locale_gen => 1 },
	rhel   => {
		add_why => sub {
			'not installed, install glibc-langpack-'
				. ( $_[0] =~ /\A([a-z]+)/ ? $1 : $_[0] )
				. ' via System::InvAndConf::Packages::Config';
		},
		remove_why =>
			'each language is a glibc-langpack package, remove it via System::InvAndConf::Packages::Config',
	},
	suse => {
		add_why    => sub { 'not installed, install glibc-locale via System::InvAndConf::Packages::Config' },
		remove_why => 'glibc-locale has them all, so one can not be removed',
	},
	alpine => {
		default_file => '/etc/profile.d/locale.sh',
		export       => 1,
		any_name     => 1,
		remove_why   => 'musl takes any locale name, so there is nothing to remove',
	},
);

=head1 FUNCTIONS

=head2 lookup

Returns C<$FREEBSD> on FreeBSD, whatever the family, else the entry of
C<%FAMILIES> for the family, or an empty hash ref for one not there or
undef.

    lookup( 'freebsd', undef );    # { default_file => '/etc/login.conf', ... }
    lookup( 'linux',   'arch' );   # { locale_gen => 1 }
    lookup( 'linux',   undef );    # {}

=cut

sub lookup {
	my ( $os, $family ) = @_;

	return $FREEBSD if $os eq 'freebsd';

	return $FAMILIES{ $family // '' } // {};
}

1;
