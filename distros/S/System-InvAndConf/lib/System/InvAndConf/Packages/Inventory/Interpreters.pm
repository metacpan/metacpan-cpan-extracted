package System::InvAndConf::Packages::Inventory::Interpreters;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Cwd     qw();
use File::Spec;
use System::InvAndConf::Util   qw();
use System::InvAndConf::Target qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Interpreters - what perl, python3, python, and php point to

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The commands looked for, in order, and their languages.
our @COMMANDS = ( [ perl => 'perl' ], [ python3 => 'python' ], [ python => 'python' ], [ php => 'php' ], );

# The code each language's version is printed with, as the args after
# the command.
our %VERSION_ARGS = (
	perl   => [ '-e', 'printf("%vd\n", $^V)' ],
	python => [ '-c', 'import sys; print("%d.%d.%d" % tuple(sys.version_info[:3]))' ],
	php    => [ '-n', '-r', 'echo PHP_VERSION, "\n";' ],
);

# Where the commands are looked for under a root, which can not be
# searched by running anything.
our @ROOT_DIRS = qw(/usr/local/bin /usr/bin /bin);

=head1 SYNOPSIS

    use System::InvAndConf::Packages::Inventory::Interpreters;

    my $interpreters = System::InvAndConf::Packages::Inventory::Interpreters->collect;
    # [ { name => 'python3', path => '/usr/local/bin/python3', target => '/usr/local/bin/python3.11',
    #     version => '3.11.13', language => 'python', language_version => '3.11' }, ... ]

=head1 DESCRIPTION

Finds C<perl>, C<python3>, C<python>, and C<php> in the PATH of a
target, follows their symlinks, through C</etc/alternatives> and the
like, to the file they run, and asks each its version. That is what an
OS, its alternatives system, or its admin made the default, which is the
version language modules are installed for when none is given. See
L<System::InvAndConf::Packages::Names>.

A python that is 2.x is left out. A php version is asked for with C<-n>,
so a broken extension in php.ini can not break it.

- host :: As is.

- jail :: Via C<jexec>, as the jail sees its own files.

- root :: Its files are looked for in C</usr/local/bin>, C</usr/bin>, and
C</bin> under it and their symlinks followed within it, but nothing is
run, so the version is only what the file's name says, such as 3.11 for
C<python3.11>, and undef if it says none.

=head1 METHODS

=head2 collect

Returns an array ref of hash refs, one per command found, of...

- name :: The command, C<perl>, C<python3>, C<python>, or C<php>.

- path :: Where it was found.

- target :: The file it runs, with symlinks followed.

- version :: Its full version, such as C<3.11.13>, or undef.

- language :: C<perl>, C<python>, or C<php>.

- language_version :: The C<X.Y> of the version, such as C<3.11>.

Takes C<target>, see L<System::InvAndConf::Packages::Target>, and C<os>.
Returns undef for a jail off FreeBSD.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $target = System::InvAndConf::Target::normalize( $opts{target}, qw(root jail) );
	my $os     = $opts{os} // $OSNAME;
	return undef if defined( $target->{jail} ) && $os ne 'freebsd';

	my @interpreters;
	foreach my $command (@COMMANDS) {
		my ( $name, $language ) = @{$command};
		my $found;
		if ( defined( $target->{jail} ) ) {
			$found = _in_jail( $target->{jail}, $name, $language );
		} elsif ( defined( $target->{root} ) ) {
			$found = _in_root( $target->{root}, $name );
		} else {
			$found = _on_host( $name, $language );
		}
		next if !defined($found);
		$found->{name}             = $name;
		$found->{language}         = $language;
		$found->{language_version} = language_version( $found->{version} );
		if ( !defined( $found->{version} ) ) {
			$found->{language_version} = version_from_name( $found->{target} );
		}
		next if $language eq 'python' && ( $found->{language_version} // '' ) =~ /\A2\./;
		push( @interpreters, $found );
	} ## end foreach my $command (@COMMANDS)

	return \@interpreters;
} ## end sub collect

=head1 FUNCTIONS

=head2 language_version

Gives the C<X.Y> of a version, or undef.

    language_version('3.11.13');    # '3.11'

=cut

sub language_version {
	my ($version) = @_;

	return undef if !defined($version) || $version !~ /\A([0-9]+)\.([0-9]+)/;

	return $1 . '.' . $2;
}

=head2 version_from_name

Gives the C<X.Y> a file's name says, for one that can not be run, or
undef. C<perl5.40.1> and C<python3.11> both say.

    version_from_name('/usr/bin/php8.3');    # '8.3'

=cut

sub version_from_name {
	my ($path) = @_;

	return undef if !defined($path);
	my $base = ( File::Spec->splitpath($path) )[2];
	return undef if $base !~ /\A(?:perl|python|php)([0-9]+)\.([0-9]+)/;

	return $1 . '.' . $2;
}

