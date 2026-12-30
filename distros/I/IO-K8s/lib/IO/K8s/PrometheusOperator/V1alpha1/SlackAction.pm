package IO::K8s::PrometheusOperator::V1alpha1::SlackAction;
# ABSTRACT: SlackAction configures a single Slack action that is sent with each notification.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s confirm => '+IO::K8s::PrometheusOperator::V1alpha1::SlackConfirmationField';
k8s name    => Str;
k8s style   => Str;
k8s text    => Str, { required => 'schema' };
k8s type    => Str, { required => 'schema' };
k8s url     => Str;
k8s value   => Str;








1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::SlackAction - SlackAction configures a single Slack action that is sent with each notification.

=head1 VERSION

version 1.114

=head2 confirm

confirm defines an optional confirmation dialog that appears before the action is executed.
When set, users must confirm their intent before the action proceeds.

=head2 name

name defines a unique identifier for the action within the message.
This value is sent back to your application when the action is triggered.

=head2 style

style defines the visual appearance of the action element.
Valid values include "default", "primary" (green), and "danger" (red).

=head2 text

text defines the user-visible label displayed on the action element.
For buttons, this is the button text. For select menus, this is the placeholder text.

=head2 type

type defines the type of interactive component.
Common values include "button" for clickable buttons and "select" for dropdown menus.

=head2 url

url defines the URL to open when the action is triggered.
Only applicable for button-type actions. When set, clicking the button opens this URL.

=head2 value

value defines the payload sent when the action is triggered.
This data is included in the callback sent to your application.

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
