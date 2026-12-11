use strict;
use warnings;
use Test::More;
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);

use PETSGI::App::Files;
use PETSGI::Test::Meatloaf;
use PETSGI::Test::PETdiskMax;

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
put_file('disk.d64', 'D' x 2048);
put_file('games/chess.prg', "\x01\x08CHESS");

my $pet_app = PETSGI::App::Files->new(root => $root, profile => 'petdisk-max');
my $pet = PETSGI::Test::PETdiskMax->new(app => $pet_app);
is_deeply [ $pet->directory ], [qw(DISK.D64 HELLO.PRG)], 'PETdisk PHP directory work-alike';
is $pet->load('HELLO.PRG'), "\x01\x04HELLO", 'PETdisk PRG load work-alike';
ok $pet->save('SAVE.SEQ', 'A' x 700), 'PETdisk multi-PUT save';
is $pet->load('SAVE.SEQ'), 'A' x 700, 'saved file reloads';
ok $pet->update('DISK.D64', 510, 'XYZ'), 'PETdisk D64 update';
is substr($pet->load('DISK.D64'), 510, 3), 'XYZ', 'updated D64 reloads';

my $meat_app = PETSGI::App::Files->new(root => $root, profile => 'meatloaf');
my $meatloaf = PETSGI::Test::Meatloaf->new(app => $meat_app);
my @root_lines = $meatloaf->directory_lines('/');
ok grep($_->{text} =~ /GAMES.*DIR/, @root_lines), 'Meatloaf PHP directory work-alike lists subdirectory';
ok grep($_->{text} =~ /HELLO\.PRG.*PRG/, @root_lines), 'Meatloaf listing contains PRG';
is $meatloaf->load('/hello.prg'), "\x01\x04HELLO", 'Meatloaf direct URL PRG load';
my @game_lines = $meatloaf->directory_lines('/games');
ok grep($_->{text} =~ /CHESS\.PRG/, @game_lines), 'Meatloaf nested directory listing';

done_testing;
