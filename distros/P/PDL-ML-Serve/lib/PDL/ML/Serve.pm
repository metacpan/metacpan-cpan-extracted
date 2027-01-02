package PDL::ML::Serve;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Digest::SHA qw(sha256_hex);
use PDL::LiteF;

our $VERSION = '0.018';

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

<<<<<<< HEAD
=head1 FUNCTIONS
=======
=head1 DESCRIPTION

Decides which requests to a language model run together, and which blocks of the
key-value cache each of them uses. It does not run the model or open sockets: the
function that is given to L</step> computes the tokens.

=head1 METHODS
>>>>>>> upstream/main

=head2 new

=for ref

<<<<<<< HEAD
C<new> in L<PDL::ML::Serve> (Transport-agnostic LLM inference scheduler, KV-cache manager, and protocol adapters for PDL).
=======
Make a scheduler with its pool of cache blocks.

=for usage

    my $srv = PDL::ML::Serve->new(num_blocks => 64, block_size => 16);

=over 4

=item C<num_blocks>

Number of cache blocks, 64 by default.

=item C<block_size>

Number of tokens in a block, 16 by default.

=item C<max_batch_size>

Number of requests that can run at the same time, 8 by default.

=item C<max_waiting>

Length of the waiting queue at which L</admit> refuses requests, 64 by default.
C<undef> means no limit.

=item C<memory_guard>

A L<PDL::ML::Serve::MemoryGuard>, or another object with its C<check_pressure>
method. None by default.

=item C<draining>

Whether to refuse new requests. Off by default.

=item C<model_loaded>

Whether there is a model. On by default.

=item C<tokens_per_sec>

Speed used to estimate the C<Retry-After> time, 20 by default.

=back

A value of 0 for C<num_blocks>, C<block_size>, C<max_batch_size>, or
C<tokens_per_sec> gives the default.
>>>>>>> upstream/main

=head2 set_draining

=for ref

<<<<<<< HEAD
C<set_draining> in L<PDL::ML::Serve> (Transport-agnostic LLM inference scheduler, KV-cache manager, and protocol adapters for PDL).
=======
Start or stop refusing new requests.

=for usage

    $srv->set_draining(1);

Returns the new setting, 1 or 0. Only L</admit> and L</readiness_status> look at
it: requests that are already queued still run.
>>>>>>> upstream/main

=head2 record_schema_error

=for ref

<<<<<<< HEAD
C<record_schema_error> in L<PDL::ML::Serve> (Transport-agnostic LLM inference scheduler, KV-cache manager, and protocol adapters for PDL).
=======
Count an answer that did not match its schema.

=for usage

    my $total = $srv->record_schema_error;

Returns the new count, which L</metrics_prometheus> reports.
>>>>>>> upstream/main

=head2 admit

=for ref

<<<<<<< HEAD
C<admit> in L<PDL::ML::Serve> (Transport-agnostic LLM inference scheduler, KV-cache manager, and protocol adapters for PDL).
=======
Decide whether to accept a request.

=for usage

    my $answer = $srv->admit($payload, { stream => 1 });
    $srv->enqueue(%request) if $answer->{ok};

Returns a hashref. C<ok> is 1 or 0. If it is 0, C<status> is an HTTP status and
C<reason> says why:

=over 4

=item C<503>

The server is draining or has no model.

=item C<400>

The options have C<stream> and a C<max_schema_retries> above 0, but no
C<logit_processor>.

=item C<429>

The waiting queue is full, or the memory guard reports pressure. C<headers> then
has a C<Retry-After> time in seconds, at least 1.

=back

The option C<meminfo> is passed to the memory guard in place of the current
state. C<$payload> is not used. This does not queue the request.
>>>>>>> upstream/main

=head2 health_status

=for ref

<<<<<<< HEAD
C<health_status> in L<PDL::ML::Serve> (Transport-agnostic LLM inference scheduler, KV-cache manager, and protocol adapters for PDL).
=======
Say that the process is alive.

=for usage

    my $status = $srv->health_status;    # { alive => 1 }
>>>>>>> upstream/main

=head2 readiness_status

=for ref

<<<<<<< HEAD
C<readiness_status> in L<PDL::ML::Serve> (Transport-agnostic LLM inference scheduler, KV-cache manager, and protocol adapters for PDL).
=======
Say whether the server can take requests.

=for usage

    my $status = $srv->readiness_status;
    my $status = $srv->readiness_status($meminfo);

Returns a hashref with C<ready> (1 or 0), C<free_blocks>, and C<memory>, which is
C<ok> or the reason from the memory guard. The server is ready if it is not
draining, has a model, and has enough memory. A full queue does not matter.
C<$meminfo> is a hashref as for L<PDL::ML::Serve::MemoryGuard/check_pressure>.
>>>>>>> upstream/main

=head2 metrics_prometheus

=for ref

<<<<<<< HEAD
C<metrics_prometheus> in L<PDL::ML::Serve> (Transport-agnostic LLM inference scheduler, KV-cache manager, and protocol adapters for PDL).
=======
Give the counters in the Prometheus text format.

=for usage

    my $text = $srv->metrics_prometheus;

There is one line for each of C<serve_waiting_requests>,
C<serve_running_requests>, C<serve_free_kv_blocks>,
C<serve_tokens_generated_total>, C<serve_http_429_total>,
C<serve_http_503_total>, and C<serve_schema_validation_errors_total>.
>>>>>>> upstream/main

=head2 free_block_count

=for ref

<<<<<<< HEAD
C<free_block_count> in L<PDL::ML::Serve> (Transport-agnostic LLM inference scheduler, KV-cache manager, and protocol adapters for PDL).
=======
Number of cache blocks that no request uses.

