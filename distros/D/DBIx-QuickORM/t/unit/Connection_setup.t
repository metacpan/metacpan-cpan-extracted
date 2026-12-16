# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test;

# Statements a new connection sends once the database's scan is cached: the dialect choice and version, the
# session settings, the multi-statement check (MySQL and MariaDB), and the namespace with the scan cache key.
my %SETUP = (PostgreSQL => 2, MariaDB => 4, MySQL => 4, DuckDB => 3, SQLite => 2);

do_for_all_dbs {
    my ($db, $set) = @_;

    # DBD::DuckDB's do() prepares the statement, so its prepare() after do() is the same statement.
    my $do_prepares = $set->{family} eq 'DuckDB';
    my (@sql, $last_do);
    my $connect = sub {
        my $dbh = $db->connect;
        $dbh->{Callbacks} = {
            do      => sub { push @sql => $_[1];                                                               $last_do = $_[1]; return },
            prepare => sub { push @sql => $_[1] unless $do_prepares && defined($last_do) && $last_do eq $_[1]; $last_do = undef; return },
        };
        return $dbh;
    };

    DBIx::QuickORM->new(connect => $connect)->connection;    # scans and caches the scan
    @sql = ();
    my $orm = DBIx::QuickORM->new(connect => $connect);
    $orm->connection;
    is(scalar(@sql), $SETUP{$set->{family}}, "$set->{family}: connecting sends $SETUP{$set->{family}} statements") or diag(join "\n" => @sql);

    my %seen;
    is([grep { $seen{$_}++ } @sql], [], "none of them twice");
};

done_testing;
