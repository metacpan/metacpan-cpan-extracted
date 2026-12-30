package IO::K8s::PrometheusOperator::V1alpha1::ChunkEncodingSpec;
# ABSTRACT: chunkEncoding configures per-chunk-type encoding overrides.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s floats => Str, { enum => [qw(Xor Xor2)] };


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::ChunkEncodingSpec - chunkEncoding configures per-chunk-type encoding overrides.

=head1 VERSION

version 1.114

=head2 floats

floats selects the encoding used for float chunks.
Valid values are "Xor" and "Xor2".

Notice:
 * Setting "Xor" is incompatible with --enable-feature=st-storage
(XOR chunks do not store start timestamps).
 * Setting "Xor2" automatically adds the `xor2-encoding` feature flag.

It requires Prometheus >= v3.13.0.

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
