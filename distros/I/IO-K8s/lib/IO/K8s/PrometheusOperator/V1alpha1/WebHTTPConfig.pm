package IO::K8s::PrometheusOperator::V1alpha1::WebHTTPConfig;
# ABSTRACT: httpConfig defines HTTP parameters for web server.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s headers => '+IO::K8s::PrometheusOperator::V1alpha1::WebHTTPHeaders';
k8s http2   => Bool;



1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::WebHTTPConfig - httpConfig defines HTTP parameters for web server.

=head1 VERSION

version 1.114

=head2 headers

headers defines a list of headers that can be added to HTTP responses.

=head2 http2

http2 enable HTTP/2 support. Note that HTTP/2 is only supported with TLS.
When TLSConfig is not configured, HTTP/2 will be disabled.
Whenever the value of the field changes, a rolling update will be triggered.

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
