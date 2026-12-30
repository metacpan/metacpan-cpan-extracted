package IO::K8s::PrometheusOperator::V1alpha1::DiscordConfig;
# ABSTRACT: DiscordConfig configures notifications via Discord.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s apiURL       => 'Core::V1::SecretKeySelector', { required => 'schema' };
k8s avatarURL    => Str, { pattern => qr/^https?:\/\/.+$/ };
k8s content      => Str;
k8s httpConfig   => '+IO::K8s::PrometheusOperator::V1alpha1::HTTPConfig';
k8s message      => Str;
k8s sendResolved => Bool;
k8s title        => Str;
k8s username     => Str;









1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::DiscordConfig - DiscordConfig configures notifications via Discord.

=head1 VERSION

version 1.114

=head2 apiURL

apiURL defines the secret's key that contains the Discord webhook URL.
The secret needs to be in the same namespace as the AlertmanagerConfig
object and accessible by the Prometheus Operator.

=head2 avatarURL

avatarURL defines the avatar url of the message sender.

=head2 content

content defines the template of the content's body.

=head2 httpConfig

httpConfig defines the HTTP client configuration.

=head2 message

message defines the template of the message's body.

=head2 sendResolved

sendResolved defines whether or not to notify about resolved alerts.

=head2 title

title defines the template of the message's title.

=head2 username

username defines the username of the message sender.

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
