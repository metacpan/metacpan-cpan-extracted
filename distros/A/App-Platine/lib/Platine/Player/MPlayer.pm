package Platine::Player::MPlayer;

# MPlayer in slave mode (see https://mplayerhq.hu/DOCS/tech/slave.txt): commands go through a named pipe, answers are read in a file

use strict;
use warnings;
use base qw (Platine::Player);
use Errno;
use Fcntl;
use List::Util qw (max);
use POSIX ();

sub start
{
  my ($self, %args) = @_;

  my @file = @{ $args{file} };

  $self->stop ();

  my $fifo = $self->control ();

  # The pipe is created and opened before mplayer starts: commands wait in the pipe until mplayer reads them,
  # and since the server has the pipe open for reading too, writing never blocks

  &POSIX::mkfifo ($fifo, 0600) or die ("Cannot create $fifo: $!\n");
  sysopen (my $fh, $fifo, O_RDWR | O_NONBLOCK) or die ("Cannot open $fifo: $!\n");

  # The answers of mplayer go to a file without name: mplayer never waits for the server to read them

  open (my $out, '+>>', undef) or die ("Cannot open a temporary file: $!\n");

  my $ao = length ($self->{opts}{ao}) ? $self->{opts}{ao} : "alsa:device=hw=$self->{opts}{card}.0";

  my @cmd = (qw (mplayer -ao), $ao, qw (-vo null -quiet -idle -slave -input), "file=$fifo");
  push (@cmd, '-playlist') if ($file[0] =~ $Platine::Player::LIST);

  $self->launch ($out, @cmd, @file);

  $self->{control} = $fifo;
  $self->{fh}      = $fh;
  $self->{out}     = $out;
  $self->{title}   = $args{title};

  $self->step ($args{pos}) if ($args{pos});
}

sub command
{
  my ($self, $command) = @_;

  return unless ($self->alive ());

  print STDERR "command: $command\n";

  # The pipe can be full for a moment, when many files are added

  for (1 .. 200)
    {
      return if (defined (syswrite ($self->{fh}, "$command\n")));
      last unless ($!{EAGAIN});
      select (undef, undef, undef, 0.01);
    }

  print STDERR "Cannot send command: $!\n";
}

# During a pause, mplayer moves only when it resumes, and then says that it is not paused: the pause and the
# position which was asked are kept here. Commands without the prefix pausing_keep_force end the pause

sub resumed
{
  my $self = shift;
  delete @{$self}{qw (paused target)};
}

sub step  { my ($self, $n) = @_; $self->resumed (); $self->command (sprintf ('pt_step %+d', $n)); }

sub loop  { my ($self, $l) = @_; $self->resumed (); $self->command ($l ? 'loop 0 1' : 'loop -1 1'); }

sub pause
{
  my $self = shift;
  my $paused = $self->{paused};
  $self->resumed ();
  $self->{paused} = ! $paused;
  $self->command ('pause');
}

sub seek
{
  my ($self, $s) = @_;
  $self->{target} = $s if ($self->{paused});
  $self->command ("pausing_keep_force seek $s 2");
}

sub move
{
  my ($self, $s) = @_;
  return $self->seek (&max (0, ($self->state ()->{pos} // 0) + $s)) if ($self->{paused});
  $self->command (sprintf ('pausing_keep_force seek %+d 0', $s));
}

sub add
{
  my ($self, @file) = @_;
  $self->resumed ();
  for my $file (@file)
    {
      my $command = ($file =~ $Platine::Player::LIST) ? 'loadlist' : 'loadfile';
      (my $name = $file) =~ s/(["\\])/\\$1/go;
      $self->command ("$command \"$name\" 1");
    }
}

# File being played (name on disk, not decoded): the music file opened by mplayer

sub filename
{
  my $self = shift;

  my @fd = grep { defined ($_) } map { readlink ($_) } glob ("/proc/$self->{pid}/fd/*");
  my ($filename) = grep { $_ =~ $Platine::Player::AUDIO } @fd;

  return $filename;
}

# Values of properties; those which mplayer does not know are missing

sub properties
{
  my ($self, @name) = @_;

  my %value;

  my $out = $self->{out};

  truncate ($out, 0) if ((-s $out) > 1000000);
  my $start = -s $out;

  defined (syswrite ($self->{fh}, join ('', map { "pausing_keep_force get_property $_\n" } @name))) or return \%value;

  for (1 .. 40)
    {
      select (undef, undef, undef, 0.005);
      sysseek ($out, $start, 0);
      sysread ($out, my $text, 100000);
      my @line = ($text =~ m/^ANS_(.*)\n/gmo);
      next if (@line < @name);
      m/^(\w+)=(.*)/o and $value{$1} = $2 for (@line);
      last;
    }

  delete ($value{ERROR});

  return \%value;
}

sub state
{
  my $self = shift;

  return {} unless ($self->alive ());

  my $file = $self->filename ();
  my $prop = $self->properties (qw (time_pos length));

  return
  {
    playing => defined ($file) || defined ($self->{title}),
    file    => $file,
    title   => $self->{title},
    pos     => $self->{target} // $prop->{time_pos},
    length  => $prop->{length},
    paused  => $self->{paused} && defined ($file),
  };
}

1;
