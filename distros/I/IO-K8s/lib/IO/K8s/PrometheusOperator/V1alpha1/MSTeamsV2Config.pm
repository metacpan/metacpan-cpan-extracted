package IO::K8s::PrometheusOperator::V1alpha1::MSTeamsV2Config;
# ABSTRACT: MSTeamsV2Config configures notifications via Microsoft Teams using the new message format with adaptive cards as required by flows.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s httpConfig   => '+IO::K8s::PrometheusOperator::V1alpha1::HTTPConfig';
k8s sendResolved => Bool;
k8s text         => Str;
k8s title        => Str;
k8s webhookURL   => 'Core::V1::SecretKeySelector';






1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::MSTeamsV2Config - MSTeamsV2Config configures notifications via Microsoft Teams using the new message format with adaptive cards as required by flows.

=head1 VERSION

version 1.114

=head2 httpConfig

httpConfig defines the HTTP client configuration for Teams webhook requests.

=head2 sendResolved

sendResolved defines whether or not to notify about resolved alerts.

=head2 text

text defines the message body template for adaptive card notifications.
This contains the detailed content displayed in the Teams adaptive card format.

=head2 title

title defines the message title template for adaptive card notifications.
This appears as the main heading in the Teams adaptive card.

=head2 webhookURL

webhookURL defines the MSTeams incoming webhook URL for adaptive card notifications.
This webhook must support the newer adaptive cards format required by Teams flows.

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
