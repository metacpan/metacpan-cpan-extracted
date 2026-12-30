package IO::K8s::PrometheusOperator::V1alpha1::PagerDutyLinkConfig;
# ABSTRACT: PagerDutyLinkConfig attaches text links to an incident
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s alt  => Str;
k8s href => Str;



1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::PagerDutyLinkConfig - PagerDutyLinkConfig attaches text links to an incident

=head1 VERSION

version 1.114

=head2 alt

alt defines the text that describes the purpose of the link, and can be used as the link's text.

=head2 href

href defines the URL of the link to be attached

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
