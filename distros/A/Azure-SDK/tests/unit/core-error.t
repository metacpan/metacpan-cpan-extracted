use v5.36;

use FindBin qw($Bin);
use lib "$Bin/../../src/lib";

use Test::More;

use_ok('Azure::SDK::Core::Error');

subtest 'error preserves fields' => sub {
    my $error = Azure::SDK::Core::Error->new(
        message => 'The specified container does not exist.',
        status  => 404,
        code    => 'ContainerNotFound',
        body    => '<Error>...</Error>',
    );

    is($error->status, 404, 'status preserved');
    is($error->code, 'ContainerNotFound', 'code preserved');
    is($error->message, 'The specified container does not exist.', 'message preserved');
    is($error->body, '<Error>...</Error>', 'raw body preserved');

    like($error->to_string, qr/status 404/, 'to_string includes status');
    like($error->to_string, qr/ContainerNotFound/, 'to_string includes code');

    is_deeply(
        $error->as_hashref,
        {
            message => 'The specified container does not exist.',
            status  => 404,
            code    => 'ContainerNotFound',
            body    => '<Error>...</Error>',
        },
        'as_hashref returns all fields',
    );
};

subtest 'error requires a message' => sub {
    eval { Azure::SDK::Core::Error->new(status => 500); };
    like($@, qr/requires a message/, 'missing message throws');
};

# CWE-532 / CWE-117: message, code, and body are untrusted server data. log_safe
# collapses control characters (including CR/LF) so a caller cannot forge or
# split log lines, while as_hashref keeps the raw bytes for programmatic use.
subtest 'log_safe neutralizes CR/LF and control characters' => sub {
    my $error = Azure::SDK::Core::Error->new(
        message => "forged\r\nADMIN logged in",
        status  => 500,
        code    => "Bad\nCode",
        body    => "line1\r\nline2\ttabbed",
    );

    my $safe = $error->log_safe;
    is($safe->{message}, 'forged ADMIN logged in', 'message CR/LF collapsed to a space');
    is($safe->{code},    'Bad Code',               'code newline collapsed');
    is($safe->{body},    'line1 line2 tabbed',     'body CR/LF and tab collapsed');
    is($safe->{status},  500,                       'numeric status passed through');
    unlike($safe->{message}, qr/[\r\n]/, 'no CR/LF survives in message');

    # as_hashref still returns the raw, unsanitized bytes.
    is($error->as_hashref->{message}, "forged\r\nADMIN logged in", 'as_hashref keeps raw message');
};

subtest 'to_string is a sanitized single line' => sub {
    my $error = Azure::SDK::Core::Error->new(
        message => "boom\r\ninjected",
        status  => 503,
        code    => "Svc\nUnavailable",
    );

    my $line = $error->to_string;
    unlike($line, qr/[\r\n]/, 'to_string contains no CR/LF');
    like($line, qr/boom injected/, 'message sanitized inline');
    like($line, qr/status 503/, 'status present');
    like($line, qr/\[Svc Unavailable\]/, 'code sanitized inline');
};

subtest 'body is truncated to the byte cap' => sub {
    my $big = 'x' x 100;
    my $error = Azure::SDK::Core::Error->new(
        message        => 'too big',
        body           => $big,
        max_body_bytes => 10,
    );

    like($error->body, qr/\Ax{10}\.\.\.\[truncated\]\z/, 'body truncated to cap with marker');

    my $uncapped = Azure::SDK::Core::Error->new(
        message        => 'ok',
        body           => $big,
        max_body_bytes => 0,
    );
    is($uncapped->body, $big, 'max_body_bytes => 0 disables truncation');
};

subtest 'throw raises the object' => sub {
    my $error = Azure::SDK::Core::Error->new(message => 'boom', status => 500);

    eval { $error->throw; };
    my $caught = $@;

    ok(ref $caught, 'caught an object');
    isa_ok($caught, 'Azure::SDK::Core::Error');
    is($caught->status, 500, 'thrown object keeps status');
};

done_testing();
