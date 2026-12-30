package IO::K8s::ExternalSecrets::V1::ConjurAzure;
# ABSTRACT: Azure enables authentication to Conjur via the authn-azure authenticator.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s account           => Str, { required => 'schema' };
k8s clientId          => Str;
k8s hostId            => Str, { required => 'schema' };
k8s serviceAccountRef => '+IO::K8s::ExternalSecrets::V1::ServiceAccountSelector';
k8s serviceID         => Str, { required => 'schema' };






1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::ExternalSecrets::V1::ConjurAzure - Azure enables authentication to Conjur via the authn-azure authenticator.

=head1 VERSION

version 1.114

=head2 account

Account is the Conjur organization account name.

=head2 clientId

ClientID is the Azure managed identity client ID. Required for user-assigned
managed identities; omit for system-assigned identities.

=head2 hostId

HostID is the Conjur host mapped to the Azure managed identity
(e.g. "data/myapp/myhost").

=head2 serviceAccountRef

ServiceAccountRef specifies the Kubernetes service account for which to request
a token via the TokenRequest API. That token is used as the Azure JWT for Conjur
authn-azure. If omitted, the token is fetched from the Azure IMDS endpoint instead.

=head2 serviceID

ServiceID is the Conjur authn-azure webservice identifier (e.g. "prod").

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
