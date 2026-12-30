package IO::K8s::PrometheusOperator::V1alpha1::PushoverConfig;
# ABSTRACT: PushoverConfig configures notifications via Pushover.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s device       => Str;
k8s expire       => Str, { pattern => qr/^(([0-9]+)y)?(([0-9]+)w)?(([0-9]+)d)?(([0-9]+)h)?(([0-9]+)m)?(([0-9]+)s)?(([0-9]+)ms)?$/ };
k8s html         => Bool;
k8s httpConfig   => '+IO::K8s::PrometheusOperator::V1alpha1::HTTPConfig';
k8s message      => Str;
k8s monospace    => Bool;
k8s priority     => Str;
k8s retry        => Str, { pattern => qr/^(([0-9]+)y)?(([0-9]+)w)?(([0-9]+)d)?(([0-9]+)h)?(([0-9]+)m)?(([0-9]+)s)?(([0-9]+)ms)?$/ };
k8s sendResolved => Bool;
k8s sound        => Str;
k8s title        => Str;
k8s token        => 'Core::V1::SecretKeySelector';
k8s tokenFile    => Str;
k8s ttl          => Str, { pattern => qr/^(0|(([0-9]+)y)?(([0-9]+)w)?(([0-9]+)d)?(([0-9]+)h)?(([0-9]+)m)?(([0-9]+)s)?(([0-9]+)ms)?)$/ };
k8s url          => Str;
k8s urlTitle     => Str;
k8s userKey      => 'Core::V1::SecretKeySelector';
k8s userKeyFile  => Str;



















1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::PushoverConfig - PushoverConfig configures notifications via Pushover.

=head1 VERSION

version 1.114

=head2 device

device defines the name of a specific device to send the notification to.
If not specified, the notification is sent to all user's devices.

=head2 expire

expire defines how long your notification will continue to be retried for,
unless the user acknowledges the notification. Only applies to priority 2 notifications.

=head2 html

html defines whether notification message is HTML or plain text.
When true, the message can include HTML formatting tags.
html and monospace formatting are mutually exclusive.

=head2 httpConfig

httpConfig defines the HTTP client configuration for Pushover API requests.

=head2 message

message defines the notification message content.
This is the main body text of the Pushover notification.

=head2 monospace

monospace optional HTML/monospace formatting for the message, see https://pushover.net/api#html
html and monospace formatting are mutually exclusive.

=head2 priority

priority defines the notification priority level.
See https://pushover.net/api#priority for valid values and behavior.

=head2 retry

retry defines how often the Pushover servers will send the same notification to the user.
Must be at least 30 seconds. Only applies to priority 2 notifications.

=head2 sendResolved

sendResolved defines whether or not to notify about resolved alerts.

=head2 sound

sound defines the name of one of the sounds supported by device clients.
This overrides the user's default sound choice for this notification.

=head2 title

title defines the notification title displayed in the Pushover message.
This appears as the bold header text in the notification.

=head2 token

token defines the secret's key that contains the registered application's API token.
See https://pushover.net/apps for application registration.
The secret needs to be in the same namespace as the AlertmanagerConfig
object and accessible by the Prometheus Operator.
Either `token` or `tokenFile` is required.

=head2 tokenFile

tokenFile defines the token file that contains the registered application's API token.
See https://pushover.net/apps for application registration.
Either `token` or `tokenFile` is required.
It requires Alertmanager >= v0.26.0.

=head2 ttl

ttl defines the time to live for the alert notification.
This determines how long the notification remains active before expiring.

=head2 url

url defines a supplementary URL shown alongside the message.
This creates a clickable link within the Pushover notification.

=head2 urlTitle

urlTitle defines a title for the supplementary URL.
If not specified, the raw URL is shown instead.

=head2 userKey

userKey defines the secret's key that contains the recipient user's user key.
The secret needs to be in the same namespace as the AlertmanagerConfig
object and accessible by the Prometheus Operator.
Either `userKey` or `userKeyFile` is required.

=head2 userKeyFile

userKeyFile defines the user key file that contains the recipient user's user key.
Either `userKey` or `userKeyFile` is required.
It requires Alertmanager >= v0.26.0.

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
