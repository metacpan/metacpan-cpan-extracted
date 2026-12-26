package Plack::Middleware::SecureHeaders;
use v5.24;
use strict;
use warnings;
use parent qw( Plack::Middleware );
use List::Util qw( pairgrep );
use Plack::Util;

our $VERSION = "v0.11.0";

use HTTP::SecureHeaders;
use Plack::Util::Accessor qw(
    secure_headers
);

sub prepare_app {
    my $self = shift;
    unless (defined $self->secure_headers) {
        $self->secure_headers(HTTP::SecureHeaders->new)
    }
}

sub call {
    my($self, $env) = @_;

    # response_cb also handles delayed and streaming responses
    return $self->response_cb($self->app->($env), sub {
        $self->_secure($env, shift);
        return; # the body is left as it is
    });
}

sub _secure {
    my($self, $env, $res) = @_;
    my $headers = Plack::Util::headers($res->[1]);
    my $content_type = $headers->get('Content-Type');

    if (!defined $content_type) {
        # A status such as 204 or 304 has no body, so it needs no type
        die sprintf('Required Content-Type header. %s %s', $env->{REQUEST_METHOD}, $env->{PATH_INFO})
            unless Plack::Util::status_with_no_entity_body($res->[0]);
    }
    # NOTE: the charset attribute is necessary to prevent XSS in HTML pages
    # https://cheatsheetseries.owasp.org/cheatsheets/HTTP_Headers_Cheat_Sheet.html#content-type
    elsif ($content_type =~ qr!^text/html!i && !_has_charset($content_type)) {
        die sprintf('Required charset for text/html. %s %s', $env->{REQUEST_METHOD}, $env->{PATH_INFO})
    }

    $self->secure_headers->apply($headers);

    # An app sets undef not to have a header. PSGI does not allow an undefined value
    @{ $res->[1] } = pairgrep { defined $b } @{ $res->[1] };
}

sub _has_charset {
    my($content_type) = @_;

    # One parameter after another from the media type on: a quoted value may contain ";" and "=".
    # It stops at what cannot be read, such as a quote which is not closed.
    $content_type =~ /\G[^;"]*/gc;
    while ($content_type =~ /\G;\s*([^\s=;"]*)\s*(?:=\s*(?:"((?:[^"\\]|\\.)*)"|([^;"]*)))?\s*/gc) {
        return 1 if lc $1 eq 'charset' && ($2 // $3 // '') =~ /\S/;
    }
    return 0;
}

1;
__END__

=encoding utf-8

=head1 NAME

Plack::Middleware::SecureHeaders - manage security headers middleware

=head1 SYNOPSIS

    use Plack::Builder;

    builder {
        enable 'SecureHeaders';
        $app;
    };

=head1 DESCRIPTION

This middleware manages HTTP headers to protect against XSS attacks, insecure connections, content type sniffing, etc.
Specifically, this module manages two things. One is Content-Type validation. Second is using L<HTTP::SecureHeaders> to set secure HTTP headers.

B<NOTE>: To protect against these attacks, sanitization of user input values and other protections are also required.

=head2 OPTIONS

Secure HTTP headers can be changed as follows:

    use Plack::Builder;

    builder {
        enable 'SecureHeaders',
            secure_headers => HTTP::SecureHeaders->new(
                x_frame_options => 'DENY'
            );

        $app;
    };

=head1 SEE ALSO

L<HTTP::SecureHeaders>

=head1 LICENSE

Copyright (C) kfly8.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=head1 AUTHOR

kfly8 E<lt>kfly@cpan.orgE<gt>

=cut

