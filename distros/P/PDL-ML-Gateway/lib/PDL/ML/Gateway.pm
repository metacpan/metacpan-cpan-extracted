package PDL::ML::Gateway;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Digest::SHA qw(sha256 sha256_hex);
use JSON::PP qw(encode_json decode_json);
use List::Util qw(min);
use Scalar::Util qw(looks_like_number);
use PDL::ML::Gateway::GeminiAdapter;

our $VERSION = '0.017';

sub new {
  my ($class, %args) = @_;
  my %keys;
  if (ref($args{api_keys}) eq 'ARRAY') {
    %keys = map { $_ => 1 } grep { defined && length } @{ $args{api_keys} };
  } elsif (ref($args{api_keys}) eq 'HASH') {
    %keys = %{ $args{api_keys} };
  }
  if (defined $args{shadow_dispatcher} && ref($args{shadow_dispatcher}) ne 'CODE') {
    croak 'shadow_dispatcher must be a code reference';
  }
  my $max_shadow = defined $args{max_shadow_inflight} ? $args{max_shadow_inflight} : 16;
  if (!looks_like_number($max_shadow) || $max_shadow < 0 || $max_shadow != int($max_shadow)) {
    croak 'max_shadow_inflight must be a non-negative integer';
  }
  my $seed_raw = defined $args{seed} ? $args{seed} : (time() ^ $$);
  my $prng_state = int($seed_raw) & 0xFFFFFFFF;
  $prng_state = 0x6D2B79F5 if $prng_state == 0;
  return bless {
    nodes                         => $args{nodes}                         || [],
    api_keys                      => \%keys,
    allow_anonymous               => $args{allow_anonymous}               ? 1 : 0,
    backend_key                   => $args{backend_key},
    rate_limit_rpm                => $args{rate_limit_rpm}                || 0,
    daily_budget_usd              => $args{daily_budget_usd},
    budget_models                 => $args{budget_models}                 || { cloud => 1 },
    price_per_1m_input_usd        => $args{price_per_1m_input_usd}        // 0.15,
    price_per_1m_output_usd       => $args{price_per_1m_output_usd}       // 0.60,
    escalation_model              => $args{escalation_model},
    escalation_char_threshold     => $args{escalation_char_threshold}     || 0,
    escalate_on_local_unavailable => $args{escalate_on_local_unavailable} ? 1 : 0,
    max_shadow_inflight           => $max_shadow,
    shadow_dispatcher             => $args{shadow_dispatcher},
    _prng_state                   => $prng_state,
    _rate_buckets                 => {},
    _spend_date                   => '',
    _spend_usd                    => 0,
    _req_counts                   => {},
    _canary_requests              => 0,
    _shadow_requests              => 0,
    _shadow_dropped               => 0,
    _shadow_inflight              => 0,
    virtual_models                => {},
    gemini_adapter                => PDL::ML::Gateway::GeminiAdapter->new,
  }, $class;
}

sub add_node {
  my ($self, %node) = @_;
  croak 'node name and url required' unless $node{name} && $node{url};
  $node{healthy}  //= 1;
  $node{priority} //= 10;
  $node{models}   //= [];
  $node{dtypes}   //= [];
  $node{provider} //= 'openai';
  $node{headers}  //= {};
  push @{ $self->{nodes} }, \%node;
  return \%node;
}

sub nodes { @{ $_[0]->{nodes} } }

my %VIRTUAL_DEFAULTS = (
  routes           => {},
  router           => undef,
  light_max_tokens => 2000,
  reply_tokens     => 4096,
  chars_per_token  => 3,
  sticky_ttl       => 3600,
  weights          => undef,
  shadow           => undef,
);
my $MAX_STICKY = 1000;

sub _is_finite_positive {
  my ($v) = @_;
  return 0 unless defined $v && !ref($v) && looks_like_number($v);
  my $inf = 9**9**9;
  return 0 if $v != $v || $v == $inf || $v == -$inf || $v <= 0;
  return 1;
}

sub _next_rand_unit {
  my ($self) = @_;
  my $x = $self->{_prng_state};
  $x ^= ($x << 13) & 0xFFFFFFFF;
  $x ^= ($x >> 17) & 0xFFFFFFFF;
  $x ^= ($x << 5)  & 0xFFFFFFFF;
  $x &= 0xFFFFFFFF;
  $self->{_prng_state} = $x;
  return $x / 4294967296;
}

sub _pick_weighted {
  my ($weights, $u, $candidates) = @_;
  my $total = 0;
  $total += $weights->{$_} for @$candidates;
  my $target = $u * $total;
  my $acc    = 0;
  for my $m (@$candidates) {
    $acc += $weights->{$m};
    return $m if $target < $acc;
  }
  return $candidates->[-1];
}

sub add_virtual_model {
  my ($self, %vm) = @_;
  croak 'virtual model name and default required'
    unless length($vm{name} // '') && length($vm{default} // '');
  my @unknown = grep { $_ ne 'name' && $_ ne 'default' && !exists $VIRTUAL_DEFAULTS{$_} } sort keys %vm;
  croak 'unknown virtual model option: ' . join(', ', @unknown) if @unknown;
  %vm = (%VIRTUAL_DEFAULTS, %vm);
  croak 'chars_per_token must be positive' unless $vm{chars_per_token} > 0;
  croak 'routes must be a hash reference'  unless ref($vm{routes}) eq 'HASH';
  if (defined $vm{weights}) {
    croak 'weights must be a non-empty hash reference'
      unless ref($vm{weights}) eq 'HASH' && keys %{ $vm{weights} };
    my %w_copy = %{ $vm{weights} };
    my $total  = 0;
    for my $k (sort keys %w_copy) {
      croak 'weight for model must be a finite positive number'
        unless _is_finite_positive($w_copy{$k});
      $total += $w_copy{$k};
    }
    croak 'total weight must be finite and positive'
      unless _is_finite_positive($total);
    $vm{weights} = \%w_copy;
  }
  if (defined $vm{shadow}) {
    croak 'shadow must be a non-empty model name string'
      unless !ref($vm{shadow}) && length($vm{shadow});
  }
  $vm{router} //= do {
    require PDL::ML::Gateway::Router::Heuristic;
    PDL::ML::Gateway::Router::Heuristic->new;
  };
  $vm{routes}  = { %{ $vm{routes} } };
  $vm{_sticky} = {};
  $self->{virtual_models}{ $vm{name} } = \%vm;
  return \%vm;
}

