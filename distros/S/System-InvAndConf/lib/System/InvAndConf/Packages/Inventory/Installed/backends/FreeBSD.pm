package System::InvAndConf::Packages::Inventory::Installed::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Installed::backends::FreeBSD - FreeBSD installed packages

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C<pkg query '%n\t%v\t%q\t%o\t%R\t%a'>, so the repo each package came
from and whether it was only installed as a dependency come along with
it.

- host :: As is.

- root :: Read from the root's package database by the host's pkg,
with C<pkg -r>, so a jail needs no pkg of its own. A root without a
package database, C<var/db/pkg/local.sqlite>, has no packages.

- jail :: With C<pkg -j>, using the jail's own pkg. Given a root too,
that is tried first.

=head1 METHODS

=head2 collect

Returns an array ref of packages, or undef if they can not be read.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $target = $opts{target} // {};
	my @query  = ( 'query', '%n\t%v\t%q\t%o\t%R\t%a' );
	my $output;
	if ( defined( $target->{root} ) ) {
		return [] if !-f $target->{root} . '/var/db/pkg/local.sqlite';
		$output = System::InvAndConf::Util::run_command( 'pkg', '-r', $target->{root}, @query );
	}
	if ( !defined($output) && defined( $target->{jail} ) ) {
		$output = System::InvAndConf::Util::run_command( 'pkg', '-j', $target->{jail}, @query );
	}
	if ( !defined( $target->{root} ) && !defined( $target->{jail} ) ) {
		$output = System::InvAndConf::Util::run_command( 'pkg', @query );
	}

	return parse_pkg_query($output);
} ## end sub collect

=head2 parse_pkg_query

Parses C<pkg query '%n\t%v\t%q\t%o\t%R\t%a'>. The repo is undef when pkg
has none for it, C<unknown-repository>, and C<automatic> is 1 or 0 from
C<%a>, undef if not given. Returns an array ref of packages, or undef if
given undef.

    parse_pkg_query("openssl\t3.0.15,1\tFreeBSD:14:amd64\tsecurity/openssl\tFreeBSD\t0\n");
    # [ { name => 'openssl', version => '3.0.15,1', arch => 'FreeBSD:14:amd64', origin => 'security/openssl',
    #     manager => 'pkg', repo => 'FreeBSD', automatic => 0 } ]

=cut

sub parse_pkg_query {
	my ($output) = @_;

	return undef if !defined($output);

	my @packages;
	foreach my $line ( split( /\n/, $output ) ) {
		next if $line !~ /\t/;
		my ( $name, $version, $arch, $origin, $repo, $automatic_flag ) = split( /\t/, $line );
		if ( defined($repo) && ( $repo eq '' || $repo eq 'unknown-repository' ) ) {
			$repo = undef;
		}
		my $automatic;
		if ( defined($automatic_flag) && $automatic_flag =~ /\A[01]\z/ ) {
			$automatic = $automatic_flag + 0;
		}
		push(
			@packages,
			{
				name      => $name,
				version   => $version,
				arch      => $arch,
				origin    => $origin,
				manager   => 'pkg',
				repo      => $repo,
				automatic => $automatic,
			}
		);
	} ## end foreach my $line ( split( /\n/, $output ) )

	return \@packages;
} ## end sub parse_pkg_query

1;
