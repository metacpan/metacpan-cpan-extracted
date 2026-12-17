package System::InvAndConf::Locale::Inventory::Available;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                           qw(-no_match_vars);
use System::InvAndConf::Util          qw();
use System::InvAndConf::Locale::Names qw();

=head1 NAME

System::InvAndConf::Locale::Inventory::Available - the locales a system has

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where FreeBSD keeps its locales.
our $FREEBSD_LOCALES = '/usr/share/locale';

=head1 SYNOPSIS

    use System::InvAndConf::Locale::Inventory::Available;

    my $locales = System::InvAndConf::Locale::Inventory::Available->collect;
    # [ 'C', 'C.UTF-8', 'POSIX', 'en_US.UTF-8' ]

=head1 DESCRIPTION

- Linux :: C<locale -a>, its names via
L<System::InvAndConf::Locale::Names/normalize>, so C<en_US.utf8> is
C<en_US.UTF-8>. Only the host.

- FreeBSD :: The dirs of C</usr/share/locale> with an C<LC_CTYPE>, plus
C<C> and C<POSIX>, so a jail's root can be read without running
anything in it.

=head1 METHODS

=head2 collect

Returns a sorted array ref of the locale names, or undef if they can not
be told, such as without C<locale>, or a Linux root.

Takes C<os>, as C<$OSNAME>, defaulting to this system's, and C<root>, a
jail's root, for FreeBSD.

    my $locales = System::InvAndConf::Locale::Inventory::Available->collect( os => 'freebsd', root => '/jails/www' );

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $os   = $opts{os}   // $OSNAME;
	my $root = $opts{root} // '';

	if ( $os eq 'freebsd' ) {
		my $dir = System::InvAndConf::Util::under_root( $root, $FREEBSD_LOCALES );
		return undef if !defined($dir);
		my $dh;
		return undef if !opendir( $dh, $dir );
		my @names = ( 'C', 'POSIX' );
		foreach my $entry ( readdir($dh) ) {
			next                   if $entry =~ /\A\./ || !System::InvAndConf::Locale::Names::valid($entry);
			push( @names, $entry ) if -e $dir . '/' . $entry . '/LC_CTYPE';
		}
		closedir($dh);
		return unique(@names);
	} ## end if ( $os eq 'freebsd' )

	return undef if $root ne '' || $System::InvAndConf::Util::ROOT ne '';
	my $output = System::InvAndConf::Util::run_command( 'locale', '-a' );
	return undef if !defined($output);

	return parse_locale_a($output);
} ## end sub collect

=head2 inventory

Returns the locales there as the rows of an inventory, an array ref of
hash refs of C<name>, from what L</collect> gives, taking the same
options. Returns undef if they can not be told.

    my $locales = System::InvAndConf::Locale::Inventory::Available->inventory;
    # [ { name => 'C' }, { name => 'C.UTF-8' }, { name => 'en_US.UTF-8' } ]

=cut

sub inventory {
	my ( $class, %opts ) = @_;

	my $names = $class->collect(%opts) // return undef;

	return [ map { { name => $_ } } @{$names} ];
}

=head1 FUNCTIONS

=head2 parse_locale_a

Parses C<locale -a>, a name a line. Returns a sorted array ref of them
normalized, those not valid names left out.

    parse_locale_a("C\nC.utf8\nen_US.utf8\nPOSIX\n");    # [ 'C', 'C.UTF-8', 'POSIX', 'en_US.UTF-8' ]

=cut

sub parse_locale_a {
	my ($text) = @_;

	my @names;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		$line =~ s/\A\s+|\s+\z//g;
		push( @names, System::InvAndConf::Locale::Names::normalize($line) )
			if System::InvAndConf::Locale::Names::valid($line);
	}

	return unique(@names);
} ## end sub parse_locale_a

=head2 unique

Returns a sorted array ref of names, those the same locale as one before
dropped.

    unique( 'en_US.UTF-8', 'en_US.utf8' );    # [ 'en_US.UTF-8' ]

=cut

sub unique {
	my (@names) = @_;

	my %seen;
	my @kept;
	foreach my $name (@names) {
		next if $seen{ System::InvAndConf::Locale::Names::key($name) }++;
		push( @kept, $name );
	}

	return [ sort(@kept) ];
} ## end sub unique

1;
