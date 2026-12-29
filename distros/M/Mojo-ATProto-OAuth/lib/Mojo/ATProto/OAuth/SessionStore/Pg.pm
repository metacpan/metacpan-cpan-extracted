package
    Mojo::ATProto::OAuth::SessionStore::Pg;
use Mojo::Base 'Mojo::ATProto::OAuth::SessionStore', -signatures;
use Mojo::Loader  qw/load_class/;
use Mojo::JSON    qw/encode_json decode_json/;
use Mojo::Promise qw//;
use Scalar::Util  qw/weaken/;

use constant LOCK_QUERY => 'SELECT pg_advisory_xact_lock(hashtext(?), hashtext(?))';

# Mojo::Pg is an optional prerequisite of this distribution (see
# dist.ini's RuntimeRecommends) - only consumers who actually load this
# class need it installed. Fail loudly and specifically here at compile
# time, rather than with Perl's own bare "Can't locate Mojo/Pg.pm" once
# something below tries to call it.
BEGIN {
    my $e = load_class('Mojo::Pg');
    if ($e) {
        my $reason = ref($e) ? "$e" : 'module not found in @INC';
        die "Mojo::ATProto::OAuth::SessionStore::Pg requires the optional 'Mojo::Pg' module, which is not installed ($reason).\n"
          . "Install it separately, e.g.: cpanm Mojo::Pg\n";
    }
}

# A connection and the transaction on it that holds an advisory lock.
# Mojo::Pg puts a connection's handle back in its pool as soon as the
# connection object is destroyed, even with a transaction still open, and
# Mojo::Pg::Transaction only has a weak reference to that object. Keeping
# both here makes sure that the transaction always ends first.
package
    Mojo::ATProto::OAuth::SessionStore::Pg::Lock {
    use Mojo::Base -base, -signatures;
    use feature 'try';

    has [qw/db tx pid/] => undef;

    # Ends the transaction, then lets go of the connection. Nothing is
    # written in the transaction, so a commit is right after a failure
    # too. If the commit fails, the state of the transaction is unknown,
    # and disconnecting keeps the handle out of the pool.
    sub release($self) {
        my ($db, $tx) = delete(@{$self}{qw/db tx/});
        return unless $tx;
        return $self->_detach($db, $tx) if $self->pid != $$;
        try {
            $tx->commit;
        } catch($ex) {
            try { $db->disconnect } catch($ignored) { }
            die $ex;
        }
        return;
    }

    # For a forked child, which shares the connection with its parent. Lets
    # go of both without sending anything to the server or putting the
    # handle in the child's pool, because the parent still uses them.
    # Mojo::Pg::Transaction rolls back when it is destroyed, unless its
    # rollback flag is gone.
    sub _detach($self, $db, $tx) {
        delete($tx->{rollback});
        $db->pg(undef) if $db;
        return;
    }

    # Releases a lock whose query may still be under way. It is cancelled
    # first, because ending the transaction would otherwise block until
    # the lock is granted. Without a query to cancel, pg_cancel only
    # raises an error. A forked child must not cancel its parent's query.
    sub abandon($self) {
        try { $self->db->dbh->pg_cancel if $self->pid == $$ } catch($ignored) { }
        try { $self->release } catch($ignored) { }
        return;
    }

    # Only has something left to release if the code died, its promise
    # chain was dropped, or the process exits, possibly while the lock
    # query is still waiting.
    sub DESTROY($self) {
        local $@;
        $self->abandon if $self->tx;
        return;
    }
}

has 'pg' => undef;

sub new {
    my $self = shift->SUPER::new(pg => Mojo::Pg->new(@_));
    $self->pg->auto_migrate(1)->migrations->name('sessionstore')->from_data;
    return $self;
}

#-- add after this line

sub get_auth_request($self, $state) {
    my $row = $self->pg->db->select('auth_requests', undef, {state => $state})->expand->hash;
    die "no auth request found for state\n" unless defined $row;
    return $self->_auth_request_from_row($row);
}

sub get_auth_request_p($self, $state) {
    return $self->_reject_on_die(sub {
        return $self->pg->db->select_p('auth_requests', undef, {state => $state})->then(sub($results) {
            my $row = $results->expand->hash;
            die "no auth request found for state\n" unless defined $row;
            return $self->_auth_request_from_row($row);
        });
    });
}

sub save_auth_request($self, $info) {
    $self->pg->db->insert('auth_requests', $self->_row_from_auth_request($info));
    return;
}

