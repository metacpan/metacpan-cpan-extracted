use 5.030000;
use strict;
use warnings;
use Config;
use ExtUtils::MakeMaker 6.64;

# The contexts of XML::LibXML are used directly: both modules need the same libxml2. Take the first
# one which has the version used by XML::LibXML: Alien::Libxml2 if it is installed (XML::LibXML uses
# it when it is built from CPAN), xml2-config, or the standard location

sub headerVersion
{
  my ($inc) = @_;

  for my $dir ($inc =~ m/-I\s*(\S+)/g, '/usr/include', '/usr/local/include')
    {
      my $file = "$dir/libxml/xmlversion.h";
      next unless (-f $file);
      open (my $fh, '<', $file) or next;
      my ($version) = do { local $/; <$fh> } =~ m/^\s*#\s*define\s+LIBXML_VERSION\s+(\d+)/m;
      close ($fh);
      return $version if ($version);
    }

  return;
}

my @candidate;

if (eval { require Alien::Libxml2; 1 })
  {
    push (@candidate, ['Alien::Libxml2', 'Alien::Libxml2'->cflags (), 'Alien::Libxml2'->libs ()]);
  }

chomp (my $config_inc  = `xml2-config --cflags 2>/dev/null` // '');
chomp (my $config_libs = `xml2-config --libs 2>/dev/null` // '');

push (@candidate, ['xml2-config', $config_inc, $config_libs]) if ($config_libs);
push (@candidate, ['standard location', '-I/usr/include/libxml2', '-lxml2']);

$_->[3] = &headerVersion ($_->[1]) for (@candidate);
@candidate = grep { $_->[3] } @candidate;

# No Makefile, and success: CPAN testers report a missing library, not a failure

unless (@candidate)
  {
    print STDERR "The header files of libxml2 were not found (package libxml2-dev or libxml2-devel)\n";
    exit (0);
  }

# XML::LibXML is in CONFIGURE_REQUIRES, but old tools ignore it; the version is also checked when
# the module is loaded

if (eval { require XML::LibXML; 1 })
  {
    my ($version) = &XML::LibXML::LIBXML_RUNTIME_VERSION () =~ m/^(\d+)/;
    my @same = grep { $_->[3] == $version } @candidate;

    unless (@same)
      {
        print STDERR "XML::LibXML uses libxml2 $version, but the header files found are those of another version:\n",
                     (map { "  $_->[3] ($_->[0])\n" } @candidate),
                     "Please reinstall XML::LibXML, or install the header files of libxml2 $version\n";
        exit (0);
      }

    @candidate = @same;
  }

my (undef, $inc, $libs) = @{ $candidate[0] };

# The options of Perl may contain -L/usr/local/lib, with another libxml2: search ours first

my $lddlflags = join (' ', $libs =~ m/(-L\s*\S+)/g, $Config{lddlflags});

my $github = 'https://github.com/pmarguinaud/libxml2-morefunctions-perl';

&WriteMakefile
(
  NAME               => 'XML::LibXML::MoreFunctions',
  VERSION_FROM       => 'lib/XML/LibXML/MoreFunctions.pm',
  ABSTRACT_FROM      => 'lib/XML/LibXML/MoreFunctions.pm',
  AUTHOR             => 'Philippe Marguinaud <PHILOU@cpan.org>',
  LICENSE            => 'perl_5',
  MIN_PERL_VERSION   => '5.030000',
  CONFIGURE_REQUIRES => { 'ExtUtils::MakeMaker' => '6.64', 'XML::LibXML' => 0 },
  PREREQ_PM          => { 'XML::LibXML' => 0 },
  TEST_REQUIRES      => { 'Test::More' => '0.88' },
  LIBS               => [$libs],
  INC                => $inc,
  LDDLFLAGS          => $lddlflags,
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
