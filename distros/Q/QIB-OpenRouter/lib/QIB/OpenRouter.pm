package QIB::OpenRouter;
use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Encode qw(encode_utf8);
use HTTP::Tiny;
use JSON::PP ();
use Math::BigRat;
use Time::HiRes qw(sleep);

our $VERSION = '0.0.2';

my %ATTRIBUTION = (
    http_referer             => ['HTTP-Referer', 'OPENROUTER_HTTP_REFERER'],
    x_open_router_title      => ['X-OpenRouter-Title', 'OPENROUTER_X_OPEN_ROUTER_TITLE'],
    x_open_router_categories => ['X-OpenRouter-Categories', 'OPENROUTER_X_OPEN_ROUTER_CATEGORIES'],
);

sub new {
    my ($class, %args) = @_;
    my $url = $args{server_url} // 'https://openrouter.ai/api/v1';
    $url =~ s{/+\z}{};
    croak 'server_url must be an HTTPS base URL (HTTP is allowed for loopback fixtures)'
        unless $url =~ m{\A(?:https://[^/@\s?#]+|http://(?:localhost|127\.0\.0\.1|\[::1\])(?::[0-9]+)?)(?:/[^\s?#\\]*)?\z}i
            && $url !~ /[\\\x00-\x20\x7f]/;
    my $timeout = $args{timeout_ms} // 60_000;
    my $retries = $args{max_retries} // 2;
    croak 'timeout_ms must be a positive integer' unless $timeout =~ /\A[0-9]+\z/ && $timeout > 0;
    croak 'max_retries must be a nonnegative integer' unless $retries =~ /\A[0-9]+\z/;
    my %headers;
    for my $key (keys %ATTRIBUTION) {
        my ($header, $env) = @{ $ATTRIBUTION{$key} };
        my $value = $args{$key} // $ENV{$env};
        $headers{$header} = $value if defined $value;
    }
    return bless {
        url => $url, api_key => $args{api_key}, headers => \%headers,
        max_retries => $retries, zdr => $args{zdr} ? 1 : 0,
        client => $args{client} // HTTP::Tiny->new(
            verify_SSL => 1, max_redirect => 0, timeout => $timeout / 1000,
            agent => "QIB-OpenRouter/$VERSION",
        ),
        json => JSON::PP->new->utf8->allow_nonref(0),
        cost => Math::BigRat->new(0), costed_requests => 0,
    }, $class;
}

sub _escape {
    my ($value) = @_;
    my $bytes = encode_utf8($value);
    $bytes =~ s/([^a-zA-Z0-9._~-])/sprintf('%%%02X', ord($1))/ge;
    return $bytes;
}

sub _query {
    my ($query) = @_;
    my @pairs;
    for my $key (sort keys %{ $query // {} }) {
        my $arg = $query->{$key};
        for my $value (ref($arg) eq 'ARRAY' ? @$arg : ($arg)) {
            next unless defined $value;
            $value = $value ? 'true' : 'false' if JSON::PP::is_bool($value);
            croak "Invalid query value for $key" if ref $value;
            push @pairs, _escape($key) . '=' . _escape($value);
        }
    }
    return @pairs ? '?' . join('&', @pairs) : '';
}

sub request {
    my ($self, $method, $path, %args) = @_;
    croak 'Invalid HTTP method' unless defined($method) && $method =~ /\A[A-Z]+\z/;
    croak 'Expected an API-relative path' unless defined($path)
        && $path =~ m{\A/(?!/)[^?#\\\x00-\x20\x7f]*\z}
        && $path !~ m{(?:\A|/)(?:\.|%2e){1,2}(?:/|\z)}i;
    my $key = $self->{api_key} // $ENV{OPENROUTER_API_KEY};
    $key = $key->() if ref($key) eq 'CODE';
    my %headers = map { lc($_) => $self->{headers}{$_} } keys %{ $self->{headers} };
    for my $name (keys %{ $args{headers} // {} }) {
        $headers{lc $name} = $args{headers}{$name};
    }
    $headers{authorization} = $key =~ /\ABearer /i ? $key : "Bearer $key"
        if defined($key) && length($key);
    $headers{accept} = $args{on_event} ? 'text/event-stream' : 'application/json';
    my %options = (headers => \%headers);
    if (exists $args{body}) {
        $headers{'content-type'} = 'application/json';
        $options{content} = $self->{json}->encode($args{body});
    }
    for my $name (keys %headers) {
        croak 'Invalid request header' unless $name =~ /\A[!#\$%&'*+.^_`|~0-9a-z-]+\z/
            && defined($headers{$name}) && !ref($headers{$name})
            && $headers{$name} !~ /[\x00-\x08\x0a-\x1f\x7f]/;
    }
    my $url = $self->{url} . $path . _query($args{query});
    my ($stream, $stream_error, $failed);
    if (exists $args{on_event}) {
        croak 'on_event must be a callback' unless ref($args{on_event}) eq 'CODE';
        $stream = QIB::OpenRouter::_Stream->new($self->{json}, $args{on_event});
        $options{data_callback} = sub {
            my ($chunk, $response) = @_;
            return if $response->{status} < 200 || $response->{status} >= 300;
            my $ok = eval { $stream->feed($chunk); 1 };
            unless ($ok) {
                ($failed, $stream_error) = (1, $@);
                die $stream_error;
            }
        };
    }
    my $response;
    for (my $attempt = 0; ; ++$attempt) {
        $response = $self->{client}->request($method, $url, \%options);
        die $stream_error if $failed;
        last if $stream || $method ne 'GET' || $attempt >= $self->{max_retries}
            || $response->{status} < 500 || $response->{status} > 599;
        my $ms = $response->{headers}{'retry-after-ms'};
        my $seconds = $response->{headers}{'retry-after'};
        my $delay = defined($ms) && $ms =~ /\A[0-9]+\z/ ? $ms / 1000
            : defined($seconds) && $seconds =~ /\A[0-9]+\z/ ? $seconds
            : 0.5 * (1.5 ** ($attempt > 9 ? 9 : $attempt)) + rand(0.5);
        sleep($delay > 60 ? 60 : $delay);
    }
    my $content = $response->{content} // '';
    if ($response->{status} < 200 || $response->{status} >= 300) {
        my $payload = length($content) ? eval { $self->{json}->decode($content) } : undef;
        die QIB::OpenRouter::Error->new($response->{status}, $payload);
    }
    return $stream->finish if $stream;
    return undef unless length $content;
    my $result = eval { $self->{json}->decode($content) };
    croak 'OpenRouter returned invalid JSON' if $@;
    return $result;
}

sub _cost_from {
    my ($self, $cost) = @_;
    return unless defined($cost) && !ref($cost)
        && $cost =~ /\A[0-9]+(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?\z/;
    $self->{cost}->badd($cost);
    ++$self->{costed_requests};
}

sub total_cost_usd { return $_[0]{cost}->as_float->bstr }
sub costed_requests { return $_[0]{costed_requests} }

sub _operation_headers {
    my ($args) = @_;
    my %headers;
    for my $name (keys %ATTRIBUTION) {
        my $value = delete $args->{$name};
        $headers{lc $ATTRIBUTION{$name}[0]} = $value if defined $value;
    }
    my $extra = delete $args->{http_headers};
    $headers{lc $_} = $extra->{$_} for keys %{ $extra // {} };
    return \%headers;
}

sub _send {
    my ($self, $path, %body) = @_;
    my %opts;
    $opts{headers} = _operation_headers(\%body);
    if (exists $body{on_event}) {
        $opts{on_event} = delete $body{on_event};
        $body{stream} = JSON::PP::true;
    } elsif ($body{stream}) {
        croak 'Streaming requires an on_event callback';
    } elsif (defined $body{stream}) {
        $body{stream} = JSON::PP::false;
    }
    if (exists $body{provider} || $self->{zdr}) {
        croak 'provider must be a hash reference' unless ref($body{provider} // {}) eq 'HASH';
        my %provider = %{ $body{provider} // {} };
        $provider{zdr} = $provider{zdr} ? JSON::PP::true : JSON::PP::false
            if defined $provider{zdr};
        $provider{zdr} = JSON::PP::true if $self->{zdr};
        $body{provider} = \%provider;
    }
    my $result = $self->request('POST', $path, %opts, body => \%body);
    $self->_cost_from($result->{usage}{cost})
        if ref($result) eq 'HASH' && ref($result->{usage}) eq 'HASH';
    return $result;
}

sub chat_completion { my $self = shift; return $self->_send('/chat/completions', @_) }
sub create_response { my $self = shift; return $self->_send('/responses', @_) }

sub _get {
    my ($self, $path, %query) = @_;
    my $headers = _operation_headers(\%query);
    if (defined $query{zdr}) {
        $query{zdr} = $query{zdr} ? JSON::PP::true : JSON::PP::false;
    }
    return $self->request('GET', $path, query => \%query, headers => $headers);
}

sub list_models       { my $self = shift; return $self->_get('/models', @_) }
sub count_models      { my $self = shift; return $self->_get('/models/count', @_) }
sub list_user_models  { my $self = shift; return $self->_get('/models/user', @_) }
sub list_providers    { my $self = shift; return $self->_get('/providers', @_) }
sub list_zdr_endpoints { my $self = shift; return $self->_get('/endpoints/zdr', @_) }

sub _model_segments {
    my ($args) = @_;
    return join '/', map {
        my $value = delete $args->{$_};
        croak "$_ is required" unless defined($value) && !ref($value) && length($value);
        _escape($value);
    } qw(author slug);
}

sub get_model {
    my ($self, %args) = @_;
    return $self->_get('/model/' . _model_segments(\%args), %args);
}

sub list_model_endpoints {
    my ($self, %args) = @_;
    return $self->_get('/models/' . _model_segments(\%args) . '/endpoints', %args);
}

sub get_generation {
    my ($self, %query) = @_;
    croak 'id is required' unless defined($query{id}) && length($query{id});
    return $self->_get('/generation', %query);
}

sub _model_page {
    my ($self, $method, %args) = @_;
    $args{offset} //= 0;
    $args{limit} //= 500;
    croak 'Invalid model pagination parameters' unless $args{offset} =~ /\A[0-9]+\z/
        && $args{limit} =~ /\A[0-9]+\z/ && $args{limit} > 0 && $args{limit} <= 1000;
    my $result = $self->$method(%args);
    croak 'Invalid OpenRouter model page' unless ref($result) eq 'HASH' && ref($result->{data}) eq 'ARRAY';
    my $count = @{ $result->{data} };
    my $offset = $args{offset} + $count;
    my $more = $count >= $args{limit} && (!defined($result->{total_count}) || $offset < $result->{total_count});
    return { result => $result, next => $more ? sub { $self->_model_page($method, %args, offset => $offset) } : undef };
}

sub chat        { return QIB::OpenRouter::_Resource->new($_[0], { send => 'chat_completion' }) }
sub responses   { return QIB::OpenRouter::_Resource->new($_[0], { send => 'create_response' }) }
sub models      { return QIB::OpenRouter::_Models->new($_[0], { get => 'get_model', count => 'count_models' }) }
sub providers   { return QIB::OpenRouter::_Resource->new($_[0], { list => 'list_providers' }) }
sub endpoints   { return QIB::OpenRouter::_Resource->new($_[0], { list => 'list_model_endpoints', list_zdr_endpoints => 'list_zdr_endpoints' }) }
sub generations { return QIB::OpenRouter::_Resource->new($_[0], { get_generation => 'get_generation' }) }

package QIB::OpenRouter::_Resource;
sub new { my ($class, $client, $map) = @_; return bless [$client, $map], $class }
sub _call {
    my ($self, $name, @args) = @_;
    my $method = $self->[1]{$name} or Carp::croak("Unsupported resource method: $name");
    return $self->[0]->$method(@args);
}
sub send { return shift->_call(send => @_) }
sub list { return shift->_call(list => @_) }
sub list_zdr_endpoints { return shift->_call(list_zdr_endpoints => @_) }
sub get_generation { return shift->_call(get_generation => @_) }

package QIB::OpenRouter::_Models;
our @ISA = ('QIB::OpenRouter::_Resource');
sub get { return shift->_call(get => @_) }
sub count { return shift->_call(count => @_) }
sub list { return shift->[0]->_model_page(list_models => @_) }
sub list_for_user { return shift->[0]->_model_page(list_user_models => @_) }

package QIB::OpenRouter::_Stream;
sub new {
    my ($class, $json, $callback) = @_;
    return bless { json => $json, callback => $callback, buffer => '', data => [], summary => {} }, $class;
}

sub feed {
    my ($self, $chunk) = @_;
    return if $self->{done};
    $self->{buffer} .= $chunk;
    while ($self->{buffer} =~ s/\A([^\r\n]*)(?:\r\n|\n|\r(?!\z))//) {
        my $line = $1;
        if ($line eq '') {
            $self->_dispatch;
            if ($self->{done}) { $self->{buffer} = ''; last }
        } elsif ($line =~ /\Adata: ?(.*)\z/) {
            push @{ $self->{data} }, $1;
        }
    }
}

sub _dispatch {
    my ($self) = @_;
    return if $self->{done} || !@{ $self->{data} };
    my $data = join "\n", @{ $self->{data} };
    $self->{data} = [];
    if ($data eq '[DONE]') { $self->{done} = 1; return }
    my $event = eval { $self->{json}->decode($data) };
    Carp::croak('OpenRouter returned an invalid SSE event') unless ref($event) eq 'HASH';
    my $type = $event->{type} // '';
    die QIB::OpenRouter::Error->new(undef, $event)
        if defined($event->{error}) || $type eq 'error' || $type eq 'response.failed';
    my $result = ref($event->{response}) eq 'HASH' ? $event->{response} : $event;
    for my $key (qw(id model usage)) {
        $self->{summary}{$key} = $result->{$key} if defined $result->{$key};
    }
    $self->{callback}->($event);
    $self->{done} = 1 if $type eq 'response.completed' || $type eq 'response.incomplete';
}

sub finish {
    my ($self) = @_;
    $self->feed("\n") if $self->{buffer} =~ /\r\z/;
    Carp::croak('OpenRouter stream ended before a terminal event') unless $self->{done};
    return $self->{summary};
}

package QIB::OpenRouter::Error;
use overload '""' => sub {
    my ($self) = @_;
    return defined($self->{status}) ? "OpenRouter HTTP error $self->{status}" : 'OpenRouter stream error';
}, fallback => 1;
sub new { my ($class, $status, $payload) = @_; return bless { status => $status, payload => $payload }, $class }
sub status { return $_[0]{status} }
sub payload { return $_[0]{payload} }

__END__

=pod

=encoding UTF-8

=head1 NAME

QIB::OpenRouter - A synchronous Perl client for the OpenRouter API

=head1 SYNOPSIS

  use QIB::OpenRouter;

  my $router = QIB::OpenRouter->new(zdr => 1);
  my $page = $router->models->list(zdr => 1, limit => 20);
  for my $model (@{ $page->{result}{data} }) {
      printf "%s: %s context tokens, %s USD/input token\n",
          $model->{id}, $model->{context_length} // 'unknown',
          $model->{pricing}{prompt} // 'unknown';
  }

  my $result = $router->chat->send(
      model    => 'openai/gpt-4o-mini',
      messages => [{ role => 'user', content => 'Explain SSE in one sentence.' }],
  );
  print $result->{choices}[0]{message}{content}, "\n";
  print 'Reported spend: $', $router->total_cost_usd(), "\n";

=head1 VERSION

Version C<0.0.1>

=head1 DESCRIPTION

C<QIB::OpenRouter> is a pure-Perl client for the L<OpenRouter API|https://openrouter.ai/docs>.
It supports chat completions, the Responses API, model and provider discovery,
callback-based streaming, generation lookups, and zero-data-retention (ZDR)
routing. The module requires no compiler and depends only on core and dual-life
modules.

=head1 CONSTRUCTOR

=head2 C<new>

  my $router = QIB::OpenRouter->new(%options);

Returns a new client instance. Options:

=over

=item C<api_key>

API key string or coderef. Defaults to C<$ENV{OPENROUTER_API_KEY}>.

=item C<server_url>

Base URL (default C<https://openrouter.ai/api/v1>).

=item C<timeout_ms>

Request timeout in milliseconds (default C<60_000>).

=item C<max_retries>

Number of retries on 5xx GET responses (default C<2>).

=item C<zdr>

Boolean; forces C<provider.zdr> to true for all chat and Responses requests.

=item C<http_referer>, C<x_open_router_title>, C<x_open_router_categories>

Attribution values; fall back to C<< $ENV{OPENROUTER_HTTP_REFERER} >>,
C<< $ENV{OPENROUTER_X_OPEN_ROUTER_TITLE} >>, and
C<< $ENV{OPENROUTER_X_OPEN_ROUTER_CATEGORIES} >>.

=item C<http_headers>

Optional hash reference of extra HTTP headers to include on every request.

=back

=head1 METHODS

=head2 Resource helpers

The methods below return resource proxy objects that dispatch calls through
C<send>, C<list>, C<get>, C<count>, or C<get_generation>. This is the
recommended interface; the underlying C<chat_completion>, C<create_response>,
C<list_models>, etc. methods remain available directly.

=head2 C<chat>

  $router->chat->send(%args);

Sends a chat completion request (POST C</chat/completions>). Accepts standard
OpenRouter request parameters. Recognised special arguments:

=over

=item C<on_event> =E<gt> sub { my ($event) = @_; ... }

Enables callback-based SSE streaming. The call blocks until the stream completes
and returns a C<{ id =E<gt> ..., model =E<gt> ..., usage =E<gt> ... }> summary hash.

=item C<http_headers> =E<gt> { 'X-Custom' =E<gt> 'value' }

Extra HTTP headers for this request only (overrides constructor-level headers).

=item C<http_referer>, C<x_open_router_title>, C<x_open_router_categories>

Per-request attribution values.

=back

=head2 C<responses>

  $router->responses->send(%args);

Sends a Responses API request (POST C</responses>). Same interface as C<chat>,
including C<on_event>, C<http_headers>, and attribution support.

=head2 C<models>

  $router->models->list(%query)
  $router->models->get(author => ..., slug => ...)
  $router->models->count(%query)
  $router->models->list_for_user(%query)

Model discovery. C<list> and C<list_for_user> return a paginated result:

  {
      result => { data => [...], ... },
      next   => sub { ... } | undef,
  }

The C<next> coderef fetches the following page (or returns C<undef> when there
are no more pages). Request parameters accepted by the API (such as C<zdr>,
C<id>, C<not_id>) are passed as query string parameters.

=head2 C<providers>

  $router->providers->list

List available providers (GET C</providers>).

=head2 C<endpoints>

  $router->endpoints->list(author => ..., slug => ...)
  $router->endpoints->list_zdr_endpoints

List model endpoints or ZDR endpoints.

=head2 C<generations>

  $router->generations->get_generation(id => ...)

Look up a generation by its ID.

=head2 C<chat_completion>

  $router->chat_completion(%body)

Direct POST to C</chat/completions> (no resource proxy). Equivalent to
C<< $router->chat->send(%body) >>.

=head2 C<create_response>

  $router->create_response(%body)

Direct POST to C</responses> (no resource proxy). Equivalent to
C<< $router->responses->send(%body) >>.

=head2 C<list_models>, C<count_models>, C<list_user_models>, C<list_providers>,
C<list_zdr_endpoints>

Direct (non-paginated) versions of the discovery routes. C<list_models> and
C<list_user_models> return the raw API response; use the resource proxies
(see L</models>) for automatic pagination.

=head2 C<get_model>

  $router->get_model(author => ..., slug => ...)

Fetch a single model by author/slug.

=head2 C<list_model_endpoints>

  $router->list_model_endpoints(author => ..., slug => ...)

List all known endpoints for a given model identified by author/slug.

=head2 C<get_generation>

  $router->get_generation(id => ...)

Low-level generation lookup; returns C<data.total_cost> without adding it to
the running total.

=head2 C<request>

  $router->request($method, $path, %options)

Low-level HTTP request. Calls are tracked for cost accounting; streaming and
retry policy are caller-managed.

=head2 C<total_cost_usd>

Returns the accumulated cost from all completed calls as a decimal string.

=head2 C<costed_requests>

Returns the number of calls that reported a cost.

=head1 ERROR HANDLING

API errors throw C<QIB::OpenRouter::Error>, which stringifies to a descriptive
message and exposes C<status> (HTTP status code or C<undef> for stream errors)
and C<payload> (the decoded error body, if any).

=head1 STREAMING

Pass C<< on_event => sub { my ($event) = @_; ... } >> to C<chat->send> or
C<responses->send> to receive decoded SSE events. The call blocks until the
stream completes or fails, returning a summary hash with C<id>, C<model>, and
C<usage>.

=head1 DEPENDENCIES

=over

=item *

L<HTTP::Tiny> (core)

=item *

L<JSON::PP> (core)

=item *

L<Carp> (core)

=item *

L<Encode> (core)

=item *

L<Math::BigRat> (core)

=item *

L<Time::HiRes> (core)

=back

=head1 SEE ALSO

L<OpenRouter API Documentation|https://openrouter.ai/docs>

=head1 AUTHOR

Telatina

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by the author.

This is free software; you can redistribute it and/or modify it under the same
terms as the Perl 5 programming language system itself.

=cut

1;
