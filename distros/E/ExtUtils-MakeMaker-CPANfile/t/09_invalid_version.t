use strict;
use warnings;
use Test::More;
use File::Path;
use FindBin;
use Cwd ();
use CPAN::Meta;
use ExtUtils::MakeMaker;

# An unparsable version in WriteMakefile parameters falls back to its
# leading digits (or 0) with a warning, or to a decimal number if it looks
# like one (e.g. "1e1"), by EUMM (7.12 and later), but
# CPAN::Meta::Requirements dies with it, so it should fall back in the
# same way before merging.
# EUMM 6.55 is pretended to see TEST_REQUIRES/BUILD_REQUIRES moved to
# PREREQ_PM.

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
            'Carp' => 'abc',
            'File::Spec' => 'xyz',
            'Exporter' => '1e1',
          },
          BUILD_REQUIRES => {
            'ExtUtils::Manifest' => 'not-a-version',
          },
          TEST_REQUIRES => {
            'Test::Builder' => '1.2.3.4.x',
          },
        );
MK_END
    }
    { # generate cpanfile
      open my $fh, '>', "$testdir/cpanfile" or die;
      print $fh <<'CF_END';
        requires 'File::Spec', '0.80';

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
  my %fallback = (
    'Carp' => '0',
    'File::Spec' => '0',
    'ExtUtils::Manifest' => '0',
    'Test::Builder' => '1.2',
  );
  for my $module (sort keys %fallback) {
    like $warnings => qr/Unparsable version '[^']+' for prerequisite \Q$module\E treated as \Q$fallback{$module}\E\n/,
      "warned about the version of $module ($label)";
  }
  unlike $warnings => qr/Unparsable version .* for prerequisite Exporter/, "no warning about a decimal number ($label)";
  unlike $warnings => qr/Invalid version format|Can't convert/, "no errors from CPAN::Meta::Requirements ($label)";

  SKIP: {
    skip "EUMM $ExtUtils::MakeMaker::VERSION doesn't generate MYMETA.json", 7 unless $has_mymeta;

    my $meta = eval { CPAN::Meta->load_file("MYMETA.json") };
    ok $meta, "loaded MYMETA.json" or diag $@;
    my $prereqs = $meta ? $meta->effective_prereqs : undef;
    my %all;
    for my $phase (qw/runtime build test/) {
      my $req = $prereqs ? $prereqs->requirements_for($phase, 'requires') : undef;
      %all = (%all, %{ $req ? $req->as_string_hash : {} });
    }
    is $all{'Carp'} => '0', "unparsable version is treated as 0 ($label)";
    is $all{'File::Spec'} => '0.80', "unparsable version is merged with cpanfile ($label)";
    is $all{'ExtUtils::Manifest'} => '0', "unparsable BUILD_REQUIRES version is treated as 0 ($label)";
    is $all{'Test::Builder'} => '1.2', "unparsable TEST_REQUIRES version is treated as its leading digits ($label)";
    # "10.000000", which may be written as "10." in MYMETA (e.g. perl 5.8.9)
    like $all{'Exporter'} => qr/^10\.0*$/, "decimal number is converted ($label)";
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
