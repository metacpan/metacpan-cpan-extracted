use strict;
use warnings;
use Test::More;
use File::Path;
use FindBin;
use Cwd ();
use ExtUtils::MakeMaker;
use version;

# EUMM < 7.05_01 doesn't support version ranges in PREREQ_PM etc., and
# treats them as 0, so they should be replaced with their minimum
# versions. Pretend to be such an EUMM by lowering
# $ExtUtils::MakeMaker::VERSION.

# Compares the (pretended) EUMM version with a minimum version
my $at_least = sub {
  my ($eumm_version, $min) = @_;
  eval { version->parse($eumm_version) >= version->parse($min) } ? 1 : 0;
};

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
  my $v = $eumm_version || $ExtUtils::MakeMaker::VERSION;
  my $ranges = $at_least->($v, '7.05_01');
  # where test requires go (see the bonus part of the module)
  my $build_key = $at_least->($v, '6.63_03') ? 'TEST_REQUIRES'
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
          TEST_REQUIRES => {
            'Test::Builder' => '>= 0.30, < 99',
          },
        );
MK_END
    }
    { # generate cpanfile
      open my $fh, '>', "$testdir/cpanfile" or die;
      print $fh <<'CF_END';
        requires 'File::Spec', '>= 0.80, < 99';
        requires 'Carp', '< 99';
        requires 'Exporter', '== 5.00, != 5.01';

        on test => sub {
          requires 'Test::More', '> 0.40, < 99';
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
  unlike $warnings => qr/Unparsable version/i, "no warnings about unparsable versions ($label)";

  my $makefile = do { local $/; open my $fh, '<', "Makefile"; <$fh> } || '';
  my %prereqs;
  for my $key (keys %{{ PREREQ_PM => 1, $build_key => 1 }}) {
    my ($list) = $makefile =~ /^#\s+$key\s*=>\s*\{\s*(.*?)\s*\}\s*$/m;
    ok defined $list, "Makefile lists $key ($label)";
    $prereqs{$key} = { map { /^(\S+?)=>q\[(.*)\]$/ ? ($1 => $2) : () } split /,\s+(?=[\w:]+=>)/, defined $list ? $list : '' };
  }

  my $runtime = $prereqs{PREREQ_PM};
  my $build = $prereqs{$build_key};
  if ($ranges) {
    is $runtime->{'File::Spec'} => '>= 0.80, < 99', "version range is kept ($label)";
    is $runtime->{'Carp'} => '< 99', "range without minimum is kept ($label)";
    is $runtime->{'Exporter'} => '== 5.00', "exact version is kept ($label)";
    is $build->{'Test::More'} => '> 0.40, < 99', "test requires range is kept ($label)";
    is $build->{'Test::Builder'} => '>= 0.30, < 99', "TEST_REQUIRES range is kept ($label)";
  } else {
    is $runtime->{'File::Spec'} => '0.80', "version range is replaced with its minimum ($label)";
    is $runtime->{'Carp'} => '0', "range without minimum is replaced with 0 ($label)";
    is $runtime->{'Exporter'} => '5.00', "exact version is replaced with itself ($label)";
    is $build->{'Test::More'} => '0.40', "test requires range is replaced with its minimum ($label)";
    is $build->{'Test::Builder'} => '0.30', "TEST_REQUIRES range is replaced with its minimum ($label)";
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
