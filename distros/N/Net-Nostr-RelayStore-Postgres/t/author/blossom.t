use strictures 2;
use Test::More;
use Digest::SHA qw(sha256_hex);
use lib 'lib', 't/lib';
use TestFixtures qw(test_schema connect_db store_for event unicode_schema);
die "NOSTR_TEST_PG_DSN is required for Blossom compatibility testing\n"
    if $ENV{NET_NOSTR_BLOSSOM_COMPAT_TESTING} && !$ENV{NOSTR_TEST_PG_DSN};
test_schema();
eval { require Net::Blossom::Server::Backend::Postgres; require Net::Blossom::Server; 1 }
    or do {
        die $@ if $ENV{NET_NOSTR_BLOSSOM_COMPAT_TESTING};
        plan skip_all => 'optional Net::Blossom PostgreSQL backend unavailable'
            if $@ =~ m{^Can't locate Net/Blossom/Server/Backend/Postgres\.pm};
        die $@;
    };
my $db = connect_db();
my $storage = Net::Blossom::Server::Backend::Postgres->new(
    dbh => $db, base_url => 'https://cdn.example.test/files',
);
$storage->deploy_schema;
my $events = store_for($db);
my $server = Net::Blossom::Server->new(storage => $storage);
my $note = event(1);
my $body = "shared database\n";
my $hash = sha256_hex($body);
$events->store($note);
$server->receive_blob($body, type => 'text/plain', pubkey => $note->pubkey);
is($events->get_by_id($note->id)->id, $note->id, 'Blossom publication preserves event');
$events->clear;
my $stream = $storage->get_blob($hash)->body;
is($stream->getline, $body, 'event cleanup preserves blob and metadata');
$stream->close;
$events->store($note);
$storage->delete_blob($hash);
is($events->event_count, 1, 'blob deletion preserves event');
ok($db->{AutoCommit} && $db->pg_ping == 1, 'neither backend leaves a transaction open');

for my $nostr_first (0, 1) {
    subtest "non-ASCII schema, Nostr first = $nostr_first" => sub {
        my $db = unicode_schema();
        my $events;
        if ($nostr_first) {
            $events = store_for($db);
            $events->store($note);
        }
        my $storage = Net::Blossom::Server::Backend::Postgres->new(
            dbh => $db, base_url => 'https://cdn.example.test/files',
        );
        $storage->deploy_schema;
        my $mode = $db->{pg_enable_utf8};
        unless ($nostr_first) {
            $events = store_for($db);
            $events->store($note);
        }
        is(eval { $events->event_count }, 1, 'event visible after both deployments') or diag $@;
        ok(eval { $events->clear }, 'writes still work') or diag $@;
        is($db->{pg_enable_utf8}, $mode, 'Nostr preserves Blossom driver mode');
        is($db->pg_ping, 1, 'connection idle');
    };
}
done_testing;
