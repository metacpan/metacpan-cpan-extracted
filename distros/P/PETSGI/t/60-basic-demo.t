use strict;
use warnings;
use Test::More;
use File::Spec;
use File::Temp qw(tempdir);

use PETSGI::App::Demo;
use PETSGI::App::Files;
use PETSGI::BASIC::Program;
use PETSGI::Materializer::File;
use PETSGI::Target::C64;
use PETSGI::Target::PET40;
use PETSGI::Test::Meatloaf;
use PETSGI::Test::PETdiskMax;

my $pet_program = PETSGI::BASIC::Program->new(start => 0x0401)
    ->line(10, 'PRINT "HELLO"')
    ->line(20, 'END');
my $pet_prg = $pet_program->prg;
is unpack('v', substr($pet_prg, 0, 2)), 0x0401, 'PET BASIC load address';
ok index($pet_prg, chr(0x99)) >= 0, 'PRINT token emitted';

my $duplicate_error = eval {
    PETSGI::BASIC::Program->new(start => 0x0401)
        ->line(10, 'PRINT \"ONE\"')
        ->line(10, 'PRINT \"TWO\"');
    return '';
};
like $@, qr/duplicate BASIC line number: 10/, 'duplicate BASIC lines are rejected';

my $c64_program = PETSGI::BASIC::Program->new(start => 0x0801)
    ->line(10, 'PRINT "HELLO"');
is unpack('v', substr($c64_program->prg, 0, 2)), 0x0801, 'C64 BASIC load address';

my $root = tempdir(CLEANUP => 1);
my $files = PETSGI::App::Files->new(root => $root, profile => 'petdisk-max');
my $pet_app = PETSGI::App::Demo->new(
    target => PETSGI::Target::PET40->new,
    fallback => $files,
    materializer => PETSGI::Materializer::File->new(
        root => File::Spec->catdir($root, 'pet-cache'), ttl => 1,
    ),
);
my $pet = PETSGI::Test::PETdiskMax->new(app => $pet_app);
ok grep($_ eq 'PCCDEMO.PRG', $pet->directory), 'PET directory advertises dynamic demo';
my $pet_demo = $pet->load('PCCDEMO.PRG');
is unpack('v', substr($pet_demo, 0, 2)), 0x0401, 'PET receives PET-targeted demo PRG';
like $pet_demo, qr/PETSGI PCC DEMO/, 'PET demo contains generated UI text';
like $pet_demo, qr/PETDISK-MAX/, 'PET demo knows binding';

my $meat_files = PETSGI::App::Files->new(root => $root, profile => 'meatloaf');
my $c64_app = PETSGI::App::Demo->new(
    target => PETSGI::Target::C64->new,
    fallback => $meat_files,
    materializer => PETSGI::Materializer::File->new(
        root => File::Spec->catdir($root, 'c64-cache'), ttl => 1,
    ),
);
my $meatloaf = PETSGI::Test::Meatloaf->new(app => $c64_app);
my @lines = $meatloaf->directory_lines('/');
ok grep($_->{text} =~ /PCCDEMO\.PRG/, @lines), 'Meatloaf directory advertises same application';
my $c64_demo = $meatloaf->load('/PCCDEMO.PRG');
is unpack('v', substr($c64_demo, 0, 2)), 0x0801, 'C64 receives C64-targeted demo PRG';
like $c64_demo, qr/COMMODORE 64/, 'C64 demo contains target-specific text';
like $c64_demo, qr/MEATLOAF/, 'C64 demo knows binding';

done_testing;
