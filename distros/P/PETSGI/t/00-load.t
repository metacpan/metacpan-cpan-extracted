use strict;
use warnings;
use Test::More;

my @modules = qw(
    PETSGI
    PETSGI::App::Demo
    PETSGI::App::Files
    PETSGI::App::Ultimate
    PETSGI::App::UltimatePRG
    PETSGI::Binding::Ultimate
    PETSGI::Application
    PETSGI::BASIC::Program
    PETSGI::Binding::Meatloaf
    PETSGI::Binding::PETdiskMax
    PETSGI::Context
    PETSGI::Directory::Entry
    PETSGI::Materializer::File
    PETSGI::Request
    PETSGI::Resource
    PETSGI::Response
    PETSGI::Session::File
    PETSGI::Target::C64
    PETSGI::Target::PET40
    PETSGI::Test::Meatloaf
    PETSGI::Test::PETdiskMax
);

for my $module (@modules) {
    use_ok $module;
}

done_testing;
