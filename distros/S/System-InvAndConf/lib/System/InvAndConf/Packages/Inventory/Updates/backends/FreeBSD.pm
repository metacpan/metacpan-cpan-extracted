package System::InvAndConf::Packages::Inventory::Updates::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Updates::backends::FreeBSD - FreeBSD pending updates

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C<pkg version -UvRL=>, against the repo catalog as last fetched, for
the host or, via C<pkg -j>, a running jail, against the jail's own
catalog.

=head1 METHODS

=head2 collect

Returns an array ref of pending updates, or undef if pkg fails. Takes
C<target>, the host or a C<jail>.

    System::InvAndConf::Packages::Inventory::Updates::backends::FreeBSD->collect( target => { jail => 'www' } );

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $target = $opts{target} // {};
	my @where;
	if ( defined( $target->{jail} ) ) {
		@where = ( '-j', $target->{jail} );
	}

	return parse_pkg_version( System::InvAndConf::Util::run_command( 'pkg', @where, 'version', '-UvRL=' ) );
} ## end sub collect

=head2 parse_pkg_version

Parses C<pkg version -vRL=> into pending updates, the lines saying a
package C<needs updating>, others such as packages newer than the repo's
or not in it being left out. Returns undef if given undef.

    parse_pkg_version("curl-8.9.0    <   needs updating (remote has 8.10.1)\n");
    # [ { name => 'curl', version => '8.9.0', new_version => '8.10.1' } ]

=cut

sub parse_pkg_version {
	my ($output) = @_;

	return undef if !defined($output);

	my @updates;
	foreach my $line ( split( /\n/, $output ) ) {
		next if $line !~ /\A\s*(\S+)\s+<\s+needs updating(?:\s+\((?:remote|index) has ([^)]+)\))?/;
		my $package     = $1;
		my $new_version = $2;
		# the package is name-version, the name may hold dashes
		my $name = $package;
		my $version;
		if ( $package =~ /\A(.+)-([^-]+)\z/ ) {
			$name    = $1;
			$version = $2;
		}
		push( @updates, { name => $name, version => $version, new_version => $new_version } );
	} ## end foreach my $line ( split( /\n/, $output ) )

	return \@updates;
} ## end sub parse_pkg_version

1;
