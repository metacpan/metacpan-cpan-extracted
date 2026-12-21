#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 1;

use Capture::Tiny qw(capture);
use Carp qw(confess);

use App::perlc::Util qw(args_for_spawn);

# Each argument printed by a child perl, NUL-separated, so it can be seen as received
my $print_args_code = 'binmode STDOUT; print join "\0", @ARGV';

subtest 'each argument reaches the program as given' => sub {
    my @cases = (
        { name => 'a plain word',                    arg => 'plain' },
        { name => 'spaces',                          arg => 'two words' },
        { name => 'an empty string',                 arg => '' },
        { name => 'json, with quotes',               arg => '{"KEY":"on"}' },
        { name => 'perl code, with quotes and $',    arg => q{$ENV{KEY} = "on";} },
        { name => 'a backslash',                     arg => 'back\\slash' },
        { name => 'a trailing backslash',            arg => 'trailing\\' },
        { name => 'backslashes before a quote',      arg => 'a\\\\"b' },
        { name => 'characters a Windows shell uses', arg => '%PATH% ^ & | < >' },
    );

    plan scalar @cases;

    for my $case (@cases) {
        my $name = delete $case->{name} // confess 'name is required';
        my $arg  = delete $case->{arg}  // confess 'arg is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        # Between two others, so an argument lost or split shows
        my @args = ( 'before', $arg, 'after' );

        my ( $stdout, $stderr ) = capture { system args_for_spawn( $^X, '-e', $print_args_code, @args ) };

        is( [ split /\0/, $stdout, -1 ], \@args, $name ) or diag $stderr;
    }
};
