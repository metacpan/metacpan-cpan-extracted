package IO::K8s::PrometheusOperator::V1alpha1::TimeInterval;
# ABSTRACT: TimeInterval describes intervals of time
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s daysOfMonth => ['+IO::K8s::PrometheusOperator::V1alpha1::DayOfMonthRange'];
k8s months      => [Str], { pattern => '^((?i)january|february|march|april|may|june|july|august|september|october|november|december|1[0-2]|[1-9])(?:((:((?i)january|february|march|april|may|june|july|august|september|october|november|december|1[0-2]|[1-9]))$)|$)' };
k8s times       => ['+IO::K8s::PrometheusOperator::V1alpha1::TimeRange'];
k8s weekdays    => [Str], { pattern => '^((?i)sun|mon|tues|wednes|thurs|fri|satur)day(?:((:(sun|mon|tues|wednes|thurs|fri|satur)day)$)|$)' };
k8s years       => [Str], { pattern => qr/^2\d{3}(?::2\d{3}|$)/ };






1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::TimeInterval - TimeInterval describes intervals of time

=head1 VERSION

version 1.114

=head2 daysOfMonth

daysOfMonth defines a list of DayOfMonthRange

=head2 months

months defines a list of MonthRange

=head2 times

times defines a list of TimeRange

=head2 weekdays

weekdays defines a list of WeekdayRange

=head2 years

years defines a list of YearRange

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
