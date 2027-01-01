package WWW::MailboxOrg::LWPIO;

# ABSTRACT: Synchronous JSON-RPC backend using LWP::UserAgent

our $VERSION = '0.101';

use Moo;
use LWP::UserAgent;
use HTTP::Request;
use WWW::MailboxOrg::JSONRPCRequest;
use WWW::MailboxOrg::JSONRPCResponse;
use JSON::MaybeXS qw(decode_json encode_json);
use URI;

with 'WWW::MailboxOrg::Role::IO';


has timeout => (
    is      => 'ro',
    default => 30,
);


has ua => (
    is      => 'lazy',
    builder => sub {
        my ($self) = @_;
        LWP::UserAgent->new(
            timeout      => $self->timeout,
            max_redirect => 0,
        );
    },
);


sub call {
    my ($self, $req) = @_;

    my $http_req = HTTP::Request->new(POST => $req->url);
    $http_req->header('Content-Type' => 'application/json');
    $http_req->header('HPLS-AUTH' => $req->headers->{'HPLS-AUTH'})
        if $req->headers && $req->headers->{'HPLS-AUTH'};

    $http_req->content(encode_json($req->to_hash));

    my $ua  = $self->ua;
    my $res = do {
        # Session header and password are for base_url alone: no redirect is
        # followed, also by a handed in ua that would redirect a POST.
        local $ua->{max_redirect} = 0;
        $ua->request($http_req);
    };

    if ( $res->code =~ /\A3/ ) {
        return WWW::MailboxOrg::JSONRPCResponse->new(
            error => {
                code    => -32300,
                message => $res->status_line
                    . ': redirect not followed, target origin '
                    . $self->_redirect_origin( $res, $req->url ),
            },
            id => $req->id,
        );
    }

    if (!$res->is_success) {
        return WWW::MailboxOrg::JSONRPCResponse->new(
            error => {
                code    => -32300,
                message => $res->status_line,
            },
            id => $req->id,
        );
    }

    my $data = eval { decode_json($res->decoded_content) };

    if (!$data) {
        return WWW::MailboxOrg::JSONRPCResponse->new(
            error => {
                code    => -32603,
                message => 'Empty or invalid JSON response',
            },
            id => $req->id,
        );
    }

    return WWW::MailboxOrg::JSONRPCResponse->new(%$data);
}


# Scheme, host and port of the Location header - nothing else of it goes into
# the error message.
sub _redirect_origin {
    my ( $self, $res, $url ) = @_;
    my $location = $res->header('Location');
    return 'unknown' unless defined $location;
    my $target = URI->new_abs( $location, $url );
    return 'unknown' unless $target->scheme && $target->can('authority') && $target->authority;
    ( my $authority = $target->authority ) =~ s/\A.*\@//;
    return $target->scheme . '://' . $authority;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::MailboxOrg::LWPIO - Synchronous JSON-RPC backend using LWP::UserAgent

=head1 VERSION

version 0.101

=head1 SYNOPSIS

    use WWW::MailboxOrg::LWPIO;

    my $io = WWW::MailboxOrg::LWPIO->new(timeout => 60);

=head1 DESCRIPTION

Default synchronous JSON-RPC backend using L<LWP::UserAgent>. Implements
L<WWW::MailboxOrg::Role::IO>.

=head2 timeout

Timeout in seconds for HTTP requests. Defaults to 30.

=head2 ua

L<LWP::UserAgent> instance. Built lazily.

=head2 call($req)

Execute a L<WWW::MailboxOrg::JSONRPCRequest> via LWP::UserAgent and return a
L<WWW::MailboxOrg::JSONRPCResponse>.

A redirect is never followed, also not by a handed in C<ua>, whose settings
stay as they are: the request carries the session or the password. The result
is a transport error naming the status and the origin (scheme, host, port) of
the target.

=head1 SEE ALSO

L<WWW::MailboxOrg::Role::IO>, L<WWW::MailboxOrg::Role::HTTP>,
L<LWP::UserAgent>

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-www-mailboxorg/issues>.

=head2 IRC

Join C<#perl-help> on C<irc.perl.org> or message Getty directly.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
