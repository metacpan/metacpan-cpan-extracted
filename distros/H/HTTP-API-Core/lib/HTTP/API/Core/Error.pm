package HTTP::API::Core::Error;

use strict;
use warnings;
use overload '""' => 'as_string', fallback => 1;
use Scalar::Util qw(blessed);

sub new {
    my $class = shift;
    die "error constructor options must be key/value pairs\n" if @_ % 2;
    die "constructor option names must be scalars\n"
        if grep { ref($_) ne '' } @_[ grep { $_ % 2 == 0 } 0 .. $#_ ];
    my %args = @_;

    for my $name (qw(message category status method url retryable retry_after elapsed request_id)) {
        die "error $name must be a scalar or undef\n"
            if defined($args{$name}) && ref($args{$name}) ne '';
    }

    if (defined $args{response}) {
        my $response_class = blessed($args{response});
        die "error response must be an object with response accessors\n"
            if !defined($response_class)
            || !$args{response}->can('content')
            || !$args{response}->can('text')
            || !$args{response}->can('headers')
            || !$args{response}->can('header')
            || !$args{response}->can('json')
            || !$args{response}->can('rate_limit');
    }

    return bless \%args, $class;
}

sub message     { $_[0]->{message} }
sub category    { $_[0]->{category} }
sub status      { $_[0]->{status} }
sub method      { $_[0]->{method} }
sub url         { $_[0]->{url} }
sub retryable   { $_[0]->{retryable} ? 1 : 0 }
sub retry_after { $_[0]->{retry_after} }
sub elapsed     { $_[0]->{elapsed} }
sub request_id  { $_[0]->{request_id} }
sub response    { $_[0]->{response} }
sub body        { defined($_[0]->{response}) ? $_[0]->{response}->content : undef }
sub text        { defined($_[0]->{response}) ? $_[0]->{response}->text : undef }
sub headers     { defined($_[0]->{response}) ? $_[0]->{response}->headers : {} }
sub header      { defined($_[0]->{response}) ? $_[0]->{response}->header($_[1]) : undef }
sub json        { defined($_[0]->{response}) ? $_[0]->{response}->json : undef }
sub rate_limit  { defined($_[0]->{response}) ? $_[0]->{response}->rate_limit : undef }
sub as_string   { defined($_[0]->{message}) ? $_[0]->{message} : 'HTTP API core error' }

# Use only fixed labels and allowlisted scalar metadata. Diagnostic strings,
# URLs, request IDs, headers and bodies may contain credentials or user data.
sub log_summary {
    my ($self) = @_;

    my $category = defined($self->{category})
        && $self->{category} =~ /\A(?:encode|decode|transport|http|hook)\z/
        ? $self->{category} : 'unknown';
    my $method = defined($self->{method})
        && $self->{method} =~ /\A(?:GET|HEAD|POST|PUT|PATCH|DELETE|OPTIONS|TRACE|CONNECT)\z/
        ? $self->{method} : 'OTHER';

    my @parts = ('HTTP API error', "category=$category", "method=$method");
    my $status = $self->{status};
    push @parts, "status=$status" if defined($status)
        && $status =~ /\A[0-9]{3}\z/
        && $status >= 100 && $status <= 599;
    push @parts, 'retryable=' . ($self->{retryable} ? 1 : 0);

    return join(' ', @parts);
}


sub pagination_context { +{%{ $_[0]->{_diagnostic_pagination} || {} }} }
sub attempts { $_[0]->{_diagnostic_attempts} }
sub retry_history { [ map { +{%$_} } @{ $_[0]->{_diagnostic_history} || [] } ] }

sub diagnostic {
    my $self = shift;
    die "diagnostic options must be key/value pairs\n" if @_ % 2;
    for (my $i = 0; $i < @_; $i += 2) {
        die "diagnostic option names must be scalars\n"
            if !defined($_[$i]) || ref($_[$i]) ne '';
    }
    my %opts = @_;
    my %known = map { $_ => 1 }
        qw(include_url include_body include_request_id max_body);
    die "unknown diagnostic option: $_\n" for sort grep { !$known{$_} } keys %opts;
    for my $flag (qw(include_url include_body include_request_id)) {
        die "$flag must be a scalar\n" if ref($opts{$flag}) ne '';
    }
    my $max = exists $opts{max_body} ? $opts{max_body} : 4096;
    die "max_body must be an integer between 0 and 65536\n"
        if !defined($max) || ref($max) ne '' || $max !~ /\A[0-9]{1,5}\z/ || $max > 65536;
    my @lines = ($self->log_summary);
    for my $name (qw(attempts elapsed)) {
        my $v = $self->$name();
        push @lines, "$name=$v" if defined($v) && $v =~ /\A[0-9]{1,12}(?:\.[0-9]{1,12})?\z/;
    }
    my $pagination = $self->pagination_context;
    for my $key (qw(mode pages_fetched offset page page_size)) {
        my $v = $pagination->{$key};
        next unless defined $v;
        next unless $key eq 'mode' ? $v =~ /\A(?:offset|page|cursor|next_url)\z/ : $v =~ /\A[0-9]{1,20}\z/;
        push @lines, "pagination_$key=$v";
    }
    for my $entry (@{ $self->retry_history }) {
        push @lines, join(' ', 'attempt=' . $entry->{attempt}, $entry->{summary}, 'elapsed=' . $entry->{elapsed});
    }
    for my $pair ([include_url => 'url'], [include_body => 'body'], [include_request_id => 'request_id']) {
        next unless $opts{$pair->[0]};
        my $method = $pair->[1];
        my $v = $self->$method();
        next unless defined $v;
        my $limit = $method eq 'body' ? $max : 4096;
        my $truncated = length($v) > $limit;
        $v = substr($v, 0, $limit);
        $v =~ s/[\x00-\x1f\x7f-\x9f]/sprintf("\\x%02X", ord($&))/ge;
        push @lines, "$method=$v" . ($truncated ? ' [truncated]' : '');
    }
    return join("\n", @lines);
}

1;

__END__

=head1 NAME

HTTP::API::Core::Error - Structured errors from HTTP::API::Core

=head1 DESCRIPTION

HTTP::API::Core throws structured error objects. The C<category> value is the
primary machine-readable classification. Human-readable C<message> wording is
diagnostic and should not be parsed for program logic.

The stable categories are C<encode>, C<decode>, C<transport>, C<http>, and
C<hook>.

=head1 METHODS

=head2 new

Constructs a structured error with optional scalar metadata and an optional
response object implementing the response accessors. The client normally
creates these objects; custom transports and hooks may throw a structured
error to preserve its metadata.

=head2 message, category, status, method, url

Basic structured error metadata.

=head2 retryable, retry_after

Retry-related metadata.

=head2 elapsed, request_id

Observability metadata when available.

=head2 response

Returns the associated L<HTTP::API::Core::Response> for HTTP/decode errors,
or C<undef> when no response exists.

=head2 body, text

Return associated raw response content, or C<undef> when there is no response.

=head2 headers

Returns a defensive copy of response headers. Without a response, returns an
empty hash reference.

=head2 header($name)

Returns one response header, or C<undef> when no response exists.

=head2 json

Explicitly decodes the associated response body as JSON using the response
object's C<json> semantics. Without a response, returns C<undef>.

=head2 rate_limit

Returns normalized rate-limit metadata when an associated response exists.

=head2 as_string

Returns the human-readable diagnostic message. Exact message wording is not
part of the machine-readable compatibility contract.

=head2 diagnostic

Returns multiline diagnostic information with safe metadata by default.
C<include_url>, C<include_body> and C<include_request_id> explicitly expose
potentially sensitive data. Use only in protected logs. C<max_body> limits
body characters before control-character escaping (default 4096, maximum 65536).
Pass these options as key/value pairs. Option names must be defined scalars;
unknown options are rejected. The C<include_*> flags accept scalars, with false
values (including C<undef>) leaving details disabled. C<max_body> accepts one
to five ASCII digits from 0 through 65536. Invalid options fail before optional
details are read, without Perl warnings.

=head2 pagination_context

Returns a defensive copy of numeric page position and pagination mode when
an HTTP or JSON decoding error occurs during page retrieval. No cursor or URL
is included.

=head2 attempts, retry_history

Return the number of request attempts when available and a defensive copy
of up to the last 20 failed attempt summaries.

=head2 log_summary

Returns a deliberately limited single-line error summary suitable for routine
operational logs. It uses only allowlisted category and HTTP method values, an
HTTP status in the 100-599 range when present, and a boolean retryable flag.
It never interpolates the URL, raw message, request ID, headers or response
body, any of which may contain secrets. Unknown categories and methods are
shown as C<unknown> and C<OTHER>.

Example:

  warn $error->log_summary, "\n";

Use C<message>, C<url> and response-body accessors only in a suitably protected
diagnostic context. This method does not sanitize other values that application
code may add to the same log line.

=cut
