package Pono::Request;
use strict;
use warnings;
use JSON::PP ();

sub new {
    my ($class, %args) = @_;
    return bless { env => $args{env}, params => $args{params} }, $class;
}

sub env    { $_[0]{env} }
sub method { $_[0]{env}{REQUEST_METHOD} }
sub path   { my $path = $_[0]{env}{PATH_INFO}; defined $path && length $path ? $path : '/' }

sub url {
    my ($self) = @_;
    my $env = $self->{env};
    my $scheme = $env->{'psgi.url_scheme'} || 'http';
    my $host = $env->{HTTP_HOST};
    unless ($host) {
        $host = $env->{SERVER_NAME} || 'localhost';
        my $port = $env->{SERVER_PORT};
        $host .= ":$port" if $port && $port != ($scheme eq 'https' ? 443 : 80);
    }
    my $query = defined $env->{QUERY_STRING} && length $env->{QUERY_STRING} ? "?$env->{QUERY_STRING}" : '';
    return "$scheme://$host" . ($env->{SCRIPT_NAME} || '') . ($env->{PATH_INFO} || '/') . $query;
}

sub param {
    my ($self, $name) = @_;
    return defined $name ? $self->{params}{$name} : { %{ $self->{params} } };
}

sub query {
    my ($self, $name) = @_;
    $self->{query} ||= _parse_urlencoded($self->{env}{QUERY_STRING});
    return defined $name ? $self->{query}{$name} : { %{ $self->{query} } };
}

sub header {
    my ($self, $name) = @_;
    (my $key = uc $name) =~ tr/-/_/;
    return $self->{env}{$key} if $key eq 'CONTENT_TYPE' || $key eq 'CONTENT_LENGTH';
    return $self->{env}{"HTTP_$key"};
}

sub body {
    my ($self) = @_;
    return $self->{body} if defined $self->{body};
    my $input = $self->{env}{'psgi.input'};
    my $body = '';
    if ($input) {
        # PSGI only promises read() on the input, not line reading
        my $left = $self->{env}{CONTENT_LENGTH};
        $left = undef unless defined $left && $left =~ /\A[0-9]+\z/;
        while (!defined $left || $left > 0) {
            my $got = $input->read(my $chunk, defined $left && $left < 65536 ? $left : 65536);
            last unless $got;
            $body .= $chunk;
            $left -= $got if defined $left;
        }
    }
    return $self->{body} = $body;
}

sub text {
    my ($self) = @_;
    my $text = $self->body;
    utf8::decode($text);
    return $text;
}

sub json {
    my ($self) = @_;
    return JSON::PP->new->utf8->decode($self->body);
}

sub parse_body {
    my ($self) = @_;
    return _parse_urlencoded($self->body);
}

sub _parse_urlencoded {
    my ($string) = @_;
    my %values;
    for my $pair (split /[&;]/, defined $string ? $string : '') {
        my ($key, $value) = map { _unescape($_) } split /=/, $pair, 2;
        next unless defined $key && length $key;
        $values{$key} = defined $value ? $value : '';
    }
    return \%values;
}

sub _unescape {
    my ($value) = @_;
    return undef unless defined $value;
    $value =~ tr/+/ /;
    $value =~ s/%([0-9A-Fa-f]{2})/chr(hex($1))/ge;
    utf8::decode($value);
    return $value;
}

1;
__END__

=encoding utf-8

=head1 NAME

Pono::Request - The request in a Pono handler

=head1 SYNOPSIS

    $app->post('/posts/:id' => sub {
        my ($c) = @_;
        my $id    = $c->req->param('id');
        my $page  = $c->req->query('page');
        my $type  = $c->req->header('Content-Type');
        my $data  = $c->req->json;
        ...
    });

=head1 METHODS

=head2 param

    my $id  = $c->req->param('id');
    my $all = $c->req->param;

Returns a path parameter. Without a name, returns all of them as a hash
reference. The part matched by C<*> has the name C<*>. Values are decoded as
UTF-8.

=head2 query

    my $q   = $c->req->query('q');
    my $all = $c->req->query;

Returns a query string parameter. Without a name, returns all of them as a hash
reference. Values are decoded as UTF-8.

=head2 header

    my $agent = $c->req->header('User-Agent');

Returns a request header. The name is case insensitive.

=head2 method

Returns the HTTP method.

=head2 path

Returns the request path.

=head2 url

Returns the full URL of the request.

=head2 body

Returns the request body as bytes.

=head2 text

Returns the request body as a string, decoded as UTF-8.

=head2 json

Returns the request body parsed as JSON. Dies if the body is not valid JSON.

=head2 parse_body

    my $form = $c->req->parse_body;
    my $name = $form->{name};

Returns the fields of an C<application/x-www-form-urlencoded> body as a hash
reference.

=head2 env

Returns the PSGI environment.

=head1 SEE ALSO

L<Pono>

=head1 LICENSE

Copyright (C) Yusuke Wada.

This library is free software; you can redistribute it and/or modify it under
the terms of the MIT License. See the F<LICENSE> file in this distribution.

=cut
