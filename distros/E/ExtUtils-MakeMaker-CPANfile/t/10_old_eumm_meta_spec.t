use strict;
use warnings;
use Test::More;
use File::Path;
use FindBin;
use Cwd ();
use CPAN::Meta;
use ExtUtils::MakeMaker;

# EUMM < 6.67_04 removes all the prereqs if meta-spec is specified in
# META_ADD/META_MERGE (RT#85406), so recommends/conflicts should not be
# passed as meta-spec 2 prereqs to such an EUMM. Pretend to be such an
# EUMM by lowering $ExtUtils::MakeMaker::VERSION.

# EUMM < 6.57_07 doesn't generate MYMETA.json
my $has_mymeta = eval { ExtUtils::MakeMaker->VERSION('6.57_07'); 1 };

# EUMM 7.25_01 - 7.27_00 (i.e. 7.26) drops meta-spec 1.4 recommends/
# conflicts in META_MERGE (RT#121913, fixed in 7.27_01), which are used
# when this module sees an older EUMM.
my $drops_v14_recommends =
  eval { ExtUtils::MakeMaker->VERSION('7.25_01'); 1 } &&
  !eval { ExtUtils::MakeMaker->VERSION('7.27_01'); 1 };

my $cwd = Cwd::cwd();
my $testdir = "$FindBin::Bin/tmp-$$";

for my $eumm_version ('6.66', '') {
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
            'ExtUtils::Manifest' => '0',
          },
        );
MK_END
    }
    { # generate cpanfile
      open my $fh, '>', "$testdir/cpanfile" or die;
      print $fh <<'CF_END';
        requires 'File::Spec';
        recommends 'Exporter';
        conflicts 'Test::Harness', '< 2.00';

        on test => sub {
          requires 'Test::More', '0.88';
        };
CF_END
    }
    1;
  };
  plan skip_all => "failed to set up a test distribution" unless $ok;

  ok !system($^X, "Makefile.PL"), "ran Makefile.PL as $label";
  SKIP: {
    skip "EUMM $ExtUtils::MakeMaker::VERSION doesn't generate MYMETA.json", 7 unless $has_mymeta;

    ok -f "MYMETA.json", "generated MYMETA.json";

    my $meta = eval { CPAN::Meta->load_file("MYMETA.json") };
    ok $meta, "loaded MYMETA.json" or diag $@;
    my $prereqs = $meta ? $meta->effective_prereqs : undef;
    my $get = sub {
      my $req = $prereqs ? $prereqs->requirements_for(@_) : undef;
      $req ? $req->as_string_hash : {};
    };

    my $runtime = $get->('runtime', 'requires');
    ok exists $runtime->{'File::Spec'}, "cpanfile requires are kept ($label)";
    ok exists $runtime->{'ExtUtils::Manifest'}, "PREREQ_PM is kept ($label)";

    my $build_or_test = {
      %{ $get->('build', 'requires') },
      %{ $get->('test', 'requires') },
    };
    is $build_or_test->{'Test::More'} => '0.88', "test requires are kept ($label)";

    SKIP: {
      skip "EUMM $ExtUtils::MakeMaker::VERSION drops meta-spec 1.4 recommends/conflicts (RT#121913)", 2
        if $eumm_version && $drops_v14_recommends;

      ok exists $get->('runtime', 'recommends')->{'Exporter'}, "recommends are kept ($label)";
      is $get->('runtime', 'conflicts')->{'Test::Harness'} => '< 2.00', "conflicts are kept ($label)";
    }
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
