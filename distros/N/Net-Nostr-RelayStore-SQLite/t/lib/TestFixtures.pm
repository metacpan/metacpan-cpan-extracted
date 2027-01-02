package TestFixtures;

use strictures 2;
use Exporter 'import';
use DBI ();
use Net::Nostr::Event;
use Net::Nostr::Key;
use Net::Nostr::RelayStore::SQLite;

our @EXPORT_OK = qw(connect_db store_for event);

sub connect_db {
    my ($file, %options) = @_;
    return DBI->connect("dbi:SQLite:dbname=$file", '', '', {
        RaiseError => 1, PrintError => 0, AutoCommit => 1, %options,
    });
}

sub store_for {
    my ($dbh) = @_;
    my $store = Net::Nostr::RelayStore::SQLite->new(
        $dbh ? (dbh => $dbh) : (database => ':memory:'),
    );
    $store->deploy_schema;
    return $store;
}

my $key = Net::Nostr::Key->new;
sub event {
    my ($time, %args) = @_;
    my $event = Net::Nostr::Event->new(
        pubkey => $key->pubkey_hex, kind => 1, created_at => $time,
        content => "row $time", %args,
    );
    $key->sign_event($event);
    return $event;
}

1;
