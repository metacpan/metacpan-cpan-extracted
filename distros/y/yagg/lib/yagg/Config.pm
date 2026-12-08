package yagg::Config;

use 5.008001;
use strict;
use warnings;
use yagg::Grammar;
use IPC::Cmd ();
use File::Spec;

our $VERSION = '0.0101';

our %Config;

# Find a program in the PATH when yagg is loaded. YAGG_<NAME> (for example
# YAGG_MAKE or YAGG_CXX) overrides the search with a path of your choice; an
# empty value marks the program as unavailable. The first of the candidate
# names that is found wins.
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
    # Older versions of IPC::Cmd return an empty string, not undef, when the
    # program isn't found
    my $path = IPC::Cmd::can_run($candidate);
    return $path if defined $path && $path ne '';
  }

  return undef;  ## no critic (ProhibitExplicitReturnUndef)
}

# yagg needs GNU make and works best with GNU find. The BSDs install them as
# gmake and gfind.
my @make = $^O =~ /bsd$/ ? qw(gmake make) : qw(make);
my @find = $^O =~ /bsd$/ ? qw(gfind find) : qw(find);

%yagg::Config = (
  'programs' => {
    'ar' => _find_program('YAGG_AR', 'ar'),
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

# Programs that yagg needs to write the generator code, and to build it
@yagg::Config::GENERATION_PROGRAMS = qw( chmod cpp perl rsync );
@yagg::Config::BUILD_PROGRAMS =
  qw( ar cp cpp chmod dirname find grep c++ make mkdir rm mv perl );

# Same directory as yagg::Grammar.
$yagg::Config{'template_path'} =
  $INC{'yagg/Grammar.pm'};
$yagg::Config{'template_path'} =~ s/\/Grammar.pm//;
$yagg::Config{'template_path'} .= '/input_generator_code';

# --------------------------------------------------------------------------

# Returns the names of the programs in the list that weren't found
sub Missing_Programs
{
  return grep { !defined $yagg::Config{'programs'}{$_} } @_;
}

# --------------------------------------------------------------------------

# Returns true if the configured find is GNU find, which the generated
# makefiles are written for
sub Find_Is_GNU
{
  my $find = $yagg::Config{'programs'}{'find'};

  return 0 unless defined $find;

  my $output = `"$find" --version 2>"@{[File::Spec->devnull]}"`;

  return defined $output && $output =~ /GNU/ ? 1 : 0;
}

# --------------------------------------------------------------------------

# The generated makefiles use GNU find's -regex syntax. A BSD find (as on
# macOS) needs -E for extended regular expressions, which write alternation
# as "(a|b)" instead of "\(a\|b\)". Returns the makefile code, changed for
# the configured find.
sub Adapt_Makefile_For_Find
{
  my $code = shift;

  return $code if Find_Is_GNU();

  $code =~ s/(\$\(FIND\) +)(?:-E +)?(\$\(\w+\) -regex)/$1-E $2/g;
  $code =~ s/^(make_pattern\s*=\s*).*$/$1(\$(subst \$(SPACE),|,\$(1)))/m;

  return $code;
}

1;

__END__

# --------------------------------------------------------------------------

=head1 NAME

yagg::Config - An internal configuration class

=head1 DESCRIPTION

yagg finds the external programs it uses (GNU make, a C++ compiler, cpp,
rsync and some standard Unix tools) in the PATH when it is loaded. To use a
particular program, set YAGG_<NAME> to its path, for example YAGG_MAKE,
YAGG_CXX, YAGG_CPP, YAGG_FIND or YAGG_RSYNC. An empty value marks the program
as unavailable.

=head1 FUNCTIONS

=over

=item Missing_Programs(@names)

Returns the names in @names whose programs weren't found.

=item Find_Is_GNU()

Returns true if the configured find is GNU find.

=item Adapt_Makefile_For_Find($code)

Returns the makefile code, changed to work with the configured find.

=back

=cut
