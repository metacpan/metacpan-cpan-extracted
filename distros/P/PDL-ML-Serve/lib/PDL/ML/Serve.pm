package PDL::ML::Serve;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Digest::SHA qw(sha256_hex);
use PDL::LiteF;

our $VERSION = '0.017';

sub new {
  my ($class, %args) = @_;
  my $num_blocks = $args{num_blocks} || 64;
  my $block_size = $args{block_size} || 16;
  return bless {
    block_size          => $block_size,
    max_batch_size      => $args{max_batch_size} || 8,
    max_waiting         => exists $args{max_waiting} ? $args{max_waiting} : 64,
    memory_guard        => $args{memory_guard},
    draining            => $args{draining} ? 1 : 0,
    model_loaded        => exists $args{model_loaded} ? ($args{model_loaded} ? 1 : 0) : 1,
    tokens_per_sec      => $args{tokens_per_sec} || 20,
    free_blocks         => [ 0 .. ($num_blocks - 1) ],
    evictable_lru       => [],   # [ phys_block_ids... ] oldest first (ref_count == 0)
    block_tables        => {},   # req_id => [ phys_block_ids... ]
    ref_counts          => {},   # phys_block_id => count
    prefix_cache        => {},   # prefix_key => phys_block_id
    block_to_prefix_key => {},   # phys_block_id => prefix_key (O(1) reverse index)
    waiting             => [],   # queued requests
    running             => [],   # active requests
    finished            => [],   # completed requests
    cancelled           => [],   # cancelled requests
    metrics             => {
      tokens_generated_total         => 0,
      http_429_total                 => 0,
      http_503_total                 => 0,
      schema_validation_errors_total => 0,
    },
  }, $class;
}

sub set_draining {
  my ($self, $flag) = @_;
  $self->{draining} = $flag ? 1 : 0;
  return $self->{draining};
}

sub record_schema_error {
  my ($self) = @_;
  $self->{metrics}{schema_validation_errors_total}++;
  return $self->{metrics}{schema_validation_errors_total};
}

