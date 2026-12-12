package Local::Replay;

# Stands in for a server in the tests: a client made here gets, for each request it sends,
# the answer that a real server of the chosen version gave to the same request when
# tools/capture.pl recorded it into t/fixtures/capture.

use 5.014;
use strict;
use warnings;

use Carp   qw(croak);
use Encode ();
use HTTP::Response;
use HTTP::Status qw(status_message);
use JSON::PP     ();
use MIME::Base64 qw(decode_base64);

use SimpleDNSPlus;

our $VERSION = '0.001';

my $FIXTURES = 't/fixtures/capture';
my $URL      = 'http://dns.example.net:8053';
my $JSON     = JSON::PP->new->canonical->allow_nonref;

# How a client is made for each way the recording was authenticated. The replay does not
# check passwords: it only keeps the three parts of the recording apart.
my %CLIENT_ARGUMENTS = (
  ok   => [],
  none => [],
  bad  => [username => 'admin', password => 'wrong-password'],
);

# The names of the recorded servers: a version, or a version in its other API layout.
sub servers {
  my @names = sort map { s{\A.*/}{}r } grep { -d } glob "$FIXTURES/*";
  return @names;
}

# server => a name from servers(); group => only the recording groups whose name this
# matches, a text for one group or a pattern for several; behind => the Server header of a
# proxy, which then replaces the server's own on every answer, as nginx does.
sub new {
  my ($class, %args) = @_;
  my $server = $args{server} // croak 'Which server to replay?';
  my $dir    = "$FIXTURES/$server";
  croak "Nothing is recorded for a server '$server'" if !-d $dir;

  my $self = bless { server => $server, dir => $dir, position => -1, behind => $args{behind} },
    $class;
  $self->{exchanges}  = [map { _exchanges_of($_, $args{group}) } sort glob "$dir/[0-9]*.json"];
  $self->{requests}   = [];
  $self->{unanswered} = [];
  croak "No recording group of '$server' matches '$args{group}'" if !@{ $self->{exchanges} };
  return $self;
}

sub server     { return $_[0]{server} }
sub url        { return $URL }
sub exchanges  { return @{ $_[0]{exchanges} } }
sub requests   { return @{ $_[0]{requests} } }
sub unanswered { return @{ $_[0]{unanswered} } }

# A client whose requests are answered from the recording instead of the network. The answer
# is put in where LWP would open a connection, so everything else is the real code.
#
# Most of the recording was made with the right password, and that is the part a client gets
# answers from. With credentials => 'none' or 'bad' it gets the answers the server gave to
# requests with no password or a wrong one. The other arguments are those of SimpleDNSPlus.
sub client {
  my ($self, %args) = @_;
  my $credentials = delete $args{credentials} // 'ok';
  croak "The recording has no requests made with '$credentials' credentials"
    if !$CLIENT_ARGUMENTS{$credentials};
  my $dns = SimpleDNSPlus->new(url => $URL, @{ $CLIENT_ARGUMENTS{$credentials} }, %args);
  $dns->user_agent->add_handler(request_send => sub { return $self->_answer($_[0], $credentials) });
  return $dns;
}

# The recording is walked forwards: a request gets the answer of the first exchange after
# the current position that has the same request, and the position moves there. A server's
# state changes along a recording, so the same question can have several answers in it, and
# this is what keeps them in step with what the test has done. When nothing matches further
# on, the last matching exchange answers again.
#
# skip_to starts the walk at the exchange with a label, and position at one by number.
sub skip_to {
  my ($self, $label) = @_;
  my ($index) = grep { $self->{exchanges}[$_]{label} eq $label } 0 .. $#{ $self->{exchanges} };
  croak "No recorded exchange of '$self->{server}' is labelled '$label'" if !defined $index;
  return $self->position($index);
}

sub position {
  my ($self, $index) = @_;
  $self->{position} = $index - 1 if defined $index;
  return $self->{position} + 1;
}

# The body of a recorded answer as the bytes the server sent.
sub body_bytes {
  my ($self, $exchange) = @_;
  my $recorded = $exchange->{response};
  return Encode::encode('UTF-8', $recorded->{body})    if defined $recorded->{body};
  return decode_base64($recorded->{body_base64})       if defined $recorded->{body_base64};
  return _slurp("$self->{dir}/$recorded->{body_file}") if defined $recorded->{body_file};
  return q{};
}

