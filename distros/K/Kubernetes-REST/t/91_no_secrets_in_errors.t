#!/usr/bin/env perl
# Neither the bearer token nor the values of a Secret show up in an error or a
# warning.
use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Config;
use IO::Socket::INET;

use Kubernetes::REST;
use Kubernetes::REST::LWPIO;
use Kubernetes::REST::HTTPTinyIO;
use Kubernetes::REST::HTTPRequest;
use Kubernetes::REST::HTTPResponse;

my @backends = qw( Kubernetes::REST::LWPIO Kubernetes::REST::HTTPTinyIO );

sub api {
    my ($token, %args) = @_;
    return Kubernetes::REST->new(
        server      => { endpoint => 'http://127.0.0.1:1' },
        credentials => { token => $token },
        resource_map_from_cluster => 0,
        %args,
    );
}

sub authorization {
    my ($token) = @_;
    return api($token)->prepare_request('GET', '/api/v1/pods')->headers->{Authorization};
}

subtest 'whitespace around a token is not sent' => sub {
    is(authorization($_), 'Bearer tok.en-1', 'trimmed')
        for "tok.en-1\n", "  tok.en-1\r\n", "\ttok.en-1 ";
    is(authorization(" \n"), undef, 'a blank token sends no header');
};

for my $io_class (@backends) {
    subtest "$io_class: a token with a control character is not sent" => sub {
        for my $token ("sekrit\nX-Injected: 1", "sekrit\rmore", "sekrit\0more") {
            my $api = api($token, io => $io_class->new);
            my @warnings;
            local $SIG{__WARN__} = sub { push @warnings, @_ };
            for my $call (
                sub { $api->get('Pod', 'x', namespace => 'default') },
                sub { $api->watch('Pod', namespace => 'default', on_event => sub { }) },
            ) {
                ok(!eval { $call->(); 1 }, 'dies');
                like("$@", qr{control character}, 'says why');
                unlike("$@", qr{sekrit|more|Injected}, 'without the value');
            }
            unlike("@warnings", qr{sekrit}, 'no warning with it');
        }
    };
}

subtest 'an error body that echoes the Authorization header' => sub {
    plan skip_all => 'no fork' if $Config{d_pseudofork} || !$Config{d_fork};
    my $sock = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 20)
        or plan skip_all => 'cannot listen on 127.0.0.1';
    my $pid = fork() // die "fork: $!";
    unless ($pid) {
        while (my $client = $sock->accept) {
            my $head = '';
            while (my $line = <$client>) {
                $head .= $line;
                last if $line =~ /\A\r?\n\z/;
            }
            my ($value) = $head =~ /^Authorization:\s*([^\r\n]*)/mi;
            my ($bare) = ($value // '') =~ /\ABearer (.*)/;
            my $body = "you sent '" . ($value // '') . "', token " . ($bare // '');
            print {$client} "HTTP/1.1 400 X\r\nConnection: close\r\nContent-Length: "
                . length($body) . "\r\n\r\n" . $body;
            close $client;
        }
        require POSIX;
        POSIX::_exit(0);
    }
    my $endpoint = 'http://127.0.0.1:' . $sock->sockport;
    for my $io_class (@backends) {
        my $api = api('sekrit.token-value', io => $io_class->new,
            server => { endpoint => $endpoint });
        for my $call (
            sub { $api->get('Pod', 'x', namespace => 'default') },
            sub { $api->log('Pod', 'x', namespace => 'default', on_line => sub { }) },
        ) {
            ok(!eval { $call->(); 1 }, "$io_class: dies");
            like("$@", qr{you sent '\[redacted\]', token \[redacted\]}, 'redacted');
            unlike("$@ " . $@->body . $@->response->content, qr{sekrit}, 'no token');
        }
    }
    kill 'KILL', $pid;
    local $?;
    waitpid $pid, 0;
};

# What the object model rejects, in an answer that carries a Secret.
my $value = 'aHVudGVyMg-SEKRIT';
my %broken = (
    data      => qq("data":"$value"),
    stringData => qq("stringData":["$value"]),
    type      => qq("type":{"x":"$value"}),
    immutable => qq("immutable":"$value"),
    metadata  => qq("metadata":"$value"),
    # kubectl keeps the whole applied Secret in an annotation.
    annotations => qq("data":{}),
);

sub secret_json {
    my ($field) = @_;
    my $meta = $field eq 'metadata' ? ''
        : $field eq 'annotations'
        ? qq("metadata":{"name":"db","namespace":"default","annotations":"$value"},)
        : '"metadata":{"name":"db","namespace":"default"},';
    return qq({"apiVersion":"v1","kind":"Secret",$meta$broken{$field}});
}

sub response { Kubernetes::REST::HTTPResponse->new(status => 200, content => $_[0]) }

for my $field (sort keys %broken) {
    subtest "a Secret whose $field is broken" => sub {
        my $api = api('t');
        my @warnings;
        local $SIG{__WARN__} = sub { push @warnings, @_ };

        my $ok = eval { $api->inflate_object('Secret', response(secret_json($field))); 1 };
        SKIP: {
            skip 'the object model takes it', 2 if $ok;
            like("$@", qr{Secret.*\b$field\b}, 'names kind and field');
            unlike("$@", qr{SEKRIT}, 'no value');
        }

        my $list = $api->inflate_list('Secret', response(
            '{"apiVersion":"v1","kind":"SecretList","items":[' . secret_json($field) . ']}'));
        if (@warnings) {
            like("@warnings", qr{dropped 1 of 1.*Secret.*\b$field\b}s, 'warning names kind and field');
            like("@warnings", qr{name 'db'}, 'and the name') unless $field eq 'metadata';
        }
        unlike("@warnings", qr{SEKRIT}, 'no value in the warning');
    };
}

subtest 'an answer about a Secret that is no JSON, or no list' => sub {
    my $api = api('t');
    for my $body (qq({"kind":"Secret","data":{"a":"SEKRIT), qq(SEKRIT)) {
        for my $method (qw( inflate_object inflate_list )) {
            ok(!eval { $api->$method('Secret', response($body)); 1 }, "$method dies");
            unlike("$@", qr{SEKRIT}, "$method: no value");
        }
    }
    ok(!eval { $api->inflate_list('Secret',
        response('{"kind":"SecretList","items":"SEKRIT"}')); 1 }, 'items no array');
    unlike("$@", qr{SEKRIT}, 'no value');
};

done_testing;