sub save_auth_request_p($self, $info) {
    return $self->_reject_on_die(sub {
        return $self->pg->db->insert_p('auth_requests', $self->_row_from_auth_request($info))->then(sub { return });
    });
}

sub delete_auth_request($self, $state) {
    $self->pg->db->delete('auth_requests', {state => $state});
    return;
}

sub delete_auth_request_p($self, $state) {
    return $self->_reject_on_die(sub {
        return $self->pg->db->delete_p('auth_requests', {state => $state})->then(sub { return });
    });
}

sub get_session($self, $account_did, $session_id) {
    my $row = $self->pg->db->select('sessions', undef, {account_did => $account_did, session_id => $session_id})->hash;
    die "no session found for did/session_id\n" unless defined $row;
    return $self->_session_from_row($row);
}

sub get_session_p($self, $account_did, $session_id) {
    return $self->_reject_on_die(sub {
        return $self->pg->db->select_p('sessions', undef, {account_did => $account_did, session_id => $session_id})->then(sub($results) {
            my $row = $results->hash;
            die "no session found for did/session_id\n" unless defined $row;
            return $self->_session_from_row($row);
        });
    });
}

# save_session must be an upsert keyed on (account_did, session_id) - both
# an ordinary login and a scope-upgrade callback may call this on what's
# already an existing row. Postgres's native ON CONFLICT DO UPDATE handles
# this in one statement.
sub save_session($self, $session_data) {
    my ($row, $update) = $self->_session_upsert_args($session_data);
    $self->pg->db->insert('sessions', $row, {on_conflict => [['account_did', 'session_id'] => $update]});
    return;
}

sub save_session_p($self, $session_data) {
    return $self->_reject_on_die(sub {
        my ($row, $update) = $self->_session_upsert_args($session_data);
        return $self->pg->db->insert_p('sessions', $row, {on_conflict => [['account_did', 'session_id'] => $update]})->then(sub { return });
    });
}

sub delete_session($self, $account_did, $session_id) {
    $self->pg->db->delete('sessions', {account_did => $account_did, session_id => $session_id});
    return;
}

sub delete_session_p($self, $account_did, $session_id) {
    return $self->_reject_on_die(sub {
        return $self->pg->db->delete_p('sessions', {account_did => $account_did, session_id => $session_id})->then(sub { return });
    });
}

# Updates only the given fields of an existing session - a caller that
# only learned a new DPoP nonce must not write back the tokens it read
# earlier, which another process may have rotated since.
sub update_session($self, $account_did, $session_id, $fields) {
    my $set = $self->_validated_session_update($fields);
    my $rows = $self->pg->db->update('sessions', $set, {account_did => $account_did, session_id => $session_id})->rows;
    die "no session found for did/session_id\n" unless $rows;
    return;
}

sub update_session_p($self, $account_did, $session_id, $fields) {
    return $self->_reject_on_die(sub {
        my $set = $self->_validated_session_update($fields);
        return $self->pg->db->update_p('sessions', $set, {account_did => $account_did, session_id => $session_id})->then(sub($results) {
            die "no session found for did/session_id\n" unless $results->rows;
            return;
        });
    });
}

# Serializes $code per (account_did, session_id) across every process
# sharing this database, using a transaction-scoped advisory lock on a
# dedicated connection. An advisory lock rather than SELECT ... FOR
# UPDATE on the row itself, because $code writes through this store's
# ordinary methods on a *different* pooled connection, which a row lock
# held here would block - deadlocking the caller against itself. The
# lock is released when the transaction ends (see the Lock class at the
# top of this file), or when the connection dies.
# hashtext() collisions between two different sessions only cause
# unnecessary waiting, never a missed lock.
sub lock_session($self, $account_did, $session_id, $code) {
    my $db   = $self->pg->db;
    my $lock = Mojo::ATProto::OAuth::SessionStore::Pg::Lock->new(db => $db, tx => $db->begin, pid => $$);
    $db->query(LOCK_QUERY, $account_did, $session_id);
    my $result = $code->($self->get_session($account_did, $session_id));
    $lock->release;
    return $result;
}

