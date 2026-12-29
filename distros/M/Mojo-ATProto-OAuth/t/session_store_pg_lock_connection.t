use Test2::V0;
use feature 'signatures';
no warnings 'experimental::signatures';

use lib 't/lib';
use Mojo::IOLoop         qw//;
use Mojo::Loader         qw/load_class/;
use Mojo::Promise        qw//;
use POSIX                qw//;
use SessionStoreContract qw/session_fixture/;

# lock_session(_p) holds its lock in a transaction on a connection of its
# own. That connection's database handle must never be in Mojo::Pg's pool
# while the transaction is open. This runs the real Mojo::Pg classes on
# fake database handles, so it needs no Postgres server.
plan skip_all => 'Mojo::Pg is not installed' if load_class('Mojo::Pg');

my $e = load_class('Mojo::ATProto::OAuth::SessionStore::Pg');
die $e if $e;

# What the fake server knows: the session IDs that have a row, who holds
# and who waits for each lock, the errors to raise (by step), and which
# updates ran inside a transaction. @commands has what was sent outside of
# queries, with the handle it was sent on.
my (%rows, %holder, @waiting, %fail, @updates, @commands);

# A database handle, with only what Mojo::Pg and the store use. A pipe
# stands in for the server's socket: it becomes readable once the answer
# to a non-blocking query is there.
package FakeHandle {
    use Mojo::Base -base, -signatures;

    sub connect($class, @) {
        pipe(my $read, my $write) or die 'no pipe: ', $!, "\n";
        return $class->new(Active => 1, read => $read, write => $write, pg_socket => fileno($read));
    }

    sub ping($self)        { return $self->{Active} }
    sub errstr($self)      { return $self->{error} }
    sub pg_notifies($self) { return undef }
    sub pg_ready($self)    { return $self->{answered} }

    sub prepare_cached($self, $sql, @) { return FakeStatement->new(handle => $self, sql => $sql) }

    sub begin_work($self) {
        die "Already in a transaction\n" if $self->{open};
        $self->{open} = 1;
    }

    sub commit($self) {
        push(@commands, [commit => $self]);
        die $fail{commit} if $fail{commit};
        $self->end_transaction;
    }

    sub rollback($self) {
        push(@commands, [rollback => $self]);
        $self->end_transaction;
    }

    sub disconnect($self) {
        push(@commands, [disconnect => $self]);
        $self->{Active} = 0;
        $self->end_transaction;
    }

    # As on a real server, where this would block until the lock is granted.
    sub end_transaction($self) {
        die "a query is still under way\n" if grep { $_->{handle} == $self } @waiting;
        $self->{open} = 0;
        delete(@holder{grep { $holder{$_} == $self } keys(%holder)});
        for my $waiter (splice(@waiting)) {
            $waiter->{handle}->lock($waiter->{session_id});
        }
    }

    sub lock($self, $session_id) {
        return push(@waiting, {handle => $self, session_id => $session_id}) if $holder{$session_id};
        $holder{$session_id} = $self;
        $self->answer;
    }

    sub answer($self, $error = undef) {
        @{$self}{qw/answered error/} = (1, $error);
        syswrite($self->{write}, '.');
    }

    sub pg_result($self) {
        sysread($self->{read}, my $byte, 1);
        $self->{answered} = 0;
        return defined($self->{error}) ? undef : 1;
    }

    sub pg_cancel($self) {
        push(@commands, [cancel => $self]);
        @waiting = grep { $_->{handle} != $self } @waiting;
        return 1;
    }
}

package FakeStatement {
    use Mojo::Base -base, -signatures;

    sub bind_param($self, $index, $value, @) { $self->{params}->[$index - 1] = $value }
    sub finish($self)                        { return }
    sub rows($self)                          { return 1 }
    sub fetchrow_hashref($self)              { return delete($self->{row}) }

    sub execute($self) {
        my $handle = $self->{handle};
        if ($self->{sql} =~ /pg_advisory_xact_lock/) {
            die $fail{send} if $fail{send};
            return $handle->answer($fail{lock}) if $fail{lock};
            $handle->lock($self->{params}->[1]);
            return 1;
        }
        if ($self->{sql} =~ /^UPDATE/) {
            push(@updates, $handle->{open} ? 'inside a transaction' : 'on its own');
        }
        else {
            my ($session_id) = grep { $rows{$_} } @{$self->{params}};
            $self->{row} = {%{$rows{$session_id}}} if defined($session_id);
        }
        $handle->answer;
        return 1;
    }
}

