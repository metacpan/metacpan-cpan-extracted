package IO::K8s::PrometheusOperator::V1::AutoGomemlimitSpec;
# ABSTRACT: autoGomemlimit defines the automatic GOMEMLIMIT command line flags when starting Alertmanager.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s enabled         => Bool;
k8s ratio           => Quantity;
k8s refreshInterval => Str, { pattern => qr/^(0|(([0-9]+)h)?(([0-9]+)m)?(([0-9]+)s)?(([0-9]+)ms)?)$/ };




1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1::AutoGomemlimitSpec - autoGomemlimit defines the automatic GOMEMLIMIT command line flags when starting Alertmanager.

=head1 VERSION

version 1.114

=head2 enabled

enabled sets GOMEMLIMIT to match the
Linux container or system memory limit. This corresponds to the
Alertmanager's `--auto-gomemlimit` flag.

=head2 ratio

ratio defines the ratio of reserved GOMEMLIMIT memory to the detected
maximum container or system memory. The value must be greater than 0 and
less than or equal to 1. This corresponds to the Alertmanager's
`--auto-gomemlimit.ratio` flag.

=head2 refreshInterval

refreshInterval defines the interval at which to re-detect the container
or system memory limit and update GOMEMLIMIT accordingly. It is useful
when the limit can change at runtime, e.g. with a Vertical Pod Autoscaler.
This corresponds to the Alertmanager's `--auto-gomemlimit.refresh-interval` flag.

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
