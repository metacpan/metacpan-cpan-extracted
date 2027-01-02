use strictures 2;
use Test::More;
use Digest::SHA qw(sha256_hex);
use lib 'lib', 't/lib';
use TestFixtures qw(connect_db store_for event);

# Optional downstream check. Blossom is never an installation prerequisite.
eval { require Net::Blossom::Server::Backend::SQLite; require Net::Blossom::Server; 1 }
    or do {
        die $@ if $ENV{NET_NOSTR_BLOSSOM_COMPAT_TESTING};
        plan skip_all => 'Net::Blossom SQLite backend is optional'
            if $@ =~ m{^Can't locate Net/Blossom/Server/Backend/SQLite\.pm};
        die $@;
    };

my $db = connect_db(':memory:');
my $storage = Net::Blossom::Server::Backend::SQLite->new(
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
is($storage->get_blob($hash)->body, $body, 'event cleanup preserves blob and metadata');
$events->store($note);
$storage->delete_blob($hash);
is($events->event_count, 1, 'blob deletion preserves event');
ok($db->{AutoCommit} && $db->sqlite_get_autocommit, 'neither backend leaves a transaction open');
done_testing;