# Counts the connection objects that are alive.
my $live = 0;

package CountedDatabase {
    use Mojo::Base 'Mojo::Pg::Database', -signatures;
    sub new($class, @args) { $live++; return $class->SUPER::new(@args) }
    sub DESTROY($self)     { $live--; $self->SUPER::DESTROY }
}

package main;

# Every handle that went back to the pool with its transaction open.
my @returned_open;
{
    no warnings 'redefine';
    *DBI::connect = sub (@) { return FakeHandle->connect };
    my $enqueue = \&Mojo::Pg::_enqueue;
    *Mojo::Pg::_enqueue = sub ($pg, $handle) {
        push(@returned_open, $handle) if $handle->{Active} && $handle->{open};
        return $pg->$enqueue($handle);
    };
}

my $DID = session_fixture()->{account_did};

sub fresh_store($max_connections) {
    %fail = %holder = ();
    @waiting = @updates = @commands = @returned_open = ();
    %rows  = map { $_ => {%{session_fixture(session_id => $_)}, scopes => 'atproto'} } qw/one two three/;
    my $store = Mojo::ATProto::OAuth::SessionStore::Pg->new('postgresql://fake.example/fake');
    $store->pg->auto_migrate(0)->max_connections($max_connections)->database_class('CountedDatabase');
    return $store;
}

# Waits for $promise and returns its error, or undef. Get the promise in a
# statement of its own first: Perl frees the temporary values of a call
# only at the end of the statement, and those can keep a connection alive.
sub error_of($promise) {
    my $err;
    $promise->then(sub { return }, sub ($ex) { $err = $ex; return })->wait;
    return $err;
}

# Runs $code in a forked child and returns the string it returns.
sub in_child($code) {
    pipe(my $read, my $write) or die 'no pipe: ', $!, "\n";
    my $pid = fork() // die 'cannot fork: ', $!, "\n";
    if (!$pid) {
        my $result = eval { $code->() } // 'died: ' . $@;
        syswrite($write, $result);
        POSIX::_exit(0);
    }
    close($write);
    my $result = do { local $/; <$read> };
    waitpid($pid, 0);
    return $result;
}

sub pool_ok($name = 'once settled') {
    is(scalar(@returned_open), 0, $name . ': no handle was pooled with its transaction open');
    is([keys(%holder)], [], $name . ': no lock is held');
    is($live, 0, $name . ': every connection object was freed');
}

