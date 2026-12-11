package Developer::Dashboard::Ps1;

use strict;
use warnings;

our $VERSION = '6.55';

# The prompt engine lives entirely in the compiled Developer::Dashboard
# extension (xlib/Ps1.xs over xlib/Ps1Engine.h).  There is deliberately
# no Perl fallback: a machine without the compiled piece is a broken
# install, the same stance the GoRoutine engine takes, so a load
# failure here is fatal rather than degraded.  When another loader in
# the same process has already booted the extension, the run_ps1 XSUB
# is already installed and the boot is not repeated.
{
    if ( !__PACKAGE__->can('run_ps1') ) {
        my $loaded = eval {
            require XSLoader;
            XSLoader::load( 'Developer::Dashboard', $VERSION );
            1;
        };
        if ( !$loaded ) {
            die $@ || 'Unable to load the Developer::Dashboard XS extension';
        }
    }
}

1;

__END__

=head1 NAME

Developer::Dashboard::Ps1 - native prompt engine loader for d2 ps1

=head1 SYNOPSIS

  use Developer::Dashboard::Ps1 ();
  my $exit_code = Developer::Dashboard::Ps1::run_ps1( \@ARGV );

=head1 DESCRIPTION

This module is the thin Perl face of the C<d2 ps1> prompt engine.  The
whole underneath function and logic flow of the prompt helper - option
parsing, layered state reads, the collector sync decision and write,
core indicator refresh, tmux ticket priming and the prompt render
itself - lives in the compiled C engine in F<xlib/Ps1Engine.h>, reached
through the C<run_ps1> XSUB in F<xlib/Ps1.xs>, so the shell prompt
loads without compiling the Perl module graph the flow used to need.

There is one engine for every indicator count and one system only:
this loader has no Perl reimplementation to fall back to, and it dies
when the compiled extension cannot be loaded.

=head1 PURPOSE

Give the staged C<ps1> helper exactly one way into the native prompt
engine: load the compiled extension, hand it the argument list, and
exit with the code it returns.  Nothing about the prompt itself is
decided in Perl any more.

=head1 WHY IT EXISTS

The prompt runs on every shell draw, so its cost is paid constantly.
The flow used to load the Config, IndicatorStore, PathRegistry, Prompt
and PathIdentity modules at compile time, and that module graph was
the load: a median of 129 milliseconds end to end for an ordinary
five-collector state.  Moving the whole flow into the compiled engine
cut that to about 13 milliseconds, but the helper still needs a Perl
entry point the staged launcher can call, and the engine still needs
its boot discipline kept in one place.  This loader is that entry
point and nothing more.

=head1 WHEN TO USE

Use this module when a Perl entry point has to run the prompt flow:
the staged C<ps1> helper is the caller today.  Code that wants the
prompt's building blocks for some other purpose should not come here;
the engine is a whole-flow replacement for the helper, not a library
of prompt parts, and it deliberately exposes the single C<run_ps1>
entry and no smaller pieces.

=head1 HOW TO USE

Load the module once, then call C<run_ps1> with a reference to the
argument array and exit with the integer it returns.  The arguments
are the helper's own spellings: C<--jobs>, C<--cwd>, C<--mode>,
C<--color> and C<--no-color>, C<--max-age>, C<--width>, and
C<--no-indicators> with its negations, each as C<--name value> or
C<--name=value>.  The engine parses them, reads and syncs the state,
renders the prompt bytes to stdout itself, and returns the exit code;
the caller prints nothing of its own.  Loading dies when the compiled
extension is missing, so a caller that cannot tolerate that must not
load this module speculatively.

=head1 WHAT USES IT

The staged prompt helper F<share/private-cli/ps1> loads this module
and passes its C<@ARGV> straight through, exiting with the returned
code.  No other shipped code calls it; the engine's behaviour is
pinned end to end through the helper by the ps1 output battery.

=head1 FUNCTIONS

=head2 run_ps1

  my $exit_code = Developer::Dashboard::Ps1::run_ps1( \@argv );

Runs the prompt flow for the given argument list (the same spellings
the staged F<ps1> helper accepts: C<--jobs>, C<--cwd>, C<--mode>,
C<--color>, C<--max-age>, C<--width>, C<--no-indicators> and their
negations).  The engine writes the rendered prompt bytes to stdout
itself and returns the process exit code the helper should exit with.

Input: an array reference of command-line argument strings.

Output: an integer exit code; the rendered prompt is written to
stdout as a side effect.

=head1 EXAMPLES

Run the prompt for the current directory with the default compact mode:

  use Developer::Dashboard::Ps1 ();
  exit( Developer::Dashboard::Ps1::run_ps1( [] ) );

Render an extended prompt for a specific working directory with two jobs:

  use Developer::Dashboard::Ps1 ();
  my $code = Developer::Dashboard::Ps1::run_ps1(
      [ '--cwd', '/home/user/work', '--mode', 'extended', '--jobs', '2' ] );

=head1 SEE ALSO

L<Developer::Dashboard::Prompt> documents the prompt format the engine
renders byte for byte.

=cut
