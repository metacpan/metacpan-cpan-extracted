#!/usr/bin/env perl

use v5.36;

use FindBin qw($Bin);
use lib "$Bin/../src/lib";

use File::Basename qw(basename);
use File::Spec ();
use Getopt::Long qw(GetOptions);

use Azure::SDK::Storage::Blobs;

my $container = join '-', 'perl-sdk-example', time, $$;
my $blob;
my $file = File::Spec->rel2abs('../data/seed/blob/alpha-blob.txt', $Bin);

GetOptions(
    'container=s' => \$container,
    'blob=s'      => \$blob,
    'file=s'      => \$file,
) or die "Usage: $0 [--container NAME] [--blob NAME] [--file PATH]\n";

my $connection_string = $ENV{BLOBS_CONNECTIONSTRING}
    // $ENV{'ConnectionStrings__blobs'}
    // $ENV{AZURE_STORAGE_CONNECTION_STRING};
die "Run this example through the example-blob-workflow Aspire resource or set AZURE_STORAGE_CONNECTION_STRING.\n"
    unless defined $connection_string && length $connection_string;
die "Input must be a regular file.\n" unless -f $file;

open my $handle, '<:raw', $file or die "Unable to read input file: $!\n";
local $/;
my $body = <$handle> // '';
close $handle or die "Unable to close input file: $!\n";

$blob //= basename($file);
my $client = Azure::SDK::Storage::Blobs->new(
    connection_string => $connection_string,
);
my $cleanup_needed = 0;

END {
    eval { $client->delete_container($container, if_exists => 1) }
        if $cleanup_needed;
}

$client->create_container($container, if_not_exists => 1);
$cleanup_needed = 1;
$client->upload_blob(
    $container,
    $blob,
    $body,
    content_type => 'application/octet-stream',
    overwrite    => 1,
);

my $items = $client->list_all_blobs($container);
print 'listed=' . join(',', map { $_->name } @{$items}) . "\n";

my $download = $client->download_blob($container, $blob);
print "blob-content-begin name=$blob\n";
print $download->body // '';
print "\n" unless ($download->body // '') =~ /\n\z/;
print "blob-content-end name=$blob\n";

$client->delete_container($container, if_exists => 1);
$cleanup_needed = 0;
print "cleanup=complete\n";