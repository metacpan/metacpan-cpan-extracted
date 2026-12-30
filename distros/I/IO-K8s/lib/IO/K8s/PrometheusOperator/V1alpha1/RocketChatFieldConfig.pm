package IO::K8s::PrometheusOperator::V1alpha1::RocketChatFieldConfig;
# ABSTRACT: RocketChatFieldConfig defines additional fields for RocketChat messages.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s short => Bool;
k8s title => Str;
k8s value => Str;




1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::RocketChatFieldConfig - RocketChatFieldConfig defines additional fields for RocketChat messages.

=head1 VERSION

version 1.114

=head2 short

short defines whether this field should be a short field.
When true, the field may be displayed inline with other short fields to save space.

=head2 title

title defines the title of this field.
This appears as bold text labeling the field content.

=head2 value

value defines the value of this field, displayed underneath the title.
This contains the actual data or content for the field.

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
