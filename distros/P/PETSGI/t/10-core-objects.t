use strict;
use warnings;
use Test::More;

use PETSGI::Directory::Entry;
use PETSGI::Request;
use PETSGI::Response;

my $request = PETSGI::Request->new(
    method    => 'get',
    operation => 'READ',
    resource  => 'HELLO.PRG',
    start     => 12,
);
is $request->method, 'GET', 'method normalized';
is $request->operation, 'READ', 'operation retained';
is $request->start, 12, 'start retained';

my $clone = $request->clone_with(operation => 'STAT', fresh => 1);
is $clone->operation, 'STAT', 'request can be cloned with changes';
ok $clone->fresh, 'clone has fresh flag';
is $request->operation, 'READ', 'original request unchanged';

my $entry = PETSGI::Directory::Entry->new(
    name => 'GAME.PRG', type => 'PRG', size => 513,
);
is $entry->blocks, 3, 'directory block count rounds up';

my $directory = PETSGI::Response->directory([$entry]);
is $directory->kind, 'directory', 'directory response kind';
is scalar @{ $directory->entries }, 1, 'directory holds entries';

my $bytes = PETSGI::Response->bytes("ABC\0DEF");
is $bytes->body, "ABC\0DEF", 'binary body retained';

my $stat = PETSGI::Response->stat(1234);
is $stat->size, 1234, 'stat response size';

is(PETSGI::Response->error(404)->status, 404, 'error response status');

done_testing;
