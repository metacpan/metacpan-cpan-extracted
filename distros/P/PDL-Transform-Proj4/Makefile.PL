use strict;
use warnings;
use ExtUtils::MakeMaker;
use PDL::Core::Dev;
use Alien::proj;

my @pd_srcs;
sub MY::init_PM {
  package MY; # so that "SUPER" works right
  my ($self) = @_;
  $self->SUPER::init_PM;
  @pd_srcs = ::pdlpp_eumm_update_deep($self);
};
sub MY::postamble { pdlpp_postamble(@pd_srcs) }

my $package_name = "PDL::Transform::Proj4";
(my $repo = $package_name) =~ s#::#-#g;
$repo = "PDLPorters/$repo";
WriteMakefile(
  NAME  => $package_name,
  VERSION_FROM => 'lib/PDL/Transform/Proj4.pd',
  MIN_PERL_VERSION => '5.016',
  AUTHOR => 'PerlDL Developers <pdl-general@lists.sourceforge.net>',
  LICENSE=> "perl",
  CONFIGURE_REQUIRES => {
    'ExtUtils::MakeMaker' => 0,
    'PDL' => '2.096',
    'Alien::proj' => '1.29', # guarantee minimum PROJ 7.1 as need degree_output
  },
  PREREQ_PM => {
    'PDL' => '2.096',
  },
  TEST_REQUIRES => {
    'Test::More' => '0.88',
  },
  INC => Alien::proj->cflags,
  LIBS => [Alien::proj->libs],
  clean => { FILES => join ' ', qw(MANIFEST.bak) },
  META_MERGE => {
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
  },
);
