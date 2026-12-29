# Copyright (C) 2026, Sebastian Riedel.
#
# This program is free software, you can redistribute it and/or modify it under the same terms as Perl itself.

use 5.016;
use strict;
use warnings;
use ExtUtils::MakeMaker;

# Deliberately boring, so it keeps working: no probing, no environment switches, no generated code, no compiler flags
# of our own, and nothing but core modules to configure, build, test and run.
WriteMakefile(
  NAME             => 'SQL::Abstract::XS',
  VERSION_FROM     => 'lib/SQL/Abstract/XS.pm',
  ABSTRACT_FROM    => 'lib/SQL/Abstract/XS.pm',
  AUTHOR           => 'Sebastian Riedel <s@kraih.com>',
  LICENSE          => 'perl_5',
  MIN_PERL_VERSION => '5.016',

  OBJECT => '$(BASEEXT)$(OBJ_EXT) sqlaxs$(OBJ_EXT)',
  depend => {'sqlaxs$(OBJ_EXT)' => 'sqlaxs.h ppport.h', '$(BASEEXT)$(OBJ_EXT)' => 'sqlaxs.h ppport.h'},

  # All core since Perl 5.16
  CONFIGURE_REQUIRES => {'ExtUtils::MakeMaker' => '6.52'},
  PREREQ_PM          => {'XSLoader'            => 0},
  TEST_REQUIRES      => {'Test::More'          => '0.88'},

  META_MERGE => {
    'meta-spec'    => {version => 2},
    dynamic_config => 0,
    resources      => {
      license    => ['https://dev.perl.org/licenses/'],
      bugtracker => {web => 'https://github.com/mojolicious/sql-abstract-xs/issues'},
      repository => {
        type => 'git',
        url  => 'https://github.com/mojolicious/sql-abstract-xs.git',
        web  => 'https://github.com/mojolicious/sql-abstract-xs'
      },
    },
    no_index => {directory => ['t', 'xt']},
  },

  clean => {FILES => 'cover_db *.gcov *.gcda *.gcno'},
);