# $lock is declared outside the code references so that it keeps the
# lock's connection, and not only its transaction, until the chain has
# settled or is dropped. Without that the connection would go back to the
# pool while it holds the lock, and the next query or lock_session_p in
# this process could end up inside the lock's transaction, or end it.
#
# While the lock query is under way its connection holds the callback,
# and through it this whole chain, so $lock's reference to the connection
# has to be weak until then: the event loop keeps it alive.
sub lock_session_p($self, $account_did, $session_id, $code) {
    my $lock;
    return $self->_reject_on_die(sub {
        my $locked = Mojo::Promise->new;
        my $db     = $self->pg->db;
        $lock = Mojo::ATProto::OAuth::SessionStore::Pg::Lock->new(db => $db, tx => $db->begin, pid => $$);
        $db->query(LOCK_QUERY, $account_did, $session_id, sub ($db, $err, $results) {
            # Already destroyed if the process is exiting.
            return unless $lock;
            $lock->db($db);
            # Mojo::Pg only leaves out the results when the connection is
            # being destroyed before the server answered.
            $lock->abandon unless $results;
            return $err ? $locked->reject($err) : $locked->resolve;
        });
        weaken($lock->{db});
        return $locked;
    })
        ->then(sub { return $self->get_session_p($account_did, $session_id) })
        ->then($code)
        ->finally(sub { $lock->release if $lock; return });
}

sub _session_upsert_args($self, $session_data) {
    my $row    = $self->_row_from_session($session_data);
    my $update = {%$row};
    delete @{$update}{qw/account_did session_id/};
    return ($row, $update);
}

sub _row_from_auth_request($self, $info) {
    return {
        state                            => $info->{state},
        account_did                      => $info->{account_did},
        handle                           => $info->{handle},
        host_url                         => $info->{host_url},
        auth_server_url                  => $info->{auth_server_url},
        auth_server_token_endpoint       => $info->{auth_server_token_endpoint},
        auth_server_revocation_endpoint  => $info->{auth_server_revocation_endpoint},
        scopes                           => $self->_encode_scopes($info->{scopes}),
        request_uri                      => $info->{request_uri},
        pkce_verifier                    => $info->{pkce_verifier},
        dpop_authserver_nonce            => $info->{dpop_authserver_nonce},
        dpop_private_key_pem             => $info->{dpop_private_key_pem},
        upgrade_session_id               => $info->{upgrade_session_id},
        client_state                     => $self->_encode_json($info->{client_state}),
        extra                            => $self->_encode_json($info->{extra}),
    };
}

# client_state/extra come back already-decoded to Perl values by
# ->expand (called on the results object in get_auth_request(_p) above) -
# a JSONB column decodes to undef on its own when the stored value is
# SQL NULL, so no manual decode step is needed here.
sub _auth_request_from_row($self, $row) {
    return {
        state                            => $row->{state},
        account_did                      => $row->{account_did},
        handle                           => $row->{handle},
        host_url                         => $row->{host_url},
        auth_server_url                  => $row->{auth_server_url},
        auth_server_token_endpoint       => $row->{auth_server_token_endpoint},
        auth_server_revocation_endpoint  => $row->{auth_server_revocation_endpoint},
        scopes                           => $self->_decode_scopes($row->{scopes}),
        request_uri                      => $row->{request_uri},
        pkce_verifier                    => $row->{pkce_verifier},
        dpop_authserver_nonce            => $row->{dpop_authserver_nonce},
        dpop_private_key_pem             => $row->{dpop_private_key_pem},
        upgrade_session_id               => $row->{upgrade_session_id},
        client_state                     => $row->{client_state},
        extra                            => $row->{extra},
    };
}

# client_state/extra deliberately omitted - Mojo::ATProto::OAuth never
# reads them back off a persisted session, only off an auth request (see
# oauth-store-interface memory).
sub _row_from_session($self, $session_data) {
    return {
        account_did                      => $session_data->{account_did},
        session_id                       => $session_data->{session_id},
        handle                           => $session_data->{handle},
        host_url                         => $session_data->{host_url},
        auth_server_url                  => $session_data->{auth_server_url},
        auth_server_token_endpoint       => $session_data->{auth_server_token_endpoint},
        auth_server_revocation_endpoint  => $session_data->{auth_server_revocation_endpoint},
        scopes                           => $self->_encode_scopes($session_data->{scopes}),
        access_token                     => $session_data->{access_token},
        refresh_token                    => $session_data->{refresh_token},
        dpop_authserver_nonce            => $session_data->{dpop_authserver_nonce},
        dpop_host_nonce                  => $session_data->{dpop_host_nonce},
        dpop_private_key_pem             => $session_data->{dpop_private_key_pem},
    };
}

