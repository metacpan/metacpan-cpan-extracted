use strict;
use warnings;
use Test::More;
use HTTP::API::Core::Error;
use HTTP::API::Core::Response;

{
    package Local::DiagnosticProbe;
    our @ISA = ('HTTP::API::Core::Error');
    our $details_read = 0;
    sub url        { ++$details_read; return 'private-url' }
    sub body       { ++$details_read; return 'private-body' }
    sub request_id { ++$details_read; return 'private-id' }

    package Local::DiagnosticNumber;
    use overload '""' => sub { '6' }, fallback => 1;
}

# A reference can have both a false-valued class name and numeric overload.
{
    no strict 'refs';
    @{'0::ISA'} = ('Local::DiagnosticNumber');
}
my $number = bless {}, '0';
my $probe = Local::DiagnosticProbe->new(category => 'http', status => 500);

my @invalid = (
    ['odd options', [include_body => 1, 'dangling'], qr/diagnostic options must be key\/value pairs/],
    ['reference name', [[] => 1], qr/diagnostic option names must be scalars/],
    ['undefined name', [undef, 1], qr/diagnostic option names must be scalars/],
    ['unknown option', [include_bodi => 1], qr/unknown diagnostic option: include_bodi/],
    ['reference body limit', [max_body => $number], qr/max_body must be an integer/],
    ['undefined body limit', [max_body => undef], qr/max_body must be an integer/],
    ['negative body limit', [max_body => -1], qr/max_body must be an integer/],
    ['fractional body limit', [max_body => 1.5], qr/max_body must be an integer/],
    ['excessive body limit', [max_body => 65537], qr/max_body must be an integer/],
    ['non-ASCII body limit', [max_body => chr(0x0661)], qr/max_body must be an integer/],
);
for my $flag (qw(include_url include_body include_request_id)) {
    push @invalid,
        ["$flag reference", [$flag => []], qr/\Q$flag\E must be a scalar/],
        ["$flag false-valued class", [$flag => $number], qr/\Q$flag\E must be a scalar/];
}

for my $case (@invalid) {
    my ($name, $args, $pattern) = @$case;
    my (@warnings, $caught);
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    $Local::DiagnosticProbe::details_read = 0;
    eval {
        $probe->diagnostic(include_url => 1, include_body => 1,
            include_request_id => 1, @$args);
        1;
    } or $caught = $@;
    like($caught, $pattern, "$name rejected");
    is_deeply(\@warnings, [], "$name fails without Perl warnings");
    is($Local::DiagnosticProbe::details_read, 0, "$name rejected before reading details");
}

my $error = HTTP::API::Core::Error->new(
    category => 'http', method => 'GET', status => 500, elapsed => 0.5,
    message => 'private-message', url => "private-url\n", request_id => "private-id\t",
    response => HTTP::API::Core::Response->new(status => 500, content => "\nA"),
);
is($error->diagnostic,
    "HTTP API error category=http method=GET status=500 retryable=0\nelapsed=0.5",
    'default output contains only safe metadata');
for my $false (undef, '', '0', 0) {
    is($error->diagnostic(include_url => $false, include_body => $false,
            include_request_id => $false), $error->diagnostic,
        'false scalar flags leave details disabled');
}
like($error->diagnostic(include_body => 1, max_body => 0),
    qr/\nbody= \[truncated\]\z/, 'zero body limit returns no body characters');
like($error->diagnostic(include_body => 1, max_body => 1),
    qr/\nbody=\\x0A \[truncated\]\z/, 'body limit applies before control-character escaping');
like($error->diagnostic(include_body => 1, max_body => 2),
    qr/\nbody=\\x0AA\z/, 'exact body limit does not report truncation');
like($error->diagnostic(include_body => 1, max_body => 65536),
    qr/\nbody=\\x0AA\z/, 'maximum body limit remains accepted');
like($error->diagnostic(include_url => 1, include_request_id => 1),
    qr/\nurl=private-url\\x0A\nrequest_id=private-id\\x09\z/,
    'explicit URL and request ID remain escaped');

done_testing;
