#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;
use PDL::LiteF;

use_ok('PDL::ML::Engine::TensorRT::EdgeLLM');

subtest 'API surface and version' => sub {
    is(PDL::ML::Engine::TensorRT::EdgeLLM->engine_name, 'tensorrt_edgellm', 'engine_name');
    is(PDL::ML::Engine::TensorRT::EdgeLLM->backend_version, $PDL::ML::Engine::TensorRT::EdgeLLM::VERSION, 'backend_version matches $VERSION');

    for my $method (qw(
        load new generate tokenize decode get_embedding
        get_notify_fd generate_async is_job_done poll_tokens collect_job
        create_session destroy_session session_push_content session_poll_tokens session_is_done
        release_spare_memory export_onnx build_engine
    )) {
        can_ok('PDL::ML::Engine::TensorRT::EdgeLLM', $method);
    }
};

subtest 'Message normalization helper' => sub {
    my $msgs = PDL::ML::Engine::TensorRT::EdgeLLM::_normalize_messages(
        [
            { role => 'user', parts => [ { text => 'Hello ' }, { text => 'world', image_path => '/tmp/a.jpg' } ] },
        ],
        'Be concise.'
    );
    is(scalar(@$msgs), 2, 'prepended system prompt');
    is($msgs->[0]{role}, 'system', 'first message is system');
    is($msgs->[1]{text}, 'Hello world', 'concatenated parts text');
    is($msgs->[1]{image_path}, '/tmp/a.jpg', 'extracted image_path');
};

subtest 'Proactive memory reclamation' => sub {
    ok(PDL::ML::Engine::TensorRT::EdgeLLM->release_spare_memory, 'release_spare_memory succeeds without active context');
};

done_testing();
