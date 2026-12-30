package IO::K8s::PrometheusOperator::V1alpha1::SlackField;
# ABSTRACT: SlackField configures a single Slack field that is sent with each notification.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s short => Bool;
k8s title => Str, { required => 'schema' };
k8s value => Str, { required => 'schema' };




1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::SlackField - SlackField configures a single Slack field that is sent with each notification.

=head1 VERSION

version 1.114

=head2 short

short determines whether this field can be displayed alongside other short fields.
When true, Slack may display this field side by side with other short fields.
When false or not specified, the field takes the full width of the message.

=head2 title

title defines the label or header text displayed for this field.
This appears as bold text above the field value in the Slack message.

=head2 value

value defines the content or data displayed for this field.
This appears below the title and can contain plain text or Slack markdown.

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
