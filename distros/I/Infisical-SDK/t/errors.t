use strict;
use warnings;

use Test2::V0;

use Infisical::SDK::Error;

subtest 'base error' => sub {
    my $line = __LINE__ + 1;
    my $err  = dies { Infisical::SDK::Error->throw('boom') };
    isa_ok( $err, 'Infisical::SDK::Error' );
    is( $err->message, 'boom',                                   'message' );
    is( $err->line,    $line,                                    'line of the caller' );
    is( "$err",        'boom at ' . __FILE__ . " line $line.\n", 'stringifies like die' );
    ok( $err, 'always true, even with an empty message' );
};

subtest 'subclasses' => sub {
    for my $class (qw(Validation Network Request ApprovalRequired)) {
        ok( "Infisical::SDK::Error::$class"->isa('Infisical::SDK::Error'), "$class isa Infisical::SDK::Error" );
    }
};

subtest 'request error' => sub {
    my $err = dies {
        Infisical::SDK::Error::Request->throw(
            message     => 'Forbidden',
            method      => 'GET',
            url         => 'https://infisical.test/api/v4/secrets',
            status_code => 403,
        );
    };
    like(
        "$err",
        qr{^\[URL=https://infisical\.test/api/v4/secrets\] \[Method=GET\] \[StatusCode=403\] Forbidden at },
        'request context in the string'
    );
};

done_testing;
