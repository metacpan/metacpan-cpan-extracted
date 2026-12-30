package IO::K8s::Api::Core::V1::PodTemplateSpec;
# ABSTRACT: PodTemplateSpec describes the data a pod should have when created from a template
our $VERSION = '1.114';
use IO::K8s::Resource;


k8s metadata => 'Meta::V1::ObjectMeta';


k8s spec => 'Core::V1::PodSpec';


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::Api::Core::V1::PodTemplateSpec - PodTemplateSpec describes the data a pod should have when created from a template

=head1 VERSION

version 1.114

=head1 DESCRIPTION

PodTemplateSpec describes the data a pod should have when created from a template

=head2 metadata

Standard object's metadata. More info: https://git.k8s.io/community/contributors/devel/sig-architecture/api-conventions.md#metadata

=head2 spec

Specification of the desired behavior of the pod. More info: https://git.k8s.io/community/contributors/devel/sig-architecture/api-conventions.md#spec-and-status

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
