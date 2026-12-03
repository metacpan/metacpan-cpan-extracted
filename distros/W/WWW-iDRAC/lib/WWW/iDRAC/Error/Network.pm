package WWW::iDRAC::Error::Network;

# ABSTRACT: Raised when the iDRAC could not be reached, TLS and SSH failures included

use Moo;
extends 'WWW::iDRAC::Error';

our $VERSION = '0.001';


has cause => ( is => 'ro' );


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::iDRAC::Error::Network - Raised when the iDRAC could not be reached, TLS and SSH failures included

=head1 VERSION

version 0.001

=head1 DESCRIPTION

No answer arrived: the connection failed, the certificate or the host key was
refused, the login was refused, or the controller did not answer in time.

=head2 cause

For a failure over SSH, one of C<refused> (nothing listens on the port),
C<unreachable> (no route, network unreachable, no name resolution, or the
connection attempt timed out), C<host_key> (the host key is unknown or has
changed), C<auth> (the login was refused), C<timeout> (a command ran out of
time) or C<other>. The cause is worked out from what the SSH client printed,
see L<WWW::iDRAC::Racadm/run>. C<undef> for a failure over HTTP.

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
