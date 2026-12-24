use strict;
use warnings;
use Test::More;
use Test::Alien;
use Alien::TensorRT::EdgeLLM;

alien_ok 'Alien::TensorRT::EdgeLLM';
my $inline = Alien::TensorRT::EdgeLLM->Inline('CPP');
is ref($inline), 'HASH', 'Inline returns hashref';
like $inline->{AUTO_INCLUDE}, qr{\Qruntime/llmInferenceRuntime.h\E}, 'Inline AUTO_INCLUDE includes header';
done_testing;
