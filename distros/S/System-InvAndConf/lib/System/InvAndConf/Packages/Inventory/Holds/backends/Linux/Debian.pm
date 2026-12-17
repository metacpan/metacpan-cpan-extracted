package System::InvAndConf::Packages::Inventory::Holds::backends::Linux::Debian;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Holds::backends::Linux';
use File::Slurp                                    qw(read_file);
use System::InvAndConf::Util                       qw();
use System::InvAndConf::Target                     qw();
use System::InvAndConf::Packages::Inventory::Holds qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Holds::backends::Linux::Debian - Debian and derivatives held packages

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C<apt-mark showhold> for the host, and for a root, the packages whose
C<Status> in its C<var/lib/dpkg/status> starts with C<hold>.

=head1 METHODS

=head2 collect

Returns an array ref of held package names, or undef if apt-mark fails or
the status file can not be read.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $target = $opts{target} // {};
	if ( System::InvAndConf::Target::is_host($target) ) {
		return System::InvAndConf::Packages::Inventory::Holds->parse_names(
			System::InvAndConf::Util::run_command( 'apt-mark', 'showhold' ) );
	}
	return undef if !defined( $target->{root} );

	my $text = read_file( $target->{root} . '/var/lib/dpkg/status', err_mode => 'quiet' );

	return parse_dpkg_status($text);
} ## end sub collect

=head2 parse_dpkg_status

Returns an array ref of the sorted names of the packages in a dpkg status
file whose selection is hold, or undef if given undef.

    parse_dpkg_status("Package: curl\nStatus: hold ok installed\n\nPackage: zsh\nStatus: install ok installed\n");
    # ['curl']

=cut

sub parse_dpkg_status {
	my ($status) = @_;

	return undef if !defined($status);

	my %held;
	foreach my $paragraph ( split( /\n\s*\n/, $status ) ) {
		next if $paragraph !~ /^Status:\s*hold\s/m;
		next if $paragraph !~ /^Package:\s*(\S+)/m;
		my $name = $1;
		$held{$name} = 1;
	}

	return [ sort( keys(%held) ) ];
} ## end sub parse_dpkg_status

1;
