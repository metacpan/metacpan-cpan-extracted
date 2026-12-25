package PDL::ML::Gateway::Client;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Digest::SHA qw(sha256_hex);
use File::Path qw(make_path);
use File::Spec;
use HTTP::Tiny;
use JSON::PP ();
use List::Util qw(min);

our $VERSION = '0.016';

my @CACHE_KEY_FIELDS = qw(
  provider
  model
  prompt
  messages
  system
  temperature
  max_tokens
  response_format
  structured
  think
  num_gpu
);

my $HAS_CPANEL_JSON_XS = eval { require Cpanel::JSON::XS; 1 } ? 1 : 0;

sub _json_canonical_utf8 {
  return JSON::PP->new->utf8(1)->canonical(1);
}

sub _json_decode_chars {
  my ($str) = @_;
  if ($HAS_CPANEL_JSON_XS) {
    return Cpanel::JSON::XS->new->utf8(0)->decode($str);
  }
  return JSON::PP->new->utf8(0)->decode($str);
}

sub _json_decode_bytes {
  my ($bytes) = @_;
  if ($HAS_CPANEL_JSON_XS) {
    return Cpanel::JSON::XS->new->utf8(1)->decode($bytes);
  }
  return JSON::PP->new->utf8(1)->decode($bytes);
}

sub new {
  my ($class, %args) = @_;
  my $rc = $args{retry_config} || {};
  my %retry_cfg = (
    max_retries => exists $rc->{max_retries} ? $rc->{max_retries} : 0,
    base_delay  => exists $rc->{base_delay}  ? $rc->{base_delay}  : 5,
    max_delay   => exists $rc->{max_delay}   ? $rc->{max_delay}   : 60,
    retry_on    => exists $rc->{retry_on}    ? $rc->{retry_on}    : [ 429, 503 ],
    jitter      => exists $rc->{jitter}      ? $rc->{jitter}      : 0,
  );
  my $self = bless {
    gateway          => $args{gateway},
    url              => $args{url},
    provider         => $args{provider} // 'openai',
    api_key          => $args{api_key},
    headers          => $args{headers} || {},
    timeout          => $args{timeout} // 120,
    transport        => $args{transport},
    retry_config     => \%retry_cfg,
    sleep_cb         => $args{sleep_cb} || sub { CORE::sleep($_[0]); return; },
    enable_cache     => $args{enable_cache} ? 1 : 0,
    cache_dir        => $args{cache_dir},
    _mem_cache       => {},
    schema_validator => $args{schema_validator},
  }, $class;
  return $self;
}

sub retry_config {
  my ($self) = @_;
  return $self->{retry_config};
}

sub _candidates {
  my ($self, %req) = @_;
  if ($self->{gateway}) {
    my @nodes = $self->{gateway}->select_nodes(%req);
    croak 'No healthy backend node available' unless @nodes;
    return @nodes;
  }
  croak 'Either gateway or url is required' unless defined $self->{url} && length $self->{url};
  return ({
    name     => 'direct',
    url      => $self->{url},
    provider => $self->{provider},
    api_key  => $self->{api_key},
    headers  => $self->{headers},
  });
}

sub _build_headers {
  my ($self, $node) = @_;
  my %hdr = (
    'Content-Type' => 'application/json',
    %{ $node->{headers} || {} },
  );
  my $key = $node->{api_key};
  if (defined $key && length $key) {
    my $prov = $node->{provider} // 'openai';
    if ($prov eq 'gemini') {
      $hdr{'x-goog-api-key'} //= $key;
    } else {
      $hdr{'Authorization'} //= "Bearer $key";
    }
  }
  return \%hdr;
}

sub send_request {
  my ($self, $method, $url, $headers, $body) = @_;
  my $res;
  if ($self->{transport}) {
    $res = $self->{transport}->($method, $url, $headers, $body);
  } else {
    my $http = HTTP::Tiny->new(timeout => $self->{timeout});
    $res = $http->request($method, $url, { headers => $headers, content => $body });
  }
  if (ref($res) eq 'HASH') {
    $res->{headers} ||= {};
  }
  return $res;
}

