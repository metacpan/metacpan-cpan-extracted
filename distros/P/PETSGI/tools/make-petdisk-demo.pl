#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/../lib";
use File::Path qw(make_path);
use Fcntl qw(O_WRONLY O_CREAT O_EXCL);
use PETSGI::Application;
use PETSGI::Request;
use PETSGI::Target::PET40;
use PETSGI::Page qw(page text);
my $dir=shift or die "usage: $0 PRIVATE_DIRECTORY\n";
make_path($dir);
my $app=PETSGI::Application->new(target=>PETSGI::Target::PET40->new);
$app->view(name=>'HELLO.PRG',render=>sub { page { text 'HELLO FROM THE PETSGI FILE DISK'; } });
my $result=$app->call(PETSGI::Request->new(operation=>'READ',resource=>'HELLO.PRG'));
die "Cannot create HELLO.PRG" unless $result->status==200;
for my $entry (['HELLO.PRG',$result->body],['ABOUT.SEQ',"PETSGI / BITFIXER PETDISK MAX\r"]) {
    my $file="$dir/$entry->[0]";
    sysopen my $fh,$file,O_WRONLY|O_CREAT|O_EXCL,0644 or die "$file: $!";
    binmode $fh,':raw';
    print {$fh} $entry->[1] or die "$file: $!";
    close $fh or die "$file: $!";
}
