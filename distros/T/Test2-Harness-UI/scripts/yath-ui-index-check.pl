use strict;
use warnings;

our $VERSION = '0.001001';

use DBI;
use DBIx::QuickORM::DSL ();
use DBIx::QuickORM::Dialect;
use Test2::Harness::UI::ORM;

if (grep { m/^-+(h(?:elp)?|\?)$/ } @ARGV) {
    print <<"    EOT";
Usage: $0 'DSN' ['USER'] ['PASSWORD']
Compares the indexes in the database with the ones the UI's schema declares, and prints SQL that would bring them in
line. It only reads the database, and runs none of the SQL it prints. DSN is required. USER and PASSWORD are optional.
See 'perldoc Test2::Harness::UI::Manual::IndexMigration' for how to tailor a migration from its report.
    EOT
    exit 0;
}

my $dsn = shift @ARGV // die "Must provide a DSN as the first command line argument\n";
my ($user, $pass) = @ARGV;

my %attr = (RaiseError => 1, PrintError => 0, AutoCommit => 1);
if ($dsn =~ m/^dbi:SQLite:/i) {
    require DBD::SQLite;
    $attr{sqlite_open_flags} = DBD::SQLite::OPEN_READONLY();
}

my $dbh     = DBI->connect($dsn, $user // '', $pass // '', \%attr);
my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);
my $kind    = $dialect->name;
my $mysql   = $kind =~ m/^(?:MySQL|MariaDB)$/;

$dbh->do('SET SESSION TRANSACTION READ ONLY')                    if $mysql;
$dbh->do('SET SESSION CHARACTERISTICS AS TRANSACTION READ ONLY') if $kind eq 'PostgreSQL';

my @ours = schema_indexes();
my @live = live_indexes();

# MySQL names an index within its table. PostgreSQL and SQLite name it within the schema.
my $name_key = sub { lc($mysql ? "$_[0]->{table}.$_[0]->{name}" : $_[0]->{name}) };
my %by_name  = map { ($name_key->($_) => $_) } @live;
my %our_name = map { ($name_key->($_) => 1) } @ours;

