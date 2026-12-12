package SimpleDNSPlus::Transport;

use 5.014;
use strict;
use warnings;

use Encode ();
use HTTP::Request;
use HTTP::Status ();
use JSON::PP     ();
use URI;

use SimpleDNSPlus::Error::HTTP;
use SimpleDNSPlus::Error::Invalid;
use SimpleDNSPlus::Error::Transport;
use SimpleDNSPlus::Response;
use SimpleDNSPlus::UserAgent;

our $VERSION = '4.00';

my $DEFAULT_TIMEOUT   = 60;
my $UNAUTHORIZED      = 401;
my $LONGEST_ERROR     = 300;
my %IS_KNOWN_ARGUMENT = map { $_ => 1 } qw(url username password timeout);
my %IS_KNOWN_OPTION   = map { $_ => 1 } qw(query form json text any_status);
my %IS_ALLOWED_METHOD = map { $_ => 1 } qw(GET HEAD POST PUT PATCH DELETE);
my %IS_BODY_METHOD    = map { $_ => 1 } qw(POST PUT PATCH);
my %IS_KNOWN_SCHEME   = map { $_ => 1 } qw(basic digest);
my %BODY_ENCODER      = (form => \&_form_body, json => \&_json_body, text => \&_text_body);

sub new {
  my ($class, %args) = @_;
  _refuse_unknown(\%args, \%IS_KNOWN_ARGUMENT, 'argument');
  my $url     = _checked_base_url($args{url});
  my $timeout = _checked_timeout($args{timeout});
  _refuse('password', q{'password' needs 'username'})
    if defined $args{password} && !defined $args{username};

  # Redirects are not followed: the API never redirects a command, and following one could
  # repeat a change against another address. This is done by allowing no method to be
  # redirected, because max_redirect => 0 also stops LWP from answering a 401.
  my $user_agent = SimpleDNSPlus::UserAgent->new(
    agent                 => "SimpleDNSPlus/$VERSION ",
    timeout               => $timeout,
    requests_redirectable => [],
    server                => URI->new($url)->host_port,
    username              => $args{username},
    password              => $args{password},
  );
  return bless { url => $url, user_agent => $user_agent, has_username => defined $args{username} },
    $class;
}

sub url        { return $_[0]{url} }
sub user_agent { return $_[0]{user_agent} }

sub request {
  my ($self, $method, $path, %options) = @_;
  _refuse_unknown(\%options, \%IS_KNOWN_OPTION, 'option');
  my $request  = $self->_http_request($method, $path, \%options);
  my $answer   = $self->{user_agent}->request($request);
  my $response = _response_from($answer, $request);
  return $response if $response->is_success || $options{any_status};
  return $self->throw_for($response);
}

sub throw_for {
  my ($self, $response) = @_;
  return SimpleDNSPlus::Error::HTTP->throw(
    message => $self->_failure_message($response),
    status  => $response->status,
    body    => $response->text,
    method  => $response->method,
    url     => $response->url,
  );
}

sub _http_request {
  my ($self, $method, $path, $options) = @_;
  my $verb    = _checked_method($method);
  my $url     = $self->{url} . _path_text($path);
  my $query   = _encoded_pairs($options->{query}, 'query');
  my $request = HTTP::Request->new($verb, _with_query($url, $query));

  my @kinds = grep { defined $options->{$_} } sort keys %BODY_ENCODER;
  _refuse($kinds[1], "Only one of 'form', 'json' and 'text' can be the body") if @kinds > 1;
  if (@kinds) {
    my ($type, $bytes) = $BODY_ENCODER{ $kinds[0] }->($options->{ $kinds[0] });
    $request->content_type($type);
    $request->content($bytes);
  }

  # From 5.3 on the API is served by http.sys, which answers 411 to one of these without a
  # length, and LWP sends none when there is no body or an empty one, such as the form of a
  # command with no parameters.
  $request->header('Content-Length' => 0) if $IS_BODY_METHOD{$verb} && !length $request->content;
  return $request;
}

