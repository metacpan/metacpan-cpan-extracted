use strict;
use warnings;
use Test::More;
use File::Spec;
use File::Temp qw(tempdir);

use PETSGI::Application;
use PETSGI::App::Files;
use PETSGI::Materializer::File;
use PETSGI::Request;
use PETSGI::Target::PET40;

my $root = tempdir(CLEANUP => 1);
open my $fh, '>:raw', File::Spec->catfile($root, 'static.prg') or die $!;
print {$fh} "STATIC";
close $fh;

my $counter = 0;
my $written = '';
my $app = PETSGI::Application->new(
    target => PETSGI::Target::PET40->new,
    fallback => PETSGI::App::Files->new(root => $root, profile => 'petdisk-max'),
    materializer => PETSGI::Materializer::File->new(
        root => File::Spec->catdir($root, 'cache'),
        ttl => 60,
    ),
);
$app->resource(
    name => 'DYNAMIC.SEQ',
    type => 'SEQ',
    read => sub { return 'GEN-' . ++$counter },
);
$app->action(
    name => 'POST.SEQ',
    write => sub {
        my ($context, $body, $operation) = @_;
        $written .= "$operation:$body;";
    },
);

my $directory = $app->call(PETSGI::Request->new(
    operation => 'DIRECTORY', path => '/',
));
is_deeply(
    [ map { $_->name } @{ $directory->entries } ],
    [qw(DYNAMIC.SEQ POST.SEQ static.prg)],
    'dynamic and fallback resources share directory model',
);

my $stat = $app->call(PETSGI::Request->new(
    operation => 'STAT', resource => 'DYNAMIC.SEQ', fresh => 1,
    binding => 'petdisk-max', client_id => 'one', target => 'pet40',
));
is $stat->size, 5, 'dynamic stat materializes bytes';
my $read = $app->call(PETSGI::Request->new(
    operation => 'READ', resource => 'DYNAMIC.SEQ', fresh => 0,
    binding => 'petdisk-max', client_id => 'one', target => 'pet40',
));
is $read->body, 'GEN-1', 'subsequent read uses same materialization';
is $counter, 1, 'provider called once for stat/read transfer';

my $new_client = $app->call(PETSGI::Request->new(
    operation => 'READ', resource => 'DYNAMIC.SEQ', fresh => 1,
    binding => 'meatloaf', client_id => 'two', target => 'c64',
));
is $new_client->body, 'GEN-2', 'fresh direct transfer regenerates resource';

$app->call(PETSGI::Request->new(
    operation => 'CREATE', resource => 'POST.SEQ', body => 'HELLO',
));
$app->call(PETSGI::Request->new(
    operation => 'APPEND', resource => 'POST.SEQ', body => ' WORLD',
));
is $written, 'CREATE:HELLO;APPEND: WORLD;', 'action sees PUT block operations';

is $app->call(PETSGI::Request->new(
    operation => 'RESOLVE', path => '/static.prg', resource => 'static.prg',
))->body, 'STATIC', 'resolve falls through to file application';

done_testing;
