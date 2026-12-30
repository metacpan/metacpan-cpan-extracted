#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;

use Config;
use Cwd qw( abs_path );
use File::Basename qw( dirname );
use File::Copy qw( copy );
use File::Find ();
use File::Path qw( make_path );
use File::Temp qw( tempdir );

# t/02-name-guard.t, run against an INSTALLED IO::K8s, decides what that
# IO-K8s ships from its .packlist and the $VERSION of each listed file. This
# test builds throwaway installation trees and runs the guard against them,
# to pin that down:
#
#   * a class file lying in the tree that no .packlist lists is left over from
#     an older IO-K8s (an installer never deletes it) -- no collision;
#   * a class file the .packlist lists that carries the installed IO::K8s's
#     $VERSION IS shipped by IO-K8s -- collision;
#   * a class file the .packlist lists that carries an older $VERSION is left
#     over too: ExtUtils::Install keeps the .packlist entries of the release
#     it upgrades from -- no collision;
#   * a class file the .packlist lists that a tombstone overwrote says
#     nothing about IO-K8s any more -- that comparison is skipped, with why;
#   * without a .packlist there is nothing reliable to compare -- skip.

my $ROOT = abs_path(dirname(__FILE__).'/..');
my $LIB  = $ROOT.'/lib';

# Every file below lib/, relative to it and always with "/" -- the way the
# guard names them. (File::Spec->abs2rel answers with "\" on MSWin32.)
my @lib_files;
File::Find::find(
  {
    no_chdir => 1,
    wanted   => sub {
      push @lib_files, substr($File::Find::name, length($LIB) + 1) if -f $_;
    },
  },
  $LIB,
);

# A copy of lib/ and the guard in a directory of their own, so that neither a
# sibling io-k8s-p5 checkout nor IO_K8S_LIB can answer instead of the tree.
my $dist = tempdir( CLEANUP => 1 ).'/dist';
make_path($dist.'/t');
copy($ROOT.'/t/02-name-guard.t', $dist.'/t/02-name-guard.t')
  or BAIL_OUT('cannot copy the guard: '.$!);
for my $rel (@lib_files) {
  make_path(dirname($dist.'/lib/'.$rel));
  copy($LIB.'/'.$rel, $dist.'/lib/'.$rel) or BAIL_OUT('copy lib/'.$rel.': '.$!);
}

# A tombstone name to play with: first one in lib/IO/K8s/Api/*/*/.
my ( $victim ) = sort grep { m{^IO/K8s/Api/[^/]+/[^/]+/[^/]+\.pm\z} } @lib_files;
BAIL_OUT('no tombstone found in lib/') unless $victim;
( my $package = $victim ) =~ s{/}{::}g;
$package =~ s/\.pm\z//;

sub write_file {
  my ( $file, $content ) = @_;
  make_path(dirname($file));
  open my $fh, '>', $file or BAIL_OUT('cannot write '.$file.': '.$!);
  print {$fh} $content;
  close $fh;
}

my $IO_K8S_VERSION = '9999.000';

# The victim's file as whoever wrote it last leaves it. Every IO-K8s release
# stamps its version into every module. The tombstone carries the installed
# IO::K8s's version on purpose: the two distributions release in step, so a
# version alone does not tell a tombstone from IO-K8s's own file.
my %victim_by = (
  current   => "package $package;\nour \$VERSION = '$IO_K8S_VERSION';\n1;\n",
  older     => "package $package;\nour \$VERSION = '1.100';\n1;\n",
  tombstone => "package $package;\nour \$VERSION = '$IO_K8S_VERSION';\n"
    ."die __PACKAGE__.' is gone';\n",
);

# An installation tree as ExtUtils::MakeMaker leaves it: modules in lib,
# .packlist in the arch directory beside it. $listed names the files the
# .packlist lists besides IO/K8s.pm; $by says who wrote the victim's file.
sub install_tree {
  my ( $listed, $by ) = @_;
  my $tree = tempdir( CLEANUP => 1 );
  my ( $lib, $arch ) = ( $tree.'/lib', $tree.'/arch' );
  write_file($lib.'/IO/K8s.pm', "package IO::K8s;\nour \$VERSION = '$IO_K8S_VERSION';\n1;\n");
  # the file lies in the tree in every case: left over, shipped or overwritten
  write_file($lib.'/'.$victim, $victim_by{$by});
  if ($listed) {
    write_file($arch.'/auto/IO/K8s/.packlist',
      join('', map { $lib.'/'.$_."\n" } 'IO/K8s.pm', @{$listed}));
  }
  else { make_path($arch) }
  return ( $lib, $arch );
}

sub run_guard {
  my ( $lib, $arch ) = @_;
  local $ENV{PERL5LIB} = join($Config{path_sep}, $lib, $arch);
  delete local $ENV{IO_K8S_LIB};
  # The guard finds its distribution from its own path. No "cd" first:
  # cmd.exe does not change drives with it, and TEMP may be on another one.
  my $out = qx{"$^X" -I"$dist/lib" "$dist/t/02-name-guard.t" 2>&1};
  return ( $? >> 8, $out );
}

{
  my ( $status, $out ) = run_guard(install_tree([], 'older'));
  is($status, 0, 'a class file no .packlist lists is not a collision')
    or diag($out);
  like($out, qr/^ok \d+ - \Q$package\E is not shipped by IO-K8s$/m,
    'the guard compared the class') or diag($out);
  unlike($out, qr/^1\.\.0/m, 'the guard did not skip');
}

{
  my ( $status, $out ) = run_guard(install_tree([ $victim ], 'current'));
  isnt($status, 0,
    'a listed class file with the installed IO::K8s version is a collision');
  like($out, qr/\Q$package\E is shipped by BOTH distributions/,
    'the collision names the class') or diag($out);
}

{
  # an upgrade from an IO-K8s that shipped the name: the entry stays
  my ( $status, $out ) = run_guard(install_tree([ $victim ], 'older'));
  is($status, 0, 'a listed class file an older IO-K8s left is not a collision')
    or diag($out);
  like($out, qr/^ok \d+ - \Q$package\E is not shipped by IO-K8s$/m,
    'the guard compared the class') or diag($out);
}

{
  my ( $status, $out ) = run_guard(install_tree([ $victim ], 'tombstone'));
  is($status, 0, 'a listed class file a tombstone overwrote does not fail')
    or diag($out);
  like($out, qr/^ok \d+ # skip \Q$package\E: .*tombstone/m,
    'its comparison is skipped and says why') or diag($out);
}

{
  my ( $status, $out ) = run_guard(install_tree(undef, 'older'));
  is($status, 0, 'an installed IO::K8s without a .packlist does not fail');
  like($out, qr/^1\.\.0 # SKIP .*no \.packlist/m,
    'it skips and says why') or diag($out);
}

done_testing;
