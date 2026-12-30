package IO::K8s::PrometheusOperator::V1alpha1::Receiver;
# ABSTRACT: Receiver defines one or more notification integrations.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s discordConfigs    => ['+IO::K8s::PrometheusOperator::V1alpha1::DiscordConfig'];
k8s emailConfigs      => ['+IO::K8s::PrometheusOperator::V1alpha1::EmailConfig'];
k8s msteamsConfigs    => ['+IO::K8s::PrometheusOperator::V1alpha1::MSTeamsConfig'];
k8s msteamsv2Configs  => ['+IO::K8s::PrometheusOperator::V1alpha1::MSTeamsV2Config'];
k8s name              => Str, { required => 'schema' };
k8s opsgenieConfigs   => ['+IO::K8s::PrometheusOperator::V1alpha1::OpsGenieConfig'];
k8s pagerdutyConfigs  => ['+IO::K8s::PrometheusOperator::V1alpha1::PagerDutyConfig'];
k8s pushoverConfigs   => ['+IO::K8s::PrometheusOperator::V1alpha1::PushoverConfig'];
k8s rocketchatConfigs => ['+IO::K8s::PrometheusOperator::V1alpha1::RocketChatConfig'];
k8s slackConfigs      => ['+IO::K8s::PrometheusOperator::V1alpha1::SlackConfig'];
k8s snsConfigs        => ['+IO::K8s::PrometheusOperator::V1alpha1::SNSConfig'];
k8s telegramConfigs   => ['+IO::K8s::PrometheusOperator::V1alpha1::TelegramConfig'];
k8s victoropsConfigs  => ['+IO::K8s::PrometheusOperator::V1alpha1::VictorOpsConfig'];
k8s webexConfigs      => ['+IO::K8s::PrometheusOperator::V1alpha1::WebexConfig'];
k8s webhookConfigs    => ['+IO::K8s::PrometheusOperator::V1alpha1::WebhookConfig'];
k8s wechatConfigs     => ['+IO::K8s::PrometheusOperator::V1alpha1::WeChatConfig'];

















1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::Receiver - Receiver defines one or more notification integrations.

=head1 VERSION

version 1.114

=head2 discordConfigs

discordConfigs defines the list of Slack configurations.

=head2 emailConfigs

emailConfigs defines the list of Email configurations.

=head2 msteamsConfigs

msteamsConfigs defines the list of MSTeams configurations.
It requires Alertmanager >= 0.26.0.
Deprecated: Microsoft is deprecating the creation and usage
of Microsoft 365 connectors via Microsoft Teams.
Consider migrating to Flow-based MSTeamsV2.
https://devblogs.microsoft.com/microsoft365dev/retirement-of-office-365-connectors-within-microsoft-teams/

=head2 msteamsv2Configs

msteamsv2Configs defines the list of MSTeamsV2 configurations.
It requires Alertmanager >= 0.28.0.

=head2 name

name defines the name of the receiver. Must be unique across all items from the list.

=head2 opsgenieConfigs

opsgenieConfigs defines the list of OpsGenie configurations.

=head2 pagerdutyConfigs

pagerdutyConfigs defines the List of PagerDuty configurations.

=head2 pushoverConfigs

pushoverConfigs defines the list of Pushover configurations.

=head2 rocketchatConfigs

rocketchatConfigs defines the list of RocketChat configurations.
It requires Alertmanager >= 0.28.0.

=head2 slackConfigs

slackConfigs defines the list of Slack configurations.

=head2 snsConfigs

snsConfigs defines the list of SNS configurations

=head2 telegramConfigs

telegramConfigs defines the list of Telegram configurations.

=head2 victoropsConfigs

victoropsConfigs defines the list of VictorOps configurations.

=head2 webexConfigs

webexConfigs defines the list of Webex configurations.

=head2 webhookConfigs

webhookConfigs defines the List of webhook configurations.

=head2 wechatConfigs

wechatConfigs defines the list of WeChat configurations.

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
