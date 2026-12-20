#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use PDL::ML::Transformers qw(apply_chat_template pipeline);
use PDL::ML::Transformers::AutoConfig;
use PDL::ML::Transformers::AutoTokenizer;
use PDL::ML::Transformers::AutoProcessor;

subtest 'AutoConfig from_pretrained and error paths' => sub {
    my $dir = tempdir(CLEANUP => 1);
    my $cfg_path = File::Spec->catfile($dir, 'config.json');
    open my $fh, '>:raw', $cfg_path or die $!;
    print {$fh} '{"model_type":"gemma4","hidden_size":2816,"num_hidden_layers":30,"vocab_size":262144}';
    close $fh;

    my $cfg = PDL::ML::Transformers::AutoConfig->from_pretrained($dir);
    is($cfg->model_type,        'gemma4', 'model_type from dir');
    is($cfg->hidden_size,       2816,     'hidden_size');
    is($cfg->num_hidden_layers, 30,       'num_hidden_layers');
    is($cfg->vocab_size,        262144,   'vocab_size');

    my $cfg2 = PDL::ML::Transformers::AutoConfig->from_pretrained($cfg_path);
    is($cfg2->model_type, 'gemma4', 'from_pretrained accepts direct config.json path');

    eval { PDL::ML::Transformers::AutoConfig->from_pretrained(File::Spec->catfile($dir, 'missing.json')) };
    like($@, qr/Cannot open/, 'missing config croaks');
};

subtest 'AutoTokenizer error paths and AutoProcessor' => sub {
    my $empty = tempdir(CLEANUP => 1);
    eval { PDL::ML::Transformers::AutoTokenizer->from_pretrained($empty) };
    like($@, qr/No tokenizer\.model or tokenizer\.json/, 'empty dir croaks');

    eval { PDL::ML::Transformers::AutoTokenizer->from_pretrained('/nonexistent/dir') };
    like($@, qr/model directory required/, 'missing dir croaks');

    my $mock_tok = bless {}, 'MockTok';
    {
        no strict 'refs';
        *{'MockTok::encode'} = sub { return [ 1, 2, 3 ] };
    }
    my $proc = PDL::ML::Transformers::AutoProcessor->new(
        tokenizer       => $mock_tok,
        image_transform => sub { return 'img:' . $_[0] },
    );
    my $out = $proc->process(text => 'hi', images => 'frame0');
    is_deeply($out->{input_ids},    [ 1, 2, 3 ],  'AutoProcessor encodes text');
    is($out->{pixel_values},        'img:frame0', 'AutoProcessor transforms images');
};

subtest 'apply_chat_template (chatml, gemma, system, text alias)' => sub {
    my $msgs = [
        { role => 'system',    text    => 'Be brief.' },
        { role => 'user',      content => 'Hi' },
        { role => 'assistant', content => 'Hello!' },
    ];
    my $chatml = apply_chat_template($msgs, style => 'chatml', add_generation_prompt => 1);
    like($chatml, qr/<\|im_start\|>system\nBe brief\.<\|im_end\|>/, 'text alias supported');
    like($chatml, qr/<\|im_start\|>user\nHi<\|im_end\|>/, 'chatml user turn');
    like($chatml, qr/<\|im_start\|>assistant\n$/, 'chatml generation prompt');

    my $gemma = apply_chat_template($msgs, style => 'gemma', add_generation_prompt => 0);
    like($gemma, qr/<start_of_turn>model\nHello!<end_of_turn>/, 'gemma assistant->model role mapping');
    unlike($gemma, qr/<start_of_turn>model\n$/, 'add_generation_prompt => 0 omits trailing prompt');
};

subtest 'pipeline with generate and predict engines' => sub {
    my $mock_gen = bless {}, 'MockGenEngine';
    my $mock_prd = bless {}, 'MockPredEngine';
    {
        no strict 'refs';
        *{'MockGenEngine::generate'} = sub { my ($self, $prompt) = @_; return 'echo:' . $prompt; };
        *{'MockPredEngine::predict'} = sub { my ($self, $x)      = @_; return 'pred:' . $x; };
    }
    is(pipeline('text-generation', model => $mock_gen)->('hello'), 'echo:hello', 'dispatches to generate');
    is(pipeline('classification',  model => $mock_prd)->('vec'),   'pred:vec',   'dispatches to predict');

    eval { pipeline('', model => $mock_gen) };
    like($@, qr/task is required/, 'empty task croaks');
    eval { pipeline('text-generation') };
    like($@, qr/model => .* required/, 'missing model croaks');
};

done_testing();