sub is_retryable {
  my ($self, $res_or_err) = @_;
  return 0 unless defined $res_or_err;
  if (ref($res_or_err) eq 'HASH') {
    my $status = $res_or_err->{status};
    return 0 unless defined $status;
    my $retry_on = $self->{retry_config}{retry_on} || [];
    for my $code (@{$retry_on}) {
      return 1 if $status == $code;
    }
    return 0;
  }
  return 0;
}

sub _retry_after_seconds {
  my ($self, $res) = @_;
  return unless ref($res) eq 'HASH' && ref($res->{headers}) eq 'HASH';
  for my $k (keys %{ $res->{headers} }) {
    next unless lc($k) eq 'retry-after';
    my $val = $res->{headers}{$k};
    if (defined $val && $val =~ m/\A \s* (\d+(?:\.\d+)?) \s* \z/x) {
      return 0 + $1;
    }
  }
  return;
}

sub _post_json {
  my ($self, $url, $headers, $payload) = @_;
  my $body        = _json_canonical_utf8()->encode($payload);
  my $rc          = $self->{retry_config};
  my $max_retries = $rc->{max_retries} // 0;
  my $base_delay  = $rc->{base_delay}  // 5;
  my $max_delay   = $rc->{max_delay}   // 60;
  my $use_jitter  = $rc->{jitter}      ? 1 : 0;

  my $last_res;
  my $last_err;
  for my $attempt (0 .. $max_retries) {
    $last_err = undef;
    my $res;
    my $ok = eval {
      $res = $self->send_request('POST', $url, $headers, $body);
      1;
    };
    if ($ok && ref($res) eq 'HASH' && $res->{success}) {
      return $res;
    }
    $last_res = $ok ? $res : undef;
    $last_err = $ok ? undef : ($@ || 'transport error');

    my $retryable = $ok ? $self->is_retryable($res) : $self->is_retryable($last_err);
    last if !$retryable || $attempt >= $max_retries;

    my $delay = min($base_delay * (2 ** $attempt), $max_delay);
    my $ra    = $ok ? $self->_retry_after_seconds($res) : undef;
    if (defined $ra) {
      $delay = min($ra, $max_delay);
    }
    if ($use_jitter && $delay > 0) {
      $delay = rand($delay);
    }
    $self->{sleep_cb}->($delay);
  }
  die $last_err if defined $last_err;
  return $last_res;
}

sub prompt_cache_key {
  my ($self, $model, $prompt, $opts) = @_;
  $opts ||= {};
  my %canonical = (
    model  => $model,
    prompt => $prompt,
  );
  for my $field (@CACHE_KEY_FIELDS) {
    next if $field eq 'model' || $field eq 'prompt';
    next unless exists $opts->{$field} && defined $opts->{$field};
    $canonical{$field} = $opts->{$field};
  }
  my $encoded = _json_canonical_utf8()->encode(\%canonical);
  return sha256_hex($encoded);
}

sub read_cache {
  my ($self, $key) = @_;
  return unless defined $key && length $key;
  if ($self->{cache_dir}) {
    my $path = File::Spec->catfile($self->{cache_dir}, "$key.json");
    return unless -f $path;
    my $raw;
    my $ok = eval {
      open my $fh, '<:raw', $path or die "open $path: $!";
      local $/ = undef;
      $raw = <$fh>;
      close $fh;
      1;
    };
    return unless $ok && defined $raw;
    my $data;
    my $dec_ok = eval { $data = _json_decode_bytes($raw); 1 };
    return $dec_ok ? $data : undef;
  }
  if ($self->{enable_cache}) {
    return $self->{_mem_cache}{$key};
  }
  return;
}

sub write_cache {
  my ($self, $key, $payload) = @_;
  return unless defined $key && length $key;
  if ($self->{cache_dir}) {
    make_path($self->{cache_dir}) unless -d $self->{cache_dir};
    my $path = File::Spec->catfile($self->{cache_dir}, "$key.json");
    my $tmp  = "$path.tmp.$$";
    my $encoded = _json_canonical_utf8()->encode($payload);
    open my $fh, '>:raw', $tmp or croak "open $tmp: $!";
    print {$fh} $encoded or croak "write $tmp: $!";
    close $fh or croak "close $tmp: $!";
    rename $tmp, $path or croak "rename $tmp -> $path: $!";
    return 1;
  }
  if ($self->{enable_cache}) {
    $self->{_mem_cache}{$key} = $payload;
    return 1;
  }
  return;
}

