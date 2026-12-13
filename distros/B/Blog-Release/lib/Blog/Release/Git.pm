package Blog::Release::Git;
our $VERSION = '0.001';
# ABSTRACT: Git utility functions for Blog::Release

use strict;
use warnings;
use Exporter 'import';
use DateTime;

our @EXPORT_OK = qw(
  add
  commit
  mv
  rm
  tag
  next_tag
  has_changes
  current_branch
  status_porcelain
);

sub add {
  my (@files) = @_;
  return system('git', 'add', '--', @files) == 0;
}

sub commit {
  my ($message) = @_;
  return system('git', 'commit', '-m', $message) == 0;
}

sub mv {
  my ($from, $to) = @_;
  return system('git', 'mv', '--', $from, $to) == 0;
}

sub rm {
  my (@files) = @_;
  return system('git', 'rm', '-f', '--', @files) == 0;
}

sub tag {
  my ($name, $message) = @_;
  return system('git', 'tag', '-a', '-m', $message, $name) == 0;
}

sub next_tag {
  my $now = DateTime->now()->ymd("");
  open my $fh, "-|", "git", "tag", "--sort=-v:refname"
    or die "Cannot run git tag: $!";
  my $latest = <$fh>;
  close $fh;
  if (defined $latest) {
    chomp $latest;
    if (substr($latest, 0, 8) eq $now) {
      $latest++;
    }
    else {
      $latest = undef;
    }
  }
  $latest //= "${now}00";
}

sub has_changes {
  my ($file) = @_;

  my $output = status_porcelain($file);
  return length($output) > 0;
}

sub status_porcelain {
  my (@files) = @_;
  my @cmd
    = ('git', '-c', 'status.showuntrackedfiles=yes', 'status', '--porcelain');
  push @cmd, '--', @files if @files;

  open my $fh, "-|", @cmd or die "Cannot run git status: $!";
  my $output = do { local $/; <$fh> };
  close $fh;

  return $output // "";
}

sub current_branch {
  open my $fh, "-|", "git", "branch", "--show-current"
    or die "Cannot run git branch: $!";
  my $branch = <$fh>;
  close $fh;

  chomp $branch if defined $branch;
  return $branch // "";
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Blog::Release::Git - Git utility functions for Blog::Release

=head1 VERSION

version 0.001

=head1 SYNOPSIS

  use Blog::Release::Git qw(add commit mv tag);

  add('file1.md', 'file2.md');
  commit('Published articles');
  mv('old.md', 'new.md');
  tag('20260309', 'Release 20260309');

=head1 DESCRIPTION

Blog::Release::Git provides functional utilities for common git operations
used throughout the Blog::Release system. All functions die on failure.

=head1 EXPORTED FUNCTIONS

All functions must be explicitly imported.

=head2 add(@files)

  add('article.md', 'image.png');

Stages files for commit. Dies on failure.

=head2 commit($message)

  commit('Published new article');

Creates a commit with the given message. Dies on failure.

=head2 mv($from, $to)

  mv('draft.md', '20260309-article.md');
  mv('bundle/', '20260309-bundle/');

Moves or renames a file/directory. Dies on failure.

=head2 rm(@files)

  rm('old-draft.md');

Removes files from git. Uses -f to force removal. Dies on failure.

=head2 tag($name, $message)

  tag('20260309', 'Release 20260309');

Creates an annotated tag. Dies on failure.

=head2 next_tag()

  my $tag = next_tag();  # Returns '2026030900' or increments if tag exists

Generates the next release tag based on current date (YYYYMMDD00).
If a tag with today's date already exists, increments the counter.

=head2 has_changes($file)

  if (has_changes('article.md')) {
    # File has uncommitted changes
  }

Returns true if the file has uncommitted changes.

=head2 status_porcelain(@files)

  my $output = status_porcelain('file.md');
  my $all = status_porcelain();  # All files

Returns git status --porcelain output. If files specified, only checks those.
Returns empty string if no changes.

=head2 current_branch()

  my $branch = current_branch();

Returns the current branch name, or empty string if detached HEAD.

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Wesley Schwengle.

This is free software, licensed under:

  The GNU Affero General Public License, Version 3, November 2007

=cut
