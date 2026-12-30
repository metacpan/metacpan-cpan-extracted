package IO::K8s::PrometheusOperator::V1alpha1::PagerDutyImageConfig;
# ABSTRACT: PagerDutyImageConfig attaches images to an incident
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s alt  => Str;
k8s href => Str;
k8s src  => Str;




1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::PagerDutyImageConfig - PagerDutyImageConfig attaches images to an incident

=head1 VERSION

version 1.114

=head2 alt

alt is the optional alternative text for the image.

=head2 href

href defines the optional URL; makes the image a clickable link.

=head2 src

src of the image being attached to the incident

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
