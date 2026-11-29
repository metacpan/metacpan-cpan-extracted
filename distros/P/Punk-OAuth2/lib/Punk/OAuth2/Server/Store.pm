package Punk::OAuth2::Server::Store;

use 5.010;
use strict;
use warnings;

use Punk::OAuth2;

our $VERSION = '0.09';


1;

__END__

=head1 NAME

Punk::OAuth2::Server::Store - DBI storage for the authorization server

=head1 SYNOPSIS

	use Punk::OAuth2::Server::Store;

	# connect a fresh handle (tables auto-created)
	my $store = Punk::OAuth2::Server::Store->new(
		dsn => 'dbi:SQLite:idp.db', auto_migrate => 1);

	# or wrap a handle you already have
	my $store = Punk::OAuth2::Server::Store->new(dbh => $dbh);

	# register a client (secret is stored as a digest, never in clear)
	$store->client_put({
		client_id     => 'my-app',
		secret        => 'my-secret',
		redirect_uris => ['https://my-app/callback'],
		scopes        => 'read write',
	});

	# hand it to the authorization server
	oauth2_server '/oauth' => {
		issuer => 'https://idp.example.com',
		store  => $store,
		authenticate => 'Auth#require_user',
	};

=head1 DESCRIPTION

The default storage backend for L<Punk::OAuth2::Server>, implemented in
XS over DBI. Every credential - client secret, authorization code,
refresh token - is stored as a base64url SHA-256 digest, never in the
clear. The tables are created for you unless you pass
C<< auto_migrate => 0 >>.

The handle is fork-safe: when the store was opened from a C<dsn> and the
process id changes (a prefork worker), it reconnects automatically, so a
handle is never shared across a fork.

=head1 CONSTRUCTOR

=head2 new

	my $store = Punk::OAuth2::Server::Store->new(
		dsn          => 'dbi:SQLite:idp.db',
		user         => 'me',        # optional
		password     => 'secret',    # optional
		auto_migrate => 1,           # default; runs the schema
	);
	# or
	my $store = Punk::OAuth2::Server::Store->new(dbh => $existing_dbh);

Pass either a C<dsn> (with optional C<user>/C<password>) or an existing
C<dbh>. With a C<dsn> the store remembers how to reconnect after a fork;
a supplied C<dbh> is used as-is (you own its lifecycle).

=head1 METHODS

The authorization server calls these; you rarely call them yourself
except C<client_put> (and the other client operations) for provisioning.

=head2 client_put

	$store->client_put({
		client_id     => 'my-app',
		secret        => 'my-secret',   # omit for a public client
		name          => 'My Application',
		redirect_uris => ['https://my-app/callback'],
		grant_types   => 'authorization_code refresh_token',
		scopes        => 'read write',
		auth_method   => 'basic',       # or 'body'
		public        => 0,
		resources     => ['https://api.example/mcp'],
		subject_type      => 'pairwise',       # or 'public', the default
		sector_identifier => 'app.example',    # optional, pairwise only
		post_logout_redirect_uris => ['https://my-app/logged-out'],
	});

Inserts or replaces a client. C<secret> is digested on the way in; a
client with no secret is public (PKCE still applies).

C<subject_type> is OpenID Connect's: a C<pairwise> client is told a
per-sector identifier for each user rather than the user id.
C<sector_identifier> - a host, or a URL whose host is taken - puts it in
a sector explicitly, which a client whose C<redirect_uris> span hosts
needs; without one, the sector is the host its redirect URIs share. See
L<Punk::OAuth2::Server/"Pairwise subject identifiers">.

C<post_logout_redirect_uris> are where an RP-initiated logout may send the
user afterwards, matched exactly like C<redirect_uris> and stored the same
way (a JSON array). A client that registers none is never redirected after
logout. See L<Punk::OAuth2::Server/"RP-INITIATED LOGOUT">.

C<resources> lists the RFC 8707 resource indicators this client may request a
token for. It is B<deny by default> like C<redirect_uris>: a client that
registers none may request none, and a token is audienced for the resource it
named rather than for the issuer.

C<grant_types> and C<scopes> are enforced, and are B<deny by default> in
the same way C<redirect_uris> is: what is not listed cannot be asked
for. A client with no C<scopes> gets no scope, whatever it puts in the
authorization request. Omitting C<grant_types> registers
C<authorization_code refresh_token>, so C<client_credentials> is
something a client has to be given deliberately. Both are accepted as a
space-separated string (what the column holds), a comma-separated one,
an arrayref, or a JSON array. See
L<Punk::OAuth2::Server/"WHAT A CLIENT MAY ASK FOR">.

