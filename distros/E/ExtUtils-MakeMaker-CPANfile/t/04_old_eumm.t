use strict;
use warnings;
use Test::More;
use File::Path;
use FindBin;
use Cwd ();
use ExtUtils::MakeMaker;
use version;

# With an EUMM that doesn't know TEST_REQUIRES (< 6.63_03) or BUILD_REQUIRES
# (< 6.56), the test/build requires from cpanfile are moved to an older key.
# Pretend to be such an EUMM by lowering $ExtUtils::MakeMaker::VERSION.

# Compares the (pretended) EUMM version with a minimum version
my $at_least = sub {
  my ($eumm_version, $min) = @_;
  eval { version->parse($eumm_version) >= version->parse($min) } ? 1 : 0;
};

my $cwd = Cwd::cwd();
my $testdir = "$FindBin::Bin/tmp-$$";

for my $eumm_version ('6.66', '6.63_02', '6.55', '') {
  # The installed EUMM can't pretend to be a newer one: it doesn't know
  # the params that this module keeps for the newer one.
  if ($eumm_version && !eval { ExtUtils::MakeMaker->VERSION($eumm_version); 1 }) {
    note "skipped EUMM $eumm_version with the older EUMM $ExtUtils::MakeMaker::VERSION";
    next;
  }
  my $label = $eumm_version ? "EUMM $eumm_version" : "installed EUMM";
  my $set_version = $eumm_version
    ? "\$ExtUtils::MakeMaker::VERSION = '$eumm_version';"
    : "";
  my $v = $eumm_version || $ExtUtils::MakeMaker::VERSION;
  my $expected_key = $at_least->($v, '6.63_03') ? 'TEST_REQUIRES'
                   : $at_least->($v, '6.56')    ? 'BUILD_REQUIRES'
                   :                              'PREREQ_PM';
  my $ok = eval {
    rmtree $testdir if -d $testdir;
    mkpath $testdir;
    chdir $testdir or die;
    { # generate Makefile.PL
      open my $fh, '>', "$testdir/Makefile.PL" or die;
      print $fh <<"MK_END";
        use strict;
        use warnings;
        use ExtUtils::MakeMaker::CPANfile;
        $set_version
        WriteMakefile(
          NAME => 'Test::EUMM::CPANfile',
          AUTHOR => 'Test',
          VERSION => '0.01',
          PREREQ_PM => {
            'Test::Simple' => '0.44',
          },
          BUILD_REQUIRES => {
            'ExtUtils::Manifest' => '1.00',
          },
          TEST_REQUIRES => {
            'Test::Builder' => '0.80',
          },
        );
MK_END
    }
    { # generate cpanfile
      open my $fh, '>', "$testdir/cpanfile" or die;
      print $fh <<'CF_END';
        requires 'File::Spec';

        on build => sub {
          requires 'Test::Harness', '2.00';
        };

        on test => sub {
          requires 'Test::More', '0.88';
        };
CF_END
    }
    1;
  };
  plan skip_all => "failed to set up a test distribution" unless $ok;

  ok !system($^X, "Makefile.PL"), "ran Makefile.PL as $label";
  ok -f "Makefile", "generated Makefile";

  my $makefile = do { local $/; open my $fh, '<', "Makefile"; <$fh> } || '';
  my ($prereqs) = $makefile =~ /^#\s+$expected_key\s*=>\s*\{([^}]*)\}/m;
  ok defined $prereqs, "Makefile lists $expected_key";
  like $prereqs, qr/Test::More=>q\[0\.88\]/, "cpanfile test requires are in $expected_key";
  like $prereqs, qr/Test::Builder=>q\[0\.80\]/, "TEST_REQUIRES are in $expected_key";
  if ($expected_key eq 'PREREQ_PM') {
    like $prereqs, qr/Test::Harness=>q\[2\.00\]/, "cpanfile build requires are in PREREQ_PM";
    like $prereqs, qr/ExtUtils::Manifest=>q\[1\.00\]/, "BUILD_REQUIRES are in PREREQ_PM";
  }

  chdir $cwd;
}

done_testing;

END {
  if ($cwd && $cwd ne Cwd::cwd()) {
    chdir $cwd;
  }
  eval { rmtree $testdir } if $testdir && -d $testdir;
}
