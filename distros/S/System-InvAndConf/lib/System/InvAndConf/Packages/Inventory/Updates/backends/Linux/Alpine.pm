package System::InvAndConf::Packages::Inventory::Updates::backends::Linux::Alpine;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Updates::backends::Linux';
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Updates::backends::Linux::Alpine - Alpine pending updates

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C<apk version -l '<'>, against the index as last fetched.

=head1 METHODS

=head2 collect

Returns an array ref of pending updates, or undef if apk fails.

=cut

sub collect {
	return parse_apk_version( System::InvAndConf::Util::run_command( 'apk', 'version', '-l', '<' ) );
}

=head2 parse_apk_version

Parses C<apk version -l '<'>, lines such as C<musl-1.2.5-r0 < 1.2.5-r1>,
skipping the header. Returns undef if given undef.

    parse_apk_version("Installed:  Available:\nmusl-1.2.5-r0 < 1.2.5-r1\n");
    # [ { name => 'musl', version => '1.2.5-r0', new_version => '1.2.5-r1' } ]

=cut

sub parse_apk_version {
	my ($output) = @_;

	return undef if !defined($output);

	my @updates;
	foreach my $line ( split( /\n/, $output ) ) {
		next if $line !~ /\A(\S+?)-([0-9][^-\s]*-r[0-9]+)\s+<\s*(\S+)?/;
		my $name        = $1;
		my $version     = $2;
		my $new_version = $3;
		push( @updates, { name => $name, version => $version, new_version => $new_version } );
	}

	return \@updates;
} ## end sub parse_apk_version

1;