=head2 client_get

	my $client = $store->client_get('my-app');
	# { client_id => ..., secret_digest => ..., redirect_uris => '[...]',
	#   scopes => ..., is_public => 0, ... }  or undef

Returns the client row (redirect_uris as the stored JSON array string),
or undef.

=head2 code_put / code_take

	$store->code_put($code, {
		client_id      => 'my-app',
		user_id        => 'alice',
		redirect_uri   => 'https://my-app/callback',
		scope          => 'read',
		nonce          => $nonce,        # OIDC, optional
		auth_time      => $epoch,        # OIDC, when the user logged in
		acr            => $acr,          # OIDC, how
		code_challenge => $s256_challenge,
		expires        => time + 600,
	});

	my $rec = $store->code_take($code);   # returns the record and
	                                      # deletes it (single use)

C<code_put> stores C<sha256($code)> with the bound fields; C<code_take>
returns the record once and removes it, so a code cannot be replayed.

=head2 refresh_put / refresh_take / refresh_rotate / refresh_revoke_family

	$store->refresh_put($token, {
		family_id => $family,   # groups a rotation chain
		client_id => 'my-app',
		user_id   => 'alice',
		scope     => 'read',
		expires   => time + 30*86400,
	});

	my $rec = $store->refresh_take($token);   # look up (does not delete)
	# { family_id, client_id, user_id, scope, expires,
	#   rotated_to, revoked }  or undef

	$store->refresh_rotate($token, $new_digest);  # mark $token consumed
	$store->refresh_revoke_family($family);       # kill the whole chain

Rotation marks the old token with C<rotated_to>; presenting an
already-rotated token is treated as theft and revokes the family.

=head2 consent_get / consent_put

	$store->consent_put('alice', 'my-app', 'read write');
	my $c = $store->consent_get('alice', 'my-app');
	# { user_id, client_id, scopes, ... }  or undef

Records the space-separated set of scopes a user has approved for a
client. The server compares each request with it and asks again for
anything outside it, then records the union; so C<consent_put> replaces
the row, and C<consent_get> must return C<scopes> as it was put.

=head2 device_put / device_get / device_get_by_user_code / device_update / device_delete

	my $ok  = $store->device_put($device_code, $user_code, {
		client_id => 'tv', scope => 'read', resource => undef,
		status => 'pending', poll_interval => 5, expires => time + 600,
	});                                   # 0 if the user code is taken
	my $rec = $store->device_get($device_code);
	my $rec = $store->device_get_by_user_code($user_code);
	# { device_id, client_id, scope, status, user_id, poll_interval,
	#   last_poll, expires, ... }  or undef
	my $n = $store->device_update($rec->{device_id},
	            { status => 'approved', user_id => 'alice' }, 'pending');
	my $n = $store->device_delete($rec->{device_id});

The device authorization grant's records (RFC 8628; see
L<Punk::OAuth2::Server/"DEVICE AUTHORIZATION">). Both codes are stored as
digests, and C<device_id> - the device code's digest - names a record
afterwards. C<device_put> returns 0 when the user code is already live,
and the server draws another. C<device_update> sets any of C<status>,
C<user_id>, C<auth_time>, C<acr>, C<claims>, C<poll_interval> and
C<last_poll>; with a third argument it changes the record only while its
status is still that, and returns the number of records changed.
C<device_delete> returns the number deleted.

=head2 purge_expired

	$store->purge_expired;   # delete expired codes, refresh tokens
	                         # and device authorizations

=head2 migrate

	$store->migrate;   # (re)create the tables; idempotent

=head2 dbh

	my $dbh = $store->dbh;   # the underlying DBI handle

=head1 SCHEMA

