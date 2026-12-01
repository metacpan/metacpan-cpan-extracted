use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core::Policy;

class Azure::SDK::Core::Policy::Retry :isa(Azure::SDK::Core::Policy) {
    use Scalar::Util qw(blessed);
    use Time::HiRes ();
    use Time::Local ();

    field $max_retries  :param :reader = 3;
    field $base_delay   :param :reader = 0.5;
    field $retry_status :param = undef;
    field $sleeper      :param = undef;

    ADJUST {
        $retry_status //= { map { $_ => 1 } 408, 429, 500, 502, 503, 504, 599 };
        $sleeper      //= sub ($seconds) { Time::HiRes::sleep($seconds) };
    }

    method send ($context, $request, $next) {
        my $attempt = 0;
        my $response;

        while (1) {
            $context->begin_attempt;

            my $result = eval { $next->($context, $request) };
            my $error  = $@;

            if ($error) {
                die $error
                    if blessed($error) && $error->isa('Azure::SDK::Core::Error');

                # The transport raised an exception (a connection/network error
                # thrown instead of returned as a status). Treat it as transient:
                # retry until attempts are exhausted, then rethrow the last error.
                die $error if $attempt >= $max_retries;
                $sleeper->( $self->_retry_delay(undef, $attempt) );
                $attempt++;
                next;
            }

            $response = $result;

            last unless $self->_should_retry($response);
            last if $attempt >= $max_retries;

            $sleeper->( $self->_retry_delay($response, $attempt) );
            $attempt++;
        }

        return $response;
    }

    method _should_retry ($response) {
        return $retry_status->{ $response->status } ? 1 : 0;
    }

    # Returns seconds to sleep before the next attempt.
    # Prefers server-provided Retry-After-Ms / Retry-After headers (capped at 60s)
    # so Azure throttling responses are honoured; falls back to exponential
    # backoff with equal jitter. The response is undef on a transport exception.
    method _retry_delay ($response, $attempt) {
        if (defined $response) {
            if (my $ms = $response->header('retry-after-ms')) {
                $ms =~ s/\A\s+|\s+\z//g;
                if ($ms =~ /\A[0-9]+\z/) {
                    my $s = $ms / 1000;
                    return $s > 60 ? 60 : $s;
                }
            }
            if (defined(my $ra = $response->header('retry-after'))) {
                $ra =~ s/\A\s+|\s+\z//g;
                if ($ra =~ /\A[0-9]+\z/) {
                    return $ra > 60 ? 60 : $ra + 0;
                }
                if (defined(my $secs = _http_date_delay($ra))) {
                    return $secs > 60 ? 60 : $secs;
                }
            }
        }

        # Exponential backoff with equal jitter so a fleet of clients does not
        # retry in lockstep; the delay falls within [d/2, d] where
        # d = base_delay * 2 ** attempt.
        my $delay = $base_delay * ( 2 ** $attempt );
        my $half  = $delay / 2;
        return $half + rand() * $half;
    }

    # Parses an RFC 1123 HTTP-date Retry-After value and returns the number of
    # seconds until that time (never negative), or undef when the value is not an
    # HTTP-date.
    sub _http_date_delay ($value) {
        my %month = (
            Jan => 0, Feb => 1, Mar => 2, Apr => 3, May => 4,  Jun => 5,
            Jul => 6, Aug => 7, Sep => 8, Oct => 9, Nov => 10, Dec => 11,
        );

        return undef unless $value =~ m{
            \A \s* \w+ ,\s*
            (\d{1,2}) \s+ (\w{3}) \s+ (\d{4}) \s+
            (\d{2}) : (\d{2}) : (\d{2}) \s* GMT \s* \z
        }x;

        my ($mday, $mon, $year, $hour, $min, $sec) = ($1, $2, $3, $4, $5, $6);
        return undef unless defined $month{$mon};

        my $epoch = eval {
            Time::Local::timegm($sec, $min, $hour, $mday, $month{$mon}, $year);
        };
        return undef if $@;

        my $delay = $epoch - time;
        return $delay > 0 ? $delay : 0;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Core::Policy::Retry - per-try retry policy

=head1 DESCRIPTION

C<Azure::SDK::Core::Policy::Retry> is the per-try boundary in the pipeline. It
invokes its continuation and retries up to C<max_retries> additional times when
the response carries a transient status code or the transport raises an
exception (a thrown connection/network error). The delay before each retry
honors a server C<Retry-After-Ms> or C<Retry-After> header (the latter as either
delta-seconds or an HTTP-date, capped at 60s) and otherwise uses exponential
backoff with equal jitter so independent clients do not retry in lockstep.

Exceptions that are already L<Azure::SDK::Core::Error> objects are treated as
terminal SDK-defined failures and are rethrown without retry. For example, the
default HTTP transport raises C<ResponseTooLarge> this way when a response body
exceeds C<max_response_bytes>.

Because the retry policy calls C<$next> more than once, every policy ordered
after it in the pipeline (for example the credential policy) runs again on each
attempt. Policies ordered before it run only once.

=head1 CONSTRUCTOR

=head2 new

Named parameters:

=over 4

=item C<max_retries>

Optional maximum number of additional attempts. Defaults to 3.

=item C<base_delay>

Optional base backoff delay in seconds. Defaults to 0.5. The fallback delay
before attempt I<n> uses equal jitter within C<[d/2, d]> where
C<d = base_delay * 2 ** n>.

=item C<retry_status>

Optional hashref whose keys are the HTTP status codes that should be retried.
Defaults to 408, 429, 500, 502, 503, 504, and 599. C<HTTP::Tiny> reports
transport failures as status 599, so the default policy treats them as
transient.

=item C<sleeper>

Optional coderef invoked with the delay in seconds. Defaults to
C<Time::HiRes::sleep>. Tests pass a no-op to avoid real waits.

=back

=head1 METHODS

=head2 send

Runs the request, retrying on transient statuses, and returns the final
response.

=head1 SEE ALSO

L<Azure::SDK::Core::Policy>, L<Azure::SDK::Core::Pipeline>

=cut
