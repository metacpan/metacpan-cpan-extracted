package System::InvAndConf::Packages::Inventory::Updates::backends::Linux::Arch;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Updates::backends::Linux';
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Updates::backends::Linux::Arch - Arch and derivatives pending updates

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C<checkupdates>, from pacman-contrib, which uses its own copy of the
sync database, so the real one is left alone, and exits 2 when there is
nothing to update.

=head1 METHODS

=head2 collect

Returns an array ref of pending updates, or undef if checkupdates is not
installed or fails.

=cut

sub collect {
	return undef if !defined( System::InvAndConf::Util::find_in_path('checkupdates') );
	my ( $output, $exit ) = System::InvAndConf::Util::run_command_status('checkupdates');
	return undef if !defined($output);
	# 2 means no updates
	if ( $exit != 0 && $exit != 2 ) {
		return undef;
	}

	return parse_checkupdates($output);
} ## end sub collect

=head2 parse_checkupdates

Parses C<checkupdates>, lines such as C<curl 8.9.0-1 -E<gt> 8.9.1-1>.
Returns undef if given undef.

    parse_checkupdates("curl 8.9.0-1 -> 8.9.1-1\n");    # [ { name => 'curl', version => '8.9.0-1', new_version => '8.9.1-1' } ]

=cut

sub parse_checkupdates {
	my ($output) = @_;

	return undef if !defined($output);

	my @updates;
	foreach my $line ( split( /\n/, $output ) ) {
		next if $line !~ /\S/;
		next if $line !~ /\A\s*(\S+)(?:\s+(\S+)\s+->\s+(\S+))?/;
		my $name        = $1;
		my $version     = $2;
		my $new_version = $3;
		push( @updates, { name => $name, version => $version, new_version => $new_version } );
	}

	return \@updates;
} ## end sub parse_checkupdates

1;
