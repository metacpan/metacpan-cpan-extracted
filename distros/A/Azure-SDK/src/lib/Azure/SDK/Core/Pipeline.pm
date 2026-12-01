use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Core::Pipeline {
    use Carp qw(croak);

    field $policies  :param :reader = [];
    field $transport :param :reader = undef;

    field $chain = undef;

    ADJUST {
        croak 'Azure::SDK::Core::Pipeline requires an arrayref of policies'
            unless ref $policies eq 'ARRAY';
        croak 'Azure::SDK::Core::Pipeline requires a transport'
            unless defined $transport && $transport->can('send');
    }

    method send ($context, $request) {
        $chain //= $self->_build_chain;
        return $chain->($context, $request);
    }

    # Composes the policies and transport into a single nested continuation once;
    # the chain is reused across every send.
    method _build_chain () {
        my $transport_ref = $transport;
        my $next = sub ($ctx, $req) {
            return $transport_ref->send($req);
        };

        for my $policy ( reverse $policies->@* ) {
            my $inner = $next;
            $next = sub ($ctx, $req) {
                return $policy->send($ctx, $req, $inner);
            };
        }

        return $next;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Core::Pipeline - ordered policy pipeline for the Perl Azure SDK core

=head1 SYNOPSIS

  my $pipeline = Azure::SDK::Core::Pipeline->new(
      policies  => [ $headers_policy, $retry_policy, $credential_policy ],
      transport => $transport,
  );

  my $response = $pipeline->send($context, $request);

=head1 DESCRIPTION

C<Azure::SDK::Core::Pipeline> runs a request through an ordered list of
policies, ending at the transport. The policy list is plain and explicit: the
first policies are per-call, the retry policy is the per-try boundary, and the
policies after it are re-run on every attempt because the retry policy invokes
its continuation more than once.

The pipeline composes the policies into a chain of C<$next> continuations so
each policy is called as C<< $policy->send($context, $request, $next) >> and the
innermost continuation calls C<< $transport->send($request) >>.

=head1 CONSTRUCTOR

=head2 new

Named parameters:

=over 4

=item C<policies>

Optional arrayref of policy objects in execution order. Defaults to an empty
arrayref.

=item C<transport>

Required transport implementing C<send($request)>.

=back

=head1 METHODS

=head2 send

  my $response = $pipeline->send($context, $request);

Runs the request through the policy chain and returns the resulting
L<Azure::SDK::Core::Response>.

=head1 SEE ALSO

L<Azure::SDK::Core::Policy>, L<Azure::SDK::Core::Transport>

=cut
