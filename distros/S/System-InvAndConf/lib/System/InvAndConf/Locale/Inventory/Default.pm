package System::InvAndConf::Locale::Inventory::Default;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                              qw(-no_match_vars);
use File::Slurp                          qw(read_file);
use System::InvAndConf::Util             qw();
use System::InvAndConf::OSRelease        qw();
use System::InvAndConf::Locale::Names    qw();
use System::InvAndConf::Locale::Families qw();

=head1 NAME

System::InvAndConf::Locale::Inventory::Default - the default locale, as the file setting it says

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Locale::Inventory::Default;

    my $default = System::InvAndConf::Locale::Inventory::Default->collect( family => 'debian' );
    # { source => '/etc/default/locale', vars => { LANG => 'en_US.UTF-8' } }

=head1 DESCRIPTION

Reads the file the default locale is set in, which by OS and distro is...

- FreeBSD :: The C<default> class of C</etc/login.conf>, its C<lang>
and the C<LC_*> and C<LANGUAGE> of its C<setenv>.

- Debian and Ubuntu :: C</etc/default/locale>, which C<localectl>
writes there too.

- Gentoo without systemd :: C</etc/env.d/02locale>.

- Alpine :: C</etc/profile.d/locale.sh>.

- The rest :: C</etc/locale.conf>.

Only C<LANG>, the C<LC_*> categories but C<LC_ALL>, and C<LANGUAGE>
are read, see L<System::InvAndConf::Locale::Names>. Alpine's
C<${LANG:-C.UTF-8}> is read as its value.

Paths go through L<System::InvAndConf::Util/under_root>, so a jail's
root may be given, and a file reached through a symlink inside it is not
read.

=head1 METHODS

=head2 collect

Returns a hash ref of...

- source :: The file read, under the root.

- vars :: Hash ref of the variables it sets, empty if none or it is not
there.

- error :: Set if it could not be read for being reached through a
symlink inside the root.

Takes...

- os :: As C<$OSNAME>. Default :: C<$OSNAME>

- family :: The distro family, as from
L<System::InvAndConf::OSRelease/family>, for Linux. Default :: the
host's, if no C<root>

- systemd :: True if systemd runs, for Gentoo. Default :: if
C</run/systemd/system> is there, if no C<root>

- root :: A jail's root, for FreeBSD. Default :: the host

    my $default = System::InvAndConf::Locale::Inventory::Default->collect( os => 'freebsd', root => '/jails/www' );

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $os      = $opts{os} // $OSNAME;
	my $family  = $opts{family};
	my $systemd = $opts{systemd};
	if ( $os eq 'linux' && ( $opts{root} // '' ) eq '' ) {
		$family  //= System::InvAndConf::OSRelease::family( $os, System::InvAndConf::OSRelease::read_os_release() );
		$systemd //= ( -d System::InvAndConf::Util::root_path('/run/systemd/system') ) ? 1 : 0;
	}
	my $source = default_file( $os, $family, $systemd );
	my $path   = System::InvAndConf::Util::under_root( $opts{root}, $source );
	if ( !defined($path) ) {
		return { source => $source, vars => {}, error => $source . ' is reached through a symlink inside the root' };
	}
	my $text = read_file( $path, binmode => ':raw', err_mode => 'quiet' );

	return { source => $source, vars => ( $os eq 'freebsd' ? parse_login_conf($text) : parse_env($text) ) };
} ## end sub collect

=head2 inventory

Returns the default locale as the one row of an inventory, what
L</collect> gives, taking the same options, with C<lang>, its C<LANG>,
undef if not set. A file not there or that can not be read gives empty
C<vars> and undef C<lang>. Dies, with why, if the file is reached
through a symlink inside the root.

    my $default = System::InvAndConf::Locale::Inventory::Default->inventory;
    # { lang => 'en_US.UTF-8', source => '/etc/default/locale', vars => { LANG => 'en_US.UTF-8' } }

=cut

sub inventory {
	my ( $class, %opts ) = @_;

	my $default = $class->collect(%opts);
	die( $default->{error} . "\n" ) if defined( $default->{error} );

	return { %{$default}, lang => $default->{vars}{LANG} };
}

=head1 FUNCTIONS

=head2 default_file

Returns the file the default locale is set in, see L</DESCRIPTION>,
as C<default_file> and C<default_file_openrc> of
L<System::InvAndConf::Locale::Families> say.

    default_file( 'linux', 'gentoo', 0 );    # '/etc/env.d/02locale'

=cut

sub default_file {
	my ( $os, $family, $systemd ) = @_;

	my $how = System::InvAndConf::Locale::Families::lookup( $os, $family );
	return $how->{default_file_openrc} if defined( $how->{default_file_openrc} ) && !$systemd;

	return $how->{default_file} // '/etc/locale.conf';
}

=head2 parse_env

