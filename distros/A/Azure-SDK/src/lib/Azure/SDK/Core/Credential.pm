use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Core::Credential {
    use Carp qw(croak);

    method applies_to_request () {
        return 0;
    }

    method apply ($request) {
        croak ref($self) . ' must implement apply($request)';
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Core::Credential - credential contract for the Perl Azure SDK core

=head1 DESCRIPTION

C<Azure::SDK::Core::Credential> is the base class that defines how a credential
authenticates a request. Concrete credentials subclass it and implement
C<apply>, mutating the request to add the appropriate authentication: a bearer
token header, a SAS query string, or a service-specific shared-key signature.

The shared core provides three credential types:

=over 4

=item *

L<Azure::SDK::Core::Credential::StaticToken> for bearer tokens.

=item *

L<Azure::SDK::Core::Credential::Sas> for shared access signatures.

=item *

L<Azure::SDK::Core::Credential::SharedKey> for account shared keys.

=back

=head1 METHODS

=head2 applies_to_request

  if ($credential->applies_to_request) { ... }

Returns true when the credential authenticates a request on its own by mutating
it through C<apply>, so the default pipeline can attach it automatically. The
base class returns false; request-applying credentials
(L<Azure::SDK::Core::Credential::StaticToken>, L<Azure::SDK::Core::Credential::Sas>)
override it to return true. Signing credentials such as
L<Azure::SDK::Core::Credential::SharedKey> leave it false because they need
service-specific canonicalization.

=head2 apply

  $credential->apply($request);

Mutates the request to add authentication. The base implementation throws;
subclasses must override it.

=head1 SEE ALSO

L<Azure::SDK::Core::Policy::Credential>

=cut