=head2 parse_version

Takes the output of a version command and gives the version, the first
line if it looks like one, else undef.

    parse_version("5.40.1\n");    # '5.40.1'

=cut

sub parse_version {
	my ($output) = @_;

	return undef if !defined($output);
	my ($line) = split( /\n/, $output );
	return undef if !defined($line);
	$line                 =~ s/\A\s+//;
	$line                 =~ s/\s+\z//;
	return undef if $line !~ /\A[0-9]+\.[0-9]+(?:\.[0-9]+)?\z/;

	return $line;
} ## end sub parse_version

# _on_host
#
# Finds a command on the host, for collect.
#
# Args...
#   - name :: The command, such as 'python3'.
#   - language :: Its language, for the version args.
#
# Returns a hash ref of path, target, and version, or undef if it is not
# in PATH.
#
# Example...
#   _on_host( 'python3', 'python' );
#   # { path => '/usr/bin/python3', target => '/usr/bin/python3.13', version => '3.13.5' }
sub _on_host {
	my ( $name, $language ) = @_;

	my $path = System::InvAndConf::Util::find_in_path($name);
	return undef if !defined($path);
	my $target = Cwd::abs_path($path) // $path;
	my $version
		= parse_version( System::InvAndConf::Util::run_command( $target, @{ $VERSION_ARGS{$language} } ) );

	return { path => $path, target => $target, version => $version };
} ## end sub _on_host

# _in_jail
#
# Finds a command in a running FreeBSD jail via jexec, for collect.
#
# Args...
#   - jail :: The jail's name or ID.
#   - name, language :: As for _on_host.
#
# Returns as _on_host, or undef if the jail has no such command.
#
# Example...
#   _in_jail( 'www', 'php', 'php' );    # { path => '/usr/local/bin/php', target => '/usr/local/bin/php', version => '8.3.14' }
sub _in_jail {
	my ( $jail, $name, $language ) = @_;

	my $found = System::InvAndConf::Util::run_command( 'jexec', $jail, '/usr/bin/which', $name );
	return undef if !defined($found);
	my ($path) = split( /\n/, $found );
	return undef if !defined($path) || $path !~ m{\A/};
	my $resolved = System::InvAndConf::Util::run_command( 'jexec', $jail, '/bin/realpath', $path );
	my $target   = $path;
	if ( defined($resolved) && $resolved =~ m{\A(/[^\n]*)} ) {
		$target = $1;
	}
	my $version = parse_version(
		System::InvAndConf::Util::run_command( 'jexec', $jail, $target, @{ $VERSION_ARGS{$language} } ) );

	return { path => $path, target => $target, version => $version };
} ## end sub _in_jail

# _in_root
#
# Finds a command under a root without running anything, for collect,
# following its symlinks within the root.
#
# Args...
#   - root :: The root's path.
#   - name :: The command.
#
# Returns as _on_host, with version always undef, or undef if it is in
# none of @ROOT_DIRS.
#
# Example...
#   _in_root( '/proc/4242/root', 'python3' );    # { path => '/usr/bin/python3', target => '/usr/bin/python3.12', version => undef }
sub _in_root {
	my ( $root, $name ) = @_;

	foreach my $dir (@ROOT_DIRS) {
		my $path = $dir . '/' . $name;
		next if !-e $root . $path && !-l $root . $path;
		my $target = _follow_in_root( $root, $path );
		next if !defined($target) || !-f $root . $target;
		return { path => $path, target => $target, version => undef };
	}

	return undef;
} ## end sub _in_root

# _follow_in_root
#
# Follows the symlinks of a path's last component as the root sees them,
# so an absolute one stays within the root. Dirs before it are as the
# host's kernel resolves them.
#
# Args...
#   - root :: The root's path.
#   - path :: The path as the root sees it.
#
# Returns the path it ends at, as the root sees it, or undef if it loops
# or goes up past the root.
#
# Example...
#   _follow_in_root( '/proc/4242/root', '/usr/bin/python3' );    # '/usr/bin/python3.12'
sub _follow_in_root {
	my ( $root, $path ) = @_;

	foreach ( 1 .. 40 ) {
		my $link = readlink( $root . $path );
		return $path if !defined($link);
		if ( $link !~ m{\A/} ) {
			my $dir = $path;
			$dir =~ s{/[^/]*\z}{};
			$link = $dir . '/' . $link;
		}
		my @parts;
		foreach my $part ( split( m{/}, $link ) ) {
			next if $part eq '' || $part eq '.';
			if ( $part eq '..' ) {
				return undef if !@parts;
				pop(@parts);
				next;
			}
			push( @parts, $part );
		}
		$path = '/' . join( '/', @parts );
	} ## end foreach ( 1 .. 40 )

	return undef;
} ## end sub _follow_in_root

1;
