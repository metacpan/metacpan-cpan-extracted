use strict;
use warnings;
use Test::More;
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);

use PETSGI::App::Files;
use PETSGI::Request;

my $root = tempdir(CLEANUP => 1);
make_path(File::Spec->catdir($root, 'games'));

sub put_file {
    my ($relative, $bytes) = @_;
    my $path = File::Spec->catfile($root, split m{/}, $relative);
    open my $fh, '>:raw', $path or die $!;
    print {$fh} $bytes;
    close $fh;
}

put_file('hello.prg', "\x01\x04HELLO");
put_file('notes.seq', "ONE\nTWO\n");
put_file('disk.d64', 'D' x 2048);
put_file('ignored.txt', 'VISIBLE TO MEATLOAF');
put_file('hidden.php', '<?php');
put_file('.secret.prg', 'NO');
put_file('games/chess.prg', "\x01\x08CHESS");

my $pet_files = PETSGI::App::Files->new(
    root => $root,
    profile => 'petdisk-max',
);
my $pet_dir = $pet_files->call(PETSGI::Request->new(
    operation => 'DIRECTORY', path => '/',
));
is_deeply(
    [ map { uc($_->name) } @{ $pet_dir->entries } ],
    [qw(DISK.D64 HELLO.PRG NOTES.SEQ)],
    'PETdisk profile lists only compatible root files',
);

my $casefold = $pet_files->call(PETSGI::Request->new(
    operation => 'READ', resource => 'HELLO.PRG',
));
is $casefold->body, "\x01\x04HELLO", 'case-insensitive read';

my $range = $pet_files->call(PETSGI::Request->new(
    operation => 'READ', resource => 'DISK.D64', start => 510, end => 515,
));
is $range->body, 'D' x 5, 'range read';

my $create = $pet_files->call(PETSGI::Request->new(
    operation => 'CREATE', resource => 'SAVE.SEQ', body => 'ABC',
));
is $create->status, 200, 'create accepted';
$pet_files->call(PETSGI::Request->new(
    operation => 'APPEND', resource => 'SAVE.SEQ', body => 'DEF',
));
is $pet_files->call(PETSGI::Request->new(
    operation => 'READ', resource => 'save.seq',
))->body, 'ABCDEF', 'append round trip';

$pet_files->call(PETSGI::Request->new(
    operation => 'UPDATE', resource => 'DISK.D64', start => 100, end => 103, body => 'XYZ',
));
is substr($pet_files->call(PETSGI::Request->new(
    operation => 'READ', resource => 'DISK.D64',
))->body, 100, 3), 'XYZ', 'random-access update';

is $pet_files->call(PETSGI::Request->new(
    operation => 'STAT', resource => '../etc/passwd',
))->status, 404, 'traversal rejected';

like $pet_files->call(PETSGI::Request->new(
    operation => 'READ', resource => 'TIME',
))->body, qr/^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\n$/, 'TIME pseudo-resource';

my $meat_files = PETSGI::App::Files->new(
    root => $root,
    profile => 'meatloaf',
);
my $meat_dir = $meat_files->call(PETSGI::Request->new(
    operation => 'DIRECTORY', path => '/',
));
my @meat_names = map { $_->name } @{ $meat_dir->entries };
ok grep($_ eq 'games', @meat_names), 'Meatloaf profile includes directories';
ok grep($_ eq 'ignored.txt', @meat_names), 'Meatloaf profile includes ordinary files';
ok !grep($_ eq 'hidden.php', @meat_names), 'Meatloaf profile excludes PHP';
ok !grep($_ eq '.secret.prg', @meat_names), 'hidden entries excluded';

my $resolved_dir = $meat_files->call(PETSGI::Request->new(
    operation => 'RESOLVE', path => '/games', resource => 'games',
));
is $resolved_dir->kind, 'directory', 'directory path resolves as directory';
my $resolved_file = $meat_files->call(PETSGI::Request->new(
    operation => 'RESOLVE', path => '/games/chess.prg', resource => 'games/chess.prg',
));
is $resolved_file->body, "\x01\x08CHESS", 'nested file path resolves as bytes';

done_testing;
