package IO::K8s::PrometheusOperator::V1alpha1::WebhookConfig;
# ABSTRACT: WebhookConfig configures notifications via a generic receiver supporting the webhook payload.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s httpConfig   => '+IO::K8s::PrometheusOperator::V1alpha1::HTTPConfig';
k8s maxAlerts    => Int, { minimum => 0 };
k8s payload      => Str;
k8s sendResolved => Bool;
k8s timeout      => Str, { pattern => qr/^(0|(([0-9]+)y)?(([0-9]+)w)?(([0-9]+)d)?(([0-9]+)h)?(([0-9]+)m)?(([0-9]+)s)?(([0-9]+)ms)?)$/ };
k8s url          => Str;
k8s urlSecret    => 'Core::V1::SecretKeySelector';








1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::WebhookConfig - WebhookConfig configures notifications via a generic receiver supporting the webhook payload.

=head1 VERSION

version 1.114

=head2 httpConfig

httpConfig defines the HTTP client configuration for webhook requests.

=head2 maxAlerts

maxAlerts defines the maximum number of alerts to be sent per webhook message.
When 0, all alerts are included in the webhook payload.

=head2 payload

payload define custom payload to be sent to the webhook endpoint.
This is an advanced configuration option that allows you
to define a custom payload using Go templates.
It requires Alertmanager >= v0.32.0.

=head2 sendResolved

sendResolved defines whether or not to notify about resolved alerts.

=head2 timeout

timeout defines the maximum time to wait for a webhook request to complete,
before failing the request and allowing it to be retried.
It requires Alertmanager >= v0.28.0.

=head2 url

url defines the URL to send HTTP POST requests to.
urlSecret takes precedence over url. One of urlSecret and url should be defined.

=head2 urlSecret

urlSecret defines the secret's key that contains the webhook URL to send HTTP requests to.
urlSecret takes precedence over url. One of urlSecret and url should be defined.
The secret needs to be in the same namespace as the AlertmanagerConfig
object and accessible by the Prometheus Operator.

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
