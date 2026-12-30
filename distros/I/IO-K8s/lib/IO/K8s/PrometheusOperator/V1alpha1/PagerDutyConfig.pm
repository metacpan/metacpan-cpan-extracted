package IO::K8s::PrometheusOperator::V1alpha1::PagerDutyConfig;
# ABSTRACT: PagerDutyConfig configures notifications via PagerDuty.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s class                 => Str;
k8s client                => Str;
k8s clientURL             => Str;
k8s component             => Str;
k8s description           => Str;
k8s details               => ['+IO::K8s::PrometheusOperator::V1alpha1::KeyValue'];
k8s group                 => Str;
k8s httpConfig            => '+IO::K8s::PrometheusOperator::V1alpha1::HTTPConfig';
k8s pagerDutyImageConfigs => ['+IO::K8s::PrometheusOperator::V1alpha1::PagerDutyImageConfig'];
k8s pagerDutyLinkConfigs  => ['+IO::K8s::PrometheusOperator::V1alpha1::PagerDutyLinkConfig'];
k8s routingKey            => 'Core::V1::SecretKeySelector';
k8s sendResolved          => Bool;
k8s serviceKey            => 'Core::V1::SecretKeySelector';
k8s severity              => Str;
k8s source                => Str;
k8s timeout               => Str, { pattern => qr/^(0|(([0-9]+)y)?(([0-9]+)w)?(([0-9]+)d)?(([0-9]+)h)?(([0-9]+)m)?(([0-9]+)s)?(([0-9]+)ms)?)$/ };
k8s url                   => Str, { pattern => qr/^https?:\/\/.+$/ };


















1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::PagerDutyConfig - PagerDutyConfig configures notifications via PagerDuty.

=head1 VERSION

version 1.114

=head2 class

class defines the class/type of the event.

=head2 client

client defines the client identification.

=head2 clientURL

clientURL defines the backlink to the sender of notification.

=head2 component

component defines the part or component of the affected system that is broken.

=head2 description

description of the incident.

=head2 details

details defines the arbitrary key/value pairs that provide further detail about the incident.

=head2 group

group defines a cluster or grouping of sources.

=head2 httpConfig

httpConfig defines the HTTP client configuration.

=head2 pagerDutyImageConfigs

pagerDutyImageConfigs defines a list of image details to attach that provide further detail about an incident.

=head2 pagerDutyLinkConfigs

pagerDutyLinkConfigs defines a list of link details to attach that provide further detail about an incident.

=head2 routingKey

routingKey defines the secret's key that contains the PagerDuty integration key (when using
Events API v2). Either this field or `serviceKey` needs to be defined.
The secret needs to be in the same namespace as the AlertmanagerConfig
object and accessible by the Prometheus Operator.

=head2 sendResolved

sendResolved defines whether or not to notify about resolved alerts.

=head2 serviceKey

serviceKey defines the secret's key that contains the PagerDuty service key (when using
integration type "Prometheus"). Either this field or `routingKey` needs to
be defined.
The secret needs to be in the same namespace as the AlertmanagerConfig
object and accessible by the Prometheus Operator.

=head2 severity

severity of the incident.

=head2 source

source defines the unique location of the affected system.

=head2 timeout

timeout is the maximum time allowed to invoke the pagerduty
It requires Alertmanager >= v0.30.0.

=head2 url

url defines the URL to send requests to.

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
