#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;
use File::Temp qw(tempfile);
use JSON::PP qw(encode_json);
use PDL::LiteF;
use PDL::ML::Dataset;
use PDL::ML::DataLoader;

subtest 'Multi-shard JSONL streaming, filter, map, skip, take, shuffle' => sub {
    my ($fh1, $p1) = tempfile(SUFFIX => '.jsonl', UNLINK => 1);
    my ($fh2, $p2) = tempfile(SUFFIX => '.jsonl', UNLINK => 1);
    for my $i (0 .. 4) { print {$fh1} encode_json({ id => $i, text => "row-$i" }) . "\n"; }
    for my $i (5 .. 9) { print {$fh2} encode_json({ id => $i, text => "row-$i" }) . "\n"; }
    close $fh1;
    close $fh2;

    my $ds = PDL::ML::Dataset->from_jsonl([ $p1, $p2 ])
        ->filter(sub { $_[0]->{id} % 2 == 0 })
        ->map(sub { { id => $_[0]->{id} * 10, text => $_[0]->{text} } })
        ->skip(1)
        ->take(3);

    my $arr = $ds->to_array;
    is_deeply([ map { $_->{id} } @$arr ], [ 20, 40, 60 ], 'multi-shard filter->map->skip->take');

    # Deterministic reservoir shuffle
    my $shuf1 = PDL::ML::Dataset->from_rows([ map { { id => $_ } } (0 .. 19) ])->shuffle(buffer_size => 8, seed => 123);
    my $shuf2 = PDL::ML::Dataset->from_rows([ map { { id => $_ } } (0 .. 19) ])->shuffle(buffer_size => 8, seed => 123);
    my @ids1  = map { $_->{id} } @{ $shuf1->to_array };
    my @ids2  = map { $_->{id} } @{ $shuf2->to_array };
    is_deeply(\@ids1, \@ids2, 'seeded reservoir shuffle is deterministic');
    is_deeply([ sort { $a <=> $b } @ids1 ], [ 0 .. 19 ], 'reservoir shuffle preserves all 20 items');
    isnt(join(',', @ids1), join(',', 0 .. 19), 'reservoir shuffle permutes order');

    eval { PDL::ML::Dataset->from_jsonl('/nonexistent.jsonl') };
    like($@, qr/JSONL file not found/, 'missing JSONL shard croaks');
};

subtest 'DataLoader fixed-shape PDL stacking, drop_last, and reset' => sub {
    my $ds = PDL::ML::Dataset->from_rows([
        map { { x => ones(float, 3, 2) * $_, label => $_ } } (1 .. 5)
    ]);
    my $loader = PDL::ML::DataLoader->new(dataset => $ds, batch_size => 2);
    my @batches;
    while (my $b = $loader->next_batch) { push @batches, $b; }
    is(scalar(@batches), 3, '5 items with batch_size=2 yields 3 batches');
    is_deeply([ $batches[0]{x}->dims ], [ 3, 2, 2 ], 'full batch stacks along batch dim');
    is_deeply([ $batches[2]{x}->dims ], [ 3, 2, 1 ], 'single-item tail batch has trailing batch dim 1');

    $loader->reset;
    ok(defined $loader->next_batch, 'reset rewinds iterator');

    my $drop = PDL::ML::DataLoader->new(dataset => $ds, batch_size => 2, drop_last => 1);
    my $cnt  = 0;
    $cnt++ while $drop->next_batch;
    is($cnt, 2, 'drop_last => 1 drops trailing partial batch');
};

subtest 'DataLoader variable-length token padding and attention_mask' => sub {
    my $ds = PDL::ML::Dataset->from_rows([
        { input_ids => long([ 10, 20 ]),         tag => 'a' },
        { input_ids => long([ 30, 40, 50, 60 ]), tag => 'b' },
        { input_ids => long([ 70 ]),             tag => 'c' },
    ]);
    my $loader = PDL::ML::DataLoader->new(dataset => $ds, batch_size => 3, pad_id => 0);
    my $b = $loader->next_batch;
    is_deeply([ $b->{input_ids}->dims ],      [ 4, 3 ], 'padded input_ids shape (max_len=4, batch=3)');
    is_deeply([ $b->{attention_mask}->dims ], [ 4, 3 ], 'attention_mask shape (max_len=4, batch=3)');
    is_deeply([ $b->{input_ids}->slice(':,0')->list ],      [ 10, 20, 0, 0 ], 'sample 0 right-padded');
    is_deeply([ $b->{attention_mask}->slice(':,0')->list ], [ 1, 1, 0, 0 ],   'sample 0 attention_mask');
    is_deeply([ $b->{attention_mask}->slice(':,1')->list ], [ 1, 1, 1, 1 ],   'sample 1 attention_mask');
    is_deeply([ $b->{attention_mask}->slice(':,2')->list ], [ 1, 0, 0, 0 ],   'sample 2 attention_mask');
    is_deeply($b->{tag}, [ 'a', 'b', 'c' ], 'string field collected into arrayref');
};

done_testing();
