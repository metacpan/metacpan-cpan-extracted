package Platine::Player;

# Base class of the players. A player is a process which receives commands; the classes Platine::Player::* define:
#
#   start (file => [...], pos => N, title => ...)   play files (or a playlist, or an URL) from number N;
#                                                   the title is displayed for an URL
#   add (@file)                                     add files or playlists at the end of the list
#   step (N)       move by N tracks                 pause ()   pause or resume
#   seek (S)       go to a position, in seconds     loop (0|1) repeat the track
#   move (S)       move by S seconds
#   state ()       hash: playing, file, title, song (radio), pos, length, paused, tags {TITLE, ARTIST, ALBUM}

use strict;
use warnings;
use POSIX ();

# Files which can be played

our $AUDIO = qr/\.(?:mp3|flac|ogg|oga|wav|wma|m4a)\z/io;
our $LIST  = qr/\.m3u8?\z/io;

my %class = (mplayer => 'Platine::Player::MPlayer', mpv => 'Platine::Player::MPV');

# Object of the class which corresponds to the setting "player"

sub create
{
  my ($package, %opts) = @_;
  my $class = $class{$opts{player}} or die ("Unknown player: $opts{player}\n");
  eval "use $class; 1" or die ($@);
  return $class->new (%opts);
}

# Settings used here: ao, card, fifo

sub new
{
  my ($class, %opts) = @_;
  return bless {opts => {%opts}}, $class;
}

# Path of the pipe or socket, which must not exist

sub control
{
  my $self = shift;
  my $path = $self->{opts}{fifo};
  die ("$path exists and is not a pipe or a socket\n") if ((-e $path) && ! ((-p $path) || (-S $path)));
  unlink ($path);
  return $path;
}

# Start the process; $out: file for its output, if any

sub launch
{
  my ($self, $out, @cmd) = @_;

  my $pid = fork ();

  die ("Cannot fork: $!\n") unless (defined ($pid));

  if ($pid == 0)
    {
      &POSIX::setsid ();
      my $null = &POSIX::open ('/dev/null', &POSIX::O_RDONLY ());
      &POSIX::dup2 ($null, 0);
      &POSIX::dup2 (fileno ($out), 1) if ($out);
      print STDERR "@cmd\n";
      { no warnings 'exec'; exec (@cmd); }
      print STDERR "Cannot execute $cmd[0]: $!\n";
      &POSIX::_exit (1);
    }

  $self->{pid} = $pid;
}

sub alive
{
  my $self = shift;
  return undef unless ($self->{pid});
  waitpid ($self->{pid}, &POSIX::WNOHANG ());
  return kill (0, $self->{pid});
}

# Stop the player, and wait for its end, so that the sound card is free

sub stop
{
  my $self = shift;

  for my $signal (15, 9)
    {
      last unless ($self->alive ());
      kill ($signal, $self->{pid});
      for (1 .. 40)
        {
          last unless ($self->alive ());
          select (undef, undef, undef, 0.05);
        }
    }

  unlink ($self->{control}) if (defined ($self->{control}));

  %$self = (opts => $self->{opts});
}

sub playing
{
  my $self = shift;
  return $self->state ()->{playing};
}

1;
