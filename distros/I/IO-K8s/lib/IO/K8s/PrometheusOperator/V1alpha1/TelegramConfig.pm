package IO::K8s::PrometheusOperator::V1alpha1::TelegramConfig;
# ABSTRACT: TelegramConfig configures notifications via Telegram.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s apiURL               => Str, { pattern => qr/^https?:\/\/.+$/ };
k8s botToken             => 'Core::V1::SecretKeySelector';
k8s botTokenFile         => Str;
k8s chatID               => Int, { required => 'schema' };
k8s disableNotifications => Bool;
k8s httpConfig           => '+IO::K8s::PrometheusOperator::V1alpha1::HTTPConfig';
k8s message              => Str;
k8s messageThreadID      => Int;
k8s parseMode            => Str, { enum => [qw(MarkdownV2 Markdown HTML)] };
k8s sendResolved         => Bool;











1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::TelegramConfig - TelegramConfig configures notifications via Telegram.

=head1 VERSION

version 1.114

=head2 apiURL

apiURL defines the Telegram API URL, e.g. https://api.telegram.org.
If not specified, the default Telegram API URL will be used.

=head2 botToken

botToken defines the Telegram bot token. It is mutually exclusive with `botTokenFile`.
The secret needs to be in the same namespace as the AlertmanagerConfig
object and accessible by the Prometheus Operator.
Either `botToken` or `botTokenFile` is required.

=head2 botTokenFile

botTokenFile defines the file to read the Telegram bot token from.
It is mutually exclusive with `botToken`.
Either `botToken` or `botTokenFile` is required.
It requires Alertmanager >= v0.26.0.

=head2 chatID

chatID defines the Telegram chat ID where messages will be sent.
This can be a user ID, group ID, or channel ID (with @ prefix for public channels).

=head2 disableNotifications

disableNotifications controls whether Telegram notifications are sent silently.
When true, users will receive the message without notification sounds.

=head2 httpConfig

httpConfig defines the HTTP client configuration for Telegram API requests.

=head2 message

message defines the message template for the Telegram notification.
This is the content that will be sent to the specified chat.

=head2 messageThreadID

messageThreadID defines the Telegram Group Topic ID for threaded messages.
This allows sending messages to specific topics within Telegram groups.
It requires Alertmanager >= 0.28.0.

=head2 parseMode

parseMode defines the parse mode for telegram message formatting.
Valid values are "MarkdownV2", "Markdown", and "HTML".
This determines how text formatting is interpreted in the message.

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
