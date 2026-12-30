package IO::K8s::PrometheusOperator::V1alpha1::AlertmanagerConfigSpec;
# ABSTRACT: spec defines the specification of AlertmanagerConfigSpec
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s inhibitRules      => ['+IO::K8s::PrometheusOperator::V1alpha1::InhibitRule'];
k8s muteTimeIntervals => ['+IO::K8s::PrometheusOperator::V1alpha1::MuteTimeInterval'];
k8s receivers         => ['+IO::K8s::PrometheusOperator::V1alpha1::Receiver'];
k8s route             => '+IO::K8s::PrometheusOperator::V1alpha1::Route';





1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::AlertmanagerConfigSpec - spec defines the specification of AlertmanagerConfigSpec

=head1 VERSION

version 1.114

=head2 inhibitRules

inhibitRules defines the list of inhibition rules. The rules will only apply to alerts matching
the resource's namespace.

=head2 muteTimeIntervals

muteTimeIntervals defines the list of MuteTimeInterval specifying when the routes should be muted.

=head2 receivers

receivers defines the list of receivers.

=head2 route

route defines the Alertmanager route definition for alerts matching the resource's
namespace. If present, it will be added to the generated Alertmanager
configuration as a first-level route.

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
