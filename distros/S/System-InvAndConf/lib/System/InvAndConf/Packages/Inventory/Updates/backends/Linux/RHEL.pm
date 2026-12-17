package System::InvAndConf::Packages::Inventory::Updates::backends::Linux::RHEL;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Updates::backends::Linux';
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Updates::backends::Linux::RHEL - RHEL and derivatives pending updates

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C<dnf -q check-update>, which exits 100 when there are updates. dnf may
refresh metadata that has expired by its own settings.

=head1 METHODS

=head2 collect

Returns an array ref of pending updates, or undef if dnf is not
installed or fails.

=cut

sub collect {
	return undef if !defined( System::InvAndConf::Util::find_in_path('dnf') );
	my ( $output, $exit ) = System::InvAndConf::Util::run_command_status( 'dnf', '-q', 'check-update' );
	return undef if !defined($output);
	# 100 means updates are available
	if ( $exit != 0 && $exit != 100 ) {
		return undef;
	}

	return parse_check_update($output);
} ## end sub collect

=head2 parse_check_update

Parses C<dnf check-update>, lines of C<name.arch>, the new version, and
the repo, stopping at the obsoleting packages. A long name dnf puts on a
line of its own, the rest on the next, indented, is joined back up. Returns undef if given
undef.

    parse_check_update("openssl.x86_64  1:3.0.7-27.el9  baseos\n");
    # [ { name => 'openssl', version => undef, new_version => '1:3.0.7-27.el9' } ]

=cut

sub parse_check_update {
	my ($output) = @_;

	return undef if !defined($output);
	# only the part before the obsoletes list is updates
	my @sections        = split( /\n\s*Obsoleting Packages/, $output );
	my $updates_section = $sections[0] // '';
	# a name, or name and version, too long for its column, the rest wrapped
	# to the next line, indented
	$updates_section =~ s/^(\S+(?:[ \t]+\S+)?)[ \t]*\n[ \t]+(?=\S)/$1 /mg;

	my @updates;
	foreach my $line ( split( /\n/, $updates_section ) ) {
		next if $line !~ /\A(\S+)\.\S+\s+(\S+)\s+\S+/;
		my $name        = $1;
		my $new_version = $2;
		push( @updates, { name => $name, version => undef, new_version => $new_version } );
	}

	return \@updates;
} ## end sub parse_check_update

1;