C<migrate> (and C<< auto_migrate => 1 >>) creates four tables. The DDL
below is what the shipped store runs; the types are SQLite-friendly and
portable to Postgres. All timestamps are epoch seconds (C<INTEGER>), and
every credential column holds a base64url SHA-256 B<digest>, never a raw
value.

	CREATE TABLE oauth2_clients (
	    client_id      TEXT PRIMARY KEY,
	    secret_digest  TEXT,            -- NULL for a public client
	    name           TEXT,
	    redirect_uris  TEXT,            -- JSON array of exact URIs
	    grant_types    TEXT,            -- space-separated
	    scopes         TEXT,            -- space-separated
	    auth_method    TEXT,            -- 'basic' or 'body'
	    is_public      INTEGER DEFAULT 0,
	    created        INTEGER,
	    resources      TEXT,             -- RFC 8707, space-separated or JSON
	    subject_type   TEXT,             -- OIDC: 'public' (NULL) or 'pairwise'
	    sector_identifier TEXT,          -- OIDC: pairwise sector, optional
	    post_logout_redirect_uris TEXT   -- OIDC logout: JSON array
	);

	CREATE TABLE oauth2_codes (
	    code_digest    TEXT PRIMARY KEY,  -- sha256(authorization code)
	    client_id      TEXT,
	    user_id        TEXT,
	    redirect_uri   TEXT,
	    scope          TEXT,
	    nonce          TEXT,              -- OIDC, may be NULL
	    code_challenge TEXT,             -- PKCE S256 challenge
	    resource       TEXT,             -- RFC 8707, what the code is for
	    claims         TEXT,             -- the claims hook's, as JSON
	    auth_time      INTEGER,          -- OIDC: when the user logged in
	    acr            TEXT,             -- OIDC: how
	    expires        INTEGER
	);

	CREATE TABLE oauth2_refresh (
	    token_digest   TEXT PRIMARY KEY,  -- sha256(refresh token)
	    family_id      TEXT,              -- groups a rotation chain
	    client_id      TEXT,
	    user_id        TEXT,
	    scope          TEXT,
	    resource       TEXT,              -- carried so a rotation cannot
	                                      -- widen the audience
	    claims         TEXT,              -- carried for the same reason
	    expires        INTEGER,
	    rotated_to     TEXT,              -- set once the token is rotated
	    revoked        INTEGER DEFAULT 0
	);

	CREATE TABLE oauth2_devices (
	    device_digest    TEXT PRIMARY KEY,  -- sha256(device_code)
	    user_code_digest TEXT UNIQUE,       -- sha256(user_code)
	    client_id        TEXT,
	    scope            TEXT,
	    resource         TEXT,
	    status           TEXT,              -- pending, approved, denied
	    user_id          TEXT,              -- who approved it
	    auth_time        INTEGER,
	    acr              TEXT,
	    claims           TEXT,              -- the claims hook's, as JSON
	    poll_interval    INTEGER,           -- grows on slow_down
	    last_poll        INTEGER,
	    expires          INTEGER
	);

	CREATE TABLE oauth2_consents (
	    user_id        TEXT,
	    client_id      TEXT,
	    scopes         TEXT,
	    created        INTEGER,
	    PRIMARY KEY (user_id, client_id)
	);

A database created by an earlier version gains the newer columns through
C<ALTER TABLE> when C<migrate> runs, which C<new> does unless
C<< auto_migrate => 0 >>.

A row's life cycle mirrors the L</METHODS>: C<oauth2_codes> rows are
inserted by C<code_put> and deleted by C<code_take> (single use);
C<oauth2_refresh> rows are inserted by C<refresh_put>, stamped with
C<rotated_to> by C<refresh_rotate>, and flipped C<revoked> by
C<refresh_revoke_family>; C<purge_expired> removes any code or refresh
row past its C<expires>.

=head1 CREATING YOUR OWN STORE

The C<store> passed to C<oauth2_server> is any object implementing the
contract below - a Redis store, an ORM-backed store, an in-memory store
for tests. The authorization server only ever calls these methods.

=head2 The digest convention

The server checks a client secret by comparing
C<base64url(sha256($presented_secret))> against the C<secret_digest> you
return from C<client_get>. So store client secrets - and, for safety,
codes and refresh tokens - as that same digest:

	use Crypt::JWS qw(sha256 b64url);
	sub digest { b64url(sha256($_[0])) }

=head2 The method contract

=over 4

=item client_get($client_id)

Return a hashref with C<client_id>, C<secret_digest> (the base64url
sha256 of the secret, or undef/empty for a public client),
C<redirect_uris> (an arrayref B<or> a JSON array string - both are
accepted), C<grant_types> and C<scopes>, or undef if unknown.

C<grant_types> and C<scopes> are authorization decisions, not
bookkeeping: the server refuses a grant or a scope that is not in them,
and a row that omits them permits nothing. A store that drops those two
fields on the way out will register clients that cannot do anything.
C<is_public> is read too, and keeps a public client out of the
C<client_credentials> grant even if it is registered for it.

So are C<resources>, C<subject_type>, C<sector_identifier> and
C<post_logout_redirect_uris> (an arrayref or a JSON array string), and the
same warning applies with more force: a store that drops
C<subject_type> turns every pairwise client into a public one, and its
users' real ids are handed to every relying party. Nothing in the server
can notice that, because a row without the field looks exactly like a
public client's.

=item code_put($code, \%rec) / code_take($code)

