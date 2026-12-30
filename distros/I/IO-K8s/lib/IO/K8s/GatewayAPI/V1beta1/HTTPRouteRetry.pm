package IO::K8s::GatewayAPI::V1beta1::HTTPRouteRetry;
# ABSTRACT: Retry defines the configuration for when to retry an HTTP request.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s attempts => Int, { minimum => 0, default => 1 };
k8s backoff  => Str, { pattern => qr/^([0-9]{1,5}(h|m|s|ms)){1,4}$/ };
k8s codes    => [Int], { minimum => 400, maximum => 599 };




1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::GatewayAPI::V1beta1::HTTPRouteRetry - Retry defines the configuration for when to retry an HTTP request.

=head1 VERSION

version 1.114

=head2 attempts

Attempts specifies the maximum number of times an individual request
from the Gateway to a backend should be retried in addition to the
initial request.

If the maximum number of retries has been attempted without a successful
response from the backend, the Gateway MUST return an error.

An explicit zero value MUST disable retries.

Support: Extended

=head2 backoff

Backoff specifies the base interval for a backoff strategy between
retry attempts and is represented in Gateway API Duration formatting.
The duration a Gateway waits before a retry attempt is determined
by the base interval and the implementation's retry strategy.

Implementations MAY add random jitter and MAY cap the delay at an
implementation-defined maximum, which SHOULD NOT be less than the base
interval. The precise backoff curve and jitter calculation are
implementation-specific and not exposed in the Gateway API specification.
Implementations typically apply exponential backoff with jitter to
mitigate thundering-herd issues.

If a Request timeout (`rules[].timeouts.request`) is configured on the
route, the entire duration of the initial request and any retry attempts
MUST not exceed the Request timeout duration. If any retry attempts are
still in progress when the Request timeout duration has been reached,
these SHOULD be canceled if possible and the Gateway MUST immediately
return a timeout error.

If a BackendRequest timeout (`rules[].timeouts.backendRequest`) is
configured on the route, any retry attempts which reach the configured
BackendRequest timeout duration without a response SHOULD be canceled if
possible and the Gateway SHOULD schedule the next retry attempt according
to the configured backoff.

If a BackendRequest timeout is _not_ configured on the route, retry
attempts MAY time out after an implementation default duration, or MAY
remain pending until a configured Request timeout or implementation
default duration for total request time is reached.

When this field is unspecified, the backoff strategy and base interval
are implementation-specific.

Implementations which retry immediately with no backoff MUST NOT advertise
support for this field and MUST set the Accepted Condition for the Route
to `status: False` with a Reason of `UnsupportedValue` when this field is
set.

Support: Implementation-specific

=head2 codes

Codes defines the HTTP response status codes for which a backend request
should be retried.

Support: Extended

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
