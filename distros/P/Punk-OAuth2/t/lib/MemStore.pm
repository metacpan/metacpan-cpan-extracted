package MemStore;

# A reference in-memory store implementing the Punk::OAuth2 store
# contract - the same code that appears in Punk::OAuth2::Server::Store's
# "CREATING YOUR OWN STORE" POD. Kept here so the test suite proves the
# documented contract actually drives the authorization server.

use 5.010;
use strict;
use warnings;
use Crypt::JWS qw(sha256 b64url);

# Credentials are stored as base64url(sha256(...)) digests, the same
# convention the server uses when it checks a client secret.
sub _digest { b64url(sha256($_[0])) }

sub new {
    my ($class) = @_;
    return bless {
        clients  => {},
        codes    => {},
        refresh  => {},
        consents => {},
        devices  => {},
    }, $class;
}

# ---- clients --------------------------------------------------------------

sub client_put {
    my ($self, $c) = @_;
    $self->{clients}{ $c->{client_id} } = {
        client_id     => $c->{client_id},
        secret_digest => (defined $c->{secret} && length $c->{secret})
                         ? _digest($c->{secret}) : undef,
        name          => $c->{name},
        redirect_uris => $c->{redirect_uris} // [],   # an arrayref is fine
        grant_types   => $c->{grant_types}
                         // 'authorization_code refresh_token',
        scopes        => $c->{scopes},
        auth_method   => $c->{auth_method} // 'basic',
        is_public     => $c->{public} ? 1 : 0,
        resources     => $c->{resources},
        # OpenID Connect: a store that drops these makes a pairwise client
        # public, and its users' ids the same at every RP
        subject_type      => $c->{subject_type},
        sector_identifier => $c->{sector_identifier},
        post_logout_redirect_uris => $c->{post_logout_redirect_uris},
    };
    return;
}

sub client_get {
    my ($self, $client_id) = @_;
    my $c = $self->{clients}{$client_id} or return undef;
    return { %$c };   # a shallow copy; redirect_uris stays an arrayref
}

# ---- authorization codes (single use) -------------------------------------

sub code_put {
    my ($self, $code, $rec) = @_;
    $self->{codes}{ _digest($code) } = { %$rec };
    return;
}

sub code_take {
    my ($self, $code) = @_;
    return delete $self->{codes}{ _digest($code) };   # single use
}

# ---- refresh tokens -------------------------------------------------------

sub refresh_put {
    my ($self, $token, $rec) = @_;
    $self->{refresh}{ _digest($token) } = { %$rec, revoked => 0,
                                            rotated_to => undef };
    return;
}

sub refresh_take {
    my ($self, $token) = @_;
    my $r = $self->{refresh}{ _digest($token) } or return undef;
    return { %$r };
}

sub refresh_rotate {
    my ($self, $token, $new_digest) = @_;
    my $r = $self->{refresh}{ _digest($token) } or return;
    $r->{rotated_to} = $new_digest;   # marks the old token consumed
    return;
}

sub refresh_revoke_family {
    my ($self, $family_id) = @_;
    for my $r (values %{ $self->{refresh} }) {
        $r->{revoked} = 1 if ($r->{family_id} // '') eq $family_id;
    }
    return;
}

# ---- consent --------------------------------------------------------------

sub consent_get {
    my ($self, $user_id, $client_id) = @_;
    return $self->{consents}{"$user_id\0$client_id"};
}

sub consent_put {
    my ($self, $user_id, $client_id, $scopes) = @_;
    $self->{consents}{"$user_id\0$client_id"} =
        { user_id => $user_id, client_id => $client_id, scopes => $scopes };
    return;
}

# ---- device authorizations (RFC 8628) ---------------------------------------

sub device_put {
    my ($self, $device_code, $user_code, $rec) = @_;
    my $ucd = _digest($user_code);
    return 0 if grep { $_->{user_code_digest} eq $ucd }
                     values %{ $self->{devices} };
    my $id = _digest($device_code);
    $self->{devices}{$id} = { status => 'pending', poll_interval => 5, %$rec,
                              device_id => $id, user_code_digest => $ucd };
    return 1;
}

sub device_get {
    my ($self, $device_code) = @_;
    my $r = $self->{devices}{ _digest($device_code) } or return undef;
    return { %$r };
}

sub device_get_by_user_code {
    my ($self, $user_code) = @_;
    my $ucd = _digest($user_code);
    my ($r) = grep { $_->{user_code_digest} eq $ucd }
                   values %{ $self->{devices} };
    return $r ? { %$r } : undef;
}

sub device_update {
    my ($self, $id, $set, $expect) = @_;
    my $r = $self->{devices}{$id} or return 0;
    return 0 if defined $expect && ($r->{status} // '') ne $expect;
    $r->{$_} = $set->{$_} for grep { exists $set->{$_} }
        qw(status user_id auth_time acr claims poll_interval last_poll);
    return 1;
}

sub device_delete {
    my ($self, $id) = @_;
    return delete $self->{devices}{$id} ? 1 : 0;
}

# ---- housekeeping ---------------------------------------------------------

sub purge_expired {
    my ($self) = @_;
    my $now = time;
    for my $k (keys %{ $self->{codes} }) {
        delete $self->{codes}{$k}
            if ($self->{codes}{$k}{expires} // 0) < $now;
    }
    for my $k (keys %{ $self->{refresh} }) {
        delete $self->{refresh}{$k}
            if ($self->{refresh}{$k}{expires} // 0) < $now;
    }
    for my $k (keys %{ $self->{devices} }) {
        delete $self->{devices}{$k}
            if ($self->{devices}{$k}{expires} // 0) < $now;
    }
    return;
}

1;
