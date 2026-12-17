package System::InvAndConf::Locale;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use parent                               qw(System::InvAndConf::Area);
use System::InvAndConf::Packages::Target qw();

=head1 NAME

System::InvAndConf::Locale - the default locale and the locales there, for Linux and FreeBSD

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Its config units, see System::InvAndConf/Extending.
our %AREA = ( configs => [ { key => 'locale', module => 'System::InvAndConf::Locale::Config' } ] );

# The inventory sections this area gives, by name, see
# System::InvAndConf/Sections.
our %SECTIONS = (
	locale => {
		path   => 'locale.default',
		oslvm  => { skipped_list => 'skipped_oslvm_locale', max => 50000 },
		fields => {
			lang   => 'text',
			vars   => 'hash',
			source => 'text',
		},
		# There is only ever the one.
		key => [],
		max => 1,
	},
	locales => {
		path   => 'locale.available',
		oslvm  => { skipped_list => 'skipped_oslvm_locale', max => 50000 },
		fields => { name         => 'text' },
		key    => ['name'],
	},
);

# The parts of the area, each a key of its tree, with the module and
# method that collects it, in the order they are collected.
our @PARTS = (
	{ key => 'default',   module => 'System::InvAndConf::Locale::Inventory::Default',   method => 'inventory' },
	{ key => 'available', module => 'System::InvAndConf::Locale::Inventory::Available', method => 'inventory' },
);

=head1 SYNOPSIS

    use System::InvAndConf::Locale;

    my $locale = System::InvAndConf::Locale->collect;
    # { default => { lang => 'en_US.UTF-8', source => '/etc/default/locale', vars => { LANG => 'en_US.UTF-8' } },
    #   available => [ { name => 'C' }, { name => 'C.UTF-8' }, { name => 'POSIX' }, { name => 'en_US.UTF-8' } ] }

    # a FreeBSD jail, by its root
    my $jail = System::InvAndConf::Locale->collect( os => 'freebsd', root => '/jails/www' );

=head1 DESCRIPTION

The entry point of the locale area, C<locale> in the report of
L<System::InvAndConf/collect>. Reads the default locale and which
locales are there, for an inventory. Setting them up is
L<System::InvAndConf::Locale::Config>, and
L<System::InvAndConf::Locale::Names> has locale names and comparing
them.

The parts are...

- default :: L<System::InvAndConf::Locale::Inventory::Default/inventory>,
the default locale, as the file setting it says. Skipped if the file
is reached through a symlink inside the root.

- available :: L<System::InvAndConf::Locale::Inventory::Available/inventory>,
the locales there, each a row. Skipped if they can not be told.

=head1 METHODS

=head2 collect

Inherited from L<System::InvAndConf::Area/collect>.
Collects the parts and returns the area's tree, a hash ref with a key
for each part collected, holding what its module gives. Takes the
options of L<System::InvAndConf::Area/collect_parts>, such as C<want>
and C<os>, and...

- root :: A FreeBSD jail's root, to read its locales instead of the
host's. Default :: the host

- family, systemd :: Which file holds the default locale on Linux, see
L<System::InvAndConf::Locale::Inventory::Default/collect>. Found for the
host, but needed to read another root.

A part that could not be collected is left out and its path put in
C<skipped> of C<collected>, if given.

    my $locale = System::InvAndConf::Locale->collect( want => ['locale.default'] );
    # { default => { lang => 'en_US.UTF-8', source => '/etc/default/locale', vars => { LANG => 'en_US.UTF-8' } } }

=cut

=head2 oslvm_options

Returns the options to collect both parts inside an OSLVM with, see
L<System::InvAndConf/OSLVMs>, C<os> and C<root> for a running jail whose
path is known and is not the host's own root, or undef for any other.

    System::InvAndConf::Locale->oslvm_options( { kind => 'jail', name => 'www', running => 1, path => '/jails/www' } );
    # { os => 'freebsd', root => '/jails/www' }

=cut

sub oslvm_options {
	my ( $class, $oslvm ) = @_;

	return undef if !$oslvm->{running} || ( $oslvm->{kind} // '' ) ne 'jail';
	my $path = $oslvm->{path} // '';
	return undef if $path eq '' || System::InvAndConf::Packages::Target::same_root($path);

	return { os => 'freebsd', root => $path };
}

1;
