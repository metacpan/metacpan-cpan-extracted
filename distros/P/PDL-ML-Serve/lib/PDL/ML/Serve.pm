package PDL::ML::Serve;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use PDL::LiteF;

our $VERSION = '0.014';

sub new {
  my ($class, %args) = @_;
  my $num_blocks = $args{num_blocks} || 64;
  my $block_size = $args{block_size} || 16;
  return bless {
    block_size     => $block_size,
    max_batch_size => $args{max_batch_size} || 8,
    free_blocks    => [ 0 .. ($num_blocks - 1) ],
    block_tables   => {},   # req_id => [ phys_block_ids... ]
    ref_counts     => {},   # phys_block_id => count
    prefix_cache   => {},   # prefix_key => phys_block_id
    waiting        => [],   # queued requests
    running        => [],   # active requests
    finished       => [],   # completed requests
  }, $class;
}

# --- PagedAttention KV-Cache Block Manager ---
sub free_block_count { scalar @{ $_[0]->{free_blocks} } }

sub allocate_blocks {
  my ($self, $req_id, $num_tokens, $prefix_key) = @_;
  my $needed = int(($num_tokens + $self->{block_size} - 1) / $self->{block_size});
  $needed = 1 if $needed < 1;

  my @table;
  # Optional prefix-cache hit for block 0
  if (defined $prefix_key && exists $self->{prefix_cache}{$prefix_key}) {
    my $blk = $self->{prefix_cache}{$prefix_key};
    $self->{ref_counts}{$blk}++;
    push @table, $blk;
    $needed--;
  }

  return undef if $needed > $self->free_block_count;

  for (1 .. $needed) {
    my $blk = shift @{ $self->{free_blocks} };
    $self->{ref_counts}{$blk} = 1;
    push @table, $blk;
  }
  if (defined $prefix_key && !exists $self->{prefix_cache}{$prefix_key} && @table) {
    $self->{prefix_cache}{$prefix_key} = $table[0];
  }
  $self->{block_tables}{$req_id} = \@table;
  return \@table;
}

sub free_request {
  my ($self, $req_id) = @_;
  my $table = delete $self->{block_tables}{$req_id} or return 0;
  for my $blk (@$table) {
    $self->{ref_counts}{$blk}--;
    if ($self->{ref_counts}{$blk} <= 0) {
      delete $self->{ref_counts}{$blk};
      # Evict from prefix cache if present
      for my $k (keys %{ $self->{prefix_cache} }) {
        delete $self->{prefix_cache}{$k} if $self->{prefix_cache}{$k} == $blk;
      }
      push @{ $self->{free_blocks} }, $blk;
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

sub step {
  my ($self, $step_fn) = @_;
  # Admit waiting requests if batch slots and KV blocks are available
  while (@{ $self->{running} } < $self->{max_batch_size} && @{ $self->{waiting} }) {
    my $req = $self->{waiting}[0];
    my $n_tok = scalar(@{ $req->{prompt_tokens} }) + $req->{max_new_tokens};
    my $tbl = $self->allocate_blocks($req->{id}, $n_tok, $req->{prefix_key});
    last unless defined $tbl;
    shift @{ $self->{waiting} };
    $req->{state} = 'running';
    push @{ $self->{running} }, $req;
  }

  my @still_running;
  for my $req (@{ $self->{running} }) {
    my $tok = $step_fn ? $step_fn->($req, $self->{block_tables}{ $req->{id} }) : 0;
    push @{ $req->{generated} }, $tok;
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

# --- PDL Logits Sampler (greedy, temperature, top-k, top-p, repetition penalty) ---
sub sample_logits {
  my ($class_or_self, $logits, %opts) = @_;
  my $temp = defined $opts{temperature} ? $opts{temperature} : 1.0;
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

  return $l->maximum_ind->sclr if $temp <= 0;

  $l /= $temp;
  my $shifted = $l - $l->max;
  my $probs   = exp($shifted);
  $probs     /= $probs->sum;

  my @idx = $probs->qsorti->list;
  @idx = reverse @idx; # descending probability
  @idx = @idx[ 0 .. ($top_k - 1) ] if $top_k > 0 && $top_k < @idx;

  my (@cand_ids, @cand_p);
  my $cum = 0.0;
  for my $i (@idx) {
    my $p = $probs->at($i);
    push @cand_ids, $i;
    push @cand_p, $p;
    $cum += $p;
    last if $cum >= $top_p;
  }

  my $r = rand($cum);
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

PDL::ML::Serve - OpenAI-compatible streaming LLM inference server and scheduler for PDL

=head1 SYNOPSIS

    use PDL;
    use PDL::ML::Serve;

    my $srv = PDL::ML::Serve->new(num_blocks => 64, block_size => 16, max_batch_size => 4);
    $srv->enqueue(id => 'req1', prompt_tokens => [1, 2, 3], max_new_tokens => 4);
    while ($srv->step(sub { my ($req, $blocks) = @_; return 42; })) {}

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC.
This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
