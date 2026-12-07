#!/usr/bin/env perl

use v5.38;
use DBI;

my $db_file = $ARGV[0] // 'hospital.db';
unlink $db_file if -e $db_file;

my $dbh = DBI->connect("dbi:SQLite:dbname=$db_file", '', '', { RaiseError => 1, AutoCommit => 1 });

$dbh->do(<<'SQL');
CREATE TABLE staff (
    name        TEXT PRIMARY KEY,
    role        TEXT NOT NULL,
    dept        TEXT NOT NULL,
    years_exp   INTEGER NOT NULL,
    on_leave    INTEGER NOT NULL DEFAULT 0,
    salary_band TEXT NOT NULL
)
SQL

my $sth = $dbh->prepare(<<'SQL');
INSERT INTO staff (name, role, dept, years_exp, on_leave, salary_band)
VALUES (?, ?, ?, ?, ?, ?)
SQL

my @rows = (
    ['Alice',   'doctor',  'ICU',        12, 0, 'G8'],
    ['Bob',     'doctor',  'Pediatrics', 5,  1, 'G6'],
    ['Charlie', 'nurse',   'ICU',        8,  0, 'G7'],
    ['Diana',   'nurse',   'Emergency',  15, 1, 'G8'],
    ['Edward',  'surgeon', 'Surgery',    10, 0, 'G9'],
    ['Fiona',   'doctor',  'ICU',        11, 0, 'G8'],
);

for my $row (@rows) {
    $sth->execute(@$row);
}

$dbh->disconnect;
say "Populated SQLite database: $db_file (" . scalar(@rows) . " staff rows)";
