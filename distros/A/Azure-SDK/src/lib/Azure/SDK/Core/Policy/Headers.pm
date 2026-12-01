use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core::Policy;

class Azure::SDK::Core::Policy::Headers :isa(Azure::SDK::Core::Policy) {
    field $headers :param :reader = {};

    method send ($context, $request, $next) {
        for my $name ( keys $headers->%* ) {
            $request->set_header($name, $headers->{$name})
                unless defined $request->header($name);
        }

        my $per_call = $context->options_for('headers', {});
        if ( ref $per_call eq 'HASH' ) {
            for my $name ( keys $per_call->%* ) {
                $request->set_header($name, $per_call->{$name});
            }
        }

        return $next->($context, $request);
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Core::Policy::Headers - default and per-call header shaping policy

=head1 DESCRIPTION

C<Azure::SDK::Core::Policy::Headers> applies default headers that are not
already set on the request, then applies per-call headers supplied through the
context option C<headers>. Per-call headers always win.

This is a per-call policy: it should run once, before the retry boundary.

=head1 CONSTRUCTOR

=head2 new

Named parameters:

=over 4

=item C<headers>

Optional hashref of default headers. Defaults to an empty hashref.

=back

=head1 METHODS

=head2 send

Applies the headers and delegates to C<$next>.

=head1 SEE ALSO

L<Azure::SDK::Core::Policy>

=cut
