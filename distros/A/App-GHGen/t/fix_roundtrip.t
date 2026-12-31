#!/usr/bin/env perl

# What "ghgen analyze --fix" keeps, and what it loses, when it rewrites a file

use v5.36;

use strict;
use warnings;
use autodie;

use Capture::Tiny qw(capture);
use Cwd qw(getcwd);
use Path::Tiny;
use Test::Most;

my $bin = path(__FILE__)->parent->parent->child('bin/ghgen')->absolute->stringify;

my $workflow = <<'YAML';
---
# A comment, which cannot survive the rewrite
name: Test
on:
  push:
jobs:
  test:
    runs-on: ubuntu-latest
    strategy:
      fail-fast: false
    steps:
    - uses: actions/checkout@v4
      with:
        persist-credentials: false
    - run: echo
      continue-on-error: true
YAML

my $orig = getcwd();
my $dir = Path::Tiny->tempdir;
my $file = $dir->child('.github/workflows/test.yml');
$file->parent->mkpath;
$file->spew_utf8($workflow);

chdir $dir;
my ($out, undef, $status) = capture { system($^X, $bin, 'analyze', '--fix') };
chdir $orig;

is($status >> 8, 0, 'exit 0');
like($out, qr/comments were removed/, 'the loss of comments is reported');

my $fixed = $file->slurp_utf8;
unlike($fixed, qr/#/, 'comments are indeed lost');
like($fixed, qr/^on:$/m, 'the "on" key is not turned into a boolean');
like($fixed, qr/fail-fast: false$/m, 'false stays a boolean');
like($fixed, qr/persist-credentials: false$/m, 'false stays a boolean in "with"');
like($fixed, qr/continue-on-error: true$/m, 'true stays a boolean');
like($fixed, qr/cancel-in-progress: true$/m, 'an added boolean is not quoted');

# A matrix given as an expression has an unknown size
$file->spew_utf8(<<'YAML');
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    strategy:
      matrix: ${{ fromJson(needs.setup.outputs.matrix) }}
    steps:
    - uses: actions/checkout@v6
  b:
    runs-on: ubuntu-latest
    strategy: x
    steps:
    - uses: actions/checkout@v6
YAML

chdir $dir;
($out, my $err, $status) = capture { system($^X, $bin, 'analyze', '--estimate') };
chdir $orig;

is($err, '', '--estimate: nothing on stderr');
like($out, qr/Total issues found:/, '--estimate reaches the summary');

done_testing();
