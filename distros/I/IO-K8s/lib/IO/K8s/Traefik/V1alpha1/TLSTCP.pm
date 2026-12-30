package IO::K8s::Traefik::V1alpha1::TLSTCP;
# ABSTRACT: TLS defines the TLS configuration on a layer 4 / TCP Route.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s certResolver => Str;
k8s domains      => ['+IO::K8s::Traefik::V1alpha1::Domain'];
k8s options      => '+IO::K8s::Traefik::V1alpha1::ObjectReference';
k8s passthrough  => Bool;
k8s secretName   => Str;
k8s store        => '+IO::K8s::Traefik::V1alpha1::ObjectReference';







1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::Traefik::V1alpha1::TLSTCP - TLS defines the TLS configuration on a layer 4 / TCP Route.

=head1 VERSION

version 1.114

=head2 certResolver

CertResolver defines the name of the certificate resolver to use.
Cert resolvers have to be configured in the static configuration.
More info: https://doc.traefik.io/traefik/v3.8/reference/install-configuration/tls/certificate-resolvers/acme/

=head2 domains

Domains defines the list of domains that will be used to issue certificates.
More info: https://doc.traefik.io/traefik/v3.8/reference/routing-configuration/tcp/tls/#domains

=head2 options

Options defines the reference to a TLSOption, that specifies the parameters of the TLS connection.
If not defined, the `default` TLSOption is used.
More info: https://doc.traefik.io/traefik/v3.8/reference/routing-configuration/tcp/tls/#tls-options

=head2 passthrough

Passthrough defines whether a TLS router will terminate the TLS connection.

=head2 secretName

SecretName is the name of the referenced Kubernetes Secret to specify the certificate details.

=head2 store

Store defines the reference to the TLSStore, that will be used to store certificates.
Please note that only `default` TLSStore can be used.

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