sub _checked_base_url {
  my ($url) = @_;
  _refuse('url', q{'url' is required, such as http://dns.example.net:8053}) if !defined $url;
  my $uri       = URI->new($url =~ s/\A\s+|\s+\z//gr);
  my $is_http   = ($uri->scheme // q{}) =~ /\Ahttps?\z/ && length($uri->host // q{});
  my $has_extra = $is_http && (defined $uri->query || defined $uri->fragment);
  _refuse('url', "'url' must be an http or https address, without a query: '$url'")
    if !$is_http || $has_extra;
  _refuse('url', q{'url' must not hold a user name: use 'username' and 'password'})
    if defined $uri->userinfo;
  return $uri->canonical->as_string =~ s{/+\z}{}r;
}

sub _checked_timeout {
  my ($timeout) = @_;
  return $DEFAULT_TIMEOUT if !defined $timeout;
  _refuse('timeout', "'timeout' must be a number of seconds above zero: '$timeout'")
    if $timeout !~ /\A\d+(?:[.]\d+)?\z/ || $timeout <= 0;
  return $timeout;
}

sub _checked_method {
  my ($method) = @_;
  my $verb = uc($method // q{});

  # See "Requests that stop the server" in docs/api-by-version.md.
  _refuse('method', 'OPTIONS is never sent: it stops the whole service on Simple DNS Plus 5.3')
    if $verb eq 'OPTIONS';
  _refuse('method', 'The method must be one of ' . join(', ', sort keys %IS_ALLOWED_METHOD))
    if !$IS_ALLOWED_METHOD{$verb};
  return $verb;
}

# A path given as a list is escaped here, piece by piece. An empty piece is refused because
# of what it would turn into: a request about one zone would become one about all of them.
sub _path_text {
  my ($path) = @_;
  _refuse('path', 'The path is required') if !defined $path;
  if (ref $path eq 'ARRAY') {
    _refuse('path', 'The path has an empty part')
      if !@{$path} || grep { !defined || !length } @{$path};
    return join q{}, map { q{/} . _escaped($_) } @{$path};
  }
  _refuse('path', "The path must start with '/' and have no spaces or '#': '$path'")
    if ref $path || $path !~ m{\A/[^\s#]*\z};
  return $path;
}

sub _with_query {
  my ($url, $query) = @_;
  return $url if !length $query;
  return $url . ($url =~ /[?]/ ? q{&} : q{?}) . $query;
}

# Pairs come as a hash, sent in the order of its keys so that a request is always spelled
# the same way, or as a list of names and values, sent in its own order. A pair without a
# value is left out, which lets a caller pass optional parameters as they are.
sub _encoded_pairs {
  my ($pairs, $what) = @_;
  return q{} if !defined $pairs;
  my @flat =
      ref $pairs eq 'HASH'  ? map { $_ => $pairs->{$_} } sort keys %{$pairs}
    : ref $pairs eq 'ARRAY' ? @{$pairs}
    :                         _refuse($what, "'$what' must be a hash or a list of pairs");
  _refuse($what, "'$what' has a name without a value") if @flat % 2;

  my @encoded;
  while (my ($name, $value) = splice @flat, 0, 2) {
    next                                                            if !defined $value;
    _refuse($what, "'$what' has a value that is not text: '$name'") if ref $value;
    push @encoded, join q{=}, map { _escaped($_) } $name, $value;
  }
  return join q{&}, @encoded;
}

# Everything but the characters RFC 3986 calls unreserved is escaped, as bytes of UTF-8, which
# is how every server version reads a request.
sub _escaped {
  my ($text) = @_;
  return Encode::encode('UTF-8', $text) =~ s/([^A-Za-z0-9._~-])/sprintf '%%%02X', ord $1/ger;
}

sub _form_body {
  my ($pairs) = @_;
  return ('application/x-www-form-urlencoded', _encoded_pairs($pairs, 'form'));
}

sub _json_body {
  my ($data) = @_;
  return ('application/json', JSON::PP->new->utf8->canonical->allow_nonref->encode($data));
}

# See "Requests that stop the server" in docs/api-by-version.md: an empty zone file stops
# the service on 8.0, and no request has a use for an empty text body.
sub _text_body {
  my ($text) = @_;
  _refuse('text', q{'text' must not be empty}) if ref $text || $text !~ /\S/;
  return ('text/plain; charset=UTF-8', Encode::encode('UTF-8', $text));
}

# LWP reports its own failures as an answer too: one it makes up when nothing came back,
# and the real one with an X-Died header when the body broke off.
sub _response_from {
  my ($answer, $request) = @_;
  my $made_up = ($answer->header('Client-Warning') // q{}) eq 'Internal response';
  my $cut     = $answer->header('X-Died');
  if ($made_up || defined $cut) {
    my $why = ($made_up ? $answer->message : $cut) =~ s/\s+/ /gr =~ s/\A | \z//gr;
    SimpleDNSPlus::Error::Transport->throw(
      message => 'No answer to ' . $request->method . q{ } . $request->uri . ": $why",
      method  => $request->method,
      url     => $request->uri->as_string,
    );
  }
  my %headers = map { $_ => [$answer->header($_)] } $answer->header_field_names;
  return SimpleDNSPlus::Response->new(
    status  => $answer->code,
    reason  => $answer->message,
    headers => \%headers,
    bytes   => $answer->content,
    method  => $request->method,
    url     => $request->uri->as_string,
  );
}

sub _failure_message {
  my ($self, $response) = @_;
  my $status = $response->status;
  my $what   = $response->method . q{ } . URI->new($response->url)->path;
  return "$what failed with status $status: " . $self->_why_unauthorized($response)
    if $status == $UNAUTHORIZED;
  my $said = _server_message($response->text);
  return "$what failed with status $status: $said" if length $said;
  return "$what failed with status $status (" . _status_text($response) . ')';
}

# A server set to "Integrated Windows authentication" asks for Negotiate and NTLM. No
# password was refused then, and saying so would send the reader looking for a typing
# mistake.
sub _why_unauthorized {
  my ($self, $response) = @_;
  my @asked = _challenges($response);
  return
      'the server asks for '
    . join(' or ', @asked)
    . ' authentication, and this module does Basic and Digest only'
    if @asked && !grep { $IS_KNOWN_SCHEME{ lc $_ } } @asked;
  return 'the server refused the user name and password' if $self->{has_username};
  return 'the server asks for a user name and password';
}

# The schemes of a WWW-Authenticate header, which may hold several challenges: a scheme is
# a word that is not the name of a parameter.
sub _challenges {
  my ($response) = @_;
  my $header = ($response->header('WWW-Authenticate') // q{}) =~ s/"[^"]*"//gr;
  return map { /\A\s*([[:alpha:]][\w-]*)(?:\s|\z)/ ? $1 : () } split /,/, $header;
}

# The two APIs explain an error in one line of text, v1 between asterisks ("*Error: zone does
# not exist*", to which 5.0 may add an "OK" line that is not true). Anything longer is a
# page of some kind and not worth quoting.
sub _server_message {
  my ($text)    = @_;
  my ($starred) = $text =~ /\A\s*[*]Error(?:\s+\d+)?:?\s*([^*\r\n]+?)\s*[*]/;
  return $starred if defined $starred;
  my $line = $text =~ s/\A\s+|\s+\z//gr;
  return q{} if $line =~ /[\r\n<]/ || length $line > $LONGEST_ERROR;
  return $line;
}

sub _status_text {
  my ($response) = @_;
  my $reason = $response->reason;
  return $reason if defined $reason && length $reason;
  return HTTP::Status::status_message($response->status) // 'no reason given';
}

sub _refuse {
  my ($argument, $message) = @_;
  return SimpleDNSPlus::Error::Invalid->throw(message => $message, argument => $argument);
}

sub _refuse_unknown {
  my ($given, $known, $kind) = @_;
  my ($unknown) = grep { !$known->{$_} } sort keys %{$given};
  _refuse($unknown, "Unknown $kind '$unknown'") if defined $unknown;
  return;
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::Transport - Sends requests to the server and reads its answers

=head1 SYNOPSIS

  my $transport = SimpleDNSPlus::Transport->new(
    url      => 'http://dns.example.net:8053',
    username => 'admin',
    password => 'secret',
  );

  my $list = $transport->request(GET => '/zonelist', query => { listtype => 'xml' });
  my $zone = $transport->request(GET => ['v2', 'zones', 'example.com']);

=head1 DESCRIPTION

The layer of L<SimpleDNSPlus> that knows HTTP and nothing about DNS: it builds a request,
sends it with the user name and password, and turns the answer into a
L<SimpleDNSPlus::Response> or into an error. L<SimpleDNSPlus> has one of these and offers
its L</request> as L<SimpleDNSPlus/request>.

It also holds two of the rules that keep a server running, because a request that breaks
them stops the whole Simple DNS Plus service on some versions: an C<OPTIONS> request is
never sent, and neither is an empty text body.

=head1 METHODS

=head2 new

  my $transport = SimpleDNSPlus::Transport->new(%arguments);

=over

=item url

Where the API is: C<http://dns.example.net:8053>, or with C<https>, or with a path after the
host when the server is set up under one. Required.

=item username, password

What the server asks for when its authentication is Basic or Digest. Leave them out for a
server set to no authentication.

=item timeout

How many seconds to wait for the server. 60 when not given.

=back

Dies with a L<SimpleDNSPlus::Error::Invalid> when an argument is missing, wrong or unknown.
Nothing is sent to the server yet.

=head2 request

  my $response = $transport->request($method, $path, %options);

Sends one request and returns the L<SimpleDNSPlus::Response>.

C<$method> is C<GET>, C<HEAD>, C<POST>, C<PUT>, C<PATCH> or C<DELETE>.

C<$path> is what follows the C<url>, in one of two forms. As text it is sent as it is and
must already be escaped: C<'/zonelist'>, or C<'/zonelist?listtype=xml'>. As a reference to
an array, each element is one part of the path and is escaped here, which is the safe way
to put a zone name in it: C<['v2', 'zones', $zone, 'records']>.

The options:

=over

=item query

Parameters for the URL, as a reference to a hash, or to an array of names and values when
their order matters. A parameter whose value is C<undef> is left out.

=item form

Parameters sent as a form in the body, given like C<query>.

=item json

A data structure sent in the body as JSON.

=item text

Text sent in the body as C<text/plain>, in UTF-8. It must not be empty.

=item any_status

True to get the response back whatever its status. Without it, a status outside 200 to 299
is an error.

=back

Only one of C<form>, C<json> and C<text> can be given. Text is sent as UTF-8 everywhere.

Dies with:

=over

=item L<SimpleDNSPlus::Error::Invalid>

when the request cannot be built from what was given. Nothing was sent.

=item L<SimpleDNSPlus::Error::Transport>

when no answer came: no connection, a timeout, an answer cut short.

=item L<SimpleDNSPlus::Error::HTTP>

when the server answered with a status outside 200 to 299, unless C<any_status> is set.
Redirects are not followed, so a 301 is one of these too.

=back

=head2 throw_for

  my $response = $transport->request(GET => $path, any_status => 1);
  $transport->throw_for($response) if !$response->is_success && $response->status != 404;

Dies with the L<SimpleDNSPlus::Error::HTTP> that L</request> throws for a response. It is
for a caller that asked for C<any_status> because some statuses mean something to it, and
wants the usual error for the others.

=head2 url

The address given to L</new>, without a slash at its end.

=head2 user_agent

The L<SimpleDNSPlus::UserAgent> that sends the requests. It is an L<LWP::UserAgent>, and
this is where to set what L</new> has no argument for.

=head1 SEE ALSO

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