=for usage

    my $count = $srv->free_block_count;

This includes blocks that are kept for their prefix but can be reused.
>>>>>>> upstream/main

=head2 allocate_blocks

=for ref

<<<<<<< HEAD
C<allocate_blocks> in L<PDL::ML::Serve> (Transport-agnostic LLM inference scheduler, KV-cache manager, and protocol adapters for PDL).
=======
Reserve cache blocks for a request, sharing those with a known prefix.

=for usage

    my $blocks = $srv->allocate_blocks($id, $num_tokens);
    my $blocks = $srv->allocate_blocks($id, $num_tokens, \@prompt_tokens);
    my $blocks = $srv->allocate_blocks($id, $num_tokens, 'system-prompt-1');

Reserves enough blocks for C<$num_tokens>, at least one. Returns an arrayref of
block numbers, with the shared blocks first, or nothing if there are not enough
free blocks. In that case nothing changes.

With an arrayref of token ids, every full block of the prefix can be shared. With
a string, one block is shared between the requests that give the same string.
Free blocks without a prefix are used first, and then the ones that were released
longest ago.

L</step> calls this. Free the blocks of a request before allocating for the same
id again.
>>>>>>> upstream/main

=head2 free_request

=for ref

<<<<<<< HEAD
C<free_request> in L<PDL::ML::Serve> (Transport-agnostic LLM inference scheduler, KV-cache manager, and protocol adapters for PDL).
=======
Release the cache blocks of a request.

=for usage

    my $found = $srv->free_request($id);

Returns 1, or 0 if the request has no blocks. A block becomes free when no other
request shares it. Blocks with a known prefix keep it until they are reused.
L</step> calls this for requests that end.
>>>>>>> upstream/main

=head2 enqueue

=for ref

<<<<<<< HEAD
C<enqueue> in L<PDL::ML::Serve> (Transport-agnostic LLM inference scheduler, KV-cache manager, and protocol adapters for PDL).
=======
Put a request at the end of the waiting queue.

=for usage

    my $req = $srv->enqueue(
        id             => 'req1',
        prompt_tokens  => \@tokens,
        max_new_tokens => 32,
        eos_token_id   => 2,
    );

C<id> and C<prompt_tokens> are required, and it dies without them.
C<max_new_tokens> is 16 by default. Generation also stops after C<eos_token_id>
if it is given. C<prefix_key> is a string to share a block by, in place of the
prompt tokens: see L</allocate_blocks>.

Returns the request as a hashref, which L</step> updates. C<state> is C<waiting>,
C<running>, C<finished>, or C<cancelled>, and C<generated> is an arrayref of the
new tokens. This does not check the length of the queue: see L</admit>.
>>>>>>> upstream/main

=head2 cancel

=for ref

<<<<<<< HEAD
C<cancel> in L<PDL::ML::Serve> (Transport-agnostic LLM inference scheduler, KV-cache manager, and protocol adapters for PDL).
=======
Stop a request.

=for usage

    my $found = $srv->cancel($id);

Returns 1, or 0 if no waiting or running request has this id. A waiting request
leaves the queue at once. A running one releases its blocks in the next
L</step>.
>>>>>>> upstream/main

=head2 step

=for ref

<<<<<<< HEAD
C<step> in L<PDL::ML::Serve> (Transport-agnostic LLM inference scheduler, KV-cache manager, and protocol adapters for PDL).
=======
Start waiting requests, and generate one token for each running request.

=for usage

    my $running = $srv->step(sub {
        my ($req, $blocks) = @_;
        return $next_token;
    });

The function gets the request and an arrayref of its cache blocks, and returns a
token id. Without a function, every token is 0. Requests start in the order of
the queue, while there is room in the batch and there are enough blocks for the
prompt and C<max_new_tokens>.

Returns the number of requests that are still running. This can be 0 while
requests are waiting, for example if the first one needs more blocks than there
are. Such a request also holds up those behind it. A request ends after
C<max_new_tokens> tokens or after its C<eos_token_id>, which is kept in
C<generated>. At least one token is generated.
>>>>>>> upstream/main

=head2 sample_logits

=for ref

<<<<<<< HEAD
C<sample_logits> in L<PDL::ML::Serve> (Transport-agnostic LLM inference scheduler, KV-cache manager, and protocol adapters for PDL).
=======
Choose the next token from the scores of a model.

=for usage

    my $token = PDL::ML::Serve->sample_logits($logits, temperature => 0.7);

C<$logits> is an ndarray with one score for each token, and is not changed. Call
this on the class or on an object. Returns a token id. Random numbers come from
Perl's C<rand>.

=over 4

=item C<temperature>

1 by default. With 0 or less, the token with the highest score is returned.

=item C<top_k>

Choose only from this many of the best tokens. 0, the default, means all.

=item C<top_p>

Choose only from the best tokens whose probabilities add up to this. 1 by
default. The probabilities are those before C<top_k> is applied.

=item C<repetition_penalty>

Positive scores of the C<seen_tokens> are divided by this, and negative ones are
multiplied by it. 1, the default, has no effect. The penalty is applied once for
each time that a token is in the list.

=item C<seen_tokens>

An arrayref of token ids.

=item C<logit_processor>

An object with a C<mask_logits> method, called after the penalty and before the
temperature. See L<PDL::ML::Serve::LogitProcessor>.

=back

Dies if the processor has no such method, if the highest score is infinite or not
a number, or if no token has a positive probability.
>>>>>>> upstream/main

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Google LLC and contributors.
This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
