package Net::Async::Zitadel::OIDC;

# ABSTRACT: Async OIDC client for Zitadel - token verification, JWKS, discovery

use Moo;
use Crypt::JWT qw(decode_jwt);
use JSON::MaybeXS qw(decode_json);
use HTTP::Request;
use URI;
use Future;
use Scalar::Util qw(refaddr weaken);
use Net::Async::Zitadel::Error;
use Net::Async::Zitadel::ErrorText ();
use namespace::clean;

our $VERSION = '0.002';

has issuer => (
    is       => 'ro',
    required => 1,
);

sub BUILD {
    my $self = shift;
    die Net::Async::Zitadel::Error::Validation->new(
        message => 'issuer must not be empty',
    ) unless length $self->issuer;
}

has http => (
    is       => 'ro',
    required => 1,
    doc      => 'Net::Async::HTTP instance (shared from parent)',
);


has discovery_ttl => (
    is      => 'ro',
    default => 3600,
);

has jwks_ttl => (
    is      => 'ro',
    default => 300,
);


has jwks_min_age => (
    is      => 'ro',
    default => 60,
);

# When the keys were last fetched by a forced refresh. The first, cached
# fetch does not count: the first token with an unknown key has to be able to
# trigger a refresh right away.
has _jwks_fetched => (
    is       => 'rw',
    init_arg => undef,
    default  => sub { 0 },
);

has _discovery_cache => (
    is      => 'rw',
    default => sub { undef },
);

has _discovery_expires => (
    is      => 'rw',
    default => sub { 0 },
);

has _jwks_cache => (
    is      => 'rw',
    default => sub { undef },
);

has _jwks_expires => (
    is      => 'rw',
    default => sub { 0 },
);

# Stores the in-flight JWKS Future to coalesce concurrent refresh requests.
has _jwks_inflight => (
    is      => 'rw',
    default => sub { undef },
);

# The number of characters of a response body that are copied into an error.
my $MAX_BODY_IN_ERROR = 200;

# --- Answers ---

