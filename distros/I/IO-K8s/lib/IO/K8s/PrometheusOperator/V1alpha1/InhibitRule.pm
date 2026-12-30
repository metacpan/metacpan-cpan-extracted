package IO::K8s::PrometheusOperator::V1alpha1::InhibitRule;
# ABSTRACT: InhibitRule defines an inhibition rule that allows to mute alerts when other alerts are already firing.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s equal       => [Str];
k8s sourceMatch => ['+IO::K8s::PrometheusOperator::V1alpha1::Matcher'];
k8s targetMatch => ['+IO::K8s::PrometheusOperator::V1alpha1::Matcher'];




1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::InhibitRule - InhibitRule defines an inhibition rule that allows to mute alerts when other alerts are already firing.

=head1 VERSION

version 1.114

=head2 equal

equal defines labels that must have an equal value in the source and target alert
for the inhibition to take effect. This ensures related alerts are properly grouped.

=head2 sourceMatch

sourceMatch defines matchers for which one or more alerts have to exist for the inhibition
to take effect. The operator enforces that the alert matches the resource's namespace.
These are the "trigger" alerts that cause other alerts to be inhibited.

=head2 targetMatch

targetMatch defines matchers that have to be fulfilled in the alerts to be muted.
The operator enforces that the alert matches the resource's namespace.
When these conditions are met, matching alerts will be inhibited (silenced).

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
