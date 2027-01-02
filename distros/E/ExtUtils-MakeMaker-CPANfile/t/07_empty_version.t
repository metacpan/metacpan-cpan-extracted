use strict;
use warnings;
use Test::More;
use File::Path;
use FindBin;
use Cwd ();
use CPAN::Meta;
use ExtUtils::MakeMaker;

# An empty or undefined version in WriteMakefile parameters means any
# version. Older CPAN::Meta::Requirements dies with it, and newer ones
# warn, so they should be treated as "0" before merging. EUMM 6.55 is
# pretended to see TEST_REQUIRES/BUILD_REQUIRES moved to PREREQ_PM.

# EUMM < 6.57_07 doesn't generate MYMETA.json
my $has_mymeta = eval { ExtUtils::MakeMaker->VERSION('6.57_07'); 1 };

my $cwd = Cwd::cwd();
my $testdir = "$FindBin::Bin/tmp-$$";

for my $eumm_version ('', '6.55') {
  my $label = $eumm_version ? "EUMM $eumm_version" : "installed EUMM";
  my $set_version = $eumm_version
    ? "\$ExtUtils::MakeMaker::VERSION = '$eumm_version';"
    : "";
  my $ok = eval {
    rmtree $testdir if -d $testdir;
    mkpath $testdir;
    chdir $testdir or die;
    { # generate Makefile.PL
      open my $fh, '>', "$testdir/Makefile.PL" or die;
      print $fh <<"MK_END";
        use strict;
        use warnings;
        BEGIN {
          open my \$log, '>', 'warnings.log' or die;
          \$SIG{__WARN__} = sub { print \$log \@_ };
        }
        use ExtUtils::MakeMaker::CPANfile;
        $set_version
        WriteMakefile(
          NAME => 'Test::EUMM::CPANfile',
          AUTHOR => 'Test',
          VERSION => '0.01',
          PREREQ_PM => {
            'Carp' => undef,
            'File::Spec' => '',
          },
          BUILD_REQUIRES => {
            'ExtUtils::Manifest' => '',
          },
          TEST_REQUIRES => {
            'Test::Builder' => undef,
          },
        );
MK_END
    }
    { # generate cpanfile
      open my $fh, '>', "$testdir/cpanfile" or die;
      print $fh <<'CF_END';
        requires 'File::Spec', '0.80';

        on build => sub {
          requires 'ExtUtils::Manifest';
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

  my $warnings = do { local $/; open my $fh, '<', "warnings.log"; <$fh> };
  $warnings = '' unless defined $warnings;
  unlike $warnings => qr/requirement/i, "no warnings about requirements ($label)";

  SKIP: {
    skip "EUMM $ExtUtils::MakeMaker::VERSION doesn't generate MYMETA.json", 6 unless $has_mymeta;

    my $meta = eval { CPAN::Meta->load_file("MYMETA.json") };
    ok $meta, "loaded MYMETA.json" or diag $@;
    my $prereqs = $meta ? $meta->effective_prereqs : undef;
    my %all;
    for my $phase (qw/runtime build test/) {
      my $req = $prereqs ? $prereqs->requirements_for($phase, 'requires') : undef;
      %all = (%all, %{ $req ? $req->as_string_hash : {} });
    }
    is $all{'Carp'} => '0', "undefined version is treated as 0 ($label)";
    is $all{'File::Spec'} => '0.80', "empty version is merged with cpanfile ($label)";
    is $all{'ExtUtils::Manifest'} => '0', "empty BUILD_REQUIRES version is treated as 0 ($label)";
    is $all{'Test::Builder'} => '0', "undefined TEST_REQUIRES version is treated as 0 ($label)";
    is $all{'Test::More'} => '0.88', "cpanfile requires are kept ($label)";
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
