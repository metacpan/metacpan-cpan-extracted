use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Core::Context {
    field $request_id     :param :reader = undef;
    field $options        :param :reader = {};
    field $attempt        :reader = 0;

    method options_for ($key, $default = undef) {
        return exists $options->{$key} ? $options->{$key} : $default;
    }

    method set_request_id ($value) {
        $request_id = $value;
        return $self;
    }

    method begin_attempt () {
        $attempt++;
        return $attempt;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Core::Context - per-request metadata bag for the Perl Azure SDK core

=head1 SYNOPSIS

  my $context = Azure::SDK::Core::Context->new(
      options => { timeout => 30 },
  );

  $context->set_request_id('a-guid');
  my $timeout = $context->options_for('timeout', 60);

=head1 DESCRIPTION

C<Azure::SDK::Core::Context> carries request-scoped metadata through the
pipeline: the client request id, per-call options, and the current retry
attempt counter. Policies read and update the context as a request flows
through the pipeline.

=head1 CONSTRUCTOR

=head2 new

Named parameters:

=over 4

=item C<request_id>

Optional client request id. Defaults to C<undef> until a diagnostics policy
assigns one.

=item C<options>

Optional hashref of per-call options. Defaults to an empty hashref.

=back

=head1 METHODS

=head2 request_id

Returns the current client request id.

=head2 attempt

Returns the current retry attempt count.

=head2 options_for

  my $value = $context->options_for($key, $default);

Returns the per-call option for C<$key>, or C<$default> when it is absent.

=head2 set_request_id

Sets the client request id and returns the context for chaining.

=head2 begin_attempt

Increments and returns the retry attempt counter. The retry policy calls this
before each transport attempt.

=head1 SEE ALSO

L<Azure::SDK::Core::Pipeline>, L<Azure::SDK::Core::Policy::Diagnostics>

=cut
