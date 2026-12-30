package IO::K8s::Api::Authentication::V1::BoundObjectReference;
# ABSTRACT: BoundObjectReference is a reference to an object that a token is bound to.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s apiVersion => Str;


k8s kind => Str;


k8s name => Str;


k8s uid => Str;


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::Api::Authentication::V1::BoundObjectReference - BoundObjectReference is a reference to an object that a token is bound to.

=head1 VERSION

version 1.114

=head2 apiVersion

apiVersion is API version of the referent.

=head2 kind

Kind of the referent. Valid kinds are 'Pod', 'Secret', 'Node', 'ValidatingWebhookConfiguration', and 'MutatingWebhookConfiguration'.

=head2 name

Name of the referent.

=head2 uid

uid of the referent.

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
