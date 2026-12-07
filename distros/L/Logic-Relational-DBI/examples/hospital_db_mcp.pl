#!/usr/bin/env perl

use v5.38;
use FindBin qw($RealBin);
use lib ("$RealBin/../lib", $RealBin);
use Logic::Relational::MCP;
use HospitalDBKB;

my $dsn = $ENV{HOSPITAL_DB_DSN} // "dbi:SQLite:dbname=$RealBin/hospital.db";

my $db = HospitalDBKB->bind_database(
    dsn      => $dsn,
    user     => $ENV{HOSPITAL_DB_USER},
    password => $ENV{HOSPITAL_DB_PASS},
    replace  => 1,
);

Logic::Relational::MCP->serve(
    $db->program,
    transport => ($ENV{MCP_HTTP_PORT} ? 'http' : 'stdio'),
    port      => ($ENV{MCP_HTTP_PORT} // 3000),
);
