use strict;
use warnings;

use lib 't/lib';

use IO::Compress::Gzip qw(gzip $GzipError);
use Mojo::JSON qw(encode_json);
use Mojo::UserAgent;
use Test::More;
use InternetData;
use InternetDataTest;
use InternetDataTest::Origin;

# A JSON answer is held to 16 MiB, counting its inflated bytes: a few KiB of gzip
# must not inflate into the process. Mojolicious counts the inflated bytes from
# 9.55, and Makefile.PL requires a later one.

my $MAX = 16 * 1024 * 1024;

# A valid lookup answer padded with whitespace to exactly $size bytes, which
# compresses about a thousand to one and costs nothing to decode.
sub padded {
    my ($size) = @_;
    my $json = encode_json(InternetDataTest::lookup());
    return $json . (' ' x ($size - length $json));
}

sub gzipped {
    my ($body) = @_;
    gzip(\$body => \my $zipped) or die $GzipError;
    return $zipped;
}

# Serves the same gzip body to every request, whatever its path.
sub origin_for {
    my ($size) = @_;
    my $zipped = gzipped(padded($size));
    return InternetDataTest::Origin->new(sub {
        my ($c) = @_;
        $c->res->headers->content_type('application/json');
        $c->res->headers->content_encoding('gzip');
        $c->render(data => $zipped);
    });
}

subtest 'a small body that inflates past the bound is refused' => sub {
    my $zipped = gzipped(padded($MAX + 1));
    cmp_ok(length $zipped, '<', 65_536, 'it travels as a few KiB');

    my $origin = origin_for($MAX + 1);
    my $client = InternetData->new(base_url => $origin->url, api_key => 'k', cache_size => 0);
    my $result = eval { $client->lookup('9.9.9.9') };
    my $error = $@;

    ok(!$result, 'no answer comes back');
    isa_ok($error, 'InternetData::Error');
    is($error && $error->kind, 'server_error', 'it is the error for an answer the client cannot read');
    is($error && $error->status, 200, 'with the status it came with');
    is($error && $error->message, "the API's answer is larger than $MAX bytes, counting its inflated size",
        'and a message that says why');
    is($origin->count, 3, 'and it is retried like any other unreadable answer');
};

subtest 'retries => 0 sends it once' => sub {
    my $origin = origin_for($MAX + 1);
    my $client = InternetData->new(base_url => $origin->url, api_key => 'k', cache_size => 0, retries => 0);
    eval { $client->lookup('9.9.9.9') };
    is(ref $@ && $@->kind, 'server_error', 'refused');
    is($origin->count, 1, 'once');
};

subtest 'a body of exactly the bound is read' => sub {
    my $origin = origin_for($MAX);
    my $client = InternetData->new(base_url => $origin->url, api_key => 'k', cache_size => 0, retries => 0);
    my $result = eval { $client->lookup('9.9.9.9') };
    is($@, '', 'no error') or diag("$@");
    isa_ok($result, 'InternetData::Result');
};

subtest 'every JSON call is bounded' => sub {
    my $origin = origin_for($MAX + 1);
    my $client = InternetData->new(base_url => $origin->url, api_key => 'k', cache_size => 0, retries => 0);
    my %calls = (
        lookup => sub { $client->lookup('9.9.9.9') },
        my_ip => sub { $client->my_ip },
        lookup_asn => sub { $client->lookup_asn(9009) },
        lookup_domain => sub { $client->lookup_domain('example.com') },
        my_entitlement => sub { $client->my_entitlement },
        'database->list' => sub { $client->database->list },
        'database->metadata' => sub { $client->database->metadata('bogon_ip_v1') },
        'database->checksums' => sub { $client->database->checksums('bogon_ip_v1', 'csvgz') },
        'database->downloads' => sub { $client->database->downloads },
        'oauth->metadata' => sub { $client->oauth->metadata },
    );
    for my $name (sort keys %calls) {
        eval { $calls{$name}->() };
        my $error = $@;
        is(ref $error && $error->kind, 'server_error', "$name: the client's own error");
        like(ref $error ? $error->message : "$error", qr/larger than \Q$MAX\E bytes/, "$name: and it says why");
    }

    my $entry = $client->lookup_batch(['9.9.9.9'])->{'9.9.9.9'};
    is(ref $entry && $entry->kind, 'server_error', 'lookup_batch: that address is the error');
    like(ref $entry ? $entry->message : "$entry", qr/larger than \Q$MAX\E bytes/, 'lookup_batch: and it says why');
};

subtest 'a lower limit from the environment or the agent stays' => sub {
    my $plain = InternetDataTest::Origin->new(sub {
        my ($c) = @_;
        $c->render(data => padded(8192), format => 'json');
    });

    {
        local $ENV{MOJO_MAX_MESSAGE_SIZE} = 4096;
        my $client = InternetData->new(base_url => $plain->url, api_key => 'k', cache_size => 0, retries => 0);
        eval { $client->lookup('9.9.9.9') };
        like(ref $@ ? $@->message : "$@", qr/larger than 4096 bytes/, 'MOJO_MAX_MESSAGE_SIZE');
    }

    my $ua = Mojo::UserAgent->new->max_response_size(2048);
    my $client = InternetData->new(base_url => $plain->url, api_key => 'k', cache_size => 0, retries => 0, ua => $ua);
    eval { $client->lookup('9.9.9.9') };
    like(ref $@ ? $@->message : "$@", qr/larger than 2048 bytes/, "the caller's max_response_size");
};

subtest 'a dataset past the bound still streams' => sub {
    my $size = $MAX + 4096;
    my $origin = InternetDataTest::Origin->new(sub {
        my ($c, $o) = @_;
        if ($c->req->url->path->to_string eq '/api/v2/database/download') {
            $c->res->headers->location($o->url . '/presigned');
            return $c->rendered(302);
        }
        $c->res->headers->content_type('application/octet-stream');
        $c->render(data => 'x' x $size);
    });
    my $client = InternetData->new(base_url => $origin->url, api_key => 'k');
    my $bytes = eval { $client->database->download_bytes('bogon_ip_v1', 'csvgz') };
    is($@, '', 'no error') or diag("$@");
    is(length($bytes // ''), $size, 'every byte arrives');
};

done_testing;
