package WWW::iDRAC::Role::Transport;

# ABSTRACT: What the transports of WWW::iDRAC have in common

use Moo::Role;

our $VERSION = '0.001';

requires 'transport_name';
requires 'logout';


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::iDRAC::Role::Transport - What the transports of WWW::iDRAC have in common

=head1 VERSION

version 0.001

=head1 DESCRIPTION

WWW::iDRAC reaches a controller over two transports: L<WWW::iDRAC::Redfish>
over HTTPS and L<WWW::iDRAC::Racadm> over SSH. What the facade needs of both
is small, and this role says it:

=over

=item C<transport_name>

C<redfish> or C<racadm>. Used in messages and by the facade to say which
transport a capability class is served over.

=item C<logout>

Ends whatever the transport holds open on the controller (a Redfish session,
an SSH connection) and returns true when there was something to end. It must
be safe to call twice and from C<DEMOLISH>. A controller allows only a few
sessions of either kind, and frees an abandoned one only after a timeout.

=back

The roles of the capability classes build on it: a class that is served over
Redfish holds a C<redfish> transport, one that is served over racadm holds a
C<racadm> transport. Neither knows the other.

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
