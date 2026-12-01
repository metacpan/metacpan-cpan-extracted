use v5.36;
use feature 'class';
no warnings 'experimental::class';

use FindBin qw($Bin);
use lib "$Bin/../../src/lib";

use Test::More;
use MIME::Base64 qw(encode_base64);

use Azure::SDK::Core::Context;
use Azure::SDK::Core::Credential::SharedKey;
use Azure::SDK::Core::Pipeline;
use Azure::SDK::Core::Policy::Retry;
use Azure::SDK::Core::Request;
use Azure::SDK::Core::Response;
use Azure::SDK::Storage::Queues::SharedKey;
use Azure::SDK::Storage::Queues::Uri;

class QueueRetrySigningTransport {
    field $attempt = 0;
    field @seen;

    method send ($request) {
        push @seen, {
            authorization => $request->header('authorization'),
            date          => $request->header('x-ms-date'),
        };
        $attempt++;
        return Azure::SDK::Core::Response->new(status => $attempt == 1 ? 500 : 201);
    }

    method seen () { return [@seen]; }
}

my $credential = Azure::SDK::Core::Credential::SharedKey->new(
    account_name => 'devstoreaccount1',
    account_key  => encode_base64('queue-signing-key', ''),
);

subtest 'canonicalizes Queue body, metadata, endpoint path, and query' => sub {
    my $policy = Azure::SDK::Storage::Queues::SharedKey->new(
        credential => $credential,
    );
    my $body = '<QueueMessage><MessageText>alpha</MessageText></QueueMessage>';
    my $request = Azure::SDK::Core::Request->new(
        method => 'POST',
        url    => 'http://127.0.0.1:10001/devstoreaccount1/phase4-queue/messages'
            . '?visibilitytimeout=5&messagettl=-1',
        headers => {
            'Content-Type'      => 'application/xml; charset=utf-8',
            'x-ms-date'         => 'Thu, 01 Jan 1970 00:00:00 GMT',
            'x-ms-meta-purpose' => ' queue tests ',
            'x-ms-version'      => '2025-11-05',
        },
        body => $body,
    );
    my $expected = "POST\n\n\n" . length($body)
        . "\n\napplication/xml; charset=utf-8\n\n\n\n\n\n\n"
        . "x-ms-date:Thu, 01 Jan 1970 00:00:00 GMT\n"
        . "x-ms-meta-purpose:queue tests\n"
        . "x-ms-version:2025-11-05\n"
        . "/devstoreaccount1/devstoreaccount1/phase4-queue/messages\n"
        . "messagettl:-1\nvisibilitytimeout:5";

    is($policy->string_to_sign($request), $expected, 'canonical string is byte-exact');
};

subtest 'applies service headers and authorization before transport' => sub {
    my $policy = Azure::SDK::Storage::Queues::SharedKey->new(
        credential => $credential,
        clock      => sub { 0 },
    );
    my $request = Azure::SDK::Core::Request->new(
        method => 'PUT',
        url    => 'http://127.0.0.1:10001/devstoreaccount1/phase4-queue',
    );
    my $seen;

    my $response = $policy->send(
        Azure::SDK::Core::Context->new,
        $request,
        sub ($context, $signed) {
            $seen = $signed;
            return Azure::SDK::Core::Response->new(status => 201);
        },
    );

    is($response->status, 201, 'next response returned');
    is($seen->header('x-ms-date'), 'Thu, 01 Jan 1970 00:00:00 GMT', 'date applied');
    is($seen->header('x-ms-version'), '2025-11-05', 'version applied');
    is(
        $seen->header('authorization'),
        $credential->authorization_header($policy->string_to_sign($seen)),
        'authorization signs final headers',
    );
};

subtest 'signs the public service root as the HTTP slash path' => sub {
    my $policy = Azure::SDK::Storage::Queues::SharedKey->new(credential => $credential);
    my $target = Azure::SDK::Storage::Queues::Uri->new(
        endpoint => 'https://devstoreaccount1.queue.core.windows.net',
    )->for_service({
        comp => 'list', include => 'metadata', maxresults => 1, prefix => 'phase4-',
    });
    my $expected = 'GET' . ("\n" x 12)
        . "x-ms-date:Thu, 01 Jan 1970 00:00:00 GMT\n"
        . "x-ms-version:2025-11-05\n"
        . "/devstoreaccount1/\ncomp:list\ninclude:metadata\nmaxresults:1\nprefix:phase4-";

    my $explicit_root_url = $target->{url} =~ s{\?}{/?}r;
    for my $url ($target->{url}, $explicit_root_url) {
        my $request = Azure::SDK::Core::Request->new(
            method => 'GET',
            url => $url,
            headers => {
                'x-ms-date' => 'Thu, 01 Jan 1970 00:00:00 GMT',
                'x-ms-version' => '2025-11-05',
            },
        );
        is($policy->string_to_sign($request), $expected, 'root signature is byte-exact');
    }
};

subtest 're-signs each retry attempt' => sub {
    my @times = (0, 1);
    my $signer = Azure::SDK::Storage::Queues::SharedKey->new(
        credential => $credential,
        clock      => sub { shift @times },
    );
    my $transport = QueueRetrySigningTransport->new;
    my $pipeline = Azure::SDK::Core::Pipeline->new(
        policies => [
            Azure::SDK::Core::Policy::Retry->new(
                max_retries => 1,
                base_delay  => 0,
                sleeper     => sub ($seconds) { },
            ),
            $signer,
        ],
        transport => $transport,
    );

    my $response = $pipeline->send(
        Azure::SDK::Core::Context->new,
        Azure::SDK::Core::Request->new(
            method => 'POST',
            url    => 'http://127.0.0.1:10001/devstoreaccount1/phase4-queue/messages',
            body   => '<QueueMessage><MessageText>x</MessageText></QueueMessage>',
        ),
    );
    my $seen = $transport->seen;

    is($response->status, 201, 'retry returns success');
    is(scalar $seen->@*, 2, 'transport invoked twice');
    isnt($seen->[0]{date}, $seen->[1]{date}, 'date refreshed');
    isnt($seen->[0]{authorization}, $seen->[1]{authorization}, 'signature refreshed');
};

done_testing();