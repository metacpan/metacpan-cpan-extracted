package IO::K8s::Traefik::V1alpha1::RouterRespondingTimeouts;
# ABSTRACT: RespondingTimeouts defines the timeouts for responding to client requests.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s readTimeout  => IntOrStr, { pattern => "^([0-9]+(ns|us|\x{b5}s|ms|s|m|h)?)+\$" };
k8s writeTimeout => IntOrStr, { pattern => "^([0-9]+(ns|us|\x{b5}s|ms|s|m|h)?)+\$" };



1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::Traefik::V1alpha1::RouterRespondingTimeouts - RespondingTimeouts defines the timeouts for responding to client requests.

=head1 VERSION

version 1.114

=head2 readTimeout

ReadTimeout defines the maximum duration for reading the request body, from when the router receives the request.
If zero, no timeout applies, and the entrypoint read timeout is lifted for the router.

=head2 writeTimeout

WriteTimeout defines the maximum duration before timing out writes of the response, including the wait for the backend,
from when the router receives the request.
If zero, no timeout applies, and the entrypoint write timeout is lifted for the router.

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/pplu/io-k8s-p5/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHORS

=over 4

=item *

Torsten Raudssus <getty@cpan.org>

=item *

Jose Luis Martinez Torres <jlmartin@cpan.org>

=back

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2018-2026 by Jose Luis Martinez Torres <jlmartin@cpan.org>.

This is free software, licensed under:

  The Apache License, Version 2.0, January 2004

L<https://raudssus.de/>

=cut
