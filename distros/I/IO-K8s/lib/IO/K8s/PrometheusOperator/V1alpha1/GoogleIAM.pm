package IO::K8s::PrometheusOperator::V1alpha1::GoogleIAM;
# ABSTRACT: googleIAM defines Google Cloud IAM authentication for the URL.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s credentials => 'Core::V1::SecretKeySelector';


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::GoogleIAM - googleIAM defines Google Cloud IAM authentication for the URL.

=head1 VERSION

version 1.114

=head2 credentials

credentials defines a key of a Secret in the namespace that contains the
Google Cloud service account credentials JSON with monitoring write
permissions.

If omitted, Prometheus uses Application Default Credentials (for example,
Workload Identity Federation or the GOOGLE_APPLICATION_CREDENTIALS
environment variable).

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