sub extract_json {
  my ($self, $text) = @_;
  croak 'extract_json requires defined text' unless defined $text;
  my $candidate = $text;
  $candidate =~ s/\r\n/\n/gx;

  if ($candidate =~ m/``` (?:json)? \s* \n (.*?) \n? ```/ixs) {
    $candidate = $1;
  }
  $candidate =~ s/\A \s+ //x;
  $candidate =~ s/\s+ \z //x;

  my $decoded;
  my $ok = eval { $decoded = _json_decode_chars($candidate); 1 };
  return $decoded if $ok;

  # Fallback: extract first top-level JSON object or array surrounded by prose
  if ($candidate =~ m/ ( \{ .* \} | \[ .* \] ) /xs) {
    my $inner = $1;
    my $ok2 = eval { $decoded = _json_decode_chars($inner); 1 };
    return $decoded if $ok2;
  }

  my $err     = $@ || 'invalid JSON';
  my $snippet = length($candidate) > 80 ? substr($candidate, 0, 80) . '...' : $candidate;
  croak "Failed to extract JSON ($err) from: $snippet";
}

sub validate_response {
  my ($self, $data) = @_;
  my $cb = $self->{schema_validator};
  return 1 unless defined $cb;
  my $valid;
  my $ok = eval { $valid = $cb->($data); 1 };
  if (!$ok) {
    my $err = $@ || 'schema validation error';
    croak "Response schema validation failed: $err";
  }
  croak 'Response schema validation returned false' unless $valid;
  return 1;
}

