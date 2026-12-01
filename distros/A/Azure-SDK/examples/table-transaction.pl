#!/usr/bin/env perl

use v5.36;

use FindBin qw($Bin);
use lib "$Bin/../src/lib";

use Azure::SDK::Storage::Tables;
use Azure::SDK::Storage::Tables::Entity;
use Azure::SDK::Storage::Tables::Transaction;

my $connection_string = $ENV{TABLES_CONNECTIONSTRING}
    // $ENV{'ConnectionStrings__tables'}
    // $ENV{AZURE_STORAGE_CONNECTION_STRING};
die "Run this example through the example-table-transaction Aspire resource or set AZURE_STORAGE_CONNECTION_STRING.\n"
    unless defined $connection_string && length $connection_string;

my $table = join '', 'PerlSdkExample', time, $$;
my $partition = 'example-partition';
my $client = Azure::SDK::Storage::Tables->new(
    connection_string => $connection_string,
);
my $cleanup_needed = 0;

END {
    eval { $client->delete_table($table, if_exists => 1) }
        if $cleanup_needed;
}

$client->create_table($table);
$cleanup_needed = 1;

my $transaction = Azure::SDK::Storage::Tables::Transaction->new
    ->insert(Azure::SDK::Storage::Tables::Entity->new(
        partition_key => $partition,
        row_key       => '001',
        properties    => { Name => 'First item' },
    ))
    ->insert(Azure::SDK::Storage::Tables::Entity->new(
        partition_key => $partition,
        row_key       => '002',
        properties    => { Name => 'Second item' },
    ));

my $result = $client->submit_transaction($table, $transaction);
say "table=$table";
say 'transaction-results=' . $result->count;
say 'first-name=' . $client->get_entity(
    $table,
    $partition,
    '001',
)->properties->{Name};

$client->delete_table($table);
$cleanup_needed = 0;
say 'cleanup=complete';