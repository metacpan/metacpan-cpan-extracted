package IO::K8s::PrometheusOperator::V1alpha1::VictorOpsConfig;
# ABSTRACT: VictorOpsConfig configures notifications via VictorOps.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s apiKey            => 'Core::V1::SecretKeySelector';
k8s apiUrl            => Str, { pattern => qr/^https?:\/\/.+$/ };
k8s customFields      => ['+IO::K8s::PrometheusOperator::V1alpha1::KeyValue'];
k8s entityDisplayName => Str;
k8s httpConfig        => '+IO::K8s::PrometheusOperator::V1alpha1::HTTPConfig';
k8s messageType       => Str;
k8s monitoringTool    => Str;
k8s routingKey        => Str, { required => 'schema' };
k8s sendResolved      => Bool;
k8s stateMessage      => Str;











1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::VictorOpsConfig - VictorOpsConfig configures notifications via VictorOps.

=head1 VERSION

version 1.114

=head2 apiKey

apiKey defines the secret's key that contains the API key to use when talking to the VictorOps API.
The secret needs to be in the same namespace as the AlertmanagerConfig
object and accessible by the Prometheus Operator.

=head2 apiUrl

apiUrl defines the VictorOps API URL.
When not specified, defaults to the standard VictorOps API endpoint.

=head2 customFields

customFields defines additional custom fields for notification.
These provide extra metadata that will be included with the VictorOps incident.

=head2 entityDisplayName

entityDisplayName contains a summary of the alerted problem.
This appears as the main title or identifier for the incident.

=head2 httpConfig

httpConfig defines the HTTP client's configuration for VictorOps API requests.

=head2 messageType

messageType describes the behavior of the alert.
Valid values are "CRITICAL", "WARNING", and "INFO".

=head2 monitoringTool

monitoringTool defines the monitoring tool the state message is from.
This helps identify the source system that generated the alert.

=head2 routingKey

routingKey defines a key used to map the alert to a team.
This determines which VictorOps team will receive the alert notification.

=head2 sendResolved

sendResolved defines whether or not to notify about resolved alerts.

=head2 stateMessage

stateMessage contains a long explanation of the alerted problem.
This provides detailed context about the incident.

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
