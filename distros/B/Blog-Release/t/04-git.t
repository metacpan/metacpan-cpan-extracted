#!/usr/bin/env perl
use Test::Lib;
use Blog::Release::Test;
use Blog::Release::Git qw(
  add commit mv rm tag next_tag
  has_changes status_porcelain current_branch
);

use File::Path qw(make_path);

my $tmpdir = create_test_repo();

# Test add and commit
{
  write_file('test.txt', "test content\n");

  lives_ok { add('test.txt') } 'add succeeds';
  lives_ok { commit('Initial commit') } 'commit succeeds';

  my $output = status_porcelain();
  is($output, "", 'no uncommitted changes after commit');
}

# Test has_changes
{
  ok(!has_changes('test.txt'), 'committed file has no changes');

  write_file('test.txt', "test content\nmore content\n");

  ok(has_changes('test.txt'), 'modified file has changes');

  add('test.txt');
  commit('Update test.txt');
}

# Test mv
{
  lives_ok { mv('test.txt', 'renamed.txt') } 'mv succeeds';

  ok(-f 'renamed.txt', 'file renamed');
  ok(!-f 'test.txt', 'old file gone');

  commit('Renamed file');
}

# Test rm
{
  write_file('to-delete.txt', "delete me\n");

  add('to-delete.txt');
  commit('Add file to delete');

  lives_ok { rm('to-delete.txt') } 'rm succeeds';
  ok(!-f 'to-delete.txt', 'file removed');

  commit('Removed file');
}

# Test tag
{
  lives_ok { tag('2020010100', 'First release of jan 1st 2020') } 'tag succeeds';

  open my $fh, "-|", "git", "tag", "--sort=v:refname" or die $!;
  my @tags = <$fh>;
  close $fh;
  cmp_deeply(\@tags, [ignore(),"2020010100\n"], 'tag created');
}

# Test next_tag
{
  my $override = Sub::Override->new(
    'DateTime::ymd' => sub { return '20260303' }
  );

  my $tag1 = next_tag();
  like($tag1, qr/^\d{8}00$/, 'first tag of day ends in 00');

  tag($tag1, "Release $tag1");

  my $tag2 = next_tag();
  like($tag2, qr/^\d{8}01$/, 'second tag of day ends in 01');

  cmp_ok($tag2, '>', $tag1, 'tag increments');
}

# Test current_branch
{
  my $branch = current_branch();
  like($branch, qr/^(?:master|main)$/, 'on default branch');

  system('git checkout -q -b test-branch') == 0 or die "checkout failed";

  $branch = current_branch();
  is($branch, 'test-branch', 'current_branch returns correct branch');

  system('git checkout -q -') == 0 or die "checkout failed";
}

# Test status_porcelain
{
  write_file('unstaged.txt', "unstaged\n");

  my $status = status_porcelain();
  like($status, qr/unstaged\.txt/, 'status shows unstaged file');

  my $specific = status_porcelain('unstaged.txt');
  like($specific, qr/unstaged\.txt/, 'status for specific file');

  my $other = status_porcelain('renamed.txt');
  is($other, "", 'status empty for clean file');

  add('unstaged.txt');
  commit('Add unstaged file');
}

# Test directory mv (for bundles)
{
  make_path('test-bundle');
  write_file('test-bundle/index.md', "bundle content\n");

  add('test-bundle/index.md');
  commit('Add bundle');

  lives_ok { mv('test-bundle', 'renamed-bundle') } 'mv directory succeeds';

  ok(-d 'renamed-bundle', 'directory renamed');
  ok(-f 'renamed-bundle/index.md', 'contents preserved');
  ok(!-d 'test-bundle', 'old directory gone');

  commit('Renamed bundle');
}

# Test error handling
{
  ok(!add('nonexistent.txt'), 'add nonexistent file dies');
  ok(!mv('nope.txt', 'also-nope.txt'), 'mv nonexistent file dies');
  ok(!rm('not-here.txt'), 'rm nonexistent file dies');
}

done_testing();

