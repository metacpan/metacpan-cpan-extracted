use 5.030000;
use strict;
use warnings;
use ExtUtils::MakeMaker 6.64;

# Same libxml2 as XML::LibXML: Alien::Libxml2 if it is installed (XML::LibXML uses it when 
# it is built from CPAN), xml2-config, or the standard location

my ($inc, $libs);

if (eval { require Alien::Libxml2; 1 })
  {
    $inc  = 'Alien::Libxml2'->cflags ();
    $libs = 'Alien::Libxml2'->libs ();
  }
else
  {
    chomp ($inc  = `xml2-config --cflags 2>/dev/null` // '');
    chomp ($libs = `xml2-config --libs 2>/dev/null` // '');
  }

$inc  ||= '-I/usr/include/libxml2';
$libs ||= '-lxml2';

# No Makefile, and success: CPAN testers report a missing library, not a failure

my @dir = ('/usr/include', '/usr/local/include', $inc =~ m/-I\s*(\S+)/g);

unless (grep { -f "$_/libxml/xpath.h" } @dir)
  {
    print STDERR "The header files of libxml2 were not found (package libxml2-dev or libxml2-devel)\n";
    exit (0);
  }

my $github = 'https://github.com/pmarguinaud/libxml2-morefunctions-perl';

&WriteMakefile
(
  NAME               => 'XML::LibXML::MoreFunctions',
  VERSION_FROM       => 'lib/XML/LibXML/MoreFunctions.pm',
  ABSTRACT_FROM      => 'lib/XML/LibXML/MoreFunctions.pm',
  AUTHOR             => 'Philippe Marguinaud <PHILOU@cpan.org>',
  LICENSE            => 'perl_5',
  MIN_PERL_VERSION   => '5.030000',
  CONFIGURE_REQUIRES => { 'ExtUtils::MakeMaker' => '6.64' },
  PREREQ_PM          => { 'XML::LibXML' => 0 },
  TEST_REQUIRES      => { 'Test::More' => '0.88' },
  LIBS               => [$libs],
  INC                => $inc,
  META_MERGE         =>
  {
    'meta-spec' => { version => 2 },
    resources   =>
    {
      homepage   => $github,
      repository => { type => 'git', url => "$github.git", web => $github },
      bugtracker => { web => "$github/issues" },
    },
  },
);
