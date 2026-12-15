package yagg::Config;

use 5.008001;
use strict;
use warnings;
use yagg::Grammar;
use IPC::Cmd ();
use File::Spec;
use File::Basename ();
use Cwd ();
use File::ShareDir ();

our $VERSION = '0.0104';

our %Config;

#-----------------------------------------------------------------------------------------------------------------------

# Find a program in the PATH when yagg is loaded. YAGG_<NAME> (for example YAGG_MAKE or YAGG_CXX) overrides the search
# with a path of your choice; an empty value marks the program as unavailable. The first of the candidate names that is
# found wins.
sub _find_program
{
  my $variable = shift;
  my @candidates = @_;

  if (defined $ENV{$variable})
  {
    return $ENV{$variable} eq '' ? undef : $ENV{$variable};  ## no critic (ProhibitExplicitReturnUndef)
  }

  foreach my $candidate (@candidates)
  {
    # Older versions of IPC::Cmd return an empty string, not undef, when the program isn't found
    my $path = IPC::Cmd::can_run($candidate);
    return $path if defined $path && $path ne '';
  }

  return undef;  ## no critic (ProhibitExplicitReturnUndef)
}

# yagg needs GNU make and works best with GNU find. The BSDs install them as gmake and gfind.
my @make = $^O =~ /bsd$/ ? qw(gmake make) : qw(make);
my @find = $^O =~ /bsd$/ ? qw(gfind find) : qw(find);

%yagg::Config = (
  'programs' => {
    'ar' => _find_program('YAGG_AR', 'ar'),
    'bison' => _find_program('YAGG_BISON', 'bison'),
    'c++' => _find_program('YAGG_CXX', 'c++', 'g++', 'clang++'),
    'chmod' => _find_program('YAGG_CHMOD', 'chmod'),
    'cp' => _find_program('YAGG_CP', 'cp'),
    'cpp' => _find_program('YAGG_CPP', 'cpp'),
    'date' => _find_program('YAGG_DATE', 'date'),
    'dirname' => _find_program('YAGG_DIRNAME', 'dirname'),
    'expr' => _find_program('YAGG_EXPR', 'expr'),
    'find' => _find_program('YAGG_FIND', @find),
    'grep' => _find_program('YAGG_GREP', 'grep'),
    'ln' => _find_program('YAGG_LN', 'ln'),
    'make' => _find_program('YAGG_MAKE', @make),
    'mkdir' => _find_program('YAGG_MKDIR', 'mkdir'),
    'mv' => _find_program('YAGG_MV', 'mv'),
    'perl' => defined $ENV{'YAGG_PERL'} ? _find_program('YAGG_PERL') : $^X,
    'rm' => _find_program('YAGG_RM', 'rm'),
    'rsync' => _find_program('YAGG_RSYNC', 'rsync'),
    'ssh' => _find_program('YAGG_SSH', 'ssh'),
  },
);

# Programs that yagg needs to write the generator code, and to build it. rsync is only needed to write to a remote
# output directory.
@yagg::Config::GENERATION_PROGRAMS = qw( cpp perl );
@yagg::Config::BUILD_PROGRAMS = qw( ar cp cpp chmod dirname find grep c++ make mkdir rm mv perl );

# The C++ code, makefile framework and templates that yagg copies into its output are installed as the dist's shared
# files. When yagg runs from a checkout that hasn't been built, they are in its share directory.
$yagg::Config{'template_path'} = _template_path();

#-----------------------------------------------------------------------------------------------------------------------

sub _template_path
{
  # Absolute, because yagg changes directories
  my $path = eval { File::ShareDir::dist_dir('yagg') };
  return File::Spec->rel2abs($path) if defined $path;

  my $checkout =
    File::Spec->catdir(File::Basename::dirname($INC{'yagg/Config.pm'}), File::Spec->updir, File::Spec->updir, 'share');
  return Cwd::abs_path($checkout) if -e "$checkout/GNUmakefile";

  die "Can't find yagg's shared files: $@";
}

#-----------------------------------------------------------------------------------------------------------------------

# Returns the names of the programs in the list that weren't found
sub Missing_Programs
{
  return grep { !defined $yagg::Config{'programs'}{$_} } @_;
}

1;

__END__

# --------------------------------------------------------------------------

=head1 NAME

yagg::Config - An internal configuration class

=head1 DESCRIPTION

yagg finds the external programs it uses (GNU make, a C++ compiler, cpp,
some standard Unix tools, rsync for a remote output directory, and bison to
check grammars for ambiguity) in the PATH when it is loaded. To use a particular program, set YAGG_<NAME> to its
path, for example YAGG_MAKE, YAGG_CXX, YAGG_CPP, YAGG_FIND or YAGG_RSYNC. An
empty value marks the program as unavailable.

$yagg::Config{'template_path'} is the directory of the C++ code, makefile
framework and templates that yagg copies into its output. They are installed
as the dist's shared files (see L<File::ShareDir>).

=head1 FUNCTIONS

=over

=item Missing_Programs(@names)

Returns the names in @names whose programs weren't found.

=back

=cut
