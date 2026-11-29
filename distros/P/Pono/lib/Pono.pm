package Pono;
use strict;
use warnings;

our $VERSION = '0.02';

use Router::Boom;
use Pono::Context;
use Pono::Request;
use Pono::Response;

my @METHODS = qw(GET POST PUT DELETE PATCH OPTIONS HEAD);

sub new {
    my ($class) = @_;
    return bless {
        routes     => [],
        middleware => [],
        routers    => undef,    # a Router::Boom per method, rebuilt when a route is added
        not_found  => sub { $_[0]->text('404 Not Found', 404) },
        on_error   => sub {
            my ($error, $c) = @_;
            warn $error;
            $c->text('Internal Server Error', 500);
        },
    }, $class;
}

for my $method (@METHODS) {
    no strict 'refs';
    *{ lc $method } = sub {
        my ($self, $path, @handlers) = @_;
        return $self->on($method, $path, @handlers);
    };
}

sub all {
    my ($self, $path, @handlers) = @_;
    return $self->on('ALL', $path, @handlers);
}

sub on {
    my ($self, $method, $path, @handlers) = @_;
    push @{ $self->{routes} }, { method => uc $method, path => $path, handlers => \@handlers };
    $self->{routers} = undef;
    return $self;
}

sub use {
    my ($self, @args) = @_;
    my $path = ref $args[0] ? '*' : shift @args;
    push @{ $self->{middleware} }, map { { path => $path, handler => $_, matcher => _matcher($path) } } @args;
    return $self;
}

sub route {
    my ($self, $prefix, $app) = @_;
    $prefix =~ s{/+\z}{};
    for my $route (@{ $app->{routes} }) {
        my $path = $route->{path} eq '/' ? ($prefix || '/') : $prefix . $route->{path};
        $self->on($route->{method}, $path, @{ $route->{handlers} });
    }
    for my $mw (@{ $app->{middleware} }) {
        my $path = $mw->{path} eq '*' ? "$prefix/*" : $prefix . $mw->{path};
        $self->use($path, $mw->{handler});
    }
    return $self;
}

sub not_found {
    my ($self, $handler) = @_;
    $self->{not_found} = $handler;
    return $self;
}

sub on_error {
    my ($self, $handler) = @_;
    $self->{on_error} = $handler;
    return $self;
}

sub _matcher {
    my ($path) = @_;
    return sub { 1 } if $path eq '*' || $path eq '/*';
    my $router = Router::Boom->new;
    $router->add($path, 1);
    # '/api/*' also covers '/api' itself
    (my $bare = $path) =~ s{/\*\z}{};
    $router->add($bare, 1) if $bare ne $path && length $bare;
    return sub { ($router->match($_[0]))[0] ? 1 : 0 };
}

sub _router_for {
    my ($self, $method) = @_;
    $self->{routers} ||= {};
    return $self->{routers}{$method} ||= do {
        my $router = Router::Boom->new;
        for my $route (@{ $self->{routes} }) {
            next unless $route->{method} eq $method || $route->{method} eq 'ALL';
            $router->add($route->{path}, $route);
        }
        $router;
    };
}

