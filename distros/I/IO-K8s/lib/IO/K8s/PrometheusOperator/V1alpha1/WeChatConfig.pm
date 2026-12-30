package IO::K8s::PrometheusOperator::V1alpha1::WeChatConfig;
# ABSTRACT: WeChatConfig configures notifications via WeChat.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s agentID      => Str;
k8s apiSecret    => 'Core::V1::SecretKeySelector';
k8s apiURL       => Str, { pattern => qr/^https?:\/\/.+$/ };
k8s corpID       => Str;
k8s httpConfig   => '+IO::K8s::PrometheusOperator::V1alpha1::HTTPConfig';
k8s message      => Str;
k8s messageType  => Str;
k8s sendResolved => Bool;
k8s toParty      => Str;
k8s toTag        => Str;
k8s toUser       => Str;












1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::WeChatConfig - WeChatConfig configures notifications via WeChat.

=head1 VERSION

version 1.114

=head2 agentID

agentID defines the application agent ID within WeChat Work.
This identifies which WeChat Work application will send the notifications.

=head2 apiSecret

apiSecret defines the secret's key that contains the WeChat API key.
The secret needs to be in the same namespace as the AlertmanagerConfig
object and accessible by the Prometheus Operator.

=head2 apiURL

apiURL defines the WeChat API URL.
When not specified, defaults to the standard WeChat Work API endpoint.

=head2 corpID

corpID defines the corp id for authentication.
This is the unique identifier for your WeChat Work organization.

=head2 httpConfig

httpConfig defines the HTTP client configuration for WeChat API requests.

=head2 message

message defines the API request data as defined by the WeChat API.
This contains the actual notification content to be sent.

=head2 messageType

messageType defines the type of message to send.
Valid values include "text", "markdown", and other WeChat Work supported message types.

=head2 sendResolved

sendResolved defines whether or not to notify about resolved alerts.

=head2 toParty

toParty defines the target department(s) to receive the notification.
Can be a single department ID or multiple department IDs separated by '|'.

=head2 toTag

toTag defines the target tag(s) to receive the notification.
Can be a single tag ID or multiple tag IDs separated by '|'.

=head2 toUser

toUser defines the target user(s) to receive the notification.
Can be a single user ID or multiple user IDs separated by '|'.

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
