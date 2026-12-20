#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;
use JSON::PP qw(encode_json decode_json);
use PDL::LiteF;

use_ok('PDL::ML::RAG::VectorStore');

subtest 'backend validation' => sub {
    eval { PDL::ML::RAG::VectorStore->new(backend => 'bogus') };
    like($@, qr/Unknown VectorStore backend/, 'unknown backend croaks in new()');
};

subtest 'in-memory PDL VectorStore' => sub {
    my $vs = PDL::ML::RAG::VectorStore->new(backend => 'memory', vector_size => 4);
    is_deeply($vs->search([1, 0, 0, 0]), [], 'empty store search returns empty arrayref');

    # Single-point arrayref upsert + multi-point PDL upsert
    ok($vs->upsert([ { id => 1, vector => [1, 0, 0, 0], payload => { text => 'alpha' } } ]), 'single-point arrayref upsert');
    ok($vs->upsert([ { id => 2, vector => float([0, 1, 0, 0]), payload => { text => 'beta' } } ]), 'second PDL upsert');

    my $hits = $vs->search(float([0, 3, 0, 0]), limit => 1);
    is(scalar(@$hits), 1, 'limit => 1 respected');
    is($hits->[0]{id}, 2, 'top hit is id 2');
    ok($hits->[0]{score} > 0.99, 'cosine score near 1.0');

    my $all = $vs->search([1, 0, 0, 0], limit => 10);
    is(scalar(@$all), 2, 'limit > count returns all docs');

    my $zero = $vs->search(zeroes(float, 4), limit => 1);
    is(scalar(@$zero), 1, 'zero-norm query does not NaN/crash');
};

subtest 'Qdrant backend with mock HTTP client' => sub {
    my @calls;
    my $mock_http = bless {}, 'MockQdrantHTTP';
    {
        no strict 'refs';
        *{'MockQdrantHTTP::put'} = sub {
            my ($self, $url, $opts) = @_;
            push @calls, [ 'PUT', $url, decode_json($opts->{content}) ];
            return { success => 1, status => 200, reason => 'OK', content => '{"status":"ok"}' };
        };
        *{'MockQdrantHTTP::post'} = sub {
            my ($self, $url, $opts) = @_;
            push @calls, [ 'POST', $url, decode_json($opts->{content}) ];
            return {
                success => 1, status => 200, reason => 'OK',
                content => encode_json({ result => [ { id => 7, score => 0.99, payload => { text => 'q' } } ] }),
            };
        };
    }

    my $vs = PDL::ML::RAG::VectorStore->new(
        backend => 'qdrant', vector_size => 2, collection_name => 'docs', http => $mock_http,
    );
    ok($vs->upsert([ { id => 7, vector => [3, 4], payload => { text => 'q' } } ]), 'qdrant upsert succeeded');
    is($calls[0][0], 'PUT', 'upsert uses PUT');
    ok(abs($calls[0][2]{points}[0]{vector}[0] - 0.6) < 1e-5, 'qdrant upsert normalizes vector');

    my $hits = $vs->search([3, 4], limit => 2);
    is($hits->[0]{id}, 7, 'qdrant search returns result');

    # HTTP failure path
    my $fail_http = bless {}, 'MockQdrantFail';
    {
        no strict 'refs';
        *{'MockQdrantFail::put'} = sub { return { success => 0, status => 500, reason => 'Server Error' }; };
    }
    my $vs_fail = PDL::ML::RAG::VectorStore->new(backend => 'qdrant', http => $fail_http);
    eval { $vs_fail->upsert([ { id => 1, vector => [1, 0] } ]) };
    like($@, qr/Qdrant upsert failed: 500/, 'qdrant HTTP error croaks');
};

subtest 'FAISS VectorStore (when PDL::ML::Vector::FAISS is installed)' => sub {
    eval { require PDL::ML::Vector::FAISS; 1 } or plan skip_all => 'PDL::ML::Vector::FAISS not installed';
    my $vs = PDL::ML::RAG::VectorStore->new(backend => 'faiss', vector_size => 4);
    is_deeply($vs->search([1, 0, 0, 0]), [], 'empty FAISS store returns []');
    # Single-point upsert exercises 1-D -> 2-D dummy(1,1) path
    ok($vs->upsert([ { id => 10, vector => float([1, 0, 0, 0]), payload => { text => 'x' } } ]), 'single-point FAISS upsert');
    ok($vs->upsert([ { id => 20, vector => float([0, 0, 1, 0]), payload => { text => 'z' } } ]), 'second single-point FAISS upsert');
    my $hits = $vs->search(float([0, 0, 5, 0]), limit => 1);
    is($hits->[0]{id}, 20, 'FAISS top hit is id 20');
};

done_testing();