for my $max_connections (1, 5) {
    my $with = ' (max_connections ' . $max_connections . ')';

    subtest 'other locks and writes leave a held lock alone' . $with => sub {
        my $store = fresh_store($max_connections);
        my ($holder, @errors, @held);

        # What other parts of the application may do while session one is
        # locked. The short wait lets the lock query's connection object go
        # out of scope, if nothing but the query kept it.
        my $interfere = sub ($other) {
            $holder //= $holder{one};
            return Mojo::Promise->timer(0.01)->then(sub {
                return $store->update_session_p($DID, 'one', {refresh_token => 'fake-refresh-2'});
            })->then(sub {
                return $store->lock_session_p($DID, $other, sub ($current) { return });
            })->catch(sub ($ex) {
                push(@errors, $ex);
                return;
            })->then(sub {
                push(@held, defined($holder) && ($holder{one} // 0) == $holder ? 'held' : 'lost');
                return;
            });
        };

        my $get_session_p = $store->can('get_session_p');
        no warnings qw/redefine once/;
        local *Mojo::ATProto::OAuth::SessionStore::Pg::get_session_p = sub ($self, @key) {
            return $self->$get_session_p(@key) unless $key[1] eq 'one';
            return $interfere->('two')->then(sub { return $self->$get_session_p(@key) });
        };

        my $promise = $store->lock_session_p($DID, 'one', sub ($current) { return $interfere->('three') });
        my $err     = error_of($promise);
        is($err, undef, 'the first lock succeeded');
        is(\@errors, [], 'so did everything else');
        is(\@held, ['held', 'held'], 'the same handle kept the lock, during the session read and until the end of the code');
        is(\@updates, ['on its own', 'on its own'], 'no write ran inside the lock\'s transaction');
        pool_ok();
    };

    my @failures = (
        {name => 'the lock query cannot be sent', fail => {send => "send failed\n"},   error => qr/^send failed/,   ran => 0},
        {name => 'the lock query fails',          fail => {lock => "lock failed\n"},   error => qr/^lock failed$/,  ran => 0},
        {name => 'the session does not exist',    session_id => 'missing',             error => qr/^no session found/, ran => 0},
        {name => 'the code dies',                 code => sub { die "code died\n" },   error => qr/^code died$/,    ran => 1},
        {name => 'the code rejects',              code => sub { return Mojo::Promise->reject("code rejected\n") }, error => qr/^code rejected$/, ran => 1, async_only => 1},
        {name => 'the commit fails',              fail => {commit => "commit failed\n"}, error => qr/^commit failed$/, ran => 1},
    );
    for my $case (@failures) {
        for my $method ('lock_session_p', $case->{async_only} ? () : ('lock_session')) {
            next if $method eq 'lock_session' && $case->{fail}->{lock};
            subtest $method . ' when ' . $case->{name} . $with => sub {
                my $store = fresh_store($max_connections);
                %fail = %{$case->{fail} // {}};
                my $ran  = 0;
                my @args = ($DID, $case->{session_id} // 'one', sub ($current) {
                    $ran++;
                    return $case->{code} ? $case->{code}->() : undef;
                });
                my $promise;
                my $err = dies { $promise = $store->$method(@args) };
                $err = error_of($promise) if $method eq 'lock_session_p';
                like($err, $case->{error}, 'the error reached the caller');
                is($ran, $case->{ran}, 'the code ran only if it should have');
                pool_ok();
            };
        }
    }

    subtest 'the chain is dropped while the code is running' . $with => sub {
        my $store   = fresh_store($max_connections);
        my $pending = Mojo::Promise->new;
        my $started = Mojo::Promise->new;
        $store->lock_session_p($DID, 'one', sub ($current) { $started->resolve; return $pending });
        $started->wait;
        Mojo::Promise->timer(0)->wait;
        ok($holder{one}, 'the lock is held while the code runs');
        undef($pending);
        pool_ok('once dropped');
    };

    subtest 'the event loop is reset while the lock query waits' . $with => sub {
        my $store = fresh_store($max_connections);
        my $other = FakeHandle->connect;
        $holder{one} = $other;
        $store->lock_session_p($DID, 'one', sub ($current) { return });
        is(scalar(@waiting), 1, 'the lock query is waiting');
        Mojo::IOLoop->reset;
        is(scalar(@waiting), 0, 'the lock query was cancelled');
        is($holder{one}, $other, 'the lock is still held by the other handle');
        delete($holder{one});
        pool_ok('once reset');
    };

    # Uses the store in a forked child, then drops the parent's promise
    # chain there. Says what the child did with the parent's connection.
    my $child_report = sub ($store, $handle, $drop) {
        return in_child(sub {
            $store->get_session($DID, 'three');
            @commands = ();
            $drop->();
            my @sent   = map { $_->[0] } grep { $_->[1] == $handle } @commands;
            my @pooled = grep { $_ == $handle } @{$store->pg->{queue} // []};
            return 'sent: ' . (join(' ', @sent) || 'nothing') . ', pooled: ' . (@pooled ? 'yes' : 'no');
        });
    };

    subtest 'a forked child leaves the lock of its parent alone' . $with => sub {
        my $store   = fresh_store($max_connections);
        my $pending = Mojo::Promise->new;
        my $started = Mojo::Promise->new;
        my $promise = $store->lock_session_p($DID, 'one', sub ($current) { $started->resolve; return $pending });
        $started->wait;
        Mojo::Promise->timer(0)->wait;
        my $drop = sub { undef($promise); undef($pending) };
        is($child_report->($store, $holder{one}, $drop), 'sent: nothing, pooled: no', 'while the code runs');
        $pending->resolve;
        is(error_of($promise), undef, 'the parent finished normally');
        undef($promise);
        pool_ok();

        $holder{one} = FakeHandle->connect;
        $store->lock_session_p($DID, 'one', sub ($current) { return });
        is($child_report->($store, $waiting[0]->{handle}, sub { Mojo::IOLoop->reset }), 'sent: nothing, pooled: no', 'while the lock query waits');
        Mojo::IOLoop->reset;
        delete($holder{one});
        pool_ok('once reset');
    };
}

done_testing;
