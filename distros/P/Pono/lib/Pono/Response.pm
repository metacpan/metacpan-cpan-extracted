package Pono::Response;
use strict;
use warnings;
use JSON::PP ();

sub new {
    my ($class, $res) = @_;
    return bless { res => $res }, $class;
}

sub status { $_[0]{res}[0] }

sub header {
    my ($self, $name) = @_;
    my @headers = @{ $self->{res}[1] };
    while (my ($key, $value) = splice @headers, 0, 2) {
        return $value if lc $key eq lc $name;
    }
    return undef;
}

sub body { join '', @{ $_[0]{res}[2] } }

sub text {
    my ($self) = @_;
    my $text = $self->body;
    utf8::decode($text);
    return $text;
}

sub json { JSON::PP->new->utf8->decode($_[0]->body) }

1;
__END__

=encoding utf-8

=head1 NAME

Pono::Response - The response returned by Pono's request method

=head1 SYNOPSIS

    my $res = $app->request('/hello/yapc');
    is $res->status, 200;
    is $res->header('Content-Type'), 'application/json; charset=UTF-8';
    is_deeply $res->json, { hello => 'yapc' };

=head1 METHODS

=head2 status

Returns the status code.

=head2 header

    my $type = $res->header('Content-Type');

Returns a response header. The name is case insensitive.

=head2 body

Returns the response body as bytes.

=head2 text

Returns the response body as a string, decoded as UTF-8.

=head2 json

Returns the response body parsed as JSON.

=head1 SEE ALSO

L<Pono>

=head1 LICENSE

Copyright (C) Yusuke Wada.

This library is free software; you can redistribute it and/or modify it under
the terms of the MIT License. See the F<LICENSE> file in this distribution.

=cut
