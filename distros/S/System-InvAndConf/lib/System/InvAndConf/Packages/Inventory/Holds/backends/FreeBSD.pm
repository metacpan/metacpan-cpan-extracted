package System::InvAndConf::Packages::Inventory::Holds::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                        qw(-no_match_vars);
use System::InvAndConf::Util                       qw();
use System::InvAndConf::Packages::Inventory::Holds qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Holds::backends::FreeBSD - FreeBSD locked packages

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C<pkg query -e '%k == 1' %n>, with C<pkg -j> for a jail and C<pkg -r>
for a root.

=head1 METHODS

=head2 collect

Returns an array ref of locked package names, or undef if pkg fails.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $target = $opts{target} // {};
	my @where;
	if ( defined( $target->{jail} ) ) {
		@where = ( '-j', $target->{jail} );
	} elsif ( defined( $target->{root} ) ) {
		@where = ( '-r', $target->{root} );
	}

	return System::InvAndConf::Packages::Inventory::Holds->parse_names(
		System::InvAndConf::Util::run_command( 'pkg', @where, 'query', '-e', '%k == 1', '%n' ) );
} ## end sub collect

1;
