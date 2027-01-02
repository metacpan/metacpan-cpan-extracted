use strict;
use warnings;
use Test::More;
use File::Path;
use FindBin;
use Cwd ();
use ExtUtils::MakeMaker::CPANfile;

plan skip_all => "requires EUMM 6.52 (CONFIGURE_REQUIRES)" unless eval { ExtUtils::MakeMaker->VERSION('6.52') };

# A release's META has the version of ExtUtils::MakeMaker::CPANfile it needs.
# Configuring the release keeps that version, whatever version is installed.
my $current = $ExtUtils::MakeMaker::CPANfile::VERSION;
my $cwd = Cwd::cwd();
my $testdir = "$FindBin::Bin/tmp-$$";

my $json = <<'META_END';
{
  "abstract" : "test", "author" : [ "Test" ], "dynamic_config" : 0,
  "generated_by" : "hand", "license" : [ "perl_5" ],
  "meta-spec" : { "version" : 2 },
  "name" : "Test-EUMM-CPANfile", "release_status" : "stable", "version" : "0.01",
  "prereqs" : { "configure" : { "requires" : { "ExtUtils::MakeMaker::CPANfile" : "0.06" } } }
}
META_END
(my $json_without = $json) =~ s/ExtUtils::MakeMaker::CPANfile/ExtUtils::MakeMaker/;
(my $json_zero = $json) =~ s/"0\.06"/"0"/;

my $yml = <<'META_END';
---
abstract: test
author:
  - Test
configure_requires:
  ExtUtils::MakeMaker::CPANfile: '0.06'
dynamic_config: 0
generated_by: hand
license: perl
meta-spec:
  version: '1.4'
name: Test-EUMM-CPANfile
version: '0.01'
META_END

test('no META', {}, '', $current);
test('META.json', { 'META.json' => $json }, '', '0.06');
test('META.yml', { 'META.yml' => $yml }, '', '0.06');
test('META.json without EUMM::CPANfile', { 'META.json' => $json_without }, '', $current);
test('broken META.json', { 'META.json' => '{' }, '', $current);
test('META.json with version 0 (any version)', { 'META.json' => $json_zero }, '', '0');
test('META.json, and a lower version in cpanfile', { 'META.json' => $json }, '0.04', '0.06');
test('META.json, and a higher version in cpanfile', { 'META.json' => $json }, '0.08', '0.08');

# A META of another (older) release, e.g. left in a checkout, isn't of
# the release being configured. Its version shouldn't be carried over.
my $version_pm = "package Test::EUMM::CPANfile;\nour \$VERSION = '%s';\n1;\n";
test('META.json of an older release', { 'META.json' => $json }, '', $current, "VERSION => '0.02'");
test('META.yml of an older release', { 'META.yml' => $yml }, '', $current, "VERSION => '0.02'");
test('META.json, and the same version written differently', { 'META.json' => $json }, '', '0.06', "VERSION => '0.010'");
test('META.json, and VERSION_FROM', { 'META.json' => $json, 'Version.pm' => sprintf($version_pm, '0.01') }, '', '0.06', "VERSION_FROM => 'Version.pm'");
test('META.json of an older release, and VERSION_FROM', { 'META.json' => $json, 'Version.pm' => sprintf($version_pm, '0.02') }, '', $current, "VERSION_FROM => 'Version.pm'");

sub test {
  my ($name, $files, $in_cpanfile, $expected, $version) = @_;
  $version = "VERSION => '0.01'" unless defined $version;

  mkpath $testdir;
  chdir $testdir or die $!;
  my %files = (
    %$files,
    'Makefile.PL' => <<"MK_END",
use strict;
use warnings;
use ExtUtils::MakeMaker::CPANfile;
WriteMakefile(NAME => 'Test::EUMM::CPANfile', AUTHOR => 'Test', $version);
MK_END
    'cpanfile' => $in_cpanfile
      ? "on configure => sub { requires 'ExtUtils::MakeMaker::CPANfile', '$in_cpanfile' };\n"
      : "requires 'File::Spec';\n",
  );
  for my $file (keys %files) {
    open my $fh, '>', $file or die "$file: $!";
    print $fh $files{$file};
    close $fh;
  }

  ok !system($^X, "Makefile.PL"), "$name: ran Makefile.PL";
  my $makefile = do { local $/; open my $fh, '<', "Makefile"; <$fh> } || '';
  ($version) = $makefile =~ /^#\s+CONFIGURE_REQUIRES\s*=>\s*\{[^}]*ExtUtils::MakeMaker::CPANfile=>q\[([^\]]*)\]/m;
  is $version, $expected, "$name: requires $expected";

  chdir $cwd;
  rmtree $testdir;
}

done_testing;

END {
  if ($cwd && $cwd ne Cwd::cwd()) {
    chdir $cwd;
  }
  eval { rmtree $testdir } if $testdir && -d $testdir;
}
