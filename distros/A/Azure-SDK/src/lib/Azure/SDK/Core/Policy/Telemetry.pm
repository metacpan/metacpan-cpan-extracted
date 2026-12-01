use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core::Policy;

class Azure::SDK::Core::Policy::Telemetry :isa(Azure::SDK::Core::Policy) {
    field $user_agent :param :reader;

    method send ($context, $request, $next) {
        $request->set_header('User-Agent', $user_agent)
            unless defined $request->header('user-agent');

        return $next->($context, $request);
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Core::Policy::Telemetry - user-agent shaping policy

=head1 DESCRIPTION

C<Azure::SDK::Core::Policy::Telemetry> sets a stable C<User-Agent> header for
SDK requests unless the caller already supplied one. This gives Azure a
consistent telemetry string identifying the Perl SDK and its version.

This is a per-call policy: it should run once, before the retry boundary.

=head1 CONSTRUCTOR

=head2 new

Named parameters:

=over 4

=item C<user_agent>

Required. The user-agent string to apply.

=back

=head1 METHODS

=head2 send

Applies the user-agent header and delegates to C<$next>.

=head1 SEE ALSO

L<Azure::SDK::Core::Policy>

=cut
