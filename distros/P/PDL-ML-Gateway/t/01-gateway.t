use strict;
use warnings;
use Test::More;
use PDL::ML::Gateway;

my $gw = PDL::ML::Gateway->new;
$gw->add_node(name => 'thor',   url => 'http://thor:8000',   models => ['gemma-27b', 'gemma-9b'], dtypes => ['nvfp4', 'fp8'], priority => 1, free_vram_gb => 96);
$gw->add_node(name => 'orin-1', url => 'http://orin1:8000',  models => ['gemma-9b'],              dtypes => ['fp16', 'q4_0'], priority => 2, free_vram_gb => 32);
$gw->add_node(name => 'm4-1',   url => 'http://m4-1:8000',   models => ['gemma-9b'],              dtypes => ['q4_0'],         priority => 3, free_vram_gb => 12);
$gw->add_node(name => 'xavier', url => 'http://xavier:8000', models => ['bge-embed'],             dtypes => ['fp16'],         priority => 2, free_vram_gb => 8);

is $gw->select_node(model => 'gemma-27b')->{name}, 'thor', 'routes 27B model to Thor';
is $gw->select_node(model => 'gemma-9b', dtype => 'q4_0')->{name}, 'orin-1', 'routes q4_0 9B to higher-priority Orin over M4';
is $gw->select_node(model => 'bge-embed')->{name}, 'xavier', 'routes embeddings to Xavier';
is $gw->select_node(model => 'nonexistent'), undef, 'returns undef for unknown model';

my $models = $gw->list_models;
is $models->{object}, 'list', 'list_models returns OpenAI list envelope';
is scalar(@{ $models->{data} }), 3, 'deduplicates models across heterogeneous nodes';

done_testing;
