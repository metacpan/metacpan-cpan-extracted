#!/usr/bin/env perl

use strict;
use warnings;

use English qw(-no_match_vars);
use File::Temp qw(tempfile tempdir);
use File::Which qw(which);
use Test::Exit;
use Test::More;
use CLI::Simple;

my $bash = which('bash');
plan skip_all => 'Bash not available'
  if !$bash;

{
  package Local::Completion::App;

  use parent qw(CLI::Simple);
}

########################################################################
sub complete_words {
########################################################################
  my ( $script, @words ) = @_;

  my $code = <<'BASH';
source "$1"
shift
COMP_WORDS=("$@")
COMP_CWORD=$(("${#COMP_WORDS[@]}" - 1))
_cli_simple_myapp
for candidate in "${COMPREPLY[@]}"; do
  printf '%s\n' "$candidate"
done
BASH

  open my $fh, '-|', $bash, '--noprofile', '--norc', '-c', $code, 'bash', $script, @words
    or die $OS_ERROR;

  my @result = <$fh>;

  close $fh
    or die "Bash completion failed: $CHILD_ERROR";

  chomp @result;

  return [sort @result];
}

my ( $fh, $manifest ) = tempfile( UNLINK => 1 );

print {$fh} <<'YAML';
---
abbreviations: 1
options:
  - help|h
  - profile|p=s
  - site-id=i
  - commenter-id=i
  - reason=s
  - verbose!
  - count:i
roles:
  commenter:
    role: Local::Completion::Unloaded
    options:
      - site-id
    commands:
      list:
        description: List commenters
      ban:
        description: Ban a commenter
        options:
          - commenter-id
          - reason
      audit:
        commands:
          recent:
            description: Recent activity
  other: Local::Completion::Other
alias:
  commands:
    com: commenter
    remove: commenter ban
  options:
    id: commenter-id
YAML

close $fh
  or die $OS_ERROR;

CLI::Simple->_load_manifest( 'Local::Completion::App', $manifest );

my ( $output, $script ) = tempfile( UNLINK => 1 );

{
  local @ARGV = qw(-generate-completion);
  local $ENV{MODULINO_WRAPPER} = 'myapp';
  local *STDOUT = $output;

  exits_ok {
    Local::Completion::App->main;
  }
  'generate completion without composing roles';
}

close $output
  or die $OS_ERROR;

is( system( $bash, '-n', $script ), 0, 'generated Bash syntax is valid' );

########################################################################
subtest 'command discovery' => sub {
########################################################################
  my $root = [qw(com commenter other remove)];
  my $group = [qw(audit ban list)];

  is_deeply( complete_words( $script, 'myapp', q{} ), $root, 'root commands and aliases' );

  is_deeply( complete_words( $script, 'myapp', 'commenter', q{} ), $group, 'immediate children' );

  is_deeply(
    complete_words( $script, qw(myapp --profile sandbox commenter --site-id 7), q{} ),
    $group, 'interspersed option values ignored',
  );

  is_deeply(
    complete_words( $script, qw(myapp -p commenter com au), q{} ),
    ['recent'], 'short option, alias and abbreviated child',
  );

  is_deeply(
    complete_words( $script, qw(myapp --pro sandbox commenter), q{} ),
    $group, 'unambiguous option abbreviation recognized',
  );

  is_deeply(
    complete_words( $script, qw(myapp --profile=commenter commenter), q{} ),
    $group, 'inline value ignored',
  );

  is_deeply(
    complete_words( $script, qw(myapp --profile = commenter commenter), q{} ),
    $group, 'standalone Bash word break supported',
  );

  is_deeply(
    complete_words( $script, qw(myapp --count 5 commenter), q{} ),
    $group, 'optional numeric value ignored',
  );

  is_deeply(
    complete_words( $script, qw(myapp --count commenter), q{} ),
    $group, 'optional numeric option does not consume command',
  );

  return;
};

########################################################################
subtest 'option scope' => sub {
########################################################################
  my @global = qw(--count --help --no-verbose --profile --verbose);
  my @parent = sort ( @global, '--site-id' );
  my @leaf = sort ( @parent, qw(--commenter-id --id --reason) );

  is_deeply( complete_words( $script, qw(myapp --) ), [sort @global], 'root global options' );

  is_deeply( complete_words( $script, qw(myapp commenter --) ), \@parent, 'group scope' );

  is_deeply( complete_words( $script, qw(myapp commenter ban --) ), \@leaf, 'inherited leaf scope' );

  is_deeply( complete_words( $script, qw(myapp remove --) ), \@leaf, 'alias inherits target scope' );

  is_deeply(
    complete_words( $script, qw(myapp commenter list ban --) ),
    \@parent, 'leaf argument does not change command path',
  );

  is_deeply(
    complete_words( $script, qw(myapp other --) ),
    [sort @global], 'unrelated scoped options omitted',
  );

  is_deeply(
    complete_words( $script, qw(myapp commenter ban --comm) ),
    ['--commenter-id'], 'option prefix matched',
  );

  is_deeply(
    complete_words( $script, qw(myapp commenter ban -- --comm) ),
    [], 'end-of-options marker respected',
  );

  return;
};

########################################################################
subtest 'option values' => sub {
########################################################################
  my $directory = tempdir( CLEANUP => 1 );
  my $file = "$directory/file name";

  open my $test, '>', $file
    or die $OS_ERROR;
  close $test
    or die $OS_ERROR;

  is_deeply(
    complete_words( $script, qw(myapp --profile), "$directory/fi" ),
    [$file], 'option value completion preserves spaces',
  );

  is_deeply(
    complete_words( $script, 'myapp', "--profile=$directory/fi" ),
    ["--profile=$file"], 'inline value completion preserves prefix',
  );

  return;
};

done_testing;

1;
