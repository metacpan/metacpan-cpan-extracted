package IO::K8s::PrometheusOperator::V1alpha1::WebexConfig;
# ABSTRACT: WebexConfig configures notification via Cisco Webex See https://prometheus.io/docs/alerting/latest/configuration/#webex_config
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s apiURL       => Str, { pattern => qr/^https?:\/\/.+$/ };
k8s httpConfig   => '+IO::K8s::PrometheusOperator::V1alpha1::HTTPConfig';
k8s message      => Str;
k8s roomID       => Str, { required => 'schema' };
k8s sendResolved => Bool;






1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::WebexConfig - WebexConfig configures notification via Cisco Webex See https://prometheus.io/docs/alerting/latest/configuration/#webex_config

=head1 VERSION

version 1.114

=head2 apiURL

apiURL defines the Webex Teams API URL i.e. https://webexapis.com/v1/messages

=head2 httpConfig

httpConfig defines the HTTP client's configuration.

=head2 message

message defines the message template

=head2 roomID

roomID defines the ID of the Webex Teams room where to send the messages.

=head2 sendResolved

sendResolved defines whether or not to notify about resolved alerts.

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
