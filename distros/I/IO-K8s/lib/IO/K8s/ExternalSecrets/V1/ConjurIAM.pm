package IO::K8s::ExternalSecrets::V1::ConjurIAM;
# ABSTRACT: IAM enables authentication to Conjur via the authn-iam authenticator.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s account   => Str, { required => 'schema' };
k8s hostId    => Str, { required => 'schema' };
k8s insecure  => Bool;
k8s secretRef => '+IO::K8s::ExternalSecrets::V1::ConjurIAMSecretRef';
k8s serviceID => Str, { required => 'schema' };






1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::ExternalSecrets::V1::ConjurIAM - IAM enables authentication to Conjur via the authn-iam authenticator.

=head1 VERSION

version 1.114

=head2 account

Account is the Conjur organization account name.

=head2 hostId

HostID is the Conjur host mapped to the AWS IAM role
(e.g. "data/myapp/123456789012/MyRole").

=head2 insecure

Insecure allows authenticating to Conjur over plain HTTP. The AWS IAM authenticator
sends a signed request as a bearer credential, so this should only be enabled when the
connection is otherwise protected (e.g. a service mesh sidecar terminating TLS).

=head2 secretRef

SecretRef holds optional references to Kubernetes Secrets containing explicit
AWS credentials. If omitted, the default AWS SDK credential chain is used
(IRSA, instance metadata, environment variables, etc.).

=head2 serviceID

ServiceID is the Conjur authn-iam webservice identifier (e.g. "prod").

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
