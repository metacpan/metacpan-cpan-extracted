package PDL::ML::Gateway::Client;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use HTTP::Tiny;
use JSON::PP qw(encode_json decode_json);

our $VERSION = '0.015';

sub new {
  my ($class, %args) = @_;
  my $self = bless {
    gateway   => $args{gateway},
    url       => $args{url},
    provider  => $args{provider} // 'openai',
    api_key   => $args{api_key},
    headers   => $args{headers} || {},
    timeout   => $args{timeout} // 120,
    transport => $args{transport},
  }, $class;
  return $self;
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

sub _post_json {
  my ($self, $url, $headers, $payload) = @_;
  my $body = encode_json($payload);
  if ($self->{transport}) {
    return $self->{transport}->('POST', $url, $headers, $body);
  }
  my $http = HTTP::Tiny->new(timeout => $self->{timeout});
  my $res  = $http->post($url, { headers => $headers, content => $body });
  return $res;
}

sub _chat_request_for_node {
  my ($self, $node, %args) = @_;
  my $base = $node->{url};
  $base =~ s{/+\z}{};
  my $prov  = $node->{provider} // 'openai';
  my $model = $args{model} // croak 'model is required';
  my $msgs  = $args{messages} // croak 'messages arrayref is required';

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
    for my $m (@$msgs) {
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
    my $text  = join('', map { $_->{text} // '' } @$parts);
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
  my @nodes = $self->_candidates(model => $args{model}, dtype => $args{dtype});
  my @errors;
  for my $node (@nodes) {
    my ($url, $payload) = $self->_chat_request_for_node($node, %args);
    my $headers = $self->_build_headers($node);
    my $res     = eval { $self->_post_json($url, $headers, $payload) };
    if (!$res || !$res->{success}) {
      my $msg = $res ? "HTTP $res->{status}: " . ($res->{content} // '') : ($@ // 'transport error');
      push @errors, "$node->{name} ($url): $msg";
      next;
    }
    my $data = decode_json($res->{content});
    return $self->_parse_chat_response($node, $data);
  }
  croak 'All gateway nodes failed: ' . join('; ', @errors);
}

sub embed {
  my ($self, %args) = @_;
  my $model = $args{model} // croak 'model is required';
  my $input = $args{input} // croak 'input is required';
  my $as_pdl = exists $args{as_pdl} ? $args{as_pdl} : 1;
  my $is_batch = ref($input) eq 'ARRAY';
  my @nodes = $self->_candidates(model => $model, dtype => $args{dtype});
  my @errors;

  for my $node (@nodes) {
    my $base = $node->{url};
    $base =~ s{/+\z}{};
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
    my $res     = eval { $self->_post_json($url, $headers, $payload) };
    if (!$res || !$res->{success}) {
      my $msg = $res ? "HTTP $res->{status}: " . ($res->{content} // '') : ($@ // 'transport error');
      push @errors, "$node->{name} ($url): $msg";
      next;
    }
    my $data = decode_json($res->{content});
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

    my $client = PDL::ML::Gateway::Client->new(gateway => $gw);
    my $reply  = $client->chat(
      model    => 'gemma4-e4b-local',
      messages => [ { role => 'user', content => 'Hello!' } ],
    );

=head1 DESCRIPTION

C<PDL::ML::Gateway::Client> provides a pure-Perl, platform-agnostic client for
OpenAI-compatible servers (C<PDL::ML::Serve>, C<llama-server>, OpenAI),
local Ollama instances (C<provider =E<gt> 'ollama'>), and native Gemini
endpoints (C<provider =E<gt> 'gemini'>). When backed by a L<PDL::ML::Gateway>
router, C<chat()> and C<embed()> try healthy nodes in priority order and
automatically escalate on failure.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
