use Test2::V0;
use feature 'signatures';
no warnings 'experimental::signatures';

use lib 't/lib';
use IO::Socket::INET     qw//;
use Mojo::Loader         qw/load_class/;
use SessionStoreContract qw/connection_failure_subtests session_fixture/;

# Needs no Postgres server: every connection attempt is refused.
plan skip_all => 'Mojo::Pg is not installed' if load_class('Mojo::Pg');

my $e = load_class('Mojo::ATProto::OAuth::SessionStore::Pg');
die $e if $e;

# A port the system just handed out, with nothing listening on it.
my $socket = IO::Socket::INET->new(Listen => 1, LocalAddr => '127.0.0.1', LocalPort => 0) or die 'no free port: ', $!, "\n";
my $dsn    = 'postgresql://nobody@127.0.0.1:' . $socket->sockport . '/nonexistent';
close($socket);

my $make_store = sub { Mojo::ATProto::OAuth::SessionStore::Pg->new($dsn) };
connection_failure_subtests($make_store, qr/DBI connect/);

subtest 'save_session_p rejects bad input before connecting' => sub {
    my ($promise, $err);
    is(dies { $promise = $make_store->()->save_session_p(session_fixture(scopes => 'atproto')) }, undef, 'nothing was thrown');
    $promise->catch(sub ($ex) { $err = $ex })->wait if $promise;
    like($err, qr/as an ARRAY ref/, 'the input error came through');
};

done_testing;
