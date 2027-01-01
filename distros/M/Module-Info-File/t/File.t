#!/usr/bin/perl -w

use strict;
use Data::Dumper;
use Test::More;
use File::Basename; # fileparse
use File::Temp qw(tempdir);
use File::Spec;
use Cwd qw(getcwd);

use Env qw($TEST_VERBOSE);

BEGIN { use_ok('Module::Info::File'); }

my $path = 'lib/Module/Info/File.pm';
my $module = Module::Info::File->new_from_file($path);

isa_ok($module, 'Module::Info::File');

isa_ok($module, 'Module::Info');

can_ok($module, qw(new_from_module new_from_loaded));

is($module->name, 'Module::Info::File', 'Testing the name');
diag "Name = ".$module->name."\n" if $TEST_VERBOSE;

like($module->version, qr/^\d+\.\d+$/, 'Testing the version'); 
diag "Version = ".$module->version."\n" if $TEST_VERBOSE;

my ($name,$v,$suffix) = fileparse($path,"\.pm");
fileparse_set_fstype($^O);

like($module->file, qr/$name$suffix/, 'Testing the file');
diag "File = ".$module->file."\n" if $TEST_VERBOSE;

like($module->inc_dir, qr/\w+/, 'Testing the dir');
diag "Dir = ".$module->inc_dir."\n" if $TEST_VERBOSE;

diag Dumper $module if $TEST_VERBOSE;

{
    my $path = 'lib/Module/Info/File.pm';
    my @modules = Module::Info::File->new_from_file($path);

    is(scalar @modules, 1, 'Testing the count of values returned on list context');

    #test 9-12
	foreach my $m (@modules) {
		like($m->name, qr/\w+/, 'Testing the name');
		like($m->version, qr/\d+\.\d+/, 'Testing the version');
		like($m->inc_dir, qr/\w+/, 'Testing the dir');
		my ($name,$v,$suffix) = fileparse($path,"\.pm");
		fileparse_set_fstype($^O);
		like($m->file, qr/$name$suffix/, 'Testing the file');
	}

    diag Dumper \@modules if $TEST_VERBOSE;
}

{
    my $path = 't/lib/Foo.pm';
    my @modules = Module::Info::File->new_from_file($path);

    is(scalar @modules, 1, 'Testing the count of values returned on list context');

    foreach my $m (@modules) {
        like($m->name, qr/Foo/, 'Testing the name');
        like($m->version, qr/\d+\.\d+/, 'Testing the version');
        is($m->inc_dir, 't/lib/', 'Testing the directory');
        my ($name,$v,$suffix) = fileparse($path,"\.pm");
        fileparse_set_fstype($^O);
        like($m->file, qr/$name$suffix/, 'Testing the file');
    }

    diag Dumper \@modules if $TEST_VERBOSE;
}

{
    my $path = 't/lib/Baz.pm';
    my @modules = Module::Info::File->new_from_file($path);

    is(scalar @modules, 1, 'Testing the count of values returned on list context');

    foreach my $m (@modules) {
        like($m->name, qr/Baz/, 'Testing the name');
        is($m->version, undef, 'Testing the version');
        is($m->inc_dir, 't/lib/', 'Testing the directory');
        my ($name,$v,$suffix) = fileparse($path,"\.pm");
        fileparse_set_fstype($^O);
        like($m->file, qr/$name$suffix/, 'Testing the file');
    }

    diag Dumper \@modules if $TEST_VERBOSE;

    my $module = Module::Info::File->new_from_file($path);
    is($module->version, undef, 'Testing the version');

    ok($module->version('0.01'), 'Testing the version accessor');

    is($module->version, '0.01', 'Testing the version');
}

{
    my $module = Module::Info::File->new_from_file('t/lib/Zero.pm');
    is($module->version, '0', 'Testing a version of zero read from a file');
}

{
    my $module = Module::Info::File->new_from_data(version => 0);
    is($module->version, '0', 'Testing a version of zero given as data');
}

{
    my $module = Module::Info::File->new_from_file('t/lib/Baz.pm');
    ok($module->version(0), 'Testing the version accessor with zero');
    is($module->version, '0', 'Testing the version set to zero');
}

# A file of the same name in the current directory must not be read
{
    my $cwd = getcwd();
    my $dir = tempdir( CLEANUP => 1 );

    open my $fh, '>', File::Spec->catfile($dir, 'Baz.pm') or die $!;
    print {$fh} qq{package Baz;\n\n\$VERSION = '9.99';\n\n1;\n};
    close $fh or die $!;

    my $absolute = File::Spec->rel2abs('t/lib/Baz.pm');
    my $module = Module::Info::File->new_from_file('t/lib/Baz.pm');

    chdir $dir or die $!;

    is($module->version, undef, 'Testing the version after changing directory');
    is(Module::Info::File->new_from_file($absolute)->version, undef,
        'Testing the version of a file outside the current directory');
    is($module->file, 'Baz.pm', 'Testing that the file is still the basename');

    chdir $cwd or die $!;
}

# Module::Info opens the file with two arguments, where the name can select a mode
SKIP: {
    skip 'needs a POSIX shell', 2 if $^O eq 'MSWin32';

    my $dir    = tempdir( CLEANUP => 1 );
    my $marker = File::Spec->catfile($dir, 'executed');
    my $script = File::Spec->catfile($dir, 'Evil.pm');
    my $victim = File::Spec->catfile($dir, 'victim');

    my %files = (
        $script       => qq{#!/bin/sh\ntouch "$marker"\n},
        "$script|"    => qq{package Evil;\n\n1;\n},
        $victim       => qq{precious\n},
    );
    while ( my ($file, $content) = each %files ) {
        open my $fh, '>', $file or die $!;
        print {$fh} $content;
        close $fh or die $!;
    }
    chmod 0755, $script or die $!;

    Module::Info::File->new_from_file("$script|");
    ok(!-e $marker, 'Testing that a file name is not run as a command');

    Module::Info::File->new_from_data( file => ">$victim" );
    ok(-s $victim, 'Testing that a file name does not truncate a file');
}

done_testing();