# A request that gets no answer (refused, timeout, TLS) fails in
# Net::Async::HTTP with its own string; report it as a network error.
sub _send_f {
    my ($self, $label, $request) = @_;
    return $request->else(sub {
        my ($reason, $category, $response) = @_;
        # An http client with fail_on_error fails the Future for an answer of
        # the server too; that one is handled like any other answer.
        return Future->done($response)
            if ($category // '') eq 'http' && $response && !$response->is_success;
        return Future->fail(Net::Async::Zitadel::Error::Network->new(
            message => $label . ' failed: ' . $reason,
        ));
    });
}

# A request that carries credentials follows no redirect, also not with an
# http client that is set up to follow them: they are for the endpoint alone.
sub _send_credentials_f {
    my ($self, $label, $request) = @_;
    return $self->_send_f($label,
        $self->http->do_request(request => $request, max_redirects => 0));
}

sub _shorten {
    my ($self, $body) = @_;
    return undef unless defined $body;
    return $body if length $body <= $MAX_BODY_IN_ERROR;
    return substr($body, 0, $MAX_BODY_IN_ERROR) . '...';
}

# The parsed body of a successful answer, as a Future. A body that is not
# JSON - the page of a proxy, a wrong issuer URL - is a fault of the server.
sub _decode_json_body_f {
    my ($self, $response, $label) = @_;

    my $body = $response->decoded_content;
    my $data;
    unless (eval { $data = decode_json($body); 1 }) {
        # Neither the body nor the parser text, which quotes it: a successful
        # answer can hold tokens and client secrets.
        my $summary = Net::Async::Zitadel::ErrorText::summary($response, $body);
        return Future->fail(Net::Async::Zitadel::Error::API->new(
            message     => $label . ' response is not valid JSON: ' . $summary,
            http_status => $response->status_line,
            api_message => $summary,
        ));
    }
    return Future->done($data);
}

# The OAuth error of a failed answer: the description if the body carries
# one, the error code otherwise, the start of the body if there is neither.
sub _api_message {
    my ($self, $response, @secrets) = @_;

    my $body = $response->decoded_content;
    return undef unless defined $body && length $body;

    my $data = eval { decode_json($body) };
    if (ref $data eq 'HASH') {
        for my $field (qw(error_description error)) {
            my $value = $data->{$field};
            next unless defined $value && !ref $value && length $value;
            return Net::Async::Zitadel::ErrorText::redact($value, @secrets);
        }
    }
    # Redact before the cut, so that no part of a secret survives it.
    return $self->_shorten(Net::Async::Zitadel::ErrorText::redact($body, @secrets));
}

# The failed Future for an endpoint that answered, but not successfully.
sub _endpoint_error_f {
    my ($self, $response, $label, @secrets) = @_;
    if ($response->status_line =~ /\A3/) {
        my $url  = eval { $response->request->uri } // $self->issuer;
        my $note = Net::Async::Zitadel::ErrorText::redirect_note($response, $url);
        return Future->fail(Net::Async::Zitadel::Error::API->new(
            message     => $label . ' failed: ' . $response->status_line . ", $note",
            http_status => $response->status_line,
            api_message => $note,
        ));
    }
    return Future->fail(Net::Async::Zitadel::Error::API->new(
        message     => $label . ' failed: ' . $response->status_line,
        http_status => $response->status_line,
        api_message => $self->_api_message($response, @secrets),
    ));
}

# The discovery document or the keys. A redirect is followed only within the
# origin asked (scheme, host and port): another one could name its own
# endpoints or keys.
sub _fetch_document_f {
    my ($self, $url, $label, $at, $hops) = @_;
    $at //= URI->new($url);
    $hops //= 0;

    return $self->_send_f($label, $self->http->GET($at, max_redirects => 0))->then(sub {
        my ($response) = @_;
        return Future->done($response) unless $response->status_line =~ /\A3/;

        my $location = $response->header('Location');
        my $next = defined $location ? URI->new_abs($location, $at) : undef;
        my $note;
        if (!$next || !Net::Async::Zitadel::ErrorText::same_origin($next, $url)) {
            $note = Net::Async::Zitadel::ErrorText::redirect_note($response, $at);
        }
        elsif ($hops >= 5) {
            $note = 'too many redirects';
        }
        return $self->_fetch_document_f($url, $label, $next, $hops + 1)
            unless defined $note;

        return Future->fail(Net::Async::Zitadel::Error::API->new(
            message     => "$label failed: " . $response->status_line . ", $note",
            http_status => $response->status_line,
            api_message => $note,
        ));
    });
}

# OpenID Connect Discovery 4.3: the document has to name the issuer it was
# asked for, a slash at the end aside.
sub _is_issuer {
    my ($self, $named) = @_;
    return 0 unless defined $named && !ref $named;
    my $wanted = $self->issuer;
    s{/\z}{} for $named, $wanted;
    return $named eq $wanted;
}

# --- Discovery ---

sub discovery_f {
    my ($self) = @_;

    if ($self->_discovery_cache && time() < $self->_discovery_expires) {
        return Future->done($self->_discovery_cache);
    }

    (my $url = $self->issuer) =~ s{/\z}{};
    $url .= '/.well-known/openid-configuration';

    return $self->_fetch_document_f($url, 'Discovery')->then(sub {
        my ($response) = @_;
        unless ($response->is_success) {
            return Future->fail(Net::Async::Zitadel::Error::Network->new(
                message => 'Discovery failed: ' . $response->status_line,
            ));
        }
        return $self->_decode_json_body_f($response, 'Discovery')->then(sub {
            my ($doc) = @_;
            my $named = ref $doc eq 'HASH' ? $doc->{issuer} : undef;
            return Future->fail(Net::Async::Zitadel::Error::Validation->new(
                message => 'Discovery document does not name the configured issuer',
            )) unless $self->_is_issuer($named);
            $self->_discovery_cache($doc);
            $self->_discovery_expires(time() + $self->discovery_ttl);
            return Future->done($doc);
        });
    });
}

# --- JWKS ---

sub jwks_f {
    my ($self, %args) = @_;
    my $force = $args{force_refresh} // 0;

    if (!$force && $self->_jwks_cache && time() < $self->_jwks_expires) {
        return Future->done($self->_jwks_cache);
    }

    # Coalesce concurrent JWKS refreshes, forced ones included: if a fetch is
    # already in-flight, hand out a Future derived from it rather than issuing
    # a second HTTP request. without_cancel keeps one caller's cancel() from
    # tearing down the fetch the others are waiting for.
    if (my $inflight = $self->_jwks_inflight) {
        return $inflight->without_cancel;
    }

    # A forced refresh is the one verify_token_f rate-limits; note when it
    # started, so a failed fetch holds off the next one as well.
    $self->_jwks_fetched(time()) if $force;

    my $f = $self->discovery_f->then(sub {
        my ($doc) = @_;
        my $jwks_uri = $doc->{jwks_uri}
            // return Future->fail(Net::Async::Zitadel::Error::Validation->new(
                message => 'No jwks_uri in discovery document',
            ));
        return $self->_fetch_document_f($jwks_uri, 'JWKS fetch');
    })->then(sub {
        my ($response) = @_;
        unless ($response->is_success) {
            return Future->fail(Net::Async::Zitadel::Error::Network->new(
                message => 'JWKS fetch failed: ' . $response->status_line,
            ));
        }
        return $self->_decode_json_body_f($response, 'JWKS')->then(sub {
            my ($jwks) = @_;
            $self->_jwks_cache($jwks);
            $self->_jwks_expires(time() + $self->jwks_ttl);
            return Future->done($jwks);
        });
    });

    # Store the fetch only while it is pending: a chain that resolved
    # synchronously has nothing to coalesce onto. on_ready frees the slot on
    # success, failure and cancellation alike; it compares the Future it is
    # handed, so it neither captures $f nor wipes a newer fetch's slot.
    unless ($f->is_ready) {
        $self->_jwks_inflight($f);
        weaken(my $weak_self = $self);
        $f->on_ready(sub {
            my ($done) = @_;
            my $slot = $weak_self && $weak_self->_jwks_inflight;
            $weak_self->_jwks_inflight(undef)
                if $slot && refaddr($slot) == refaddr($done);
        });
    }
    return $f->without_cancel;
}

