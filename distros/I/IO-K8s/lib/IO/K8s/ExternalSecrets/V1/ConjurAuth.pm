package IO::K8s::ExternalSecrets::V1::ConjurAuth;
# ABSTRACT: Defines authentication settings for connecting to Conjur.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s apikey => '+IO::K8s::ExternalSecrets::V1::ConjurAPIKey';
k8s azure  => '+IO::K8s::ExternalSecrets::V1::ConjurAzure';
k8s cert   => '+IO::K8s::ExternalSecrets::V1::ConjurCert';
k8s gcp    => '+IO::K8s::ExternalSecrets::V1::ConjurGCP';
k8s iam    => '+IO::K8s::ExternalSecrets::V1::ConjurIAM';
k8s jwt    => '+IO::K8s::ExternalSecrets::V1::ConjurJWT';







1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::ExternalSecrets::V1::ConjurAuth - Defines authentication settings for connecting to Conjur.

=head1 VERSION

version 1.114

=head2 apikey

Authenticates with Conjur using an API key.

=head2 azure

Azure enables authentication to Conjur via the authn-azure authenticator.

=head2 cert

Cert enables certificate-based authentication using a client certificate and key.

=head2 gcp

GCP enables authentication to Conjur via the authn-gcp authenticator.

=head2 iam

IAM enables authentication to Conjur via the authn-iam authenticator.

=head2 jwt

Jwt enables JWT authentication using Kubernetes service account tokens.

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
