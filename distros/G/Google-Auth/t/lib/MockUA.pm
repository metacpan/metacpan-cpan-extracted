package MockResponse;

use strict;
use warnings;

sub new {
  my ($class, $code, $message, $headers, $content) = @_;
  my %hdr;
  if (ref($headers) eq 'ARRAY') {
    for (my $i = 0 ; $i < @$headers ; $i += 2) {
      $hdr{lc($headers->[$i])} = $headers->[$i + 1];
    }
  } elsif (ref($headers) eq 'HASH') {
    for my $k (keys %$headers) {
      $hdr{lc($k)} = $headers->{$k};
    }
  }
  return bless {
    code     => $code    // 200,
    _rc      => $code    // 200,
    message  => $message // 'OK',
    headers  => \%hdr,
    content  => defined($content) ? $content : '',
    _content => defined($content) ? $content : '',
  }, $class;
}

sub code            { return $_[0]->{code}; }
sub message         { return $_[0]->{message}; }
sub status_line     { return $_[0]->{code} . ' ' . $_[0]->{message}; }
sub is_success      { return $_[0]->{code} >= 200 && $_[0]->{code} < 300; }
sub content         { return $_[0]->{content}; }
sub decoded_content { return $_[0]->{content}; }
sub headers         { return $_[0]->{headers}; }

sub header {
  my ($self, $name) = @_;
  return $self->{headers}{lc($name)};
}

package MockRequest;

use strict;
use warnings;

sub new {
  my ($class, %args) = @_;
  my %hdr;
  if (ref($args{headers}) eq 'HASH') {
    for my $k (keys %{$args{headers}}) {
      $hdr{lc($k)} = $args{headers}{$k};
    }
  }
  return bless {
    method  => uc($args{method} || 'GET'),
    url     => $args{url} || '',
    headers => \%hdr,
    content => defined($args{body}) ? $args{body} : '',
  }, $class;
}

sub method          { return $_[0]->{method}; }
sub uri             { return $_[0]->{url}; }
sub url             { return $_[0]->{url}; }
sub content         { return $_[0]->{content}; }
sub decoded_content { return $_[0]->{content}; }

sub header {
  my ($self, $name) = @_;
  return $self->{headers}{lc($name)};
}

package MockUA;

use strict;
use warnings;
use Future;

sub new {
  my ($class) = @_;
  return bless {mappings => []}, $class;
}

sub _is_google_transport        { return 1; }
sub no_proxy                    { return; }
sub env_proxy                   { return; }
sub last_http_request_sent      { return $_[0]->{last_request}; }
sub last_http_response_received { return $_[0]->{last_response}; }

sub map_response {
  my ($self, $matcher, $response) = @_;
  push @{$self->{mappings}}, [$matcher, $response];
  return $self;
}

sub unmap_all {
  my ($self) = @_;
  $self->{mappings} = [];
  return $self;
}

sub _match_response {
  my ($self, $req) = @_;
  $self->{last_request} = $req;
  for my $entry (reverse @{$self->{mappings}}) {
    my ($matcher, $resp) = @$entry;
    my $matched = 0;
    if (ref($matcher) eq 'CODE') {
      $matched = $matcher->($req);
    } elsif (ref($matcher) eq 'Regexp') {
      $matched = ($req->url =~ $matcher);
    } else {
      $matched = ($req->url eq $matcher);
    }
    if ($matched) {
      my $res = ref($resp) eq 'CODE' ? $resp->($req) : $resp;
      $self->{last_response} = $res;
      return $res;
    }
  }
  my $res = MockResponse->new(404, 'Not Found', [], 'Not Found');
  $self->{last_response} = $res;
  return $res;
}

sub get {
  my ($self, $url, %opts) = @_;
  my $req = MockRequest->new(
    method  => 'GET',
    url     => $url,
    headers => $opts{headers} || {},
  );
  return $self->_match_response($req);
}

sub request {
  my ($self, @args) = @_;

  # Support LWP-style single-object request($req)
  if (@args == 1 && ref($args[0])) {
    my $r   = $args[0];
    my $url = eval { $r->uri->as_string } || eval { $r->uri } || '';
    my %hdr;
    if (eval { $r->headers->can('header_field_names') }) {
      for my $k ($r->headers->header_field_names) {
        $hdr{$k} = $r->header($k);
      }
    }
    my $req = MockRequest->new(
      method  => eval { $r->method } || 'GET',
      url     => $url,
      headers => \%hdr,
      body    => eval { $r->content } // '',
    );
    return $self->_match_response($req);
  }

  # Transport-style request(method => ..., url => ..., headers => ..., body => ...)
  my %args = @args;
  my $req  = MockRequest->new(
    method  => $args{method}  || 'GET',
    url     => $args{url}     || $args{path} || '',
    headers => $args{headers} || {},
    body    => $args{body},
  );
  my $res    = $self->_match_response($req);
  my $future = Future->new;
  if ($res->is_success) {
    $future->done($res->decoded_content, $res->headers);
  } else {
    $future->fail($res->status_line, 'Transport', $res);
  }
  return $future;
}

1;
