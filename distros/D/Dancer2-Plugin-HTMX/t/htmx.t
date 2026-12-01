use strict;
use warnings;

use FindBin;
use HTTP::Request::Common qw(GET);
use JSON::MaybeXS qw(decode_json);
use Plack::Builder;
use Plack::Test;
use Test::More;

{
    package TestHTMXApp;
    use Dancer2;
    use Dancer2::Plugin::HTMX;
    use Dancer2::Template::Simple ();

    set views    => "$FindBin::Bin/views";
    set template => 'simple';
    set layout   => 'main';
    set logger   => 'null';

    get '/classify' => sub {
        my $existing = request->header('X-Test-Vary');
        response_header Vary => $existing if defined $existing;
        my $info = htmx_request;
        $info->{keyword} = is_htmx();
        return JSON::MaybeXS::encode_json($info);
    };

    get '/view' => sub {
        my $existing = request->header('X-Test-Vary');
        response_header Vary => $existing if defined $existing;
        status 422;
        return hx_template 'page', { name => 'Ada' }, { fragment => 'fragment' };
    };

    get '/same-view' => sub {
        return hx_template 'page', { name => 'Ada' };
    };

    get '/redirect' => sub {
        status 201;
        hx_redirect '/destination?x=y', 303;
        die 'route continued after hx_redirect';
    };

    get '/location' => sub {
        hx_location '/destination';
        die 'route continued after hx_location';
    };

    get '/location-spec' => sub {
        hx_location {
            path    => '/destination',
            headers => { 'X-View' => 'summary' },
            select  => '#summary',
            source  => '#open-summary',
            swap    => 'outerHTML',
            target  => '#result',
            values  => { id => 7 },
        }, 307;
        die 'route continued after hx_location';
    };

    get '/location-history/:mode' => sub {
        my %history = (
            push    => { push => '/history/pushed' },
            replace => { replace => '/history/replaced' },
            skip    => { push => 'false' },
        );
        hx_location { path => '/destination', %{ $history{ route_parameters->get('mode') } } };
    };

    get '/refresh' => sub {
        hx_refresh();
        die 'route continued after hx_refresh';
    };

    get '/headers' => sub {
        hx_push_url '/list?page=2';
        hx_replace_url 'https://example.test/list';
        hx_retarget '#result';
        hx_reselect '.row';
        hx_reswap 'outerHTML show:top';
        return 'updated';
    };

    get '/suppress-history' => sub {
        hx_push_url 0;
        hx_replace_url 'false';
        return 'updated';
    };

    get '/swap' => sub {
        hx_reswap request->header('X-Test-Swap');
        return 'updated';
    };

    get '/triggers' => sub {
        response_header 'HX-Trigger' => ' initial, , ready ';
        hx_trigger 'opened';
        hx_trigger { ready => { label => "caf\x{e9}\n" } };
        hx_trigger 'swapped', after => 'swap';
        hx_trigger { settled => { id => 7 } }, after => 'settle';
        return 'updated';
    };

    my %invalid = (
        'missing-url'       => sub { hx_redirect undef },
        'non-ascii-url'     => sub { hx_push_url "/caf\x{e9}" },
        'control-character' => sub { hx_retarget "#result\r\nbroken" },
        'unknown-swap'      => sub { hx_reswap 'unknown' },
        'location-key'      => sub { hx_location { path => '/', typo => 1 } },
        'location-path'     => sub { hx_location { target => '#result' } },
        'empty-events'      => sub { hx_trigger {} },
        'invalid-event'     => sub { hx_trigger 'bad event' },
        'invalid-timing'    => sub { hx_trigger 'ready', after => 'later' },
        'malformed-trigger' => sub {
            response_header 'HX-Trigger' => '{broken';
            hx_trigger 'ready';
        },
    );

    get '/invalid/:case' => sub {
        my $action = $invalid{ route_parameters->get('case') };
        my $succeeded = eval { $action->(); 1 };
        return $succeeded ? 'accepted' : "$@";
    };
}

my $app = TestHTMXApp->to_app;
my $client = Plack::Test->create(builder {
    mount '/mounted' => $app;
    mount '/'        => $app;
});
my @htmx = ('HX-Request' => 'true');
my $vary = 'HX-Request, HX-History-Restore-Request';

