use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core::Policy;

class Azure::SDK::Core::Policy::Credential :isa(Azure::SDK::Core::Policy) {
    use Carp qw(croak);

    field $credential :param :reader = undef;

    ADJUST {
        croak 'Azure::SDK::Core::Policy::Credential requires a credential'
            unless defined $credential && $credential->can('apply');
    }

    method send ($context, $request, $next) {
        $credential->apply($request);
        return $next->($context, $request);
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Core::Policy::Credential - applies a credential to the request

=head1 DESCRIPTION

C<Azure::SDK::Core::Policy::Credential> calls the credential's C<apply> method to
authenticate the request, then delegates to C<$next>.

This is a per-try policy: it must run after the retry boundary so the request is
re-authenticated on every attempt, which matters for time-sensitive
signatures and refreshed tokens.

=head1 CONSTRUCTOR

=head2 new

Named parameters:

=over 4

=item C<credential>

Required. An L<Azure::SDK::Core::Credential> implementing C<apply>.

=back

=head1 METHODS

=head2 send

Applies the credential and delegates to C<$next>.

=head1 SEE ALSO

L<Azure::SDK::Core::Policy>, L<Azure::SDK::Core::Credential>

=cut
