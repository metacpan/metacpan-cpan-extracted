use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Core::Policy {
    use Carp qw(croak);

    method send ($context, $request, $next) {
        croak ref($self) . ' must implement send($context, $request, $next)';
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Core::Policy - policy contract for the Perl Azure SDK pipeline

=head1 SYNOPSIS

  use Azure::SDK::Core::Policy;

  class My::Policy :isa(Azure::SDK::Core::Policy) {
      method send ($context, $request, $next) {
          $request->set_header('x-ms-custom', 'value');
          return $next->($context, $request);
      }
  }

=head1 DESCRIPTION

C<Azure::SDK::Core::Policy> documents the contract every pipeline policy
implements. A policy is a small class with a single C<send> method. It may
inspect or mutate the request and context, then must call C<$next> to invoke
the next policy or the transport, and finally may inspect or mutate the
returned response.

Policies are held in a plain ordered array inside
L<Azure::SDK::Core::Pipeline>. There is no dynamic plugin discovery: ordering is
explicit and easy to reason about.

=head2 Per-call versus per-try

Per-call policies run once per logical operation (for example header shaping,
telemetry, and diagnostics). Per-try policies run again on every retry attempt
(for example applying a credential). The retry policy is the boundary between
the two groups.

=head1 METHODS

=head2 send

  my $response = $policy->send($context, $request, $next);

Processes the request and returns an L<Azure::SDK::Core::Response>. C<$next> is
a coderef invoked as C<< $next->($context, $request) >>. The base
implementation throws; subclasses must override it.

=head1 SEE ALSO

L<Azure::SDK::Core::Pipeline>, L<Azure::SDK::Core::Policy::Retry>

=cut