sub fetch {
    my ($self, $env) = @_;
    my $method = uc($env->{REQUEST_METHOD} || 'GET');
    my $path   = $env->{PATH_INFO};
    $path = '/' unless defined $path && length $path;

    my ($route, $params) = $self->_router_for($method)->match($path);
    # HEAD falls back to the GET route
    ($route, $params) = $self->_router_for('GET')->match($path) if !$route && $method eq 'HEAD';

    # PATH_INFO is bytes. Decode the captured values, like query parameters
    my %params = %{ $params || {} };
    utf8::decode($_) for grep { defined } values %params;

    my $c = Pono::Context->new(
        env       => $env,
        req       => Pono::Request->new(env => $env, params => \%params),
        not_found => $self->{not_found},
    );

    my @stack = map { $_->{handler} } grep { $_->{matcher}->($path) } @{ $self->{middleware} };
    push @stack, $route ? @{ $route->{handlers} } : $self->{not_found};

    my $index = 0;
    my $next;
    $next = sub {
        my $handler = $stack[ $index++ ] or return;
        # The last handler gets $c only, so that it can be written as sub ($c) { ... }
        my $result = $index == @stack ? $handler->($c) : $handler->($c, $next);
        $c->res($result) if _is_response($result);
        return;
    };

    my $ok = eval { $next->(); 1 };
    undef $next;
    unless ($ok) {
        my $error = $@;
        my $result = eval { $self->{on_error}->($error, $c) };
        $c->res(_is_response($result) ? $result : [500, ['Content-Type' => 'text/plain'], ['Internal Server Error']]);
    }

    my $res = $c->res || $self->{not_found}->($c);
    $res = [$res->[0], $res->[1], []] if $method eq 'HEAD';
    return $res;
}

# Being an array reference is not enough: the last statement of a middleware
# may happen to evaluate to one
sub _is_response {
    my ($value) = @_;
    return ref $value eq 'ARRAY' && @$value == 3 && defined $value->[0] && $value->[0] =~ /\A[1-9][0-9]{2}\z/ && ref $value->[1] eq 'ARRAY';
}

sub fire {
    my ($self) = @_;
    return sub { $self->fetch($_[0]) };
}
*to_app = \&fire;

sub request {
    my ($self, $url, %opt) = @_;
    my ($path, $query) = split /\?/, $url, 2;
    # As a real server does: unescape the path, and make the body bytes
    utf8::encode($path) if utf8::is_utf8($path);
    $path =~ s/%([0-9A-Fa-f]{2})/chr(hex($1))/ge;
    my $body = defined $opt{body} ? $opt{body} : '';
    utf8::encode($body) if utf8::is_utf8($body);
    open my $input, '<', \$body or die $!;
    my %env = (
        REQUEST_METHOD    => uc($opt{method} || 'GET'),
        SCRIPT_NAME       => '',
        PATH_INFO         => $path,
        QUERY_STRING      => defined $query ? $query : '',
        SERVER_NAME       => 'localhost',
        SERVER_PORT       => 80,
        SERVER_PROTOCOL   => 'HTTP/1.1',
        REQUEST_URI       => $url,
        CONTENT_LENGTH    => length $body,
        'psgi.version'    => [1, 1],
        'psgi.url_scheme' => 'http',
        'psgi.input'      => $input,
        'psgi.errors'     => \*STDERR,
    );
    my %headers = %{ $opt{headers} || {} };
    for my $name (keys %headers) {
        (my $key = uc $name) =~ tr/-/_/;
        $key = "HTTP_$key" unless $key eq 'CONTENT_TYPE' || $key eq 'CONTENT_LENGTH';
        $env{$key} = $headers{$name};
    }
    return Pono::Response->new($self->fetch(\%env));
}

1;
__END__

=encoding utf-8

=head1 NAME

Pono - Hono-like web framework for Perl, built on PSGI and Router::Boom

=head1 SYNOPSIS

    # app.psgi
    use Pono;

    my $app = Pono->new;

    $app->get('/' => sub {
        my ($c) = @_;
        $c->text('Hello Pono!');
    });

    $app->get('/hello/:name' => sub {
        my ($c) = @_;
        $c->json({ hello => $c->req->param('name') });
    });

    $app->fire;

Run it with any PSGI server:

    plackup app.psgi

With signatures (Perl 5.36 or later), handlers read like the ones in Hono:

    use v5.36;
    use Pono;

    my $app = Pono->new;
    $app->get('/' => sub ($c) { $c->text('Hello Pono!') });
    $app->fire;

=head1 DESCRIPTION

Pono is a small web framework with the API of L<Hono|https://hono.dev>, written
for PSGI. Routes are matched by L<Router::Boom>, which compiles all of them into
a single regular expression. The same idea is behind Hono's RegExpRouter.