sub _exchanges_of {
  my ($file, $wanted) = @_;
  my $recording = JSON::PP->new->utf8->decode(_slurp($file));
  my $group     = $recording->{group};
  return if defined $wanted && (ref $wanted ? $group !~ $wanted : $group ne $wanted);

  my @exchanges;
  for my $exchange (@{ $recording->{exchanges} }) {
    my $request = $exchange->{request};
    push @exchanges,
      {
      %{$exchange},
      group => $group,
      key   => _key($request->{auth} // 'ok', @{$request}{qw(method target type body)}),
      };
  }
  return @exchanges;
}

sub _answer {
  my ($self, $request, $credentials) = @_;
  push @{ $self->{requests} }, $request;
  my $body = Encode::decode('UTF-8', $request->content);

  # In a list, content_type gives the parameters of the type as well. A recording has no
  # type for a request with no body, such as the empty form of a command with no parameters.
  my $type = length $body ? $request->content_type : undef;
  my $key  = _key($credentials, $request->method, $request->uri->path_query, $type, $body);

  my @matches = grep { $self->{exchanges}[$_]{key} eq $key } 0 .. $#{ $self->{exchanges} };
  if (!@matches) {
    my $what = $request->method . q{ } . $request->uri->path_query;
    push @{ $self->{unanswered} }, $what;
    return _no_answer("nothing is recorded on $self->{server} for $what");
  }
  my ($next) = grep { $_ > $self->{position} } @matches;
  $self->{position} = $next // $matches[-1];
  return $self->_response($self->{exchanges}[$self->{position}]);
}

sub _response {
  my ($self, $exchange) = @_;
  my $recorded = $exchange->{response};
  return _no_answer($recorded->{client_error}) if defined $recorded->{client_error};

  my $status   = $recorded->{status};
  my $response = HTTP::Response->new($status, status_message($status));
  $response->header(%{ $recorded->{headers} }) if $recorded->{headers};
  $response->header(Server => $self->{behind}) if defined $self->{behind};
  $response->content($self->body_bytes($exchange));
  return $response;
}

# What LWP itself returns when a server does not answer.
sub _no_answer {
  my ($why) = @_;
  my $response = HTTP::Response->new(500, $why);    ## no critic (ProhibitMagicNumbers)
  $response->header('Client-Warning' => 'Internal response');
  return $response;
}

# Two requests are the same when they ask the same thing, however it is spelled: the order
# of parameters, the way a character is escaped and the layout of JSON do not count.
sub _key {
  my ($credentials, $method, $target, $type, $body) = @_;
  my ($path, $query) = split /[?]/, $target, 2;
  my ($media) = lc($type // q{}) =~ m{\A\s*([^;\s]*)};
  return join "\n", $credentials, uc $method, _unescaped($path), _pairs_key($query), $media,
    _body_key($media, $body // q{});
}

sub _body_key {
  my ($media, $body) = @_;
  return _pairs_key($body) if $media eq 'application/x-www-form-urlencoded';
  return $body             if $media ne 'application/json';
  my $data = eval { [$JSON->decode($body)] } or return $body;
  return $JSON->encode($data->[0]);
}

# The names and values of a query or a form, decoded, in the order they are written.
sub pairs {
  my ($text) = @_;
  my @pairs  = map { _pair($_) } split /&/, $text // q{};
  return @pairs;
}

sub _pair {
  my ($written) = @_;
  my ($name, $value) = map { _unescaped(tr/+/ /r) } split /=/, $written, 2;
  return ($name, $value // q{});
}

sub _pairs_key {
  my ($text) = @_;
  my @pairs = pairs($text);
  my @joined;
  while (my ($name, $value) = splice @pairs, 0, 2) {
    push @joined, "$name=$value";
  }
  return join q{&}, sort @joined;
}

sub _unescaped {
  my ($text) = @_;
  my $bytes = Encode::encode('UTF-8', $text) =~ s/%([[:xdigit:]]{2})/chr hex $1/ger;
  return Encode::decode('UTF-8', $bytes);
}

sub _slurp {
  my ($file) = @_;
  open my $handle, '<:raw', $file or croak "Cannot read $file: $!";
  local $/ = undef;
  my $content = <$handle>;
  close $handle or croak "Cannot close $file: $!";
  return $content;
}

1;