# --- Token verification ---

sub verify_token_f {
    my ($self, $token, %args) = @_;

    return Future->fail(Net::Async::Zitadel::Error::Validation->new(
        message => 'No token provided',
    )) unless defined $token;

    # Crypt::JWT pins the signature algorithm through accepted_alg and
    # silently ignores option names it does not know, so the list has to be
    # handed over under exactly that name. accepted_key_alg is the name this
    # method took first and stays as an alias.
    my $accepted_alg = $args{accepted_alg}
        // $args{accepted_key_alg}
        // ['RS256', 'RS384', 'RS512'];

    my %check = (
        token        => $token,
        verify_exp   => $args{verify_exp} // 1,
        verify_iat   => $args{verify_iat} // 0,
        verify_nbf   => $args{verify_nbf} // 0,
        verify_iss   => $self->issuer,
        verify_aud   => $args{audience},
        accepted_alg => $accepted_alg,
    );

    return $self->jwks_f->then(sub {
        my ($jwks) = @_;

        my $claims = eval { $self->_decode_jwt(%check, kid_keys => $jwks) };
        my $error  = $@;
        return Future->done($claims) unless $error;

        # Key rotation: only an unknown key can be cured by new keys. Every
        # other rejection (expired, wrong issuer or audience, bad signature)
        # is the token's own fault, fails with its original error and costs
        # no request to the issuer. The refresh happens at most once per
        # jwks_min_age, so a stream of forged tokens does not become a
        # stream of requests either.
        return Future->fail($error)
            if $args{no_retry}
            || $error !~ /kid_keys lookup failed/
            || time() - $self->_jwks_fetched < $self->jwks_min_age;

        return $self->jwks_f(force_refresh => 1)->then(sub {
            my ($fresh_jwks) = @_;
            return Future->done(
                $self->_decode_jwt(%check, kid_keys => $fresh_jwks));
        });
    });
}

