package WWW::iDRAC::Error::Unsupported;

# ABSTRACT: Raised when this iDRAC does not have what was asked for

use Moo;
extends 'WWW::iDRAC::Error';

our $VERSION = '0.001';


has capability => (
  is       => 'ro',
  required => 1
);


has reason => ( is => 'ro' );


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::iDRAC::Error::Unsupported - Raised when this iDRAC does not have what was asked for

=head1 VERSION

version 0.001

=head1 DESCRIPTION

Thrown by the capability classes, before anything is sent, when the
controller does not offer the resource or the action a method needs. What a
controller offers depends on its generation, its firmware and its license.

=head2 capability

The name of the method that cannot be served, as C<area.method>, for example
C<power.cycle>. The same names go into
L<WWW::iDRAC::Capabilities/supports>.

=head2 reason

What exactly is missing.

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
