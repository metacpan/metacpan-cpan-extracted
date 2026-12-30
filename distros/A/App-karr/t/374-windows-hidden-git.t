#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;

# karrw.exe (k363) has no console, and on Windows a console program started by
# such a process gets a console window of its own. The git CLI is the one
# program karr starts there, so _spawn_hidden hides its window -- only on
# Windows and only without a console. The OS calls are stood in for, so the
# decision is checked on every platform; that the window really stays away was
# measured on Windows (skill karr-single-binary, references/windows.md).

# Where Win32 does not exist, `require Win32` has to find it loaded.
BEGIN {
  if ( $^O eq 'MSWin32' ) { require Win32 }
  else                    { $INC{'Win32.pm'} = __FILE__ }
}

use App::karr::Git;

sub run_spawn {
  my (%arg) = @_;
  my @calls;
  no warnings qw( redefine once );
  local *Win32::GetConsoleCP        = sub { $arg{codepage} };
  local *Win32::SetChildShowWindow = sub { push @calls, @_ ? "set $_[0]" : 'reset' };
  local $^O = $arg{os};
  my $result = eval {
    App::karr::Git->_spawn_hidden( sub {
      push @calls, 'spawn';
      die "no such program\n" if $arg{die};
      return 4711;
    } );
  };
  return ( $result, \@calls, $@ );
}

{
  my ( $pid, $calls ) = run_spawn( os => 'MSWin32', codepage => 0 );
  is_deeply $calls, [ 'set 0', 'spawn', 'reset' ], 'no console: window hidden around the spawn';
  is $pid, 4711, 'the spawn result is returned';
}

{
  my ( $pid, $calls ) = run_spawn( os => 'MSWin32', codepage => 850 );
  is_deeply $calls, ['spawn'], 'with a console: git shares it, nothing changed';
  is $pid, 4711;
}

{
  my ( undef, $calls ) = run_spawn( os => 'linux', codepage => 0 );
  is_deeply $calls, ['spawn'], 'other systems are left alone';
}

{
  my ( undef, $calls, $err ) = run_spawn( os => 'MSWin32', codepage => 0, die => 1 );
  is_deeply $calls, [ 'set 0', 'spawn', 'reset' ], 'a failed spawn resets too';
  is $err, "no such program\n", 'and its error is passed on';
}

# _run_git starts git through it.
{
  my $through = 0;
  my $orig    = \&App::karr::Git::_spawn_hidden;
  no warnings 'redefine';
  local *App::karr::Git::_spawn_hidden = sub { $through++; $orig->(@_) };
  App::karr::Git->new( dir => '.' )->_run_git('--version');
  is $through, 1, '_run_git spawns git through _spawn_hidden';
}

done_testing;
