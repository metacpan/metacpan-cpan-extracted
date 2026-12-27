package InternetDataTest::Origin;

use strict;
use warnings;

use Mojo::IOLoop;
use Mojo::Message::Request;
use Mojo::Server::Daemon;
use Mojolicious;

use InternetDataTest;

# The path as it arrived, kept beside the parsed one: a server's Mojolicious reads a
# received `%2F` as a `/` from 9.56, so `url->path` no longer says what was sent.
{
    my $extract = Mojo::Message::Request->can('extract_start_line');
    no warnings 'redefine';
    *Mojo::Message::Request::extract_start_line = sub {
        my ($request, $buffer) = @_;
        $request->{sent_path} = $1 if $$buffer =~ m{\A\S+ +([^\s?#]*)\S* +HTTP/};
        return $extract->(@_);
    };
}

# A real HTTP origin on an ephemeral port, sharing the singleton event loop with
# the client under test.
#
# A stub user agent would be cheaper and would prove less: it cannot show that a
# redirect was NOT followed, that a refusal was asked for exactly once, that the
# request reaching object storage carried no credential, or how many requests
# were genuinely in flight at once.
sub new {
    my ($class, $handler) = @_;

    my $self = bless {
        handler => $handler,
        requests => [],
        in_flight => 0,
        peak_in_flight => 0,
    }, $class;

    my $app = Mojolicious->new;
    $app->log->level('fatal');
    # NOT `/*path`: a route placeholder named `path` collides with a reserved
    # stash value and the application dies at startup.
    $app->routes->any('/*rest' => sub {
        my $c = shift;
        push @{ $self->{requests} }, {
            path => $c->req->{sent_path},
            # The query as it arrived, read before anything parses it.
            raw_query => $c->req->url->query->to_string,
            query => $c->req->url->query->to_hash,
            headers => $c->req->headers->to_hash,
        };
        $self->{in_flight}++;
        $self->{peak_in_flight} = $self->{in_flight} if $self->{in_flight} > $self->{peak_in_flight};
        $c->on(finish => sub { $self->{in_flight}-- });
        $self->{handler}->($c, $self);
    });

    $self->{daemon} = Mojo::Server::Daemon->new(
        app => $app, listen => ['http://127.0.0.1'], silent => 1,
    )->start;
    $self->{port} = $self->{daemon}->ports->[0];
    return $self;
}

sub url {
    return "http://127.0.0.1:$_[0]{port}";
}

sub requests {
    return @{ $_[0]{requests} };
}

sub count {
    return scalar @{ $_[0]{requests} };
}

sub paths {
    return map { $_->{path} } @{ $_[0]{requests} };
}

sub peak_in_flight {
    return $_[0]{peak_in_flight};
}

sub reset {
    my ($self) = @_;
    @{ $self->{requests} } = ();
    $self->{peak_in_flight} = 0;
    return $self;
}

# Renders after a delay, so requests genuinely overlap and the peak in flight
# measures something. An immediate render would let a serial client look
# concurrent.
sub slow_json {
    my ($c, $body, $delay) = @_;
    $c->render_later;
    Mojo::IOLoop->timer($delay || 0.05 => sub { $c->render(json => $body) });
}

# The answer a batch gets from an origin that has nothing to say about any
# address: every address in the body, answered with the basics, with
# `is_anycast` as given. A POST /batch carries its addresses in the body rather
# than the path, so this is where they are read.
sub batch_body {
    my ($c, $is_anycast) = @_;
    my $json = $c->req->json;
    my $ips = ref $json eq 'HASH' && ref $json->{ips} eq 'ARRAY' ? $json->{ips} : [];
    return {
        results => { map { $_ => InternetDataTest::lookup(ip => $_, is_anycast => $is_anycast ? \1 : \0) } @$ips },
        errors => {},
    };
}

# Sends the headers and the start of a body, then nothing, for longer than any
# bound in the suite: a deadline that stopped the clock at the headers would
# never fire here.
sub stall_body {
    my ($c) = @_;
    $c->res->headers->content_type('application/json');
    $c->res->headers->content_length(1024);
    $c->write('{"ip":');
}

# The same, except a byte keeps arriving every 20 ms, for 4 s in all, so no
# single read ever waits long: only a bound on the whole response ends the call.
sub trickle_body {
    my ($c) = @_;
    $c->res->headers->content_type('application/json');
    $c->res->headers->content_length(200);
    my $sent = 0;
    my $timer = Mojo::IOLoop->recurring(0.02 => sub {
        return if ++$sent > 199;
        $c->write(' ') if $c->tx;
    });
    $c->on(finish => sub { Mojo::IOLoop->remove($timer) });
    $c->write('{');
}

1;