Pono has no dependencies other than L<Router::Boom> and L<JSON::PP>, and is
pure Perl.

This is an experimental release. The API may change.

=head1 ROUTING

=head2 get, post, put, delete, patch, options, head

    $app->get($path => $handler);
    $app->post($path => $middleware, $handler);

Adds a route for the HTTP method. C<$path> can contain named parameters
(C</users/:id>) and a wildcard (C</files/*>). Their values are read with
C<< $c->req->param('id') >> and C<< $c->req->param('*') >>.

Middleware runs before the route handlers whatever the order they were added in.

A request with the C<HEAD> method uses the C<GET> route when there is no
C<HEAD> route, and the body is dropped.

All routing methods return C<$app>, so they can be chained.

=head2 all

    $app->all($path => $handler);

Adds a route that matches every HTTP method.

=head2 on

    $app->on($method, $path => $handler);

Adds a route for an HTTP method given as a string.

=head2 route

    my $api = Pono->new;
    $api->get('/users' => sub { ... });

    $app->route('/api', $api);    # GET /api/users

Mounts the routes and middleware of another Pono application under a prefix.

=head1 HANDLERS

A handler receives a L<Pono::Context> object, C<$c>, and returns a response made
with one of its methods:

    $app->get('/' => sub {
        my ($c) = @_;
        return $c->text('Hello');
    });

A handler can also return a PSGI response (an array reference) directly.

A route can have more than one handler. The last one is called with C<$c> only.
The ones before it are called with C<($c, $next)>, like middleware.

=head1 MIDDLEWARE

=head2 use

    $app->use(sub {
        my ($c, $next) = @_;
        my $start = time;
        $next->();
        $c->header('X-Time' => time - $start);
    });

    $app->use('/api/*' => sub {
        my ($c, $next) = @_;
        return $c->text('Unauthorized', 401) unless $c->req->header('Authorization');
        $next->();
    });

Adds middleware, for every path or for the paths that match. Middleware runs in
the order it was added, around the route handler. Call C<< $next->() >> to run
the rest. Code after C<< $next->() >> runs on the way back. There,
C<< $c->header >> adds a header to the response, and C<< $c->res >> reads or
replaces it.

When middleware returns a response without calling C<$next>, the route handler
does not run.

=head1 ERROR HANDLING

=head2 not_found

    $app->not_found(sub {
        my ($c) = @_;
        $c->text('Nothing here', 404);
    });

Sets the handler for requests that match no route. The default returns
C<404 Not Found> as plain text.

=head2 on_error

    $app->on_error(sub {
        my ($error, $c) = @_;
        $c->json({ error => "$error" }, 500);
    });

Sets the handler for exceptions thrown by handlers and middleware. The default
passes the error to C<warn> and returns C<500 Internal Server Error>.

=head1 RUNNING

=head2 fire

    $app->fire;

Returns the PSGI application. Put it at the end of C<app.psgi>. The name comes
from Hono.

=head2 to_app

An alias of C<fire>, for those who expect the usual PSGI name.

=head2 fetch

    my $res = $app->fetch($env);

Takes a PSGI environment and returns a PSGI response.

=head1 TESTING

=head2 request

    my $res = $app->request('/hello/yapc?q=tokyo');
    is $res->status, 200;
    is_deeply $res->json, { hello => 'yapc' };

    $res = $app->request('/posts',
        method  => 'POST',
        headers => { 'Content-Type' => 'application/json' },
        body    => '{"title":"Hello"}',
    );

Sends a request to the application without a server and returns a
L<Pono::Response>.

=head1 SEE ALSO

L<Pono::Context>, L<Pono::Request>, L<Pono::Response>

L<Router::Boom>, L<PSGI>, L<Plack>

L<Hono|https://hono.dev>

=head1 LICENSE

Copyright (C) Yusuke Wada.

This library is free software; you can redistribute it and/or modify it under
the terms of the MIT License. See the F<LICENSE> file in this distribution.

=head1 AUTHOR

Yusuke Wada

=cut