sub _decode_jwt {
    my ($self, %args) = @_;
    return decode_jwt(%args);
}

# --- UserInfo ---

sub userinfo_f {
    my ($self, $access_token) = @_;

    return Future->fail(Net::Async::Zitadel::Error::Validation->new(
        message => 'No access token provided',
    )) unless defined $access_token;

    return $self->discovery_f->then(sub {
        my ($doc) = @_;
        my $endpoint = $doc->{userinfo_endpoint}
            // return Future->fail(Net::Async::Zitadel::Error::Validation->new(
                message => 'No userinfo_endpoint in discovery document',
            ));
        my $req = HTTP::Request->new(GET => $endpoint);
        $req->header(Authorization => "Bearer $access_token");
        return $self->_send_credentials_f('UserInfo', $req);
    })->then(sub {
        my ($response) = @_;
        unless ($response->is_success) {
            return $self->_endpoint_error_f($response, 'UserInfo', $access_token);
        }
        return $self->_decode_json_body_f($response, 'UserInfo');
    });
}

# --- Token Introspection ---

sub introspect_f {
    my ($self, $token, %args) = @_;

    return Future->fail(Net::Async::Zitadel::Error::Validation->new(
        message => 'No token provided',
    )) unless defined $token;

    return Future->fail(Net::Async::Zitadel::Error::Validation->new(
        message => 'Introspection requires client_id and client_secret',
    )) unless $args{client_id} && $args{client_secret};

    return $self->discovery_f->then(sub {
        my ($doc) = @_;
        my $endpoint = $doc->{introspection_endpoint}
            // return Future->fail(Net::Async::Zitadel::Error::Validation->new(
                message => 'No introspection_endpoint in discovery document',
            ));

        my $form = URI->new;
        $form->query_form(
            token           => $token,
            client_id       => $args{client_id},
            client_secret   => $args{client_secret},
            token_type_hint => $args{token_type_hint} // 'access_token',
        );

        my $req = HTTP::Request->new(POST => $endpoint);
        $req->header('Content-Type' => 'application/x-www-form-urlencoded');
        $req->content($form->query);

        return $self->_send_credentials_f('Introspection', $req);
    })->then(sub {
        my ($response) = @_;
        unless ($response->is_success) {
            return $self->_endpoint_error_f($response, 'Introspection',
                $token, $args{client_secret});
        }
        return $self->_decode_json_body_f($response, 'Introspection');
    });
}

# --- Token Endpoint ---

sub token_f {
    my ($self, %args) = @_;

    my $grant_type = delete $args{grant_type};
    return Future->fail(Net::Async::Zitadel::Error::Validation->new(
        message => 'grant_type required',
    )) unless defined $grant_type;

    return $self->discovery_f->then(sub {
        my ($doc) = @_;
        my $endpoint = $doc->{token_endpoint}
            // return Future->fail(Net::Async::Zitadel::Error::Validation->new(
                message => 'No token_endpoint in discovery document',
            ));

        my $form = URI->new;
        $form->query_form(grant_type => $grant_type, %args);

        my $req = HTTP::Request->new(POST => $endpoint);
        $req->header('Content-Type' => 'application/x-www-form-urlencoded');
        $req->content($form->query);

        return $self->_send_credentials_f('Token endpoint', $req);
    })->then(sub {
        my ($response) = @_;
        unless ($response->is_success) {
            return $self->_endpoint_error_f($response, 'Token endpoint',
                Net::Async::Zitadel::ErrorText::form_secrets(%args));
        }
        return $self->_decode_json_body_f($response, 'Token endpoint');
    });
}

