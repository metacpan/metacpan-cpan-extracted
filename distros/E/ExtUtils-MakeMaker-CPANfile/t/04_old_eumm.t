use strict;
use warnings;
use Test::More;
use File::Path;
use FindBin;
use Cwd ();

# With an EUMM that doesn't know TEST_REQUIRES (< 6.66_03) or BUILD_REQUIRES
# (< 6.56), the test/build requires from cpanfile are moved to an older key.
# Pretend to be such an EUMM by lowering $ExtUtils::MakeMaker::VERSION.

my $cwd = Cwd::cwd();
my $testdir = "$FindBin::Bin/tmp-$$";

for my $eumm_version ('6.66', '6.55') {
  my $expected_key = $eumm_version eq '6.66' ? 'BUILD_REQUIRES' : 'PREREQ_PM';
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
        \$ExtUtils::MakeMaker::VERSION = '$eumm_version';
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

  ok !system($^X, "Makefile.PL"), "ran Makefile.PL as EUMM $eumm_version";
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
