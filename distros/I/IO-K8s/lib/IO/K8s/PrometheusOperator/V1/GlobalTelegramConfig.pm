package IO::K8s::PrometheusOperator::V1::GlobalTelegramConfig;
# ABSTRACT: telegram defines the default Telegram config
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s apiURL       => Str, { pattern => qr/^(http|https):\/\/.+$/ };
k8s botToken     => 'Core::V1::SecretKeySelector';
k8s botTokenFile => Str;




1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1::GlobalTelegramConfig - telegram defines the default Telegram config

=head1 VERSION

version 1.114

=head2 apiURL

apiURL defines he default Telegram API URL.

It requires Alertmanager >= v0.24.0.

=head2 botToken

botToken represents the bot token configuration for Telegram.
It is mutually exclusive with `botTokenFile`.
It requires Alertmanager >= v0.31.0.

=head2 botTokenFile

botTokenFile defines the file to read the Telegram bot token from.
It is mutually exclusive with `botToken`.
It requires Alertmanager >= v0.31.0.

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