# Text of each user message, oldest first, for OpenAI or Gemini request bodies.
sub _user_texts {
  my ($body) = @_;
  my @out;
  for my $list ($body->{messages}, $body->{contents}) {
    next unless ref($list) eq 'ARRAY';
    for my $m (@$list) {
      next unless ref($m) eq 'HASH' && lc($m->{role} // 'user') eq 'user';
      my $c = $m->{content} // $m->{parts};
      my $text = ref($c) eq 'ARRAY'
        ? join("\n", map { $_->{text} } grep { ref($_) eq 'HASH' && defined $_->{text} } @$c)
        : $c;
      push @out, $text if defined $text && !ref($text) && length($text);
    }
  }
  push @out, $body->{prompt} if defined $body->{prompt} && !ref($body->{prompt});
  return @out;
}

# Rough size of everything the model must read. Unlike estimate_prompt_chars,
# this counts tool definitions, which are often most of an agent's prompt.
sub estimate_request_tokens {
  my ($self, $body, $chars_per_token) = @_;
  return 0 unless ref($body) eq 'HASH';
  my %read = map { $_ => $body->{$_} }
    grep { defined $body->{$_} } qw(messages prompt tools contents systemInstruction);
  return 0 unless %read;
  return int(length(encode_json(\%read)) / ($chars_per_token || $VIRTUAL_DEFAULTS{chars_per_token})) + 1;
}

sub _remember_route {
  my ($vm, $key, $entry) = @_;
  my $sticky = $vm->{_sticky};
  $sticky->{$key} = $entry;
  return if keys(%$sticky) <= $MAX_STICKY;
  my @oldest = sort { $sticky->{$a}{time} <=> $sticky->{$b}{time} } keys %$sticky;
  delete @{$sticky}{ @oldest[0 .. int($MAX_STICKY / 2)] };
  return;
}

# Pick a real model for a request to a virtual one. Returns undef when the
# model is not virtual, else { model, why, need, shadow }.
sub resolve_virtual_model_ex {
  my ($self, %req) = @_;
  my $vm = $self->{virtual_models}{ $req{model} // '' } or return undef;
  my $body   = ref($req{body}) eq 'HASH' ? $req{body} : {};
  my $now    = $req{now} // time();
  my $tools  = ref($body->{tools}) eq 'ARRAY' && @{ $body->{tools} } ? 1 : 0;
  my $prompt = $self->estimate_request_tokens($body, $vm->{chars_per_token});
  my $reply  = $body->{max_tokens} // $body->{max_completion_tokens} // $vm->{reply_tokens};
  $reply     = $vm->{reply_tokens} unless !ref($reply) && $reply =~ /^[0-9]+$/;
  my $need   = $prompt + min($reply, $vm->{reply_tokens});
  my @texts  = _user_texts($body);

  my ($route, $why) = $vm->{router}->route($texts[-1]);
  my $specific = $why ne 'default' && defined $vm->{routes}{$route} ? 1 : 0;
  my $want     = $vm->{routes}{$route} // $vm->{default};
  if (!$specific && !$tools && defined $vm->{routes}{light} && $prompt <= $vm->{light_max_tokens}) {
    ($want, $why) = ($vm->{routes}{light}, 'light');
  }

  my $explicit_sticky = (defined $req{sticky_key} && !ref($req{sticky_key}) && length($req{sticky_key}))
    ? $req{sticky_key}
    : undef;

  my $key;
  if ($vm->{sticky_ttl}) {
    if (defined $explicit_sticky) {
      $key = sha256_hex($explicit_sticky);
    } elsif (@texts) {
      my $id = encode_json([ $req{token} // '', $tools, $texts[0] ]);
      $key = sha256_hex($id);
    }
  }

  # Weighted canary selection applies when no explicit route rule matched.
  if (defined $vm->{weights} && !$specific && $why ne 'light') {
    my $prev;
    if (defined $key) {
      my $p = $vm->{_sticky}{$key};
      $prev = $p if $p && $now - $p->{time} < $vm->{sticky_ttl};
    }

    if ($prev && $self->select_node(model => $prev->{model}, min_ctx => $need)) {
      $self->{_canary_requests}++;
      return { model => $prev->{model}, why => 'sticky', need => $need, shadow => $vm->{shadow} };
    }

    my $u = defined $explicit_sticky
      ? unpack('N', sha256($explicit_sticky)) / 4294967296
      : $self->_next_rand_unit;

    my @all_weighted = sort keys %{ $vm->{weights} };
    my $initial      = _pick_weighted($vm->{weights}, $u, \@all_weighted);
    my @healthy      = grep { $self->select_node(model => $_, min_ctx => $need) } @all_weighted;

    if (@healthy) {
      my $model = _pick_weighted($vm->{weights}, $u, \@healthy);
      my $w_why = $prev
        ? 'fallback:sticky'
        : ($model ne $initial ? 'fallback:canary' : 'canary');
      $self->{_canary_requests}++;
      _remember_route($vm, $key, { model => $model, specific => 0, time => $now }) if defined $key;
      return { model => $model, why => $w_why, need => $need, shadow => $vm->{shadow} };
    }

    if ($self->select_node(model => $vm->{default}, min_ctx => $need)) {
      my $w_why = $prev ? 'fallback:sticky' : 'fallback:canary';
      _remember_route($vm, $key, { model => $vm->{default}, specific => 0, time => $now }) if defined $key;
      return { model => $vm->{default}, why => $w_why, need => $need, shadow => $vm->{shadow} };
    }
    return { model => $vm->{default}, why => 'no_fit', need => undef, shadow => $vm->{shadow} };
  }

  # Keep a conversation on one model so the backend can reuse its prompt cache.
  # It may move once, from a default choice to a specific one.
  if (defined $key) {
    my $prev = $vm->{_sticky}{$key};
    if ($prev && $now - $prev->{time} < $vm->{sticky_ttl} && ($prev->{specific} || !$specific)) {
      ($want, $why, $specific) = ($prev->{model}, 'sticky', $prev->{specific});
    }
  }

  my %seen;
  my @order = grep { !$seen{$_}++ } $want, $vm->{default}, map { $vm->{routes}{$_} } sort keys %{ $vm->{routes} };
  my ($model) = grep { $self->select_node(model => $_, min_ctx => $need) } @order;
  if (!defined $model) {
    # Nothing fits. Let the default backend answer, or report its own error.
    return { model => $vm->{default}, why => 'no_fit', need => undef, shadow => $vm->{shadow} };
  }
  $why = "fallback:$why" if $model ne $want;
  _remember_route($vm, $key, { model => $model, specific => $specific, time => $now }) if defined $key;
  return { model => $model, why => $why, need => $need, shadow => $vm->{shadow} };
}

# Pick a real model for a request to a virtual one. Returns an empty list when
# the model is not virtual, else (model, reason, context tokens needed).
sub resolve_virtual_model {
  my ($self, %req) = @_;
  my $res = $self->resolve_virtual_model_ex(%req) or return;
  return ($res->{model}, $res->{why}, $res->{need});
}

sub _const_time_eq {
  my ($a, $b) = @_;
  return 0 unless defined $a && defined $b;
  return 0 if length($a) != length($b);
  my $diff = 0;
  for my $i (0 .. length($a) - 1) {
    $diff |= ord(substr($a, $i, 1)) ^ ord(substr($b, $i, 1));
  }
  return $diff == 0 ? 1 : 0;
}

sub authenticate {
  my ($self, $auth_header, $goog_key_header) = @_;
  my @valid = keys %{ $self->{api_keys} };
  if (!@valid) {
    return $self->{allow_anonymous} ? (1, 'anonymous') : (0, undef);
  }
  my $token;
  if (defined $auth_header && $auth_header =~ /^\s*Bearer\s+(\S+)\s*$/i) {
    $token = $1;
  } elsif (defined $goog_key_header && length($goog_key_header)) {
    $token = $goog_key_header;
  } else {
    return (0, undef);
  }
  for my $k (@valid) {
    return (1, $k) if _const_time_eq($token, $k);
  }
  return (0, undef);
}

sub check_rate_limit {
  my ($self, $token, $now) = @_;
  my $rpm = $self->{rate_limit_rpm} || 0;
  return 1 if $rpm <= 0;
  $now //= time();
  $token //= 'anonymous';
  my $bucket = $self->{_rate_buckets}{$token} ||= [];
  @$bucket = grep { ($now - $_) < 60 } @$bucket;
  return 0 if @$bucket >= $rpm;
  push @$bucket, $now;
  return 1;
}

sub _today_utc {
  my ($now) = @_;
  my @t = gmtime($now // time());
  return sprintf('%04d-%02d-%02d', $t[5] + 1900, $t[4] + 1, $t[3]);
}

sub record_spend {
  my ($self, $usd, $now) = @_;
  my $day = _today_utc($now);
  if ($self->{_spend_date} ne $day) {
    $self->{_spend_date} = $day;
    $self->{_spend_usd}  = 0;
  }
  $self->{_spend_usd} += ($usd || 0);
  return $self->{_spend_usd};
}

sub estimate_cost_usd {
  my ($self, $usage, $node, $fallback_chars) = @_;
  my $in_price  = (ref($node) eq 'HASH' && defined $node->{price_per_1m_input_usd})
    ? $node->{price_per_1m_input_usd}
    : $self->{price_per_1m_input_usd};
  my $out_price = (ref($node) eq 'HASH' && defined $node->{price_per_1m_output_usd})
    ? $node->{price_per_1m_output_usd}
    : $self->{price_per_1m_output_usd};

  my ($in_tok, $out_tok) = (0, 0);
  if (ref($usage) eq 'HASH' && (defined $usage->{prompt_tokens} || defined $usage->{completion_tokens})) {
    $in_tok  = $usage->{prompt_tokens}     // 0;
    $out_tok = $usage->{completion_tokens} // 0;
  } elsif ($fallback_chars) {
    $in_tok = int($fallback_chars / 4) + 1;
  }
  return ($in_tok * $in_price + $out_tok * $out_price) / 1_000_000;
}

sub check_budget {
  my ($self, $model, $now) = @_;
  return 1 unless defined $self->{daily_budget_usd};
  return 1 unless defined $model && $self->{budget_models}{$model};
  my $day = _today_utc($now);
  if ($self->{_spend_date} ne $day) {
    $self->{_spend_date} = $day;
    $self->{_spend_usd}  = 0;
  }
  return $self->{_spend_usd} < $self->{daily_budget_usd} ? 1 : 0;
}

sub list_models {
  my ($self) = @_;
  my %seen;
  my @out;
  for my $name (sort keys %{ $self->{virtual_models} }) {
    $seen{$name}++;
    push @out, { id => $name, object => 'model', owned_by => 'virtual' };
  }
  for my $n (@{ $self->{nodes} }) {
    next unless $n->{healthy};
    for my $m (@{ $n->{models} }) {
      next if $seen{$m}++;
      push @out, { id => $m, object => 'model', owned_by => $n->{name} };
    }
  }
  return { object => 'list', data => \@out };
}

sub select_nodes {
  my ($self, %req) = @_;
  my $model   = $req{model} // '';
  my $dtype   = $req{dtype};
  my $min_ctx = $req{min_ctx} || 0;

  my @cands = grep {
    $_->{healthy}
      && ( !length($model) || !@{ $_->{models} } || grep { $_ eq $model } @{ $_->{models} } )
      && ( !$dtype         || grep { $_ eq $dtype } @{ $_->{dtypes} } )
      && ( !$_->{ctx_tokens} || $_->{ctx_tokens} >= $min_ctx )
  } @{ $self->{nodes} };

  @cands = sort {
    ($a->{priority} <=> $b->{priority})
      || (($b->{free_vram_gb} || 0) <=> ($a->{free_vram_gb} || 0))
  } @cands;
  return @cands;
}

sub select_node {
  my ($self, %req) = @_;
  my @cands = $self->select_nodes(%req);
  return $cands[0];
}

sub estimate_prompt_chars {
  my ($self, $body) = @_;
  return 0 unless ref($body) eq 'HASH';
  my $chars = 0;
  if (ref($body->{messages}) eq 'ARRAY') {
    for my $m (@{ $body->{messages} }) {
      next unless ref($m) eq 'HASH' && defined $m->{content};
      if (!ref($m->{content})) {
        $chars += length($m->{content});
      } elsif (ref($m->{content}) eq 'ARRAY') {
        for my $p (@{ $m->{content} }) {
          $chars += length($p->{text}) if ref($p) eq 'HASH' && defined $p->{text};
        }
      }
    }
  }
  if (defined $body->{prompt} && !ref($body->{prompt})) {
    $chars += length($body->{prompt});
  }
  if (ref($body->{contents}) eq 'ARRAY') {
    for my $c (@{ $body->{contents} }) {
      next unless ref($c) eq 'HASH' && ref($c->{parts}) eq 'ARRAY';
      for my $p (@{ $c->{parts} }) {
        $chars += length($p->{text}) if ref($p) eq 'HASH' && defined $p->{text};
      }
    }
  }
  return $chars;
}

sub resolve_route {
  my ($self, %req) = @_;
  my $model       = $req{model} // '';
  my $dtype       = $req{dtype};
  my $body        = $req{body};
  my $now         = $req{now};
  my $no_escalate = $req{no_escalate} ? 1 : 0;
  my $esc         = $self->{escalation_model};

  if (!$no_escalate && defined $esc && length($esc) && $model ne $esc && $self->{escalation_char_threshold} > 0) {
    if ($self->estimate_prompt_chars($body) > $self->{escalation_char_threshold}) {
      if ($self->check_budget($esc, $now)) {
        my $cloud = $self->select_node(model => $esc);
        return ($cloud, 1, 'context_threshold') if $cloud;
      }
    }
  }

  my $local = $self->select_node(model => $model, dtype => $dtype, min_ctx => $req{min_ctx});
  return ($local, 0, 'local') if $local;

  if (!$no_escalate && $self->{escalate_on_local_unavailable} && defined $esc && length($esc) && $model ne $esc) {
    if ($self->check_budget($esc, $now)) {
      my $cloud = $self->select_node(model => $esc);
      return ($cloud, 1, 'local_unavailable') if $cloud;
    }
  }

  return (undef, 0, 'unavailable');
}

sub _backend_headers {
  my ($self, $node) = @_;
  my $key = defined $node->{api_key} ? $node->{api_key} : $self->{backend_key};
  return {} unless defined $key && length($key);
  my $hdr_name = $node->{auth_header} // 'Authorization';
  return $hdr_name eq 'Authorization'
    ? { Authorization => "Bearer $key" }
    : { $hdr_name => $key };
}

sub probe_health_all {
  my ($self, $ua) = @_;
  for my $node (@{ $self->{nodes} }) {
    next if $node->{skip_health_probe};
    my $url = $node->{url} . ($node->{health_path} // '/health');
    my $hdr = $self->_backend_headers($node);
    $ua->get_p($url => $hdr)->then(sub {
      my ($tx) = @_;
      $node->{healthy} = ($tx->result->code && $tx->result->code >= 200 && $tx->result->code < 300) ? 1 : 0;
    })->catch(sub {
      $node->{healthy} = 0;
    });
  }
}

sub _maybe_record_spend {
  my ($self, $model, $node, $usage, $fallback_chars) = @_;
  return unless defined $model && $self->{budget_models}{$model};
  my $usd = $self->estimate_cost_usd($usage, $node, $fallback_chars);
  $self->record_spend($usd) if $usd > 0;
}

sub _record_request_metric {
  my ($self, %m) = @_;
  my $model = $m{model}     // 'unknown';
  my $node  = $m{node}      // 'none';
  my $st    = $m{status}    // 200;
  my $esc   = $m{escalated} // 'none';
  my $key   = join('|', $model, $node, $st, $esc);
  $self->{_req_counts}{$key}++;
}

sub prometheus_metrics {
  my ($self) = @_;
  my $healthy = scalar grep { $_->{healthy} } $self->nodes;
  my $total   = scalar($self->nodes);
  my $spend   = $self->{_spend_usd} || 0;
  my @lines = (
    '# HELP pdl_ml_gateway_healthy_nodes Number of healthy inference backend nodes',
    '# TYPE pdl_ml_gateway_healthy_nodes gauge',
    "pdl_ml_gateway_healthy_nodes $healthy",
    '# HELP pdl_ml_gateway_total_nodes Total configured inference backend nodes',
    '# TYPE pdl_ml_gateway_total_nodes gauge',
    "pdl_ml_gateway_total_nodes $total",
    '# HELP pdl_ml_gateway_daily_spend_usd Estimated cloud spend recorded today in USD',
    '# TYPE pdl_ml_gateway_daily_spend_usd gauge',
    sprintf('pdl_ml_gateway_daily_spend_usd %.6f', $spend),
    '# HELP pdl_ml_gateway_requests_total Total routed inference requests',
    '# TYPE pdl_ml_gateway_requests_total counter',
  );
  for my $k (sort keys %{ $self->{_req_counts} }) {
    my ($model, $node, $st, $esc) = split /\|/, $k, 4;
    for ($model, $node, $st, $esc) { s/["\\\n]/_/g }
    push @lines, qq{pdl_ml_gateway_requests_total{model="$model",node="$node",status="$st",escalated="$esc"} $self->{_req_counts}{$k}};
  }
  push @lines,
    '# HELP pdl_ml_gateway_canary_requests_total Total requests routed via weighted canary selection',
    '# TYPE pdl_ml_gateway_canary_requests_total counter',
    'pdl_ml_gateway_canary_requests_total ' . ($self->{_canary_requests} || 0),
    '# HELP pdl_ml_gateway_shadow_requests_total Total async shadow requests dispatched',
    '# TYPE pdl_ml_gateway_shadow_requests_total counter',
    'pdl_ml_gateway_shadow_requests_total ' . ($self->{_shadow_requests} || 0),
    '# HELP pdl_ml_gateway_shadow_dropped_total Total shadow requests dropped due to in-flight cap',
    '# TYPE pdl_ml_gateway_shadow_dropped_total counter',
    'pdl_ml_gateway_shadow_dropped_total ' . ($self->{_shadow_dropped} || 0);
  return join("\n", @lines) . "\n";
}

sub trim_messages_for_retry {
  my ($self, $req, $keep_tail) = @_;
  $keep_tail //= 8;
  return undef unless ref($req) eq 'HASH' && ref($req->{messages}) eq 'ARRAY';
  my @msgs = @{ $req->{messages} };
  return undef if @msgs <= $keep_tail + 1;
  my @head;
  push @head, shift @msgs if @msgs && ref($msgs[0]) eq 'HASH' && ($msgs[0]{role} // '') eq 'system';
  my @tail = @msgs > $keep_tail ? @msgs[-$keep_tail .. -1] : @msgs;
  return { %$req, messages => [ @head, @tail ] };
}

sub build_mojo_app {
  my ($self, %opts) = @_;
  require Mojolicious;
  require Mojo::UserAgent;
  my $app = Mojolicious->new;
  $app->mode($opts{mode} // $ENV{MOJO_MODE} // 'production');
  my $r   = $app->routes;
  my $gw  = $self;

  my $shadow_ua = Mojo::UserAgent->new;
  $shadow_ua->request_timeout($opts{shadow_timeout} // 10);
  $shadow_ua->connect_timeout($opts{shadow_connect_timeout} // 5);

  my $dispatch_shadow = sub {
    my ($shadow_model, $primary_model, $ep, $payload, $is_gemini) = @_;
    return unless defined $shadow_model && length($shadow_model);
    return if defined $primary_model && $shadow_model eq $primary_model;
    if ($gw->{_shadow_inflight} >= $gw->{max_shadow_inflight}) {
      $gw->{_shadow_dropped}++;
      return;
    }
    my $copy = eval { decode_json(encode_json($payload)) };
    return unless ref($copy) eq 'HASH';
    if ($is_gemini) {
      $copy = $gw->{gemini_adapter}->gemini_to_openai_request($copy, $shadow_model, 0);
    } else {
      $copy->{model} = $shadow_model;
    }
    if (defined $gw->{shadow_dispatcher}) {
      $gw->{_shadow_inflight}++;
      $gw->{_shadow_requests}++;
      my $ret;
      my $ok = eval { $ret = $gw->{shadow_dispatcher}->($shadow_model, $copy); 1 };
      if (!$ok) {
        $gw->{_shadow_inflight}--;
        return;
      }
      if (ref($ret) && eval { $ret->can('finally') }) {
        $ret->catch(sub {})->finally(sub { $gw->{_shadow_inflight}-- });
      } else {
        $gw->{_shadow_inflight}--;
      }
      return;
    }
    my $shadow_node = $gw->select_node(model => $shadow_model);
    return unless $shadow_node;
    $gw->{_shadow_inflight}++;
    $gw->{_shadow_requests}++;
    my $shadow_ep  = $is_gemini ? '/v1/chat/completions' : $ep;
    my $shadow_url = $shadow_node->{url} . $shadow_ep;
    my $shadow_hdr = $gw->_backend_headers($shadow_node);
    my $p = eval { $shadow_ua->post_p($shadow_url => $shadow_hdr => json => $copy) };
    if (!$p) {
      $gw->{_shadow_inflight}--;
      return;
    }
    $p->catch(sub {})->finally(sub { $gw->{_shadow_inflight}-- });
    return;
  };

  if ($opts{health_interval} && $opts{health_interval} > 0) {
    require Mojo::IOLoop;
    Mojo::IOLoop->recurring($opts{health_interval} => sub {
      $gw->probe_health_all($app->ua);
    });
  }

  $r->get('/' => sub {
    my ($c) = @_;
    $c->render(json => {
      service   => 'PDL::ML::Gateway',
      version   => $VERSION,
      status    => 'ok',
      endpoints => [
        '/health',
        '/v1/models',
        '/v1/chat/completions',
        '/v1/completions',
        '/v1/embeddings',
        '/v1beta/models/:model:generateContent',
        '/v1beta/models/:model:streamGenerateContent',
      ],
    });
  });

  $r->get('/health' => sub {
    my ($c) = @_;
    my $healthy = scalar grep { $_->{healthy} } $gw->nodes;
    $c->render(json => { status => 'ok', nodes => scalar($gw->nodes), healthy_nodes => $healthy });
  });

  $r->get('/metrics' => sub {
    my ($c) = @_;
    $c->res->headers->content_type('text/plain; version=0.0.4; charset=utf-8');
    $c->render(text => $gw->prometheus_metrics);
  });

  my $auth = $r->under('/' => sub {
    my ($c) = @_;
    my ($ok, $tok) = $gw->authenticate(
      $c->req->headers->authorization,
      $c->req->headers->header('x-goog-api-key'),
    );
    unless ($ok) {
      $c->render(status => 401, json => { error => { message => 'Unauthorized' } });
      return undef;
    }
    unless ($gw->check_rate_limit($tok)) {
      $c->res->headers->header('Retry-After' => 3);
      $c->render(status => 429, json => { error => { message => 'Rate limit exceeded' } });
      return undef;
    }
    $c->stash(auth_token => $tok);
    return 1;
  });

  $auth->get('/v1/models' => sub {
    my ($c) = @_;
    $c->render(json => $gw->list_models);
  });

  for my $ep ('/v1/chat/completions', '/v1/completions', '/v1/embeddings') {
    $auth->post($ep => sub {
      my ($c) = @_;
      my $body        = $c->req->json || {};
      my $model       = $body->{model};
      my $no_escalate = $c->req->headers->header('X-PDL-ML-No-Escalate') ? 1 : 0;

      my $v = $ep eq '/v1/embeddings' ? undef : $gw->resolve_virtual_model_ex(
        model => $model, body => $body, token => $c->stash('auth_token'));
      my ($routed, $why, $min_ctx, $shadow) = $v ? @{$v}{qw(model why need shadow)} : ();
      if (defined $routed) {
        $c->app->log->info("virtual model=$model routed=$routed reason=$why");
        $c->res->headers->header('X-PDL-ML-Routed-Model' => $routed);
        $c->res->headers->header('X-PDL-ML-Route-Reason' => $why);
        $model = $routed;
        $body  = { %$body, model => $routed };
      }

      unless ($gw->check_budget($model)) {
        $c->res->headers->header('Retry-After' => 60);
        return $c->render(status => 429, json => { error => { message => "Daily budget exceeded for model '$model'" } });
      }
      my ($node, $escalated, $reason) = $gw->resolve_route(
        model       => $model,
        dtype       => $body->{dtype},
        body        => $body,
        min_ctx     => $min_ctx,
        no_escalate => $no_escalate,
      );
      return $c->render(status => 503, json => { error => { message => "No healthy backend for model '$model'" } })
        unless $node;

      my $eff_model = $escalated ? $gw->{escalation_model} : $model;
      if ($escalated) {
        $body = { %$body, model => $eff_model };
        $c->res->headers->header('X-PDL-ML-Escalated' => $reason);
      }

      my $prompt_chars = $gw->estimate_prompt_chars($body);
      $c->app->log->info(sprintf('route ep=%s model=%s node=%s escalated=%s prompt_chars=%d stream=%d',
        $ep, ($eff_model // ''), $node->{name}, ($escalated ? $reason : 'none'), $prompt_chars, ($body->{stream} ? 1 : 0)));
      $gw->_record_request_metric(model => $eff_model, node => $node->{name}, status => 200, escalated => ($escalated ? $reason : 'none'));
      $c->render_later;
      my $target = $node->{url} . $ep;
      my $hdr    = $gw->_backend_headers($node);

      if ($body->{stream}) {
        $c->inactivity_timeout(300);
        my $tx = $c->ua->build_tx(POST => $target => $hdr => json => $body);
        $tx->res->content->on(body => sub {
          my ($content) = @_;
          $content->unsubscribe('read')->on(read => sub {
            my ($cnt, $bytes) = @_;
            return unless $c->tx && defined $bytes && length $bytes;
            unless ($c->stash('_sse_started')) {
              $c->stash(_sse_started => 1);
              $c->res->code($tx->res->code || 200);
              $c->res->headers->content_type($tx->res->headers->content_type || 'text/event-stream');
              $c->res->headers->header('Cache-Control' => 'no-cache');
            }
            $c->write_chunk($bytes);
          });
        });
        $c->ua->start_p($tx)->then(sub {
          $gw->_maybe_record_spend($eff_model, $node, undef, $prompt_chars);
          eval { $c->write_chunk('') } if $c->tx;
        })->catch(sub {
          my ($err) = @_;
          $c->app->log->error("Backend $node->{name} stream error: $err");
          $node->{healthy} = 0 unless $node->{skip_health_probe} || "$err" =~ /Transaction already destroyed/;
          return unless $c->tx;
          eval {
            $c->stash('_sse_started')
              ? $c->finish
              : $c->render(status => 502, json => { error => { message => 'Upstream backend error' } });
          };
        });
        return;
      }

      $dispatch_shadow->($shadow, $eff_model, $ep, $body, 0) if defined $shadow && !$body->{stream};

      $c->ua->post_p($target => $hdr => json => $body)->then(sub {
        my ($tx) = @_;
        my $res_json = eval { decode_json($tx->result->body) };
        $gw->_maybe_record_spend($eff_model, $node, (ref($res_json) eq 'HASH' ? $res_json->{usage} : undef), $prompt_chars);
        $c->res->headers->content_type($tx->result->headers->content_type || 'application/json');
        $c->render(status => $tx->result->code, data => $tx->result->body);
      })->catch(sub {
        my ($err) = @_;
        $c->app->log->error("Backend $node->{name} error: $err");
        $node->{healthy} = 0 unless $node->{skip_health_probe};
        $c->render(status => 502, json => { error => { message => 'Upstream backend error' } });
      });
    });
  }

  $auth->post('/v1beta/models/*model_action' => sub {
    my ($c) = @_;
    my $spec = $c->param('model_action') // '';
    my ($model, $action) = split /:/, $spec, 2;
    return $c->render(status => 404, json => { error => { message => "Unsupported Gemini action '$spec'" } })
      unless defined $model && defined $action && ($action eq 'generateContent' || $action eq 'streamGenerateContent');

    my $req_json = $c->req->json || {};
    my $v = $gw->resolve_virtual_model_ex(
      model => $model, body => $req_json, token => $c->stash('auth_token'));
    my ($routed, $why, $min_ctx, $shadow) = $v ? @{$v}{qw(model why need shadow)} : ();
    if (defined $routed) {
      $c->app->log->info("virtual model=$model routed=$routed reason=$why");
      $c->res->headers->header('X-PDL-ML-Routed-Model' => $routed);
      $c->res->headers->header('X-PDL-ML-Route-Reason' => $why);
      $model = $routed;
    }

    unless ($gw->check_budget($model)) {
      $c->res->headers->header('Retry-After' => 60);
      return $c->render(status => 429, json => { error => { message => "Daily budget exceeded for model '$model'" } });
    }
    my $no_escalate = $c->req->headers->header('X-PDL-ML-No-Escalate') ? 1 : 0;
    my ($node, $escalated, $reason) = $gw->resolve_route(
      model       => $model,
      body        => $req_json,
      min_ctx     => $min_ctx,
      no_escalate => $no_escalate,
    );
    return $c->render(status => 503, json => { error => { message => "No healthy backend for model '$model'" } })
      unless $node;

    my $eff_model = $escalated ? $gw->{escalation_model} : $model;
    $c->res->headers->header('X-PDL-ML-Escalated' => $reason) if $escalated;

    my $is_stream  = ($action eq 'streamGenerateContent') ? 1 : 0;
    my $openai_req = $gw->{gemini_adapter}->gemini_to_openai_request($req_json, $eff_model, $is_stream);
    my $prompt_chars = $gw->estimate_prompt_chars($req_json);
    $c->app->log->info(sprintf('route ep=/v1beta/%s model=%s node=%s escalated=%s prompt_chars=%d stream=%d',
      $action, ($eff_model // ''), $node->{name}, ($escalated ? $reason : 'none'), $prompt_chars, $is_stream));
    $gw->_record_request_metric(model => $eff_model, node => $node->{name}, status => 200, escalated => ($escalated ? $reason : 'none'));

    $c->render_later;
    my $target = $node->{url} . '/v1/chat/completions';
    my $hdr    = $gw->_backend_headers($node);

    if ($is_stream) {
      $c->inactivity_timeout(300);
      my $run_stream;
      $run_stream = sub {
        my ($cur_node, $cur_req, $attempt) = @_;
        my $cur_target = $cur_node->{url} . '/v1/chat/completions';
        my $cur_hdr    = $gw->_backend_headers($cur_node);
        my $buf        = '';
        my %tc_acc;
        my $tx = $c->ua->build_tx(POST => $cur_target => $cur_hdr => json => $cur_req);
        $tx->res->content->on(body => sub {
          my ($content) = @_;
          my $code = $tx->res->code || 200;
          if ($code == 400 && $attempt == 0) {
            return; # let start_p finish reading the 400 error body so we can retry/escalate
          }
          $content->unsubscribe('read')->on(read => sub {
            my ($cnt, $bytes) = @_;
            return unless $c->tx && defined $bytes && length $bytes;
            unless ($c->stash('_sse_started')) {
              $c->stash(_sse_started => 1);
              $c->res->code($code);
              $c->res->headers->content_type('text/event-stream');
              $c->res->headers->header('Cache-Control' => 'no-cache');
            }
            $buf .= $bytes;
            while ($buf =~ s/^([^\n]*)\n//) {
              my $line = $1;
              $line =~ s/\r$//;
              next unless $line =~ /^data:\s*(.+)$/;
              my $payload = $1;
              next if $payload eq '[DONE]';
              my $chunk = eval { decode_json($payload) };
              next unless ref($chunk) eq 'HASH';
              my $choice = (ref($chunk->{choices}) eq 'ARRAY' && @{ $chunk->{choices} }) ? $chunk->{choices}[0] : {};
              my $delta  = (ref($choice->{delta}) eq 'HASH') ? $choice->{delta} : {};
              if (ref($delta->{tool_calls}) eq 'ARRAY') {
                for my $tc (@{ $delta->{tool_calls} }) {
                  next unless ref($tc) eq 'HASH';
                  my $idx = $tc->{index} // 0;
                  $tc_acc{$idx} ||= { id => '', type => 'function', function => { name => '', arguments => '' } };
                  $tc_acc{$idx}{id} .= $tc->{id} if defined $tc->{id};
                  if (ref($tc->{function}) eq 'HASH') {
                    $tc_acc{$idx}{function}{name}      .= $tc->{function}{name}      if defined $tc->{function}{name};
                    $tc_acc{$idx}{function}{arguments} .= $tc->{function}{arguments} if defined $tc->{function}{arguments};
                  }
                }
                delete $delta->{tool_calls};
              }
              if (defined $choice->{finish_reason} && %tc_acc) {
                $delta->{tool_calls} = [ map { $tc_acc{$_} } sort { $a <=> $b } keys %tc_acc ];
                %tc_acc = ();
              }
              my $has_text = (defined $delta->{content} && length $delta->{content})
                || (defined $delta->{reasoning_content} && length $delta->{reasoning_content})
                || (ref($delta->{tool_calls}) eq 'ARRAY' && @{ $delta->{tool_calls} })
                || defined $choice->{finish_reason};
              next unless $has_text;
              my $gem_chunk = $gw->{gemini_adapter}->openai_chunk_to_gemini_chunk($chunk);
              $c->write_chunk('data: ' . encode_json($gem_chunk) . "\n\n");
            }
          });
        });
        $c->ua->start_p($tx)->then(sub {
          my ($done_tx) = @_;
          my $code = $done_tx->res->code || 200;
          if ($code == 400 && $attempt == 0 && !$c->stash('_sse_started')) {
            my $err_body = $done_tx->res->body // '';
            if ($err_body =~ /exceeds the available context size/i) {
              my $esc = $gw->{escalation_model};
              if (!$no_escalate && defined $esc && length($esc) && $gw->check_budget($esc)) {
                if (my $cloud = $gw->select_node(model => $esc)) {
                  $c->res->headers->header('X-PDL-ML-Escalated' => 'context_overflow');
                  $eff_model = $esc;
                  return $run_stream->($cloud, { %$cur_req, model => $esc }, 1);
                }
              }
              if (my $trimmed = $gw->trim_messages_for_retry($cur_req, 8)) {
                $c->res->headers->header('X-PDL-ML-Context-Trimmed' => '1');
                return $run_stream->($cur_node, $trimmed, 1);
              }
            }
            return $c->render(status => 400, data => $err_body) if $c->tx;
          }
          $gw->_maybe_record_spend($eff_model, $cur_node, undef, $prompt_chars);
          eval { $c->write_chunk('') } if $c->tx && $c->stash('_sse_started');
        })->catch(sub {
          my ($err) = @_;
          $c->app->log->error("Backend $cur_node->{name} Gemini stream error: $err");
          $cur_node->{healthy} = 0 unless $cur_node->{skip_health_probe} || "$err" =~ /Transaction already destroyed/;
          return unless $c->tx;
          eval {
            $c->stash('_sse_started')
              ? $c->write_chunk('')
              : $c->render(status => 502, json => { error => { message => 'Upstream backend error' } });
          };
        });
      };
      $run_stream->($node, $openai_req, 0);
      return;
    }

    $dispatch_shadow->($shadow, $eff_model, '/v1/chat/completions', $req_json, 1)
      if defined $shadow && !$is_stream;

    $c->ua->post_p($target => $hdr => json => $openai_req)->then(sub {
      my ($tx) = @_;
      my $res_json = eval { decode_json($tx->result->body) } || {};
      $gw->_maybe_record_spend($eff_model, $node, (ref($res_json) eq 'HASH' ? $res_json->{usage} : undef), $prompt_chars);
      my $gem_res  = $gw->{gemini_adapter}->openai_to_gemini_response($res_json);
      $c->render(status => $tx->result->code, json => $gem_res);
    })->catch(sub {
      my ($err) = @_;
      $c->app->log->error("Backend $node->{name} Gemini error: $err");
      $node->{healthy} = 0 unless $node->{skip_health_probe};
      $c->render(status => 502, json => { error => { message => 'Upstream backend error' } });
    });
  });

  return $app;
}

1;

__END__

=head1 NAME

PDL::ML::Gateway - Mojolicious heterogeneous LLM proxy and capability-aware router

=head1 SYNOPSIS

    use PDL::ML::Gateway;
    my $gw = PDL::ML::Gateway->new(
      api_keys                  => ['secret-client-token'],
      backend_key               => 'secret-backend-token',
      rate_limit_rpm            => 120,
      daily_budget_usd          => 5.00,
      escalation_model          => 'cloud',
      escalation_char_threshold => 200000,
    );
    $gw->add_node(name => 'big',   url => 'http://big:8000',   models => ['coder'], ctx_tokens => 131072);
    $gw->add_node(name => 'mid',   url => 'http://mid:8000',   models => ['agent'], ctx_tokens => 16384);
    $gw->add_node(name => 'small', url => 'http://small:8000', models => ['fast'],  ctx_tokens => 16384);
    $gw->add_virtual_model(
      name    => 'auto',
      default => 'agent',
      routes  => { code => 'coder', light => 'fast' },
    );
    my $app = $gw->build_mojo_app(health_interval => 15);

=head1 DESCRIPTION

An OpenAI-compatible (and Gemini-compatible) proxy in front of several
inference servers. Clients must send one of C<api_keys> to use the model
endpoints; with none configured those requests are refused unless
C<allow_anonymous> is set. The C</>, C</health>, and C</metrics> endpoints
never need a key.

=head1 VIRTUAL MODELS

A virtual model is a name, such as C<auto>, that clients can request like any
other. The gateway picks the real model for each request. Define one with
L</add_virtual_model>.

A model is skipped when it has no healthy node or when the request would not
fit in the node's C<ctx_tokens> (set with C<add_node>; omit it for no limit).
The C<default> model is tried next, then the other routes. If nothing fits, the
request goes to C<default> so the client sees that server's own error.

Responses carry C<X-PDL-ML-Routed-Model> and C<X-PDL-ML-Route-Reason> headers.
Virtual models do not apply to embeddings.

=head1 METHODS

=head2 new

=for ref

Create a gateway.

=for usage

    my $gw = PDL::ML::Gateway->new(api_keys => ['secret'], %options);

All options are optional:

=over 4

=item nodes

Array reference of node hashes, used as they are. L</add_node> fills in
defaults, so prefer it.

=item api_keys

Client keys: an array reference, or a hash reference whose keys are the API
keys.

=item allow_anonymous

Accept every request when there are no C<api_keys>. Off by default. It has no
effect if there are keys.

=item backend_key

Key sent to nodes that have no C<api_key> of their own.

=item rate_limit_rpm

Requests allowed per minute for each client key. Default 0, no limit.

=item daily_budget_usd

Spending limit per UTC day. No limit by default.

=item budget_models

Hash reference whose true entries name the models that count towards the
budget. Default C<< { cloud => 1 } >>.

=item price_per_1m_input_usd, price_per_1m_output_usd

Prices in US dollars per million tokens. Defaults 0.15 and 0.60. A node can
set its own.

=item escalation_model

Model to use when a request is escalated. See L</resolve_route>.

=item escalation_char_threshold

Escalate prompts longer than this many characters. Default 0, never.

=item escalate_on_local_unavailable

Escalate when no node can serve the requested model. Off by default.

=item seed

Optional integer seed for the gateway's per-instance xorshift32 PRNG used for
unkeyed weighted canary selection. Defaults to C<time() ^ $$>.

=item max_shadow_inflight

Maximum number of concurrent in-flight async shadow requests. Requests beyond
this cap are dropped and counted in C<pdl_ml_gateway_shadow_dropped_total>.
Default 16.

=item shadow_dispatcher

Optional code reference C<< sub { my ($shadow_model, $req) = @_; ... } >>
invoked in place of HTTP shadow requests, intended for deterministic testing.

=back

=head2 add_node

=for ref

Add an inference server.

=for usage

    my $node = $gw->add_node(name => 'big', url => 'http://big:8000',
      models => ['coder'], ctx_tokens => 131072);

Returns the node's hash reference, which the gateway also uses. Dies unless
C<name> and C<url> are given. The other options are:

=over 4

=item models

Array reference of model names. A node with an empty list, the default,
accepts any model.

=item dtypes

Array reference of data type names. Empty by default. A request that names a
dtype only goes to nodes that list it.

=item priority

Lower numbers are tried first. Default 10.

=item free_vram_gb

Orders nodes of equal priority, largest first.

=item ctx_tokens

Context size. No limit if it is not set.

=item healthy

Whether the node can be selected. Default 1.

=item api_key, auth_header

Key for this node, and the header that the proxy sends it in. The default
header is C<Authorization>, with a C<Bearer> prefix. Other headers carry the
key alone.

=item health_path, skip_health_probe

Path for L</probe_health_all>, C</health> by default. If C<skip_health_probe>
is true, the node is not probed and failed requests do not mark it unhealthy.

=item price_per_1m_input_usd, price_per_1m_output_usd

Prices for this node, in place of the gateway's.

=item provider, headers

API type (default C<openai>) and extra request headers. Only
L<PDL::ML::Gateway::Client> uses these. The proxy ignores them and always
sends OpenAI requests.

=back

=head2 nodes

=for ref

List all nodes, healthy or not.

=for usage

    my @nodes = $gw->nodes;
    my $count = $gw->nodes;

Returns the hash references in the order they were added, or their number in
scalar context.

=head2 add_virtual_model

=for ref

Define a model name that the gateway maps to a real model for each request.

=for usage

    $gw->add_virtual_model(name => 'auto', default => 'agent',
      routes => { code => 'coder', light => 'fast' });

Returns the hash reference that holds the settings. Replaces any virtual model
of the same name. Dies if C<name> or C<default> is missing, an option is
unknown, C<routes> is not a hash reference, or C<chars_per_token> is not
positive.

=over 4

=item name, default

Required. The name clients use, and the real model to use when nothing more
specific applies.

=item routes

Maps route names to real models. The names C<code> and C<math> come from the
default router, L<PDL::ML::Gateway::Router::Heuristic>. The name C<light> is
used for small requests that have no tools and match no other route.

=item router

Any object with a C<route($text)> method returning a route name and a reason.
It is given the latest user message. The reason C<default> means no match.

=item light_max_tokens

Largest prompt for the C<light> route. Default 2000.

=item reply_tokens

Context reserved for the reply. Default 4096, or C<max_tokens> if smaller.

=item chars_per_token

Used to estimate prompt size. Default 3, which tends to overestimate.

=item sticky_ttl

Seconds a conversation stays on its model, so the server can reuse its prompt
cache. Default 3600; 0 turns this off. A conversation is recognised by its API
key, its first user message, and whether it uses tools. It can still move from
a default choice to a specific route.

=item weights

Optional non-empty hash reference C<< { $model => $weight, ... } >> for
weighted canary routing when no explicit C<routes> rule matches. All weights
must be finite positive numbers and the total weight must be finite. Shallow
copied on registration.

=item shadow

Optional model name string for asynchronous shadow traffic mirroring on
non-streaming requests.

=back

=head2 resolve_virtual_model

=for ref

Pick the real model for a request to a virtual one.

=for usage

    my ($model, $reason, $min_ctx) = $gw->resolve_virtual_model(
      model => 'auto', body => $body, token => $client_key,
      sticky_key => $session_id);

C<body> is a decoded OpenAI or Gemini request. C<token> separates the
conversations of different clients. C<sticky_key> optionally overrides the
default conversation key and enables deterministic SHA-256 weighted canary
selection even when the request has no user messages. C<now> is the time in
epoch seconds, the current time by default.

Returns an empty list if C<model> is not virtual. Otherwise C<$reason> is the
router's reason, C<light>, C<canary>, or C<sticky>, with C<fallback:> in front
if the first choice had no usable node. C<$min_ctx> is the estimated number of
context tokens needed. If no model fits, the reason is C<no_fit>, the model is
the default, and C<$min_ctx> is undefined.

=head2 resolve_virtual_model_ex

=for ref

Pick the real model and optional shadow target for a request to a virtual model.

=for usage

    my $res = $gw->resolve_virtual_model_ex(
      model => 'auto', body => $body, token => $client_key,
      sticky_key => $session_id);

Accepts the same options as L</resolve_virtual_model>. Returns C<undef> if
C<model> is not virtual, or a hash reference with keys C<model>, C<why>,
C<need>, and C<shadow>.

=head2 estimate_request_tokens

=for ref

Estimate the prompt tokens of a request, including its tool definitions.

=for usage

    my $tokens = $gw->estimate_request_tokens($body, $chars_per_token);

Divides the length in bytes of the JSON for C<messages>, C<prompt>, C<tools>,
C<contents>, and C<systemInstruction> by C<$chars_per_token>, 3 by default.
Returns 0 if C<$body> is not a hash reference or has none of these.

=head2 estimate_prompt_chars

=for ref

Count the characters of message text in a request.

=for usage

    my $chars = $gw->estimate_prompt_chars($body);

Counts the text in C<messages>, C<prompt>, and Gemini C<contents>. Tool
definitions, tool calls, and C<systemInstruction> are not counted. Returns 0 if
C<$body> is not a hash reference.

=head2 authenticate

=for ref

Check a client's API key.

=for usage

    my ($ok, $key) = $gw->authenticate($authorization, $x_goog_api_key);

The arguments are the values of the two headers. A C<Bearer> token in the first
is used if there is one, and otherwise the second. Returns C<(1, $key)> for a
known key and C<(0, undef)> if not. With no C<api_keys>, returns
C<(1, 'anonymous')> if C<allow_anonymous> is set.

=head2 check_rate_limit

=for ref

Count a request against a client's rate limit.

=for usage

    my $ok = $gw->check_rate_limit($key, $now);

Returns 1 and counts the request if the client has made fewer than
C<rate_limit_rpm> requests in the last 60 seconds, and 0 if not. Always returns
1 if there is no limit. C<$key> is C<anonymous> by default, and C<$now> is the
current time in epoch seconds.

=head2 check_budget

=for ref

Test whether a model may be used under the daily budget.

=for usage

    my $ok = $gw->check_budget($model, $now);

Returns 0 if the model is in C<budget_models> and the spend for the UTC day has
reached C<daily_budget_usd>, and otherwise 1. C<$now> is the current time in
epoch seconds by default.

=head2 record_spend

=for ref

Add to the day's spend.

=for usage

    my $total = $gw->record_spend($usd, $now);

Returns the total in US dollars for the UTC day. The total restarts from 0 when
the day changes. It is held in memory only.

=head2 estimate_cost_usd

=for ref

Estimate the cost of a request in US dollars.

=for usage

    my $usd = $gw->estimate_cost_usd($usage, $node, $prompt_chars);

C<$usage> is the C<usage> hash of an OpenAI response, with C<prompt_tokens> and
C<completion_tokens>. Without it, the input is estimated as one token for every
4 of C<$prompt_chars>, and the output counts as 0. Prices come from C<$node> if
it has them, and otherwise from the gateway.

=head2 list_models

=for ref

List the available models in the format of the OpenAI C</v1/models> endpoint.

=for usage

    my $list = $gw->list_models;
    print "$_->{id}\n" for @{ $list->{data} };

Virtual models come first, then the models named by healthy nodes, each once.
C<owned_by> is C<virtual> or the name of the first such node. Nodes that name no
models add nothing.

=head2 select_nodes

=for ref

Find the healthy nodes that can serve a request, best first.

=for usage

    my @nodes = $gw->select_nodes(model => 'coder', min_ctx => 8000);

C<model>, C<dtype>, and C<min_ctx> (in tokens) are all optional. Nodes are
sorted by C<priority>, then by C<free_vram_gb>. Virtual model names are not
resolved.

=head2 select_node

=for ref

Find the best healthy node for a request.

=for usage

    my $node = $gw->select_node(model => 'coder');

Takes the same options as L</select_nodes>. Returns C<undef> if there is no
match.

=head2 resolve_route

=for ref

Choose the node for a request, escalating if needed.

=for usage

    my ($node, $escalated, $reason) = $gw->resolve_route(
      model => $model, body => $body);

Also takes C<dtype>, C<min_ctx>, C<now>, and C<no_escalate>, which turns
escalation off. The reasons are:

=over 4

=item context_threshold

The prompt is longer than C<escalation_char_threshold>.

=item local

A node serves the requested model. C<$escalated> is 0.

=item local_unavailable

No node does, and C<escalate_on_local_unavailable> is set.

=item unavailable

There is no node. C<$node> is undefined.

=back

Escalation needs an C<escalation_model> with a healthy node and budget left. An
escalated request must be sent with that model name.

=head2 probe_health_all

=for ref

Start a health check of every node.

=for usage

    $gw->probe_health_all($ua);

C<$ua> is a L<Mojo::UserAgent>. The requests are asynchronous: this returns at
once, and each node's C<healthy> flag changes when its reply arrives. A 2xx
status is healthy. Any other status or an error is not. Nodes with
C<skip_health_probe> are left alone.

=head2 prometheus_metrics

=for ref

Report node counts, spend, and request counts in Prometheus text format.

=for usage

    print $gw->prometheus_metrics;

Requests are counted when they are sent to a node, always with status 200. The
spend is the last recorded day's total.

=head2 trim_messages_for_retry

=for ref

Copy a chat request with the older messages removed.

=for usage

    my $shorter = $gw->trim_messages_for_retry($request, $keep);

Keeps the last C<$keep> messages, 8 by default, and a system message if it comes
first. The original is not changed. Returns C<undef> if there is no
C<messages> array or it has no more than C<$keep + 1> messages.

=head2 build_mojo_app

=for ref

Build the L<Mojolicious> application that serves the proxy.

=for usage

    my $app = $gw->build_mojo_app(health_interval => 15);

C<health_interval> is the number of seconds between calls to
L</probe_health_all>. Without it there are no health checks, so a node that is
marked unhealthy after a failed request stays that way. C<mode> is the
Mojolicious mode: by default C<MOJO_MODE> from the environment, or
C<production>.

The application serves C</>, C</health>, C</metrics>, C</v1/models>,
C</v1/chat/completions>, C</v1/completions>, C</v1/embeddings>, and the Gemini
actions C<generateContent> and C<streamGenerateContent> under
C</v1beta/models/>. A client can send the header C<X-PDL-ML-No-Escalate> to
prevent escalation. Dies if Mojolicious is not installed.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC.
This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
