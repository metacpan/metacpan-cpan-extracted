package IO::K8s::PrometheusOperator::V1alpha1::RocketChatActionConfig;
# ABSTRACT: RocketChatActionConfig defines actions for RocketChat messages.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s msg  => Str;
k8s text => Str;
k8s url  => Str;




1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::RocketChatActionConfig - RocketChatActionConfig defines actions for RocketChat messages.

=head1 VERSION

version 1.114

=head2 msg

msg defines the message to send when the button is clicked.
This allows the button to post a predefined message to the channel.

=head2 text

text defines the button text displayed to users.
This is the label that appears on the interactive button.

=head2 url

url defines the URL the button links to when clicked.
This creates a clickable button that opens the specified URL.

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
