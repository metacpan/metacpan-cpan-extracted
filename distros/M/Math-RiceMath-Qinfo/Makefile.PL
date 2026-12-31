#!/usr/bin/env perl
use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'Math::RiceMath::Qinfo',
    VERSION_FROM     => 'lib/Math/RiceMath/Qinfo.pm',
    ABSTRACT_FROM    => 'lib/Math/RiceMath/Qinfo.pm',
    MIN_PERL_VERSION => '5.020',
    PREREQ_PM        => { 'Alien::RiceMath' => 0, 'FFI::Platypus' => '2.00' },
    TEST_REQUIRES    => { 'Test2::V0'       => 0 },
    LICENSE          => 'mit',
    AUTHOR           => 'Kevin J. Rice <info@ricemath.com>',
    META_MERGE       => {
        'meta-spec' => { version => 2 },
        license     => [qw(mit apache_2_0)],
        resources   => {
            homepage   => 'https://github.com/ricemath/ricemath-qinfo/blob/HEAD/docs/perl.md',
            repository => {
                type => 'git',
                url  => 'https://github.com/ricemath/ricemath-qinfo.git',
                web  => 'https://github.com/ricemath/ricemath-qinfo',
            },
            bugtracker => { web => 'https://github.com/ricemath/ricemath-qinfo/issues' },
        },
    },
);