sub _chat_request_for_node {
  my ($self, $node, %args) = @_;
  my $base = $node->{url};
  $base =~ s{/+\z}{}x;
  my $prov  = $node->{provider} // 'openai';
  my $model = $args{model} // croak 'model is required';
  my $msgs  = $args{messages};
  if (!defined $msgs && defined $args{prompt}) {
    $msgs = [ { role => 'user', content => $args{prompt} } ];
  }
  croak 'messages arrayref is required' unless defined $msgs;

  if ($prov eq 'ollama') {
    my %opts;
    $opts{temperature} = $args{temperature} if defined $args{temperature};
    $opts{num_predict} = $args{max_tokens}  if defined $args{max_tokens};
    $opts{num_gpu}     = $args{num_gpu}     if defined $args{num_gpu};
    my %body = (
      model    => $model,
      messages => $msgs,
      stream   => JSON::PP::false,
    );
    $body{think}   = ($args{think} ? JSON::PP::true : JSON::PP::false) if defined $args{think};
    $body{options} = \%opts if %opts;
    return ("$base/api/chat", \%body);
  }

  if ($prov eq 'gemini') {
    my (@contents, $sys);
    for my $m (@{$msgs}) {
      if (($m->{role} // '') eq 'system') {
        $sys = { parts => [ { text => $m->{content} } ] };
        next;
      }
      my $role = ($m->{role} // 'user') eq 'assistant' ? 'model' : 'user';
      push @contents, { role => $role, parts => [ { text => $m->{content} } ] };
    }
    my %gen;
    $gen{temperature}     = $args{temperature} if defined $args{temperature};
    $gen{maxOutputTokens} = $args{max_tokens}  if defined $args{max_tokens};
    my %body = (contents => \@contents);
    $body{systemInstruction} = $sys  if defined $sys;
    $body{generationConfig}  = \%gen if %gen;
    return ("$base/v1beta/models/$model:generateContent", \%body);
  }

  my %body = (
    model    => $model,
    messages => $msgs,
  );
  $body{temperature} = $args{temperature} if defined $args{temperature};
  $body{max_tokens}  = $args{max_tokens}  if defined $args{max_tokens};
  return ("$base/v1/chat/completions", \%body);
}

sub _parse_chat_response {
  my ($self, $node, $data) = @_;
  my $prov = $node->{provider} // 'openai';
  if ($prov eq 'ollama') {
    return {
      content  => $data->{message}{content} // '',
      role     => $data->{message}{role} // 'assistant',
      model    => $data->{model},
      node     => $node->{name},
      provider => $prov,
      raw      => $data,
    };
  }
  if ($prov eq 'gemini') {
    my $parts = $data->{candidates}[0]{content}{parts} || [];
    my $text  = join('', map { $_->{text} // '' } @{$parts});
    return {
      content  => $text,
      role     => 'assistant',
      model    => $data->{modelVersion},
      node     => $node->{name},
      provider => $prov,
      raw      => $data,
    };
  }
  return {
    content  => $data->{choices}[0]{message}{content} // '',
    role     => $data->{choices}[0]{message}{role} // 'assistant',
    model    => $data->{model},
    node     => $node->{name},
    provider => $prov,
    raw      => $data,
  };
}

sub chat {
  my ($self, %args) = @_;
  my $cache_key = $self->prompt_cache_key(
    $args{model},
    $args{prompt},
    { %args, provider => $self->{provider} },
  );
  my $cached = $self->read_cache($cache_key);
  return $cached if defined $cached;

  my @nodes = $self->_candidates(model => $args{model}, dtype => $args{dtype});
  my @errors;
  for my $node (@nodes) {
    my ($url, $payload) = $self->_chat_request_for_node($node, %args);
    my $headers = $self->_build_headers($node);
    my $res;
    my $ok = eval { $res = $self->_post_json($url, $headers, $payload); 1 };
    if (!$ok || !$res || !$res->{success}) {
      my $msg = ($ok && $res)
        ? 'HTTP ' . ($res->{status} // '0') . ': ' . ($res->{content} // '')
        : ($@ // 'transport error');
      push @errors, "$node->{name} ($url): $msg";
      next;
    }
    my $data  = _json_decode_bytes($res->{content});
    my $reply = $self->_parse_chat_response($node, $data);
    if ($args{structured}) {
      my $parsed = $self->extract_json($reply->{content});
      $self->validate_response($parsed);
      $reply->{data} = $parsed;
    } elsif (defined $self->{schema_validator}) {
      $self->validate_response($reply);
    }
    $self->write_cache($cache_key, $reply);
    return $reply;
  }
  croak 'All gateway nodes failed: ' . join('; ', @errors);
}

sub embed {
  my ($self, %args) = @_;
  my $model    = $args{model} // croak 'model is required';
  my $input    = $args{input} // croak 'input is required';
  my $as_pdl   = exists $args{as_pdl} ? $args{as_pdl} : 1;
  my $is_batch = ref($input) eq 'ARRAY';
  my @nodes    = $self->_candidates(model => $model, dtype => $args{dtype});
  my @errors;

  for my $node (@nodes) {
    my $base = $node->{url};
    $base =~ s{/+\z}{}x;
    my $prov = $node->{provider} // 'openai';
    my ($url, $payload);
    if ($prov eq 'ollama') {
      $url     = "$base/api/embed";
      $payload = { model => $model, input => $input };
    } elsif ($prov eq 'gemini') {
      $url     = "$base/v1beta/models/$model:embedContent";
      my $txt  = $is_batch ? $input->[0] : $input;
      $payload = { content => { parts => [ { text => $txt } ] } };
    } else {
      $url     = "$base/v1/embeddings";
      $payload = { model => $model, input => $input };
    }

    my $headers = $self->_build_headers($node);
    my $res;
    my $ok = eval { $res = $self->_post_json($url, $headers, $payload); 1 };
    if (!$ok || !$res || !$res->{success}) {
      my $msg = ($ok && $res)
        ? 'HTTP ' . ($res->{status} // '0') . ': ' . ($res->{content} // '')
        : ($@ // 'transport error');
      push @errors, "$node->{name} ($url): $msg";
      next;
    }
    my $data = _json_decode_bytes($res->{content});
    my $vecs;
    if ($prov eq 'ollama') {
      $vecs = $data->{embeddings};
    } elsif ($prov eq 'gemini') {
      $vecs = [ $data->{embedding}{values} ];
    } else {
      $vecs = [ map { $_->{embedding} } @{ $data->{data} || [] } ];
    }
    my $out = $is_batch ? $vecs : $vecs->[0];
    if ($as_pdl) {
      require PDL::Core;
      return PDL::Core::float($out);
    }
    return $out;
  }
  croak 'All gateway nodes failed: ' . join('; ', @errors);
}

1;

__END__

=head1 NAME

PDL::ML::Gateway::Client - Platform-agnostic API client with local-first and cloud-escalation routing

=head1 SYNOPSIS

    use PDL::ML::Gateway;
    use PDL::ML::Gateway::Client;

    my $gw = PDL::ML::Gateway->new;
    $gw->add_node(
      name     => 'local-ollama',
      url      => 'http://127.0.0.1:11434',
      provider => 'ollama',
      priority => 1,
    );
    $gw->add_node(
      name     => 'cloud-gemini',
      url      => 'https://generativelanguage.googleapis.com',
      provider => 'gemini',
      api_key  => $ENV{GEMINI_API_KEY},
      priority => 10,
    );

    my $client = PDL::ML::Gateway::Client->new(
      gateway      => $gw,
      retry_config => { max_retries => 3, base_delay => 1, max_delay => 30 },
      enable_cache => 1,
    );
    my $reply = $client->chat(
      model      => 'gemma4-e4b-local',
      messages   => [ { role => 'user', content => 'Return {"ok":true}' } ],
      structured => 1,
    );

=head1 DESCRIPTION

C<PDL::ML::Gateway::Client> provides a pure-Perl, platform-agnostic client for
OpenAI-compatible servers (C<PDL::ML::Serve>, C<llama-server>, OpenAI),
local Ollama instances (C<provider =E<gt> 'ollama'>), and native Gemini
endpoints (C<provider =E<gt> 'gemini'>). When backed by a L<PDL::ML::Gateway>
router, C<chat()> and C<embed()> try healthy nodes in priority order and
automatically escalate on failure.

=head1 METHODS

=head2 new(%args)

Constructs a client. Supported options: C<gateway>, C<url>, C<provider>,
C<api_key>, C<headers>, C<timeout>, C<transport>, C<retry_config>
(defaults to C<{ max_retries =E<gt> 0, base_delay =E<gt> 5, max_delay =E<gt> 60, retry_on =E<gt> [429, 503], jitter =E<gt> 0 }>),
C<sleep_cb>, C<enable_cache>, C<cache_dir>, and C<schema_validator>.

=head2 retry_config()

Returns the retry configuration hashref.

=head2 send_request($method, $url, $headers, $body)

Overridable transport entry point returning a hashref
C<{ status, headers, content, success }>. Delegates to C<transport> if provided,
otherwise uses L<HTTP::Tiny>.

=head2 is_retryable($res_or_err)

Overridable predicate returning true when an HTTP response status is listed in
C<retry_config-E<gt>{retry_on}>.

=head2 prompt_cache_key($model, $prompt, $opts)

Returns a deterministic SHA-256 hex digest over canonical JSON of the
response-shaping request fields (excluding credentials and callbacks).

=head2 read_cache($key) / write_cache($key, $payload)

Overridable cache hooks. When C<cache_dir> or C<enable_cache> is set, provides
built-in file-backed or in-memory caching. C<read_cache> returns C<undef> on a
cache miss.

=head2 extract_json($text)

Strips markdown code fences (including C<```json> and unlabeled fences) or
surrounding prose and decodes the JSON payload safely from Perl character
strings.

=head2 validate_response($data)

Overridable response validator. Invokes C<schema_validator> if configured and
croaks on failure. Always runs before C<write_cache>.

=head2 chat(%args)

Sends a chat request. Supports C<structured =E<gt> 1> to extract and validate
JSON into C<$reply-E<gt>{data}>.

=head2 embed(%args)

Sends an embedding request, returning a L<PDL> float ndarray by default.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
