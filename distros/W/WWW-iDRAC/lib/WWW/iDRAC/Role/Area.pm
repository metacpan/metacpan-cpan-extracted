package WWW::iDRAC::Role::Area;

# ABSTRACT: What every capability class of WWW::iDRAC shares, whatever transport serves it

use Scalar::Util qw( blessed );
use WWW::iDRAC::Error::Unsupported;
use WWW::iDRAC::Error::Validation;
use Moo::Role;

our $VERSION = '0.001';

requires 'area';


sub unsupported {
  my ( $self, $method, $reason ) = @_;
  my $capability = $self->area.'.'.$method;
  WWW::iDRAC::Error::Unsupported->throw(
    message    => $capability.' is not available on this iDRAC: '.$reason,
    capability => $capability,
    reason     => $reason
  );
}


sub supports {
  my ( $self, $method ) = @_;
  my $probe = defined $method && $method =~ /\A[a-z_]+\z/ ? $self->can( 'probe_'.$method ) : undef;
  WWW::iDRAC::Error::Validation->throw( message => 'unknown capability '.$self->area.'.'.( $method // '' ) ) unless $probe;
  return 1 if eval { $self->$probe; 1 };
  my $error = $@;
  return 0 if blessed $error && $error->isa('WWW::iDRAC::Error::Unsupported');
  die $error;
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::iDRAC::Role::Area - What every capability class of WWW::iDRAC shares, whatever transport serves it

=head1 VERSION

version 0.001

=head1 DESCRIPTION

A capability class answers for one area and says, for each of its public
methods C<x>, whether this controller can serve it: the method C<probe_x>
beside it does what the method would do up to the point of changing anything
and throws L<WWW::iDRAC::Error::Unsupported> where the method would.
L</supports> is built on those probes.

The role does not care which transport a class is served over.
L<WWW::iDRAC::Role::Capability> adds Redfish to it,
L<WWW::iDRAC::Role::Racadm> adds racadm over SSH.

=head2 unsupported

    $self->unsupported( cycle => 'reset type PowerCycle is not offered' );

Throws L<WWW::iDRAC::Error::Unsupported> for a method of this area.

=head2 supports

    if ( $idrac->power->supports('cycle') ) { ... }

True when the method of that name can be served by this controller. A name
that is no method of the area is a L<WWW::iDRAC::Error::Validation>; an error
on the way to the answer is thrown as it is.

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-www-idrac/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
