use strict;
use warnings;
use Test::More;
use File::Path;
use FindBin;
use Cwd ();
use CPAN::Meta;
use ExtUtils::MakeMaker;

# Prereqs in META_MERGE (meta-spec 1.4 keys here, which are converted to
# meta-spec 2 prereqs) should be merged with recommends/suggests/conflicts
# in cpanfile without breaking the structure of the prereqs.

# EUMM < 6.67_04 only gets runtime recommends/conflicts (see
# t/10_old_eumm_meta_spec.t).
my $meta_spec_2 = eval { ExtUtils::MakeMaker->VERSION('6.67_04'); 1 };

# EUMM < 6.57_07 doesn't generate MYMETA.json
my $has_mymeta = eval { ExtUtils::MakeMaker->VERSION('6.57_07'); 1 };

my $cwd = Cwd::cwd();
my $testdir = "$FindBin::Bin/tmp-$$";
eval {
  mkpath $testdir;
  chdir $testdir or die;
  { # generate Makefile.PL
    open my $fh, '>', "$testdir/Makefile.PL" or die;
    print $fh <<'MK_END';
      use strict;
      use warnings;
      use ExtUtils::MakeMaker::CPANfile;
      WriteMakefile(
        NAME => 'Test::EUMM::CPANfile',
        AUTHOR => 'Test',
        VERSION => '0.01',
        META_MERGE => {
          recommends => {
            'Data::Dumper' => '2.00',
            'Exporter' => '5.00',
          },
        },
      );
MK_END
  }
  { # generate cpanfile
    open my $fh, '>', "$testdir/cpanfile" or die;
    print $fh <<'CF_END';
      requires 'File::Spec';
      recommends 'Exporter';
      recommends 'Carp';
      suggests 'Scalar::Util';

      on test => sub {
        recommends 'Test::Pod';
      };
CF_END
  }
};
plan skip_all => "failed to set up a test distribution" if $@;

ok !system($^X, "Makefile.PL"), "ran Makefile.PL";
SKIP: {
  skip "EUMM $ExtUtils::MakeMaker::VERSION doesn't generate MYMETA.json", 8 unless $has_mymeta;

  ok -f "MYMETA.json", "generated MYMETA.json";

  my $meta = eval { CPAN::Meta->load_file("MYMETA.json") };
  ok $meta, "loaded MYMETA.json" or diag $@;
  my $prereqs = $meta ? $meta->effective_prereqs : undef;
  my $get = sub {
    my $req = $prereqs ? $prereqs->requirements_for(@_) : undef;
    $req ? $req->as_string_hash : {};
  };

  ok exists $get->('runtime', 'requires')->{'File::Spec'}, "runtime requires are kept";

  my $recommends = $get->('runtime', 'recommends');
  is $recommends->{'Data::Dumper'} => '2.00', "recommends in META_MERGE are kept";
  is $recommends->{'Exporter'} => '5.00', "recommends in both are merged";
  ok exists $recommends->{'Carp'}, "recommends in cpanfile are kept";

  SKIP: {
    skip "EUMM $ExtUtils::MakeMaker::VERSION doesn't support meta-spec 2 in META_MERGE", 2 unless $meta_spec_2;
    ok exists $get->('runtime', 'suggests')->{'Scalar::Util'}, "suggests in cpanfile are kept";
    ok exists $get->('test', 'recommends')->{'Test::Pod'}, "test recommends in cpanfile are kept";
  }
}

done_testing;

END {
  if ($cwd && $cwd ne Cwd::cwd()) {
    chdir $cwd;
    eval { rmtree $testdir } if $testdir && -d $testdir;
  }
}
