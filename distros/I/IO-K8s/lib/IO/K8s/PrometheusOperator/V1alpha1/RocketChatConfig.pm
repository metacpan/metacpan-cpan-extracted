package IO::K8s::PrometheusOperator::V1alpha1::RocketChatConfig;
# ABSTRACT: RocketChatConfig configures notifications via RocketChat.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s actions      => ['+IO::K8s::PrometheusOperator::V1alpha1::RocketChatActionConfig'];
k8s apiURL       => Str, { pattern => qr/^https?:\/\/.+$/ };
k8s channel      => Str;
k8s color        => Str;
k8s emoji        => Str;
k8s fields       => ['+IO::K8s::PrometheusOperator::V1alpha1::RocketChatFieldConfig'];
k8s httpConfig   => '+IO::K8s::PrometheusOperator::V1alpha1::HTTPConfig';
k8s iconURL      => Str;
k8s imageURL     => Str;
k8s linkNames    => Bool;
k8s messageText  => Str;
k8s sendResolved => Bool;
k8s shortFields  => Bool;
k8s text         => Str;
k8s thumbURL     => Str;
k8s title        => Str;
k8s titleLink    => Str;
k8s token        => 'Core::V1::SecretKeySelector', { required => 'schema' };
k8s tokenID      => 'Core::V1::SecretKeySelector', { required => 'schema' };




















1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::RocketChatConfig - RocketChatConfig configures notifications via RocketChat.

=head1 VERSION

version 1.114

=head2 actions

actions defines interactive actions to include in the message.
These appear as buttons that users can click to trigger responses.

=head2 apiURL

apiURL defines the API URL for RocketChat.
Defaults to https://open.rocket.chat/ if not specified.

=head2 channel

channel defines the channel to send alerts to.
This can be a channel name (e.g., "#alerts") or a direct message recipient.

=head2 color

color defines the message color displayed in RocketChat.
This appears as a colored bar alongside the message.

=head2 emoji

emoji defines the emoji to be displayed as an avatar.
If provided, this emoji will be used instead of the default avatar or iconURL.

=head2 fields

fields defines additional fields for the message attachment.
These appear as structured key-value pairs within the message.

=head2 httpConfig

httpConfig defines the HTTP client configuration for RocketChat API requests.

=head2 iconURL

iconURL defines the icon URL for the message avatar.
This displays a custom image as the message sender's avatar.

=head2 imageURL

imageURL defines the image URL to display within the message.
This embeds an image directly in the message attachment.

=head2 linkNames

linkNames defines whether to enable automatic linking of usernames and channels.
When true, @username and #channel references become clickable links.

=head2 messageText

messageText is a top-level message text, shown above the attachment
and used in desktop and push notifications.
If unset, notifications show only a generic placeholder.
It requires Alertmanager >= v0.35.0.

=head2 sendResolved

sendResolved defines whether or not to notify about resolved alerts.

=head2 shortFields

shortFields defines whether to use short fields in the message layout.
When true, fields may be displayed side by side to save space.

=head2 text

text defines the message text to send.
This is optional because attachments can be used instead of or alongside text.

=head2 thumbURL

thumbURL defines the thumbnail URL for the message.
This displays a small thumbnail image alongside the message content.

=head2 title

title defines the message title displayed prominently in the message.
This appears as bold text at the top of the message attachment.

=head2 titleLink

titleLink defines the URL that the title will link to when clicked.
This makes the message title clickable in the RocketChat interface.

=head2 token

token defines the sender token for RocketChat authentication.
This is the personal access token or bot token used to authenticate API requests.
The secret needs to be in the same namespace as the AlertmanagerConfig
object and accessible by the Prometheus Operator.

=head2 tokenID

tokenID defines the sender token ID for RocketChat authentication.
This is the user ID associated with the token used for API requests.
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
