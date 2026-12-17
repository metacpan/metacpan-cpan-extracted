package System::InvAndConf::Users::Type;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Type';
use System::InvAndConf::Target qw();

=head1 NAME

System::InvAndConf::Users::Type - base class for user types, picking their backend by OS

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    package System::InvAndConf::Users::Inventory::Local;
    use parent 'System::InvAndConf::Users::Type';

    # then
    my $facts = System::InvAndConf::Users::Inventory::Local->collect( target => { jail => 'www' } );

=head1 DESCRIPTION

Like L<System::InvAndConf::Type>, but collecting with C<target>
normalized, so a backend need not.

=head1 METHODS

=head2 collect

Collects via the backend, which gets the options with C<target>
normalized. See each type for what it returns. Returns undef if the
type has no backend for the OS, as L<System::InvAndConf::Type/collect>
does.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	$opts{target} = System::InvAndConf::Target::normalize( $opts{target}, 'jail' );

	return $class->SUPER::collect(%opts);
}

1;
