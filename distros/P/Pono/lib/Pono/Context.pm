package Pono::Context;
use strict;
use warnings;
use JSON::PP ();

my $JSON = JSON::PP->new->canonical;

sub new {
    my ($class, %args) = @_;
    return bless { env => $args{env}, req => $args{req}, not_found => $args{not_found}, status => 200, headers => [], vars => {} }, $class;
}

sub req { $_[0]{req} }
sub env { $_[0]{env} }

sub res {
    my ($self, $res) = @_;
    $self->{res} = $res if @_ > 1;
    return $self->{res};
}

sub header {
    my ($self, $name, $value) = @_;
    push @{ $self->{headers} }, $name, $value;
    push @{ $self->{res}[1] }, $name, $value if $self->{res};
    return $self;
}

sub status {
    my ($self, $status) = @_;
    $self->{status} = $status;
    return $self;
}

sub set { $_[0]{vars}{ $_[1] } = $_[2]; $_[0] }
sub get { $_[0]{vars}{ $_[1] } }

# A PSGI body is bytes, so character strings are encoded as UTF-8
sub _bytes {
    my ($body) = @_;
    $body = '' unless defined $body;
    utf8::encode($body) if utf8::is_utf8($body);
    return $body;
}

sub body {
    my ($self, $body, $status, $headers) = @_;
    my @headers = (@{ $self->{headers} }, ref $headers eq 'HASH' ? %$headers : @{ $headers || [] });
    return $self->res([$status || $self->{status}, \@headers, [_bytes($body)]]);
}

sub text {
    my ($self, $text, $status, $headers) = @_;
    return $self->body($text, $status, [$self->_type('text/plain; charset=UTF-8', $headers), _list($headers)]);
}

sub html {
    my ($self, $html, $status, $headers) = @_;
    return $self->body($html, $status, [$self->_type('text/html; charset=UTF-8', $headers), _list($headers)]);
}

sub json {
    my ($self, $data, $status, $headers) = @_;
    return $self->body($JSON->encode($data), $status, [$self->_type('application/json; charset=UTF-8', $headers), _list($headers)]);
}

sub redirect {
    my ($self, $location, $status) = @_;
    return $self->body('', $status || 302, ['Location' => $location]);
}

sub not_found {
    my ($self) = @_;
    return $self->res($self->{not_found}->($self)) if $self->{not_found};
    return $self->text('404 Not Found', 404);
}

sub _list { ref $_[0] eq 'HASH' ? %{ $_[0] } : @{ $_[0] || [] } }

# The default Content-Type, unless one is already given
sub _type {
    my ($self, $type, $headers) = @_;
    my @given = (@{ $self->{headers} }, _list($headers));
    while (my ($name) = splice @given, 0, 2) {
        return () if lc $name eq 'content-type';
    }
    return ('Content-Type' => $type);
}

1;
__END__

=encoding utf-8

=head1 NAME

Pono::Context - The object passed to Pono handlers

=head1 SYNOPSIS

    $app->get('/hello/:name' => sub {
        my ($c) = @_;
        my $name = $c->req->param('name');
        $c->header('X-Powered-By' => 'Pono');
        return $c->json({ hello => $name });
    });

=head1 DESCRIPTION

A context is created for each request and passed to handlers and middleware as
C<$c>. It holds the request and builds the response.

=head1 METHODS

=head2 req

Returns the L<Pono::Request> for this request.

=head2 env

Returns the PSGI environment.

=head2 text, html, json

    $c->text('Hello');
    $c->html('<h1>Hello</h1>');
    $c->json({ hello => 'world' });
    $c->text('Created', 201, { 'X-Id' => 42 });

Build a response with the matching C<Content-Type>. The status and extra headers
(a hash or array reference) are optional. Strings are encoded as UTF-8.

If you set a C<Content-Type> yourself, with C<header> or in the extra headers,
it is used instead of the default one.

=head2 body

    $c->body($bytes, 200, { 'Content-Type' => 'image/png' });

Builds a response without a C<Content-Type>.

=head2 redirect

    $c->redirect('/login');
    $c->redirect('/new', 301);

Builds a redirect. The status defaults to 302.

=head2 not_found

Builds the response of the handler set with C<< $app->not_found >>, or a plain
C<404 Not Found>.

=head2 header

    $c->header('Cache-Control' => 'no-store');

Adds a header to the response. Before the response is built, the header is kept
for it. After it is built (in middleware, after C<< $next->() >>), the header is
added to it. Returns C<$c>.

=head2 status

    $c->status(201);

Sets the default status for the response that is built later. Returns C<$c>.

=head2 set, get

    $c->set(user => $user);
    my $user = $c->get('user');

Keep a value for the length of the request, to pass it from middleware to
handlers.

=head2 res

    my $res = $c->res;
    $c->res([ 200, [], ['replaced'] ]);

Reads or replaces the response built so far, as a PSGI response. Useful in
middleware after C<< $next->() >>.

=head1 SEE ALSO

L<Pono>

=head1 LICENSE

Copyright (C) Yusuke Wada.

This library is free software; you can redistribute it and/or modify it under
the terms of the MIT License. See the F<LICENSE> file in this distribution.

=cut
