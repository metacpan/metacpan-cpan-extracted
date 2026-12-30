package IO::K8s::PrometheusOperator::V1alpha1::PrometheusWebSpec;
# ABSTRACT: web defines the configuration of the Prometheus web server.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s httpConfig     => '+IO::K8s::PrometheusOperator::V1alpha1::WebHTTPConfig';
k8s maxConnections => Int, { minimum => 0 };
k8s pageTitle      => Str;
k8s tlsConfig      => '+IO::K8s::PrometheusOperator::V1alpha1::WebTLSConfig';





1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::PrometheusWebSpec - web defines the configuration of the Prometheus web server.

=head1 VERSION

version 1.114

=head2 httpConfig

httpConfig defines HTTP parameters for web server.

=head2 maxConnections

maxConnections defines the maximum number of simultaneous connections
A zero value means that Prometheus doesn't accept any incoming connection.

=head2 pageTitle

pageTitle defines the prometheus web page title.

=head2 tlsConfig

tlsConfig defines the TLS parameters for HTTPS.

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
