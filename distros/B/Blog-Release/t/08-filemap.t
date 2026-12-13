#!/usr/bin/env perl
use Test::Lib;
use Blog::Release::Test;
use Blog::Release::Config;
use Blog::Release::FileMap;
use File::Path qw(make_path);

my $tmpdir = create_test_repo();

create_config();

my $config = new_config(config_file => 'release.yml');

# Test initial generation (no previous map)
{
  write_file('public/index.html', "<html>Home</html>");
  write_file('public/post.html', "<html>Post</html>");

  my $fm = Blog::Release::FileMap->new(config => $config);

  ok(!-f 'filemap', 'no mapfile initially');

  ok($fm->has_changes(), 'has changes on first run');

  ok(-f 'filemap', 'mapfile created');
}

# Test no changes
{
  my $fm = Blog::Release::FileMap->new(config => $config);

  ok(!$fm->has_changes(), 'no changes when content same');
}

# Test file modified
{
  write_file('public/index.html', "<html>Home Updated</html>");

  my $fm = Blog::Release::FileMap->new(config => $config);

  ok($fm->has_changes(), 'detects modified file');
}

# Test file added
{
  write_file('public/new.html', "<html>New</html>");

  my $fm = Blog::Release::FileMap->new(config => $config);

  ok($fm->has_changes(), 'detects added file');
}

# Test file deleted
{
  unlink 'public/new.html';

  my $fm = Blog::Release::FileMap->new(config => $config);

  ok($fm->has_changes(), 'detects deleted file');
}

# Test subdirectories
{
  make_path('public/subdir');
  write_file('public/subdir/page.html', "<html>Sub</html>");

  my $fm = Blog::Release::FileMap->new(config => $config);

  ok($fm->has_changes(), 'detects changes in subdirectories');
}

# Test binary files
{
  write_file('public/image.png', "\x89PNG\r\n\x1a\n...");

  my $fm = Blog::Release::FileMap->new(config => $config);

  ok($fm->has_changes(), 'handles binary files');
}

done_testing();

