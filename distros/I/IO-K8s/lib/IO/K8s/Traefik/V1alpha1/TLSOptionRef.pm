package IO::K8s::Traefik::V1alpha1::TLSOptionRef;
# ABSTRACT: Options defines the reference to a TLSOption, that specifies the parameters of the TLS connection.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s name      => Str, { required => 'schema' };
k8s namespace => Str;



1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::Traefik::V1alpha1::TLSOptionRef - Options defines the reference to a TLSOption, that specifies the parameters of the TLS connection.

=head1 VERSION

version 1.114

=head2 name

Name defines the name of the referenced TLSOption.
More info: https://doc.traefik.io/traefik/v3.8/reference/routing-configuration/kubernetes/crd/http/tlsoption/

=head2 namespace

Namespace defines the namespace of the referenced TLSOption.
More info: https://doc.traefik.io/traefik/v3.8/reference/routing-configuration/kubernetes/crd/http/tlsoption/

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
