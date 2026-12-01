#!/usr/bin/env perl

use v5.36;

use FindBin qw($Bin);
use lib "$Bin/../src/lib";

use Azure::SDK::AppConfiguration;

my $connection_string = $ENV{CONFIGURATION_CONNECTIONSTRING}
    // $ENV{'ConnectionStrings__configuration'};
die "Run this example through the example-config-crud Aspire resource.\n"
    unless defined $connection_string && length $connection_string;

my $key = join ':', 'perl-sdk-example', time, $$;
my $label = 'local';
my $client = Azure::SDK::AppConfiguration->new(
    connection_string => $connection_string,
);
my $cleanup_needed = 0;

END {
    eval {
        $client->delete_configuration_setting(
            $key,
            label     => $label,
            if_exists => 1,
        );
    } if $cleanup_needed;
}

my $created = $client->set_configuration_setting(
    $key,
    'hello from Azure::SDK::AppConfiguration',
    label         => $label,
    content_type  => 'text/plain',
    tags          => { source => 'example' },
    if_none_match => '*',
);
$cleanup_needed = 1;

my $retrieved = $client->get_configuration_setting($key, label => $label);
say "key=$key";
say "label=$label";
say 'value=<set>';
say 'etag=' . (defined $retrieved->etag ? '<set>' : '<missing>');

$client->delete_configuration_setting(
    $key,
    label    => $label,
    if_match => $created->etag,
);
$cleanup_needed = 0;
say 'cleanup=complete';