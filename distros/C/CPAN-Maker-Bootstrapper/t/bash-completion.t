#!/usr/bin/env perl

use strict;
use warnings;

use Cwd qw(abs_path getcwd);
use English qw(-no_match_vars);
use File::Path qw(make_path remove_tree);
use File::Temp qw(tempdir);
use Test::More;

########################################################################
sub write_file {
########################################################################
  my ( $file, $content ) = @_;

  open my $fh, '>', $file
    or die "$file: $OS_ERROR";

  print {$fh} $content;

  close $fh
    or die "$file: $OS_ERROR";

  return;
}

########################################################################
sub read_file {
########################################################################
  my ($file) = @_;

  open my $fh, '<', $file
    or die "$file: $OS_ERROR";

  local $INPUT_RECORD_SEPARATOR;
  my $content = <$fh>;

  close $fh
    or die "$file: $OS_ERROR";

  return $content;
}

########################################################################
sub generate_completion {
########################################################################
  return system( 'make', '-s', 'bash-completion' );
}

my ($completion_mk) = map { abs_path($_) }
  grep { -f $_ } qw(.includes/bash-completion.mk share/bash-completion.mk share/.includes/bash-completion.mk bash-completion.mk);

BAIL_OUT('Cannot locate bash-completion.mk')
  if !$completion_mk;

my $cwd = getcwd;
my $dir = tempdir( CLEANUP => 1 );

chdir $dir
  or die $OS_ERROR;

make_path(qw(bin lib .roles/Plugin));

write_file( 'Makefile', <<"MAKEFILE" );
SHELL := /bin/bash
.SHELLFLAGS := -e -o pipefail -c
NO_ECHO := @
MODULE_NAME := My::Project
MODULE_PATH := lib/Project.pm
PROJECT_NAME := My-Project
MODULINO_ENABLED := 1
ALIAS := my-cli
lc = \$(shell echo '\$(1)' | tr '[:upper:]' '[:lower:]')
include $completion_mk
MAKEFILE

local $ENV{HOME} = $dir;

my $completion = "$dir/.local/share/bash-completion/completions/my-cli";
make_path("$dir/.local/share/bash-completion/completions");

write_file( 'lib/Project.pm', "1;\n" );
write_file( 'bin/my-cli.in', <<'BASH' );
#!/bin/bash
test "$1" = -generate-completion
echo generated >> generation.log
printf '# completion\n'
BASH

write_file( 'my-project.yml', "options: []\n" );
write_file( '.roles/Plugin/role.yml', "roles: {}\n" );

# Use deterministic timestamps rather than sleeping between make calls.
my $old = time - 60;
my $new = time - 30;

my @inputs = qw(lib/Project.pm bin/my-cli.in my-project.yml .roles .roles/Plugin .roles/Plugin/role.yml);

utime $old, $old, @inputs;

########################################################################
subtest 'initial generation and unchanged inputs' => sub {
########################################################################
  is generate_completion(), 0, 'completion generated';
  ok -s $completion, 'completion file exists';
  is read_file('generation.log'), "generated\n", 'generated once';

  is generate_completion(), 0, 'unchanged inputs succeed';
  is read_file('generation.log'), "generated\n", 'completion not regenerated';

  return;
};

########################################################################
subtest 'manifest edits' => sub {
########################################################################
  utime $new - 1, $new - 1, $completion;
  write_file( 'my-project.yml', "options: [help]\n" );
  utime $new, $new, 'my-project.yml';

  is generate_completion(), 0, 'primary manifest change succeeds';
  is read_file('generation.log'), "generated\n" x 2, 'primary manifest triggers regeneration despite custom alias';

  utime $old, $old, 'my-project.yml', 'bin/my-cli';
  utime $new - 1, $new - 1, $completion;
  write_file( '.roles/Plugin/role.yml', "roles: {list: My::Role}\n" );
  utime $new, $new, '.roles/Plugin/role.yml';

  is generate_completion(), 0, 'plugin manifest change succeeds';
  is read_file('generation.log'), "generated\n" x 3, 'plugin manifest triggers regeneration';

  return;
};

########################################################################
subtest 'plugin registration changes' => sub {
########################################################################
  utime $old, $old, '.roles/Plugin/role.yml', 'bin/my-cli';
  utime $new - 1, $new - 1, $completion;

  make_path('.roles/Other');
  write_file( '.roles/Other/role.yml', "roles: {}\n" );
  utime $old, $old, '.roles/Other', '.roles/Other/role.yml';
  utime $new, $new, '.roles';

  is generate_completion(), 0, 'plugin addition succeeds';
  is read_file('generation.log'), "generated\n" x 4, 'new registration triggers regeneration';

  utime $new - 1, $new - 1, $completion;
  remove_tree('.roles/Other');
  utime $new, $new, '.roles';

  is generate_completion(), 0, 'plugin removal succeeds';
  is read_file('generation.log'), "generated\n" x 5, 'removed registration triggers regeneration';

  return;
};

chdir $cwd
  or die $OS_ERROR;

done_testing;

1;
