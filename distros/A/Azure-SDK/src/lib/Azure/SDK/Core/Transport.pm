use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Core::Transport {
    use Carp qw(croak);

    method send ($request) {
        croak ref($self) . ' must implement send($request)';
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Core::Transport - narrow transport interface for the Perl Azure SDK core

=head1 DESCRIPTION

C<Azure::SDK::Core::Transport> is the base class that defines the narrow
interface the pipeline uses to perform HTTP. Concrete transports subclass it
and implement C<send>. Keeping the transport behind this interface lets service
clients stay independent of any particular HTTP library and lets tests inject a
mock transport.

=head1 METHODS

=head2 send

  my $response = $transport->send($request);

Performs the request and returns an L<Azure::SDK::Core::Response>. The base
implementation throws; subclasses must override it.

=head1 SEE ALSO

L<Azure::SDK::Core::Transport::Default>, L<Azure::SDK::Core::Pipeline>

=cut
