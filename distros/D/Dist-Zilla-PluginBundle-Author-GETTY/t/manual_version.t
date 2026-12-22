#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use Path::Tiny;
use File::Temp qw(tempdir);
use IPC::Cmd qw(can_run);

plan skip_all => "Dist::Zilla::Tester not available"
  unless eval { require Dist::Zilla::Tester; require Dist::Zilla::Chrome::Term; 1 };
plan skip_all => "git binary not available" unless can_run('git');

# manual_version is a Bool switch. The version itself is the top-level
# `version` of dist.ini, which the bundle leaves to PkgVersion.

sub manual_dist {
  my ($authors) = @_;
  my $tempdir  = tempdir(CLEANUP => 1);
  my $dist_dir = path($tempdir, 'dist');
  $dist_dir->child('lib')->mkpath;
  my $author_lines = join '', map { "author = $_\n" } @$authors;
  $dist_dir->child('dist.ini')->spew(<<"CONF");
name = Manual-Test
version = 1.222333
${author_lines}license = Perl_5
copyright_holder = Test

[\@Author::GETTY]
manual_version = 1
no_cpan = 1
CONF
  $dist_dir->child('lib', 'Manual')->mkpath;
  $dist_dir->child('lib', 'Manual', 'Test.pm')
    ->spew("package Manual::Test;\n# ABSTRACT: manual version test\n\n1;\n");

  $dist_dir->child('Changes')->spew_raw("Revision history\n\n1.222333  2026-01-01 00:00:00Z\n\n  - something\n");

  for my $args (
    [qw(init -q)],
    [qw(add -A)],
    ['-c', 'user.email=test@test.de', '-c', 'user.name=Test', 'commit', '-q', '-m', 'init'],
  ) {
    system('git', '-C', "$dist_dir", @$args) == 0 or die "git @{$args} failed: $?";
  }

  my $tzil = Dist::Zilla::Tester->from_config(
    { dist_root => "$dist_dir" },
    { tempdir_root => $tempdir, chrome => Dist::Zilla::Chrome::Term->new },
  );
  $tzil->build;
  return $tzil;
}

sub has_plugin {
  my ($tzil, $class) = @_;
  return scalar grep { ref($_) eq "Dist::Zilla::Plugin::$class" } @{ $tzil->plugins };
}

{
  my $tzil = manual_dist(['Test <test@test.de>']);

  is $tzil->version, '1.222333', 'the top-level dist.ini version is the dist version';
  ok has_plugin($tzil, 'FakeRelease'), 'no_cpan = 1: FakeRelease is the Releaser';
  ok has_plugin($tzil, 'PkgVersion'),  'manual_version = 1: PkgVersion is added';
  ok !has_plugin($tzil, 'AutoVersion'), 'manual_version = 1: no AutoVersion';

  my $pm = $tzil->built_in->child('lib', 'Manual', 'Test.pm')->slurp_utf8;
  like $pm, qr/\$Manual::Test::VERSION\s*=\s*'1\.222333'/, 'the built module carries the manual version';
  like $pm, qr/^=head1 AUTHOR$/m, 'one author is woven as AUTHOR';
  like $pm, qr/^=head1 COPYRIGHT AND LICENSE$/m, 'the legal section is woven as COPYRIGHT AND LICENSE';
}

{
  my $tzil = manual_dist(['Test <test@test.de>', 'Other <other@test.de>']);
  my $pm = $tzil->built_in->child('lib', 'Manual', 'Test.pm')->slurp_utf8;
  like $pm, qr/^=head1 AUTHORS$/m, 'several authors are woven as AUTHORS';
}

done_testing;
