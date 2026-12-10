#!/bin/env perl

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use File::Temp;
use File::Slurp qw{read_file write_file};

use XS::Logger;

my $tmp = File::Temp->newdir( 'DIR' => '/tmp', 'TEMPLATE' => 'xslogger-test.XXXXX' );
my $dir = $tmp->dirname;

write_file( "$dir/victim", "precious\n" );
symlink "$dir/victim", "$dir/link.log" or die "symlink: $!";

{
    my $log = XS::Logger->new( { path => "$dir/link.log", quiet => 1 } );
    ok !eval { $log->info("through the link"); 1 }, 'method mode: a symlinked log file is refused';
    like $@, qr{^Failed to open file}, 'method mode: open error';
}
{
    local $XS::Logger::PATH_FILE = "$dir/link.log";
    ok !eval { XS::Logger::info("through the link"); 1 }, 'function mode: a symlinked log file is refused';
    like $@, qr{^Failed to open file}, 'function mode: open error';
}
is scalar read_file("$dir/victim"), "precious\n", 'the symlink target is untouched';

{
    my $old = umask 0;
    XS::Logger->new( { path => "$dir/new.log", quiet => 1 } )->info("x");
    local $XS::Logger::PATH_FILE = "$dir/new-fn.log";
    XS::Logger::info("x");
    umask $old;
    is sprintf( '%04o', ( stat "$dir/new.log" )[2] & 07777 ),    '0640', 'method mode: a new log file is created 0640';
    is sprintf( '%04o', ( stat "$dir/new-fn.log" )[2] & 07777 ), '0640', 'function mode: a new log file is created 0640';
}

{
    write_file( "$dir/existing.log", "old\n" );
    chmod 0604, "$dir/existing.log";
    XS::Logger->new( { path => "$dir/existing.log", quiet => 1 } )->info("appended");
    my @lines = read_file("$dir/existing.log");
    is scalar @lines, 2, 'an existing file is appended to';
    is $lines[0], "old\n", 'its content is kept';
    is sprintf( '%04o', ( stat "$dir/existing.log" )[2] & 07777 ), '0604', 'its mode is kept';
}

done_testing;