my %claimed;
my %found = map { ($_ => []) } qw/present clash rename covered missing/;
for my $index (@ours) {
    my $cols = join ',' => @{$index->{columns}};

    if (my $same = $by_name{$name_key->($index)}) {
        $claimed{$same} = 1;
        my $status = $same->{table} eq $index->{table} && join(',' => @{$same->{columns}}) eq $cols ? 'present' : 'clash';
        push @{$found{$status}} => [$index, $same];
        next;
    }

    # An index with one of our names is compared by name, so it is never offered as a rename for another index.
    my @on_table = grep { $_->{table} eq $index->{table} && !$claimed{$_} } @live;
    my ($exact)  = grep { !$_->{primary} && !$our_name{$name_key->($_)} && join(',' => @{$_->{columns}}) eq $cols } @on_table;
    if ($exact) {
        $claimed{$exact} = 1;
        push @{$found{rename}} => [$index, $exact];
        next;
    }

    my ($longer) = grep { @{$_->{columns}} > @{$index->{columns}} && join(',' => @{$_->{columns}}[0 .. $#{$index->{columns}}]) eq $cols } @on_table;
    push @{$found{$longer ? 'covered' : 'missing'}} => [$index, $longer];
}

my %same_cols;
push @{$same_cols{join ',' => $_->{table}, @{$_->{columns}}}} => $_ for @live;
my @duplicates = grep { @$_ > 1 } map { $same_cols{$_} } sort keys %same_cols;

report();
exit 0;

sub fmt { "$_[0]->{table}.$_[0]->{name} (" . join(', ' => @{$_[0]->{columns}}) . ")" }

sub fmt_all {
    join ' and ' => map { fmt($_) } @_;
}

sub report {
    print "yath-ui index check, $kind database. Read only, nothing was changed.\n";
    print scalar(@{$found{present}}) . " of " . @ours . " indexes the schema declares are present under their own name.\n";

    section('Present under another name (rename candidates)', map { fmt($_->[0]) . " is " . fmt($_->[1]) } @{$found{rename}});
    section('Covered by a longer index (counts as present)',  map { fmt($_->[0]) . " is covered by " . fmt($_->[1]) } @{$found{covered}});
    section('Missing',                                        map { fmt($_->[0]) } @{$found{missing}});
    section('Name clashes (our name, other columns)',         map { fmt($_->[0]) . " but the database has " . fmt($_->[1]) } @{$found{clash}});
    section('Duplicates (same columns twice)',                map { fmt_all(@$_) } @duplicates);

    print "\n-- Suggested SQL for this database. Review it before running it. Nothing here was run.\n";
    print "-- Rename candidates\n",                                               map { rename_sql(@$_) } @{$found{rename}};
    print "-- Missing\n",                                                         map { create_sql($_->[0]) } @{$found{missing}};
    print "-- Name clashes: pick another name or drop the other index by hand\n", map { "-- " . fmt($_->[0]) . " clashes with " . fmt($_->[1]) . "\n" } @{$found{clash}};
}

sub section {
    my ($title, @lines) = @_;
    print "\n$title: " . @lines . "\n";
    print "  $_\n" for @lines;
}

sub quote { $dialect->quote_identifier($_[0]) }

sub create_sql {
    my ($index) = @_;
    return "CREATE " . ($index->{unique} ? 'UNIQUE ' : '') . "INDEX " . quote($index->{name}) . " ON " . quote($index->{table}) . " (" . join(', ' => map { quote($_) } @{$index->{columns}}) . ");\n";
}

sub rename_sql {
    my ($index, $live) = @_;
    return "ALTER TABLE " . quote($index->{table}) . " RENAME INDEX " . quote($live->{name}) . " TO " . quote($index->{name}) . ";\n" if $mysql;
    return "ALTER INDEX " . quote($live->{name}) . " RENAME TO " . quote($index->{name}) . ";\n"                                      if $kind eq 'PostgreSQL';
    return "-- SQLite cannot rename an index. To use our name, drop " . quote($live->{name}) . " and run: " . create_sql($index);
}

# The indexes the ORM's table classes declare, as built for this database.
sub schema_indexes {
    (my $dir = 'Test2::Harness::UI::ORM::Table') =~ s{::}{/}g;
    my %classes;
    for my $inc (grep { !ref($_) } @INC) {
        opendir(my $dh, "$inc/$dir") or next;
        $classes{"Test2::Harness::UI::ORM::Table::$_"} = 1 for map { m/^(\w+)\.pm$/ ? $1 : () } readdir($dh);
    }

    my @out;
    for my $class (sort keys %classes) {
        (my $file = "$class.pm") =~ s{::}{/}g;
        require $file;
        my $schema = DBIx::QuickORM::DSL->table_schema($class) or next;
        my $spec   = $schema->{spec}                           or next;

        for my $index (@{$spec->{indexes}}) {
            my %index = %$index;
            if (my $by = delete $index{dialect}) {
                my ($picked, $value) = $dialect->pick_entry($by);
                next                       if $picked && !defined($value);
                %index = (%index, %$value) if $picked;
            }
            push @out => {table => $schema->{name}, name => $index{name}, columns => $index{columns}, unique => $index{unique}};
        }
    }

    return @out;
}

# Every index in the database: {table, name, columns, primary}. An expression in an index shows as '(expression)'.
sub live_indexes {
    my $rows;
    if ($mysql) {
        $rows = $dbh->selectall_arrayref(q{SELECT TABLE_NAME, INDEX_NAME, INDEX_NAME = 'PRIMARY', COLUMN_NAME FROM information_schema.STATISTICS WHERE TABLE_SCHEMA = DATABASE() ORDER BY TABLE_NAME, INDEX_NAME, SEQ_IN_INDEX});
    }
    elsif ($kind eq 'PostgreSQL') {
        $rows = $dbh->selectall_arrayref(<<'        EOT');
            SELECT t.relname, i.relname, ix.indisprimary, a.attname
              FROM pg_index ix
              JOIN pg_class i     ON i.oid = ix.indexrelid
              JOIN pg_class t     ON t.oid = ix.indrelid
              JOIN pg_namespace n ON n.oid = t.relnamespace
             CROSS JOIN LATERAL unnest(ix.indkey::int2[]) WITH ORDINALITY AS k(attnum, pos)
              LEFT JOIN pg_attribute a ON a.attrelid = t.oid AND a.attnum = k.attnum AND k.attnum > 0
             WHERE n.nspname = current_schema()
             ORDER BY t.relname, i.relname, k.pos
        EOT
    }
    else {
        for my $table (@{$dbh->selectcol_arrayref(q{SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite!_%' ESCAPE '!' ORDER BY name})}) {
            for my $index (@{$dbh->selectall_arrayref('SELECT name, origin FROM pragma_index_list(?) ORDER BY name', undef, $table)}) {
                push @$rows => [$table, $index->[0], $index->[1] eq 'pk', $_] for @{$dbh->selectcol_arrayref('SELECT name FROM pragma_index_info(?) ORDER BY seqno', undef, $index->[0])};
            }
        }
    }

    my (@out, %seen);
    for my $row (@{$rows // []}) {
        my ($table, $name, $primary, $column) = @$row;
        my $index = $seen{"$table\0$name"} //= do { push @out => {table => $table, name => $name, primary => $primary ? 1 : 0, columns => []}; $out[-1] };
        push @{$index->{columns}} => $column // '(expression)';
    }

    return @out;
}
