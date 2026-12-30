package IO::K8s::PrometheusOperator::V1alpha1::OpsGenieConfig;
# ABSTRACT: OpsGenieConfig configures notifications via OpsGenie.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s actions      => Str;
k8s apiKey       => 'Core::V1::SecretKeySelector';
k8s apiURL       => Str, { pattern => qr/^https?:\/\/.+$/ };
k8s description  => Str;
k8s details      => ['+IO::K8s::PrometheusOperator::V1alpha1::KeyValue'];
k8s entity       => Str;
k8s httpConfig   => '+IO::K8s::PrometheusOperator::V1alpha1::HTTPConfig';
k8s message      => Str;
k8s note         => Str;
k8s priority     => Str;
k8s responders   => ['+IO::K8s::PrometheusOperator::V1alpha1::OpsGenieConfigResponder'];
k8s sendResolved => Bool;
k8s source       => Str;
k8s tags         => Str;
k8s updateAlerts => Bool;
















1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::OpsGenieConfig - OpsGenieConfig configures notifications via OpsGenie.

=head1 VERSION

version 1.114

=head2 actions

actions defines a comma separated list of actions that will be available for the alert.
These appear as action buttons in the OpsGenie interface.

=head2 apiKey

apiKey defines the secret's key that contains the OpsGenie API key.
The secret needs to be in the same namespace as the AlertmanagerConfig
object and accessible by the Prometheus Operator.

=head2 apiURL

apiURL defines the URL to send OpsGenie API requests to.
When not specified, defaults to the standard OpsGenie API endpoint.

=head2 description

description defines the detailed description of the incident.
This provides additional context beyond the message field.

=head2 details

details defines a set of arbitrary key/value pairs that provide further detail about the incident.
These appear as additional fields in the OpsGenie alert.

=head2 entity

entity defines an optional field that can be used to specify which domain alert is related to.
This helps group related alerts together in OpsGenie.

=head2 httpConfig

httpConfig defines the HTTP client configuration for OpsGenie API requests.

=head2 message

message defines the alert text limited to 130 characters.
This appears as the main alert title in OpsGenie.

=head2 note

note defines an additional alert note.
This provides supplementary information about the alert.

=head2 priority

priority defines the priority level of alert.
Possible values are P1, P2, P3, P4, and P5, where P1 is highest priority.

=head2 responders

responders defines the list of responders responsible for notifications.
These determine who gets notified when the alert is created.

=head2 sendResolved

sendResolved defines whether or not to notify about resolved alerts.

=head2 source

source defines the backlink to the sender of the notification.
This helps identify where the alert originated from.

=head2 tags

tags defines a comma separated list of tags attached to the notifications.
These help categorize and filter alerts within OpsGenie.

=head2 updateAlerts

updateAlerts defines Whether to update message and description of the alert in OpsGenie if it already exists
By default, the alert is never updated in OpsGenie, the new message only appears in activity log.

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
