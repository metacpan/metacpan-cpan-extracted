use strict;
use warnings;
use PDL::Core::Dev;
use ExtUtils::MakeMaker;

my $package = [qw(iir.pd Iir PDL::DSP::Iir)];
my %hash = pdlpp_stdargs($package);

$hash{VERSION_FROM} = 'iir.pd';
$hash{ABSTRACT_FROM} = 'iir.pd';
$hash{LICENSE} = 'perl';
$hash{AUTHOR} = 'John Lapeyre <jlapeyre@cpan.org>';

$hash{CONFIGURE_REQUIRES}  = {
  "PDL" => '2.106', # latest at time of writing
};
$hash{TEST_REQUIRES}  = {
  "Test::More" => '0.88',
  "Test::PDL" => 0,
};
$hash{PREREQ_PM}  = {
  "Exporter" => 0,
  "PDL" => 0,
};

my $package_name = $package->[2];
(my $repo = $package_name) =~ s#::#-#g;
$repo = "PDLPorters/$repo";
$hash{META_MERGE}  = {
  "meta-spec" => { version => 2 },
  resources => {
    homepage => 'http://pdl.perl.org/',
    bugtracker  => {web=>"https://github.com/$repo/issues"},
    repository  => {
      url => "git://github.com/$repo.git",
      type => 'git',
      web => "https://github.com/$repo",
    },
    x_IRC => 'irc://irc.perl.org/#pdl',
  },
};

sub MY::postamble {pdlpp_postamble($package)};

WriteMakefile( %hash );

if(exists $ARGV[0] && $ARGV[0] eq 'README.pod')
{
  open MOD, 'Iir.pm' or die "Couldn't open main module";
  open README, '>README.pod' or die "Couldn't open README.pod";

  while (<MOD>)
  {
    if (/^=/../^=cut/)
    { print README; }
  }
}