subtest 'request classification and Vary' => sub {
    my $response = $client->request(GET '/classify');
    is $response->code, 200, 'normal request succeeds';
    is $response->header('Vary'), $vary, 'classification helpers add Vary once';
    my $info = decode_json($response->content);
    ok exists $info->{$_} && !$info->{$_}, "missing $_ is false"
        for qw(is_htmx keyword boosted history_restore);
    ok exists $info->{$_} && !defined $info->{$_}, "missing $_ is undef"
        for qw(current_url prompt target trigger trigger_name);

    $response = $client->request(GET '/classify', @htmx,
        'HX-Boosted'                 => 'true',
        'HX-History-Restore-Request' => 'true',
        'HX-Current-URL'             => 'https://example.test/list',
        'HX-Prompt'                  => '0',
        'HX-Target'                  => 'result',
        'HX-Trigger'                 => 'submit-button',
        'HX-Trigger-Name'            => 'submit',
        'X-Test-Vary'                => 'Accept-Encoding, hx-request',
    );
    is $response->header('Vary'), 'Accept-Encoding, hx-request, HX-History-Restore-Request',
        'Vary merges existing fields case-insensitively';
    $info = decode_json($response->content);
    ok $info->{$_}, "$_ is true" for qw(is_htmx keyword boosted history_restore);
    my %expected = (
        current_url  => 'https://example.test/list',
        prompt       => '0',
        target       => 'result',
        trigger      => 'submit-button',
        trigger_name => 'submit',
    );
    is $info->{$_}, $expected{$_}, "$_ is passed through" for sort keys %expected;

    $response = $client->request(GET '/classify', 'HX-Request' => 'TRUE', 'X-Test-Vary' => '*');
    is $response->header('Vary'), '*', 'wildcard Vary is preserved';
    $info = decode_json($response->content);
    ok !$info->{is_htmx} && !$info->{keyword}, 'only literal true enables HTMX';
};

subtest 'template selection' => sub {
    my $template_vary = "$vary, HX-Boosted";
    for my $case (
        ['ordinary', []],
        ['boosted', [@htmx, 'HX-Boosted' => 'true']],
        ['history restore', [@htmx, 'HX-History-Restore-Request' => 'true']],
        ['history restore without HX-Request', ['HX-History-Restore-Request' => 'true']],
    ) {
        my ($name, $headers) = @$case;
        my $response = $client->request(GET '/view', @$headers);
        is $response->code, 422, "$name keeps the route status";
        is $response->content, "<main><p>Page for Ada</p>\n</main>\n", "$name uses the full layout";
        is $response->header('Vary'), $template_vary, "$name varies on all template request headers";
    }

    my $response = $client->request(GET '/view', @htmx);
    is $response->code, 422, 'fragment keeps the route status';
    is $response->content, "<p>Fragment for Ada</p>\n", 'partial request uses the fragment without a layout';
    is $response->header('Vary'), $template_vary, 'fragment varies on the same headers as the full page';

    $response = $client->request(GET '/view', @htmx, 'X-Test-Vary' => 'Accept-Language, hx-boosted');
    is $response->header('Vary'), "Accept-Language, hx-boosted, $vary",
        'template merges an existing case-insensitive HX-Boosted field without duplicating it';
    $response = $client->request(GET '/view', @htmx, 'X-Test-Vary' => '*');
    is $response->header('Vary'), '*', 'template preserves wildcard Vary';

    $response = $client->request(GET '/same-view', @htmx);
    is $response->content, "<p>Page for Ada</p>\n", 'partial request can reuse the full view without its layout';
};

subtest 'navigation and mounted paths' => sub {
    for my $case (
        ['/redirect', 'HX-Redirect', '/mounted/destination?x=y', 303, '/mounted/destination?x=y'],
        ['/location', 'HX-Location', '/mounted/destination', 302, '/mounted/destination'],
        ['/location-spec', 'HX-Location', undef, 307, '/mounted/destination'],
        ['/refresh?filter=a%20b&sort=id', 'HX-Refresh', 'true', 303, '/mounted/refresh?filter=a%20b&sort=id'],
    ) {
        my ($path, $header, $value, $status, $destination) = @$case;
        my $url = "/mounted$path";
        my $response = $client->request(GET $url, @htmx);
        is $response->code, 200, "$path uses HTTP 200 for HTMX";
        is $response->content, '', "$path ends the HTMX route with an empty body";
        is $response->header('Location'), undef, "$path omits Location for HTMX";
        is $response->header('Vary'), $vary, "$path varies by request type";
        if (defined $value) {
            is $response->header($header), $value, "$path sets $header";
        }
        else {
            is_deeply decode_json($response->header($header)),
                {
                    path    => $destination,
                    headers => { 'X-View' => 'summary' },
                    select  => '#summary',
                    source  => '#open-summary',
                    swap    => 'outerHTML',
                    target  => '#result',
                    values  => { id => 7 },
                },
                'location JSON preserves options and includes the mount point';
        }

        $response = $client->request(GET $url);
        is $response->code, $status, "$path redirects ordinary requests";
        is $response->header('Location'), $destination, "$path preserves the redirect destination";
        is $response->header($header), undef, "$path omits $header for ordinary requests";
    }

    my $response = $client->request(GET '/redirect', @htmx);
    is $response->header('HX-Redirect'), '/destination?x=y', 'root mount does not add a slash';
};

