#!/usr/bin/env perl

use v5.38;
use FindBin qw($RealBin);
use lib "$RealBin/../lib", $RealBin;

use Getopt::Long qw(GetOptions);
use HospitalKB;
use Logic::Relational::MCP;

my $http_port;
GetOptions('http:i' => \$http_port) or exit 1;

if (defined $http_port) {
    my $port = $http_port > 0 ? $http_port : 3000;
    Logic::Relational::MCP->serve(
        'HospitalKB',
        transport => 'http',
        port      => $port,
    );
} else {

    # One-line stdio MCP server for Claude Desktop, Cursor, LM Studio:
    Logic::Relational::MCP->serve('HospitalKB');
}
