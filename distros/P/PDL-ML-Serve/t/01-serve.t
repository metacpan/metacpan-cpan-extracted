use strict;
use warnings;
use Test::More;
use PDL::LiteF;
use PDL::ML::Serve;

subtest 'PagedAttention KV-cache block allocation and prefix sharing' => sub {
  my $srv = PDL::ML::Serve->new(num_blocks => 8, block_size => 4);
  is $srv->free_block_count, 8, 'starts with 8 free blocks';

  my $t1 = $srv->allocate_blocks('r1', 8, 'sys_prompt_v1');
  is scalar(@$t1), 2, 'r1 allocated 2 blocks for 8 tokens';
  is $srv->free_block_count, 6, '6 free blocks left';

  my $t2 = $srv->allocate_blocks('r2', 8, 'sys_prompt_v1');
  is $t2->[0], $t1->[0], 'r2 shares prefix-cached block 0 with r1';
  is $srv->free_block_count, 5, 'only 1 new block allocated for r2';

  $srv->free_request('r1');
  is $srv->free_block_count, 6, 'shared block 0 retained while r2 still references it';

  $srv->free_request('r2');
  is $srv->free_block_count, 8, 'all 8 blocks returned after both requests finish';
};

subtest 'Continuous batching scheduler' => sub {
  my $srv = PDL::ML::Serve->new(num_blocks => 16, block_size => 4, max_batch_size => 2);
  $srv->enqueue(id => 'a', prompt_tokens => [1, 2], max_new_tokens => 2);
  $srv->enqueue(id => 'b', prompt_tokens => [3, 4], max_new_tokens => 3);
  $srv->enqueue(id => 'c', prompt_tokens => [5, 6], max_new_tokens => 1);

  my $steps = 0;
  while ($steps < 10) {
    $steps++;
    my $active = $srv->step(sub { my ($req) = @_; return 10 + scalar(@{ $req->{generated} }); });
    last if $active == 0 && !@{ $srv->{waiting} };
  }
  is scalar(@{ $srv->{finished} }), 3, 'all 3 requests completed';
  is $srv->free_block_count, 16, 'all KV blocks freed after completion';
};

subtest 'PDL logits sampler' => sub {
  my $logits = float(-1.0, 0.5, 5.0, 0.2);
  is(PDL::ML::Serve->sample_logits($logits, temperature => 0), 2, 'greedy selects argmax token 2');

  my $penalized = PDL::ML::Serve->sample_logits($logits, temperature => 0, repetition_penalty => 100.0, seen_tokens => [2]);
  is $penalized, 1, 'repetition penalty demotes seen token 2 to token 1';

  my $tok = PDL::ML::Serve->sample_logits($logits, temperature => 0.8, top_k => 2, top_p => 0.95);
  ok($tok == 2 || $tok == 1, "top-k=2 sampled from top 2 tokens (got $tok)");
};

done_testing;
