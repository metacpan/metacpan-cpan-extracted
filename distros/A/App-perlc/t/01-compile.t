#!/usr/bin/env perl

use strict;
use warnings;

use Capture::Tiny qw(capture);
use FindBin qw($Bin);

use Test2::V0;

use lib "$Bin/../lib";
use App::perlc::Path qw(path);

# Every MANIFEST module and script compiles, each in its own perl, so one
# missing a use can't pass because an earlier one loaded it.  Runs after the
# environment report, before tests whose failures would otherwise be the first
# sign of a module not compiling.
#
# Warnings shown with diag, failing only under AUTHOR_TESTING or RELEASE_TESTING,
# so a newer perl's deprecation doesn't stop installing a working perlc.

my $root   = path($Bin)->parent->realpath;
my $lib    = $root->child('lib');
my $strict = $ENV{AUTHOR_TESTING} || $ENV{RELEASE_TESTING};

my @manifest = map { m{\A(\S+)} ? $1 : () } $root->child('MANIFEST')->lines_utf8( { chomp => 1 } );

my @modules = grep {m{\Alib/.+\.pm\z}} @manifest;
my @scripts = grep {m{\Abin/}} @manifest;

plan 2;

# Each subtest first checks the MANIFEST lists any: none means its parse went
# wrong, else passes checking nothing

subtest modules => sub {
    plan 1 + @modules;

    ok( scalar @modules, 'the MANIFEST lists modules' );

    for my $file (@modules) {
        my ($module) = $file =~ m{\Alib/(.+)\.pm\z};
        $module =~ s{/}{::}g;

        compiles( $module, '-e', "require $module" );
    }
};

subtest scripts => sub {
    plan 1 + @scripts;

    ok( scalar @scripts, 'the MANIFEST lists scripts' );

    for my $file (@scripts) {
        compiles( $file, '-c', $root->child($file)->stringify );
    }
};

# Runs the source lib's perl with the given arguments; passes on a clean exit,
# with no warnings when strict.  Its stderr, but perl -c's syntax OK, shown either way.
sub compiles {
    my ( $name, @args ) = @_;

    my ( undef, $stderr, $exit ) = capture { system $^X, "-I$lib", @args };
    $stderr =~ s/^\S+ syntax OK\n//m;

    my $ok = ok( $exit == 0 && ( !$strict || $stderr eq '' ), "$name compiles" );
    diag $stderr if $stderr ne '';

    return $ok;
}