subtest 'location history options' => sub {
    for my $case (
        ['push',    { push => '/history/pushed' }],
        ['replace', { replace => '/history/replaced' }],
        ['skip',    { push => 'false' }],
    ) {
        my ($mode, $options) = @$case;
        my $response = $client->request(GET "/mounted/location-history/$mode", @htmx);
        is $response->code, 200, "location with $mode returns HTTP 200";
        is_deeply decode_json($response->header('HX-Location')),
            { path => '/mounted/destination', %$options },
            "location preserves the $mode history option";
    }
};

subtest 'history and swap headers' => sub {
    my $response = $client->request(GET '/mounted/headers', @htmx);
    is $response->code, 200, 'header setters let the route finish';
    is $response->content, 'updated', 'header setters preserve the body';
    is $response->header('HX-Push-Url'), '/mounted/list?page=2', 'push URL includes the mount point';
    is $response->header('HX-Replace-Url'), 'https://example.test/list', 'absolute replace URL is unchanged';
    is $response->header('HX-Retarget'), '#result', 'retarget sets a CSS selector';
    is $response->header('HX-Reselect'), '.row', 'reselect sets a CSS selector';
    is $response->header('HX-Reswap'), 'outerHTML show:top', 'reswap keeps modifiers';

    $response = $client->request(GET '/mounted/suppress-history', @htmx);
    is $response->header('HX-Push-Url'), 'false', 'numeric false suppresses push';
    is $response->header('HX-Replace-Url'), 'false', 'literal false suppresses replace';

    my @swap_specs = (
        qw(innerHTML outerHTML textContent beforebegin afterbegin beforeend afterend delete none),
        'innerHTML swap:200ms settle:100ms show:top',
    );
    for my $swap (@swap_specs) {
        $response = $client->request(GET '/swap', @htmx, 'X-Test-Swap' => $swap);
        is $response->code, 200, "accepts swap specification $swap";
        is $response->header('HX-Reswap'), $swap, 'reswap preserves the full specification';
    }
};

subtest 'trigger merging and timing' => sub {
    my $response = $client->request(GET '/triggers', @htmx);
    is $response->code, 200, 'trigger setters let the route finish';
    my $header = $response->header('HX-Trigger');
    like $header, qr/\A[\x20-\x7e]+\z/, 'non-ASCII and control characters are escaped in JSON';
    is_deeply decode_json($header),
        { initial => undef, opened => undef, ready => { label => "caf\x{e9}\n" } },
        'receive timing merges comma lists and JSON and replaces earlier details';
    is_deeply decode_json($response->header('HX-Trigger-After-Swap')), { swapped => undef },
        'swap timing has its own header';
    is_deeply decode_json($response->header('HX-Trigger-After-Settle')), { settled => { id => 7 } },
        'settle timing has its own header';

    $response = $client->request(GET '/headers', @htmx);
    is $response->header('HX-Trigger'), undef, 'triggers do not carry over to the next request';
};

subtest 'invalid keyword arguments' => sub {
    my %errors = (
        'missing-url'       => qr/hx_redirect URL is required/,
        'non-ascii-url'     => qr/printable ASCII/,
        'control-character' => qr/printable ASCII/,
        'unknown-swap'      => qr/unknown swap style 'unknown'/,
        'location-key'      => qr/unknown keys: typo/,
        'location-path'     => qr/hx_location path is required/,
        'empty-events'      => qr/non-empty hashref/,
        'invalid-event'     => qr/invalid event name 'bad event'/,
        'invalid-timing'    => qr/after must be one of receive, settle, swap/,
        'malformed-trigger' => qr/existing trigger header is not a JSON object/,
    );
    for my $case (sort keys %errors) {
        my $response = $client->request(GET "/invalid/$case", @htmx);
        is $response->code, 200, "test route catches the error for $case";
        like $response->content, $errors{$case}, "$case raises a descriptive error";
    }
};

done_testing;