sub _session_from_row($self, $row) {
    return {
        account_did                      => $row->{account_did},
        session_id                       => $row->{session_id},
        handle                           => $row->{handle},
        host_url                         => $row->{host_url},
        auth_server_url                  => $row->{auth_server_url},
        auth_server_token_endpoint       => $row->{auth_server_token_endpoint},
        auth_server_revocation_endpoint  => $row->{auth_server_revocation_endpoint},
        scopes                           => $self->_decode_scopes($row->{scopes}),
        access_token                     => $row->{access_token},
        refresh_token                    => $row->{refresh_token},
        dpop_authserver_nonce            => $row->{dpop_authserver_nonce},
        dpop_host_nonce                  => $row->{dpop_host_nonce},
        dpop_private_key_pem             => $row->{dpop_private_key_pem},
    };
}

sub _encode_scopes($self, $scopes) {
    return join(' ', @{$scopes // []});
}

sub _decode_scopes($self, $text) {
    return [split(/ /, $text // '')];
}

# Wraps a defined value for Mojo::Pg's -json bind-type handling, so it's
# stored as real JSONB rather than a plain TEXT column. undef stays plain
# undef (real SQL NULL), not JSON's 'null' text.
sub _encode_json($self, $value) {
    return defined($value) ? {-json => $value} : undef;
}

1;

=head1 NAME

Mojo::ATProto::OAuth::SessionStore::Pg - Postgres-backed session store for Mojo::ATProto::OAuth

=head1 SYNOPSIS

    my $oauth = Mojo::ATProto::OAuth->new(..., store => [Pg => 'postgresql://user:pass@host/dbname']);

=head1 DESCRIPTION

Implements the full store interface described in L<Mojo::ATProto::OAuth/THE STORE INTERFACE> on top of L<Mojo::Pg>. Constructor arguments are passed straight to C<< Mojo::Pg->new >>; the schema is created and migrated automatically.

=head2 Session locking

C<lock_session>/C<lock_session_p> (which L<Mojo::ATProto::OAuth/refresh_tokens> runs under) take a transaction-scoped advisory lock (C<pg_advisory_xact_lock>) keyed on the session's C<(account_did, session_id)>, on a dedicated connection. That lock excludes every other process using the same database, waits without polling (the async form doesn't block the event loop while it waits), and is released when the code finishes, fails, or the connection drops. It doesn't lock the C<sessions> row itself, so ordinary reads and writes of the session carry on while it's held.

The locking connection sits idle in a transaction while the lock is held (for the length of one auth-server round trip), so a server-side C<idle_in_transaction_session_timeout> shorter than that will abort the refresh, and each concurrently held lock uses one connection from the pool.

=head1 ATTRIBUTES

=head2 pg

The underlying L<Mojo::Pg> instance.

=head1 SEE ALSO

L<Mojo::ATProto::OAuth>, L<Mojo::ATProto::OAuth::SessionStore::SQLite>

=cut

__DATA__
@@ sessionstore

-- 1 up
CREATE TABLE auth_requests (
    state                            TEXT PRIMARY KEY,
    account_did                      TEXT,
    handle                           TEXT,
    host_url                         TEXT,
    auth_server_url                  TEXT NOT NULL,
    auth_server_token_endpoint       TEXT NOT NULL,
    auth_server_revocation_endpoint  TEXT,
    scopes                           TEXT NOT NULL,
    request_uri                      TEXT NOT NULL,
    pkce_verifier                    TEXT NOT NULL,
    dpop_authserver_nonce            TEXT,
    dpop_private_key_pem             TEXT NOT NULL,
    upgrade_session_id               TEXT,
    client_state                     JSONB,
    extra                            JSONB
);

CREATE TABLE sessions (
    account_did                      TEXT NOT NULL,
    session_id                       TEXT NOT NULL,
    handle                           TEXT,
    host_url                         TEXT,
    auth_server_url                  TEXT NOT NULL,
    auth_server_token_endpoint       TEXT NOT NULL,
    auth_server_revocation_endpoint  TEXT,
    scopes                           TEXT NOT NULL,
    access_token                     TEXT NOT NULL,
    refresh_token                    TEXT,
    dpop_authserver_nonce            TEXT,
    dpop_host_nonce                  TEXT,
    dpop_private_key_pem             TEXT NOT NULL,
    PRIMARY KEY (account_did, session_id)
);

-- 1 down
DROP TABLE sessions;
DROP TABLE auth_requests;
