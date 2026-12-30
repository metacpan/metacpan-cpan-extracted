package IO::K8s::Traefik::V1alpha1::Tap;
# ABSTRACT: Tap holds the tap middleware configuration.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s request  => '+IO::K8s::Traefik::V1alpha1::TapRequest';
k8s response => '+IO::K8s::Traefik::V1alpha1::TapResponse';



1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::Traefik::V1alpha1::Tap - Tap holds the tap middleware configuration.

=head1 VERSION

version 1.114

=head2 request

Request defines where and how the request records are sent.
When omitted, requests are not recorded.

=head2 response

Response defines where and how the response records are sent.
When omitted, responses are not recorded.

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
