package TestFixtures;
use strictures 2;
use feature 'state';
use Exporter 'import';
use DBI ();
use Test::More;
use Net::Nostr::Key;
use Net::Nostr::Event;

our @EXPORT_OK = qw(connect_db store_for event test_schema unicode_schema);
my @schemas;

sub test_schema {
    return $schemas[0] if @schemas;
    plan skip_all => 'set NOSTR_TEST_PG_DSN for PostgreSQL tests' unless $ENV{NOSTR_TEST_PG_DSN};
    my $dbh = _connect();
    my $schema = 'nostr_test_' . $$ . '_' . int(rand(1_000_000));
    $dbh->do("CREATE SCHEMA $schema");
    push @schemas, $schema;
    return $schema;
}

sub unicode_schema {
    my $db = connect_db(pg_enable_utf8 => 1);
    my $schema = $db->quote_identifier(test_schema() . "_t\x{fc}st_" . scalar @schemas);
    $db->do("CREATE SCHEMA $schema");
    push @schemas, $schema;
    $db->do("SET search_path TO $schema");
    return $db;
}

sub _connect {
    return DBI->connect($ENV{NOSTR_TEST_PG_DSN}, undef, undef,
        {RaiseError => 1, PrintError => 0, AutoCommit => 1, @_});
}

sub connect_db {
    my $schema = test_schema();
    my $db = _connect(@_);
    $db->do("SET search_path TO $schema");
    $db->do("SET lock_timeout TO '3s'");
    $db->do("SET client_min_messages TO WARNING");
    return $db;
}

END {
    if (@schemas) {
        my $db = _connect();
        $db->do("SET client_min_messages TO WARNING");
        $db->do("SET lock_timeout TO '3s'");
        $db->do("DROP SCHEMA $_ CASCADE") for @schemas;
    }
}

sub store_for {
    my ($db) = @_;
    require Net::Nostr::RelayStore::Postgres;
    my $store = Net::Nostr::RelayStore::Postgres->new(dbh => $db || connect_db());
    $store->deploy_schema;
    return $store;
}

sub event {
    my ($time, %args) = @_;
    state $key = Net::Nostr::Key->new;
    my $event = Net::Nostr::Event->new(
        pubkey => $key->pubkey_hex, kind => 1, created_at => $time,
        content => "row $time", %args,
    );
    $key->sign_event($event);
    return $event;
}
1;