# --- Admission Control ---
sub admit {
  my ($self, $payload, $opts) = @_;
  $opts ||= {};

  if ($self->{draining} || !$self->{model_loaded}) {
    $self->{metrics}{http_503_total}++;
    return {
      ok     => 0,
      status => 503,
      reason => $self->{draining} ? 'server is draining' : 'no model loaded',
    };
  }

  if ($opts->{stream} && ($opts->{max_schema_retries} // 0) > 0 && !$opts->{logit_processor}) {
    return {
      ok     => 0,
      status => 400,
      reason => 'stream => true cannot be combined with max_schema_retries > 0 without a LogitProcessor',
    };
  }

  if (defined $self->{max_waiting} && scalar(@{ $self->{waiting} }) >= $self->{max_waiting}) {
    $self->{metrics}{http_429_total}++;
    my $retry_after = $self->_estimate_retry_after();
    return {
      ok      => 0,
      status  => 429,
      headers => { 'Retry-After' => $retry_after },
      reason  => 'waiting queue full',
    };
  }

  if ($self->{memory_guard}) {
    my ($mem_ok, $mem_reason) = $self->{memory_guard}->check_pressure($opts->{meminfo});
    if (!$mem_ok) {
      $self->{metrics}{http_429_total}++;
      my $retry_after = $self->_estimate_retry_after();
      return {
        ok      => 0,
        status  => 429,
        headers => { 'Retry-After' => $retry_after },
        reason  => $mem_reason,
      };
    }
  }

  return { ok => 1 };
}

sub _estimate_retry_after {
  my ($self) = @_;
  my $active = scalar(@{ $self->{running} }) + scalar(@{ $self->{waiting} });
  my $rate   = $self->{tokens_per_sec} > 0 ? $self->{tokens_per_sec} : 1;
  my $est    = int(($active * 16) / $rate);
  return $est < 1 ? 1 : $est;
}

# --- Observability ---
sub health_status {
  my ($self) = @_;
  return { alive => 1 };
}

sub readiness_status {
  my ($self, $meminfo) = @_;
  my $mem_ok     = 1;
  my $mem_reason = 'ok';
  if ($self->{memory_guard}) {
    ($mem_ok, $mem_reason) = $self->{memory_guard}->check_pressure($meminfo);
  }
  my $ready = (!$self->{draining} && $self->{model_loaded} && $mem_ok) ? 1 : 0;
  return {
    ready       => $ready,
    free_blocks => $self->free_block_count,
    memory      => $mem_reason,
  };
}

sub metrics_prometheus {
  my ($self) = @_;
  my $m = $self->{metrics};
  return join(
    "\n",
    'serve_waiting_requests '                 . scalar(@{ $self->{waiting} }),
    'serve_running_requests '                 . scalar(@{ $self->{running} }),
    'serve_free_kv_blocks '                   . $self->free_block_count,
    'serve_tokens_generated_total '           . $m->{tokens_generated_total},
    'serve_http_429_total '                   . $m->{http_429_total},
    'serve_http_503_total '                   . $m->{http_503_total},
    'serve_schema_validation_errors_total '   . $m->{schema_validation_errors_total},
  ) . "\n";
}

# --- PagedAttention KV-Cache Block Manager ---
sub free_block_count {
  my ($self) = @_;
  return scalar(@{ $self->{free_blocks} }) + scalar(@{ $self->{evictable_lru} });
}

sub _remove_from_lru {
  my ($self, $blk) = @_;
  $self->{evictable_lru} = [ grep { $_ != $blk } @{ $self->{evictable_lru} } ];
  return;
}

sub _pop_free_block {
  my ($self) = @_;
  if (@{ $self->{free_blocks} }) {
    return shift @{ $self->{free_blocks} };
  }
  if (@{ $self->{evictable_lru} }) {
    my $blk = shift @{ $self->{evictable_lru} };
    my $key = delete $self->{block_to_prefix_key}{$blk};
    delete $self->{prefix_cache}{$key} if defined $key;
    return $blk;
  }
  return;
}

sub _hash_full_prefix_blocks {
  my ($self, $tokens) = @_;
  my $bs = $self->{block_size};
  my $n_full = int(scalar(@{$tokens}) / $bs);
  my @keys;
  my $parent = '';
  for my $b (0 .. ($n_full - 1)) {
    my $start = $b * $bs;
    my @slice = @{$tokens}[ $start .. ($start + $bs - 1) ];
    my $packed = pack('q<*', @slice);
    $parent = sha256_hex($parent . $packed);
    push @keys, $parent;
  }
  return \@keys;
}

sub allocate_blocks {
  my ($self, $req_id, $num_tokens, $prefix_spec) = @_;
  my $needed = int(($num_tokens + $self->{block_size} - 1) / $self->{block_size});
  $needed = 1 if $needed < 1;

  my @prefix_keys;
  if (ref($prefix_spec) eq 'ARRAY') {
    @prefix_keys = @{ $self->_hash_full_prefix_blocks($prefix_spec) };
  } elsif (defined $prefix_spec && length $prefix_spec) {
    @prefix_keys = ($prefix_spec);
  }

  # Phase 1: determine cache hits without mutating ref_counts (atomic check)
  my @matched_blks;
  my @miss_keys;
  for my $k (@prefix_keys) {
    last if scalar(@matched_blks) >= $needed;
    if (exists $self->{prefix_cache}{$k}) {
      push @matched_blks, $self->{prefix_cache}{$k};
    } else {
      push @miss_keys, $k;
    }
  }

  my $fresh_needed = $needed - scalar(@matched_blks);
  # Blocks matched from evictable_lru are no longer available for eviction
  my %matched_set = map { $_ => 1 } @matched_blks;
  my $avail_free  = scalar(@{ $self->{free_blocks} })
    + scalar(grep { !$matched_set{$_} } @{ $self->{evictable_lru} });

  return if $fresh_needed > $avail_free;

  # Phase 2: commit mutations atomically
  my @table;
  for my $blk (@matched_blks) {
    $self->_remove_from_lru($blk);
    $self->{ref_counts}{$blk}++;
    push @table, $blk;
  }

  my @fresh_blks;
  for (1 .. $fresh_needed) {
    my $blk = $self->_pop_free_block();
    $self->{ref_counts}{$blk} = 1;
    push @fresh_blks, $blk;
    push @table, $blk;
  }

  for my $i (0 .. $#miss_keys) {
    last if $i > $#fresh_blks;
    my $k   = $miss_keys[$i];
    my $blk = $fresh_blks[$i];
    $self->{prefix_cache}{$k}          = $blk;
    $self->{block_to_prefix_key}{$blk} = $k;
  }

  $self->{block_tables}{$req_id} = \@table;
  return \@table;
}

sub free_request {
  my ($self, $req_id) = @_;
  my $table = delete $self->{block_tables}{$req_id} or return 0;
  for my $blk (@{$table}) {
    $self->{ref_counts}{$blk}--;
    if ($self->{ref_counts}{$blk} <= 0) {
      delete $self->{ref_counts}{$blk};
      if (exists $self->{block_to_prefix_key}{$blk}) {
        push @{ $self->{evictable_lru} }, $blk;
      } else {
        push @{ $self->{free_blocks} }, $blk;
      }
    }
  }
  return 1;
}

# --- Continuous Batching Scheduler ---
sub enqueue {
  my ($self, %req) = @_;
  croak 'req id and prompt_tokens required' unless defined $req{id} && $req{prompt_tokens};
  $req{max_new_tokens} //= 16;
  $req{generated}      //= [];
  $req{state}            = 'waiting';
  push @{ $self->{waiting} }, \%req;
  return \%req;
}

sub cancel {
  my ($self, $req_id) = @_;
  # Check waiting queue first
  my @new_waiting;
  my $found = 0;
  for my $req (@{ $self->{waiting} }) {
    if ($req->{id} eq $req_id) {
      $req->{state} = 'cancelled';
      push @{ $self->{cancelled} }, $req;
      $found = 1;
    } else {
      push @new_waiting, $req;
    }
  }
  if ($found) {
    $self->{waiting} = \@new_waiting;
    return 1;
  }
  for my $req (@{ $self->{running} }) {
    if ($req->{id} eq $req_id) {
      $req->{state} = 'cancelled';
      return 1;
    }
  }
  return 0;
}

sub step {
  my ($self, $step_fn) = @_;
  # Admit waiting requests if batch slots and KV blocks are available
  while (@{ $self->{running} } < $self->{max_batch_size} && @{ $self->{waiting} }) {
    my $req   = $self->{waiting}[0];
    my $n_tok = scalar(@{ $req->{prompt_tokens} }) + $req->{max_new_tokens};
    my $pspec = defined $req->{prefix_key} ? $req->{prefix_key} : $req->{prompt_tokens};
    my $tbl   = $self->allocate_blocks($req->{id}, $n_tok, $pspec);
    last unless defined $tbl;
    shift @{ $self->{waiting} };
    $req->{state} = 'running';
    push @{ $self->{running} }, $req;
  }

  my @still_running;
  for my $req (@{ $self->{running} }) {
    if ($req->{state} eq 'cancelled') {
      $self->free_request($req->{id});
      push @{ $self->{cancelled} }, $req;
      next;
    }
    my $tok = $step_fn ? $step_fn->($req, $self->{block_tables}{ $req->{id} }) : 0;
    push @{ $req->{generated} }, $tok;
    $self->{metrics}{tokens_generated_total}++;
    if (@{ $req->{generated} } >= $req->{max_new_tokens}
        || (defined $req->{eos_token_id} && $tok == $req->{eos_token_id}))
    {
      $req->{state} = 'finished';
      $self->free_request($req->{id});
      push @{ $self->{finished} }, $req;
    } else {
      push @still_running, $req;
    }
  }
  $self->{running} = \@still_running;
  return scalar(@still_running);
}

# --- PDL Logits Sampler (greedy, temperature, top-k, top-p, repetition penalty, logit_processor) ---
sub sample_logits {
  my ($class_or_self, $logits, %opts) = @_;
  my $temp  = defined $opts{temperature} ? $opts{temperature} : 1.0;
  my $top_k = $opts{top_k} || 0;
  my $top_p = defined $opts{top_p} ? $opts{top_p} : 1.0;
  my $rep   = $opts{repetition_penalty} || 1.0;

  my $l = double($logits)->flat->copy;
  if ($rep != 1.0 && $opts{seen_tokens}) {
    for my $tid (@{ $opts{seen_tokens} }) {
      next if $tid < 0 || $tid >= $l->nelem;
      my $v = $l->at($tid);
      $l->set($tid, $v > 0 ? $v / $rep : $v * $rep);
    }
  }

  if (defined $opts{logit_processor}) {
    my $proc = $opts{logit_processor};
    croak 'logit_processor must implement mask_logits($logits, $seen_tokens)'
      unless eval { $proc->can('mask_logits') };
    my $masked = $proc->mask_logits($l, $opts{seen_tokens} || []);
    $l = $masked if defined $masked;
  }

  my $max_val = $l->max->sclr;
  if ($max_val != $max_val || $max_val == -9**9**9 || $max_val == 9**9**9) {
    croak 'sample_logits: all logits are masked (-Inf) or non-finite';
  }

  return $l->maximum_ind->sclr if $temp <= 0;

  $l /= $temp;
  my $shifted = $l - $l->max;
  my $probs   = exp($shifted);
  my $psum    = $probs->sum->sclr;
  if ($psum != $psum || $psum <= 0) {
    croak 'sample_logits: probability mass is zero or non-finite after masking';
  }
  $probs /= $psum;

  my @idx = reverse($probs->qsorti->list);
  @idx = @idx[ 0 .. ($top_k - 1) ] if $top_k > 0 && $top_k < @idx;

  my (@cand_ids, @cand_p);
  my $cum = 0.0;
  for my $i (@idx) {
    my $p = $probs->at($i);
    next if $p <= 0 || $p != $p;
    push @cand_ids, $i;
    push @cand_p, $p;
    $cum += $p;
    last if $cum >= $top_p;
  }
  croak 'sample_logits: no positive-probability candidate tokens remain' unless @cand_ids;

  my $r   = rand($cum);
  my $acc = 0.0;
  for my $j (0 .. $#cand_ids) {
    $acc += $cand_p[$j];
    return $cand_ids[$j] if $r <= $acc;
  }
  return $cand_ids[-1];
}

1;

__END__

=head1 NAME

PDL::ML::Serve - Transport-agnostic LLM inference scheduler, KV-cache manager, and protocol adapters for PDL

=head1 SYNOPSIS

    use PDL;
    use PDL::ML::Serve;

    my $srv = PDL::ML::Serve->new(num_blocks => 64, block_size => 16, max_batch_size => 4);
    $srv->enqueue(id => 'req1', prompt_tokens => [1, 2, 3], max_new_tokens => 4);
    while ($srv->step(sub { my ($req, $blocks) = @_; return 42; })) {}

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Google LLC and contributors.
This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