sub client_credentials_token_f {
    my ($self, %args) = @_;

    my $client_id = delete $args{client_id};
    return Future->fail(Net::Async::Zitadel::Error::Validation->new(
        message => 'client_id required',
    )) unless defined $client_id;

    my $client_secret = delete $args{client_secret};
    return Future->fail(Net::Async::Zitadel::Error::Validation->new(
        message => 'client_secret required',
    )) unless defined $client_secret;

    return $self->token_f(
        grant_type    => 'client_credentials',
        client_id     => $client_id,
        client_secret => $client_secret,
        %args,
    );
}

sub refresh_token_f {
    my ($self, $refresh_token, %args) = @_;

    return Future->fail(Net::Async::Zitadel::Error::Validation->new(
        message => 'refresh_token required',
    )) unless defined $refresh_token && length $refresh_token;

    return $self->token_f(
        grant_type    => 'refresh_token',
        refresh_token => $refresh_token,
        %args,
    );
}

sub exchange_authorization_code_f {
    my ($self, %args) = @_;

    my $code = delete $args{code};
    return Future->fail(Net::Async::Zitadel::Error::Validation->new(
        message => 'code required',
    )) unless defined $code;

    my $redirect_uri = delete $args{redirect_uri};
    return Future->fail(Net::Async::Zitadel::Error::Validation->new(
        message => 'redirect_uri required',
    )) unless defined $redirect_uri;

    return $self->token_f(
        grant_type   => 'authorization_code',
        code         => $code,
        redirect_uri => $redirect_uri,
        %args,
    );
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Net::Async::Zitadel::OIDC - Async OIDC client for Zitadel - token verification, JWKS, discovery

=head1 VERSION

version 0.002

=head1 SYNOPSIS

    use IO::Async::Loop;
    use Net::Async::Zitadel;

    my $loop = IO::Async::Loop->new;
    my $z = Net::Async::Zitadel->new(issuer => 'https://zitadel.example.com');
    $loop->add($z);

    # Async token verification
    my $claims = $z->oidc->verify_token_f($access_token)->get;

    # Async userinfo
    my $user = $z->oidc->userinfo_f($access_token)->get;

    # Async client credentials token
    my $token = $z->oidc->client_credentials_token_f(
        client_id     => $id,
        client_secret => $secret,
    )->get;

=head1 DESCRIPTION

Async OIDC client for Zitadel, built on L<Net::Async::HTTP> and L<Future>.
All methods return L<Future> objects (C<_f> suffix convention).

Token verification retries with a refreshed JWKS when a token names a key
the cached set does not have, handling key rotation transparently. Concurrent
JWKS requests, forced refreshes included, are coalesced: if a fetch is
already in-flight, subsequent callers receive a Future derived from it
rather than triggering a second HTTP request. Cancelling one caller's Future
does not cancel the shared fetch.

A failed call fails the Future with a L<Net::Async::Zitadel::Error> subclass.
A missing argument or a discovery document without the needed endpoint is a
L<Net::Async::Zitadel::Error::Validation>. An unsuccessful answer of the
C<userinfo>, C<introspect> or C<token> endpoint is a
L<Net::Async::Zitadel::Error::API> carrying C<http_status> and C<api_message>
(the OAuth C<error_description> or C<error>, else the start of the body), and
so is a successful answer of any endpoint whose body is not JSON. A request
that gets no answer, and a discovery document or JWKS that cannot be fetched,
is a L<Net::Async::Zitadel::Error::Network>.

The C<userinfo>, C<introspect> and C<token> requests carry credentials and
follow no redirect, also not with an C<http> client that is set up to follow
them: a C<3xx> answer is a L<Net::Async::Zitadel::Error::API> naming the origin
it points to. Discovery and JWKS follow a redirect only within the same origin
(scheme, host and port), with every client; one that leads elsewhere is such an
error too.

The C<issuer> of the discovery document has to be the configured one, a slash
at the end aside, else the Future fails with a
L<Net::Async::Zitadel::Error::Validation> before any endpoint of the document
is used.

=head2 issuer

Required. The Zitadel issuer URL. Must not be empty.

=head2 http

Required. A L<Net::Async::HTTP> instance (typically shared from
L<Net::Async::Zitadel>).

=head2 discovery_f

Returns a Future resolving to the parsed OpenID Connect discovery document.
Cached after first fetch.

=head2 jwks_f

Returns a Future resolving to the JSON Web Key Set. Cached after first fetch.
Pass C<< force_refresh => 1 >> to bypass the cache. Concurrent calls, forced
or not, coalesce into the same in-flight request; each caller gets its own
Future, so cancelling one leaves the request and the other callers alone.

=head2 verify_token_f

    my $f = $oidc->verify_token_f($jwt, %options);

Returns a Future resolving to the decoded claims hashref. Options:
C<audience>, C<verify_exp>, C<verify_iat>, C<verify_nbf>,
C<accepted_alg> (default RS256/384/512), C<no_retry>.

A token that names a key the JWKS does not have makes the keys be fetched
again and the token be decoded once more; that happens at most once per
L</jwks_min_age>. Every other rejection - an expired token, the wrong
issuer, a bad signature - fails the Future with the original error and does
not fetch the keys again. C<no_retry> turns the refresh off.

C<accepted_alg> is the allow-list of signature algorithms and is passed to
L<Crypt::JWT> as its C<accepted_alg>: an algorithm name, an arrayref of names
or a C<Regexp>. A token signed with any other algorithm is rejected, even if
its key is in the JWKS. The default accepts RSA PKCS#1 v1.5 signatures only;
an instance that signs with ECDSA or Ed25519 keys needs the list widened:

    my $f = $oidc->verify_token_f($jwt,
        accepted_alg => ['RS256', 'ES256', 'EdDSA'],
    );

C<accepted_key_alg> is the older name of the same option and is still
accepted; C<accepted_alg> wins if both are given.

=head2 userinfo_f

    my $f = $oidc->userinfo_f($access_token);

Returns a Future resolving to the UserInfo endpoint response.

=head2 introspect_f

    my $f = $oidc->introspect_f($token,
        client_id     => $id,
        client_secret => $secret,
    );

Returns a Future resolving to the token introspection response.

=head2 token_f

    my $f = $oidc->token_f(grant_type => 'client_credentials', %params);

Generic async token endpoint POST (form-encoded). Returns a Future.

=head2 client_credentials_token_f

Convenience wrapper for C<client_credentials> grant.

=head2 refresh_token_f

Convenience wrapper for C<refresh_token> grant.

=head2 exchange_authorization_code_f

Convenience wrapper for C<authorization_code> grant.

=head2 discovery_ttl

How many seconds to cache the OpenID Connect discovery document before
re-fetching. Default: C<3600> (one hour). Set to C<0> to disable caching.

=head2 jwks_ttl

How many seconds to cache the JSON Web Key Set before re-fetching. Default:
C<300> (five minutes). Set to C<0> to disable caching.

=head2 jwks_min_age

Seconds that have to pass before L</verify_token_f> fetches the keys again for
a token that names an unknown key. Default: C<60>, so that a stream of forged
tokens does not become a stream of requests to Zitadel. Same attribute and
default as L<WWW::Zitadel::OIDC>.

=head1 SEE ALSO

L<Net::Async::Zitadel>, L<WWW::Zitadel::OIDC>, L<Crypt::JWT>, L<Future>

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-net-async-zitadel/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
