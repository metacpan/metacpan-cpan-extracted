use strict;
use warnings;
use Test::More;
use File::Temp ();
use EV;
use EV::Websockets;
delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)}; # ignore ambient proxy env (tests use localhost)

EV::Websockets::_set_debug(1) if $ENV{EV_WS_DEBUG};

# ssl_verify => undef must verify, like omitted: it used to coerce to false
# and silently connect to a self-signed server (MITM by missing config key).
my $openssl = `openssl version 2>&1`;
plan skip_all => 'openssl not available' unless $? == 0 && $openssl =~ /OpenSSL|LibreSSL/i;

my $cert_file = File::Temp->new(SUFFIX => '.pem', UNLINK => 1);
my $key_file  = File::Temp->new(SUFFIX => '.pem', UNLINK => 1);

system('openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes',
    '-keyout', $key_file->filename, '-out', $cert_file->filename,
    '-days', '1', '-subj', '/CN=localhost',
    '-batch', '-quiet') == 0
    or plan skip_all => 'failed to generate self-signed certificate';

my $ctx = EV::Websockets::Context->new();

my $port = $ctx->listen(
    port     => 0,
    ssl_cert => $cert_file->filename,
    ssl_key  => $key_file->filename,
    on_error => sub {},
);

my @results;
my %keep;
my @cases = (
    { name => 'omitted', opts => {} },
    { name => 'undef',   opts => { ssl_verify => undef } },
    { name => 'zero',    opts => { ssl_verify => 0 } },
);
my $next; $next = sub {
    return EV::break unless @cases;
    my $case = shift @cases;
    $keep{cli} = $ctx->connect(
        url => "wss://127.0.0.1:$port", %{$case->{opts}},
        on_connect => sub {
            push @results, [$case->{name}, 'connect'];
            $_[0]->close(1000);
        },
        on_close => sub { delete $keep{cli}; $next->(); },
        on_error => sub {
            push @results, [$case->{name}, 'error'];
            delete $keep{cli}; $next->();
        },
    );
};
my $start = EV::timer(0.1, 0, $next);
my $timeout = EV::timer(15, 0, sub { diag "Timeout"; EV::break });
EV::run;

is_deeply(\@results,
    [['omitted', 'error'], ['undef', 'error'], ['zero', 'connect']],
    'ssl_verify undef verifies like omitted; 0 disables');

done_testing;
