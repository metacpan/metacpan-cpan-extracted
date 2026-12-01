#!/usr/bin/env perl

use v5.36;

use FindBin qw($Bin);
use lib "$Bin/../src/lib";

use Getopt::Long qw(GetOptions);

use Azure::SDK::Storage::Queues;

my $queue = join '-', 'perl-sdk-example', time, $$;
my $message = 'hello from Azure::SDK::Storage::Queues';

GetOptions(
    'queue=s'   => \$queue,
    'message=s' => \$message,
) or die "Usage: $0 [--queue NAME] [--message TEXT]\n";

my $connection_string = $ENV{QUEUES_CONNECTIONSTRING}
    // $ENV{'ConnectionStrings__queues'}
    // $ENV{AZURE_STORAGE_CONNECTION_STRING};
die "Run this example through the example-queue-send-receive Aspire resource or set AZURE_STORAGE_CONNECTION_STRING.\n"
    unless defined $connection_string && length $connection_string;

my $client = Azure::SDK::Storage::Queues->new(
    connection_string => $connection_string,
);
my $cleanup_needed = 0;

END {
    eval { $client->delete_queue($queue, if_exists => 1) }
        if $cleanup_needed;
}

$client->create_queue(
    $queue,
    metadata => { Purpose => 'perl-sdk-example' },
);
$cleanup_needed = 1;

$client->set_queue_metadata(
    $queue,
    { Purpose => 'perl-sdk-example', state => 'ready' },
);
my $properties = $client->get_queue_properties($queue);
say 'queue=' . $queue;
say 'metadata-state=' . ($properties->metadata->{state} // '');

my $sent = $client->send_message($queue, $message);
say 'sent-message-id=' . $sent->message_id;

my $received = $client->receive_messages(
    $queue,
    max_messages       => 1,
    visibility_timeout => 30,
);
die "The example message was not received\n" unless @{$received};

my $item = $received->[0];
say 'received=' . ($item->message_text // '');
$client->delete_message($queue, $item->message_id, $item->pop_receipt);

$client->delete_queue($queue);
$cleanup_needed = 0;
say 'cleanup=complete';