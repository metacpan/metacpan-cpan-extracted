use strict;
use warnings;
use Test::More;
use File::Path;
use FindBin;
use Cwd ();
use CPAN::Meta;
use ExtUtils::MakeMaker;

# EUMM < 6.57_07 doesn't generate MYMETA.json
my $has_mymeta = eval { ExtUtils::MakeMaker->VERSION('6.57_07'); 1 };

my $cwd = Cwd::cwd();
my $testdir = "$FindBin::Bin/tmp-$$";
eval {
  mkpath $testdir;
  chdir $testdir;
  { # generate Makefile.PL
    open my $fh, '>', "$testdir/Makefile.PL" or die;
    print $fh <<'MK_END';
      use strict;
      use warnings;
      use ExtUtils::MakeMaker::CPANfile;
      print "# EUMM version: ", $ExtUtils::MakeMaker::VERSION, "\n";
      WriteMakefile(
        NAME => 'Test::EUMM::CPANfile',
        AUTHOR => 'Test',
        # The following should not let EUMM warn even if it's old
        LICENSE => 'perl',
        MIN_PERL_VERSION => '5.008001', # Lancaster consensus
        META_ADD => {
          resources => {
            repository => 'https://github.com/charsbar/Test-EUMM-CPANfile',
          },
        },
        META_MERGE => {},
        CONFIGURE_REQUIRES => {},
        BUILD_REQUIRES => {},
        TEST_REQUIRES => {},
        PREREQ_PM => {
          'ExtUtils::Manifest' => '0',
        },
      );
MK_END
  }
note do { local $/; open my $fh, '<', "$testdir/Makefile.PL"; <$fh> };
  { # generate cpanfile
    open my $fh, '>', "$testdir/cpanfile" or die;
    print $fh <<'CF_END';
      requires 'ExtUtils::MakeMaker', '6.17';
      recommends 'Exporter';

      on configure => sub {
        requires 'ExtUtils::MakeMaker', '6.30';
      };

      on build => sub {
        requires 'Test::More', '0.47';
      };

      on test => sub {
        requires 'Test::More', '0.88';
      };
CF_END
  }
  { # generate .pm file
    open my $fh, '>', "$testdir/CPANfile.pm" or die;
    print $fh "package #\n", "Test::EUMM::CPANfile;\n", "1;\n";
  }
};
plan skip_all => "failed to set up a test distribution" if $@;

ok !system($^X, "Makefile.PL"), "ran Makefile.PL";
ok -f "Makefile", "generated Makefile";

my $makefile = do { local $/; open my $fh, '<', "Makefile"; <$fh> };
ok $makefile && $makefile =~ /(?:_REQUIRES|PREREQ_PM)\s*=>\s*{\s*[^{]*ExtUtils::MakeMaker\s*=>\s*q\[/, "EUMM is listed as some kind of prereqs";
ok $makefile && $makefile =~ /(?:_REQUIRES|PREREQ_PM)\s*=>\s*{\s*[^{]*Test::More\s*=>\s*q\[/, "Test::More is listed as some kind of prereqs";

SKIP: {
  skip "EUMM $ExtUtils::MakeMaker::VERSION doesn't generate MYMETA.json", 5 unless $has_mymeta;

  my $meta = eval { CPAN::Meta->load_file("$testdir/MYMETA.json") };
  ok $meta, "loaded MYMETA.json" or diag $@;
  my $prereqs = $meta ? $meta->effective_prereqs : undef;
  my $get = sub {
    my $req = $prereqs ? $prereqs->requirements_for(@_) : undef;
    $req ? $req->as_string_hash : {};
  };

  my $repository = $meta ? $meta->resources->{repository} : undef;
  is $repository && $repository->{url} => 'https://github.com/charsbar/Test-EUMM-CPANfile', "repository is kept intact";
  ok exists $get->('runtime', 'recommends')->{'Exporter'}, "Exporter is kept intact as a runtime recommends";
  ok exists $get->('runtime', 'requires')->{'ExtUtils::Manifest'}, "ExtUtils::Manifest is kept intact as a runtime requires";
  is $get->('runtime', 'requires')->{'ExtUtils::MakeMaker'} => '6.17', "EUMM is listed as a runtime requires";

  note do { local $/; open my $fh, '<', "$testdir/MYMETA.json"; <$fh> };
}

done_testing;

END {
  if ($cwd && $cwd ne Cwd::cwd()) {
    chdir $cwd;
    eval { rmtree $testdir } if $testdir && -d $testdir;
  }
}
