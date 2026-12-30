package IO::K8s::Api::Apiserverinternal::V1alpha1::ServerStorageVersion;
# ABSTRACT: An API server instance reports the version it can decode and the version it encodes objects to when persisting objects in the backend.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s apiServerID => Str, 'required';


k8s decodableVersions => [Str], 'required';


k8s encodingVersion => Str, 'required';


k8s servedVersions => [Str];


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::Api::Apiserverinternal::V1alpha1::ServerStorageVersion - An API server instance reports the version it can decode and the version it encodes objects to when persisting objects in the backend.

=head1 VERSION

version 1.114

=head2 apiServerID

apiServerID is the ID of the reporting API server.

=head2 decodableVersions

decodableVersions are the encoding versions the API server can handle to decode. The API server can decode objects encoded in these versions. The encodingVersion must be included in the decodableVersions.

=head2 encodingVersion

encodingVersion the API server encodes the object to when persisting it in the backend (e.g., etcd).

=head2 servedVersions

servedVersions lists all versions the API server can serve. DecodableVersions must include all ServedVersions.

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