Store the record under a digest of the raw C<$code>. C<code_take> must
return it B<once> and then make it unavailable (single use). The record
carries C<client_id>, C<user_id>, C<redirect_uri>, C<scope>, C<nonce>,
C<code_challenge>, C<expires>, and when set C<resource>, C<claims>,
C<auth_time> and C<acr>. Return every field: one that is dropped is
missing from the tokens minted from the code - an id_token without the
C<auth_time> the client asked for with C<max_age>, say.

=item refresh_put($token, \%rec) / refresh_take($token)

Store under a digest of the raw C<$token>. C<refresh_take> returns the
record (with C<family_id>, C<client_id>, C<user_id>, C<scope>,
C<expires>, C<rotated_to>, C<revoked>) or undef; it does not delete.

=item refresh_rotate($token, $new_digest)

Mark the record for C<$token> as consumed by setting its C<rotated_to>
to the (already digested) C<$new_digest>. A later C<refresh_take> that
finds a non-empty C<rotated_to> signals reuse.

=item refresh_revoke_family($family_id)

Set C<revoked> on every refresh record sharing C<family_id>.

=item consent_get($user_id, $client_id) / consent_put($user_id, $client_id, $scopes)

Fetch/record a user's consent for a client: a hashref with C<scopes>,
the space-separated set approved, or undef. C<consent_put> replaces what
is recorded; the server passes it the union of old and new.

=item device_put, device_get, device_get_by_user_code, device_update, device_delete

Only with the server's C<device> option, which croaks at construction on a
store without them. Two rules carry the security of the grant, and a store
that breaks either reopens a race the server closes:
C<device_update> with an expected status must change the record B<only>
while it has that status, and say how many it changed - that is what stops
two users approving one code; and C<device_delete> must say how many it
deleted, 1 for exactly one caller - that is what stops two polls both
redeeming one approval. C<device_get_by_user_code> looks up by the user
code the server passes, already normalized.

=item purge_expired()

Delete expired codes, refresh tokens and device authorizations.

=back

=head2 A complete in-memory store

This is a working example (the one the test suite runs against the real
server). Swap the hashes for your backend of choice:

	package My::MemStore;
	use Crypt::JWS qw(sha256 b64url);
	sub _digest { b64url(sha256($_[0])) }

	sub new { 
		bless { 
			clients=>{},
			codes=>{},
			refresh=>{},
	    	consents=>{} 
		}, shift 
	}

	sub client_put {
		my ($self, $c) = @_;
		$self->{clients}{ $c->{client_id} } = {
			client_id     => $c->{client_id},
			secret_digest => (length($c->{secret} // ''))
			    ? _digest($c->{secret}) : undef,
			redirect_uris => $c->{redirect_uris} // [],
			grant_types   => $c->{grant_types}
			    // 'authorization_code refresh_token',
			scopes        => $c->{scopes},
			is_public     => $c->{public} ? 1 : 0,
			resources     => $c->{resources},
			subject_type      => $c->{subject_type},
			sector_identifier => $c->{sector_identifier},
			post_logout_redirect_uris =>
			    $c->{post_logout_redirect_uris},
		};
	}
	sub client_get {
		my ($self, $id) = @_;
		my $c = $self->{clients}{$id} or return undef;
		return { %$c };
	}

	sub code_put  { $_[0]{codes}{ _digest($_[1]) } = { %{ $_[2] } } }
	sub code_take { delete $_[0]{codes}{ _digest($_[1]) } }

	sub refresh_put {
		my ($self, $token, $rec) = @_;
		$self->{refresh}{ _digest($token) } =
			{ %$rec, revoked => 0, rotated_to => undef };
	}
	sub refresh_take {
		my $r = $_[0]{refresh}{ _digest($_[1]) } or return undef;
		return { %$r };
	}
	sub refresh_rotate {
		my ($self, $token, $new) = @_;
		my $r = $self->{refresh}{ _digest($token) } or return;
		$r->{rotated_to} = $new;
	}
	sub refresh_revoke_family {
		my ($self, $fam) = @_;
		($_->{family_id} // '') eq $fam and $_->{revoked} = 1
			for values %{ $self->{refresh} };
	}

	sub consent_get { $_[0]{consents}{"$_[1]\0$_[2]"} }
	sub consent_put {
		$_[0]{consents}{"$_[1]\0$_[2]"} =
			{ user_id => $_[1], client_id => $_[2], scopes => $_[3] };
	}
	# t/lib/MemStore.pm in the distribution adds the device_* methods
	sub purge_expired { }   # no-op for the demo

Then: C<< oauth2_server '/oauth' => { ..., store => My::MemStore->new } >>.

=head1 AUTHOR

LNATION, C<< <email at lnation.org> >>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION <email@lnation.org>.

This is free software, licensed under:

	The Artistic License 2.0 (GPL Compatible)

=cut