Parses C<NAME=value> lines, with or without C<export>, into a hash ref
of the locale variables set, quotes taken off, a C<${NAME:-value}>
being its value. A later line wins.

    parse_env(qq{LANG="en_US.UTF-8"\nexport LC_TIME=\${LC_TIME:-en_GB.UTF-8}\n});
    # { LANG => 'en_US.UTF-8', LC_TIME => 'en_GB.UTF-8' }

=cut

sub parse_env {
	my ($text) = @_;

	my %vars;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ /\A\s*(?:export\s+)?([A-Z_]+)=(.*?)\s*\z/;
		my ( $name, $value ) = ( $1, $2 );
		next if !$System::InvAndConf::Locale::Names::VARS{$name};
		$value =~ s/\A(["'])(.*)\1\z/$2/;
		$value = $1 if $value =~ /\A\$\{[A-Z_]+:?-(.*)\}\z/;
		if ( $value eq '' ) {
			delete( $vars{$name} );
			next;
		}
		$vars{$name} = $value;
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \%vars;
} ## end sub parse_env

=head2 parse_login_conf

Parses the C<default> class of a C<login.conf> into a hash ref of the
locale variables it sets, C<LANG> from C<lang>, and those in C<setenv>,
which win over C<lang>, as login sets them after it. As with
C<getcap(3)>, only the first of a capability counts.

    parse_login_conf("default:\\\n\t:setenv=BLOCKSIZE=K,LC_TIME=en_GB.UTF-8:\\\n\t:lang=en_US.UTF-8:\n");
    # { LANG => 'en_US.UTF-8', LC_TIME => 'en_GB.UTF-8' }

=cut

sub parse_login_conf {
	my ($text) = @_;

	my $entry = login_conf_entry( $text, 'default' );
	return {} if !defined($entry);

	my %vars;
	my %seen;
	foreach my $cap ( @{ $entry->{caps} } ) {
		next                          if $seen{ $cap->{name} }++;
		next                          if !defined( $cap->{value} );
		$vars{LANG} //= $cap->{value} if $cap->{name} eq 'lang' && $cap->{value} ne '';
		next                          if $cap->{name} ne 'setenv';
		foreach my $setting ( split_setenv( $cap->{value} ) ) {
			next           if $setting !~ /\A([A-Z_]+)=(.+)\z/;
			$vars{$1} = $2 if $System::InvAndConf::Locale::Names::VARS{$1};
		}
	} ## end foreach my $cap ( @{ $entry->{caps} } )

	return \%vars;
} ## end sub parse_login_conf

=head2 login_conf_entry

Finds a class in a C<login.conf>. Returns undef if it is not there, else
a hash ref of...

- lines :: Array ref of every line of the file, without newlines.

- first, last :: The indexes of the class's first and last lines, its
continuation lines ending in C<\>.

- caps :: Array ref of hash refs of its capabilities in order, of
C<line>, the index of the line it is on, C<field>, as written, C<name>,
and C<value>, undef for a boolean.

    my $entry = login_conf_entry( $text, 'default' );

=cut

sub login_conf_entry {
	my ( $text, $class ) = @_;

	my @lines = split( /\n/, $text // '', -1 );
	pop(@lines) if @lines && $lines[-1] eq '';

	my $first;
	my $continued = 0;
	foreach my $index ( 0 .. $#lines ) {
		my $line   = $lines[$index];
		my $starts = !$continued && $line !~ /\A\s*(?:#|\z)/;
		$continued = $line =~ /\\\z/ ? 1 : 0;
		next if !$starts;
		my ($names) = $line =~ /\A([^:]*)/;
		if ( grep { $_ eq $class } split( /\|/, $names ) ) {
			$first = $index;
			last;
		}
	} ## end foreach my $index ( 0 .. $#lines )
	return undef if !defined($first);

	my $last = $first;
	$last++ while $last < $#lines && $lines[$last] =~ /\\\z/;

	my @caps;
	foreach my $index ( $first .. $last ) {
		my $line = $lines[$index];
		$line =~ s/\\\z//;
		$line =~ s/\A[^:]*// if $index == $first;
		foreach my $field ( split( /(?<!\\):/, $line ) ) {
			next if $field =~ /\A\s*\z/;
			next if $field !~ /\A\s*([^=#@\s]+)(?:[=#](.*))?/;
			push( @caps, { line => $index, field => $field, name => $1, value => $2 } );
		}
	} ## end foreach my $index ( $first .. $last )

	return { lines => \@lines, first => $first, last => $last, caps => \@caps };
} ## end sub login_conf_entry

=head2 split_setenv

Splits a C<setenv> value on the commas not escaped with C<\>.

    split_setenv('BLOCKSIZE=K,MAIL=/var/mail/$');    # ( 'BLOCKSIZE=K', 'MAIL=/var/mail/$' )

=cut

sub split_setenv {
	my ($value) = @_;

	return grep { $_ ne '' } split( /(?<!\\),/, $value // '' );
}

1;
