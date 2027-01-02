package Platine::Player::MPV;

# mpv: commands and answers are lines of JSON, through a socket (JSON IPC in the manual of mpv).
# Works with mpv 0.32 (Debian 11) and later

use strict;
use warnings;
use base qw (Platine::Player);
use IO::Select;
use IO::Socket::UNIX;
use JSON::PP ();
use Time::HiRes qw (time);

# File names are bytes, which may not be UTF-8: no conversion in JSON

my $json = 'JSON::PP'->new ()->allow_nonref ();

# The decoder changes the internal form of the strings: take the bytes again, otherwise a file whose name has
# accents cannot be opened

sub bytes
{
  my $str = shift;
  utf8::downgrade ($str, 1) if (defined ($str));
  return $str;
}

sub start
{
  my ($self, %args) = @_;

  my @file = @{ $args{file} };

  $self->stop ();

  my $path = $self->control ();
  die ("Path too long for a socket (107 characters at most): $path\n") if (length ($path) > 107);

  my @ao = length ($self->{opts}{ao}) ? ("--ao=$self->{opts}{ao}") : ('--ao=alsa', "--audio-device=alsa/hw:$self->{opts}{card},0");

  my @cmd = (qw (mpv --no-config --no-video --no-input-terminal --msg-level=all=error --idle=yes --load-scripts=no --ytdl=no), 
             @ao, "--input-ipc-server=$path");
  push (@cmd, "--playlist-start=$args{pos}") if ($args{pos});
  push (@cmd, $file[0] =~ $Platine::Player::LIST ? "--playlist=$file[0]" : ('--', @file));

  $self->launch (undef, @cmd);

  $self->{control} = $path;
  $self->{title}   = $args{title};
  $self->{buffer}  = '';

  # mpv creates the socket when it is ready

  my $end = time () + 5;

  while ((time () < $end) && $self->alive ())
    {
      last if ($self->{socket} = 'IO::Socket::UNIX'->new (Peer => $path));
      select (undef, undef, undef, 0.02);
    }

  # Events are not used, and would fill the socket

  $self->request (['disable_event', 'all']);
}

# Send commands, and wait for the answers: list of values, undef for errors

sub request
{
  my ($self, @command) = @_;

  my $socket = $self->{socket};

  return () unless ($socket && $self->alive ());

  my (%num, @value);

  my $text = '';
  for my $i (0 .. $#command)
    {
      $num{++$self->{id}} = $i;
      $text .= $json->encode ({command => $command[$i], request_id => $self->{id}}) . "\n";
    }

  local $SIG{PIPE} = 'IGNORE';
  syswrite ($socket, $text) or return ();

  my $select = 'IO::Select'->new ($socket);
  my $end    = time () + 1;

  while (%num)
    {
      if ($self->{buffer} =~ s/^(.*)\n//o)
        {
          my $answer = eval { $json->decode ($1) } or next;
          my $i = delete ($num{$answer->{request_id} // ''});   # late answers and events are ignored
          $value[$i] = $answer->{data} if (defined ($i) && ($answer->{error} eq 'success'));
          next;
        }
      last unless ($select->can_read ($end - time () > 0 ? $end - time () : 0));
      last unless (sysread ($socket, $self->{buffer}, 65536, length ($self->{buffer})));
    }

  return @value;
}

sub command
{
  my ($self, @command) = @_;
  print STDERR 'command: ' . $json->encode ($_) . "\n" for (@command);
  return $self->request (@command);
}

# Nothing happens at the ends of the list, as with MPlayer

sub step
{
  my ($self, $n) = @_;
  my ($pos, $count) = $self->request (map { ['get_property', $_] } qw (playlist-pos playlist-count));
  return unless (defined ($pos) && defined ($count) && ($pos >= 0));
  $pos += $n;
  $self->command (['set_property', 'playlist-pos', $pos]) if (($pos >= 0) && ($pos < $count));
}

sub seek  { my ($self, $s) = @_; $self->command (['seek', $s + 0, 'absolute']); }

sub move  { my ($self, $s) = @_; $self->command (['seek', $s + 0, 'relative']); }

sub loop  { my ($self, $l) = @_; $self->command (['set_property', 'loop-file', $l ? 'inf' : 'no']); }

sub pause { my ($self) = @_; $self->command (['cycle', 'pause']); }

sub add
{
  my ($self, @file) = @_;

  # One hundred at a time, so that neither side waits for the other

  while (my @f = splice (@file, 0, 100))
    {
      $self->command (map { ($_ =~ $Platine::Player::LIST) ? ['loadlist', $_, 'append'] : ['loadfile', $_, 'append-play'] } @f);
    }
}

sub state
{
  my $self = shift;

  my ($path, $pos, $length, $pause, $meta) = $self->request (map { ['get_property', $_] } qw (path time-pos duration pause metadata));

  return {} unless (defined ($path));

  my $file = ($path =~ m,^/,o) ? &bytes ($path) : undef;
  my %tag  = map { (uc ($_), &bytes ($meta->{$_})) } keys (%{ $meta || {} });

  return
  {
    playing => 1,
    file    => $file,
    title   => defined ($file) ? undef : $self->{title},
    song    => defined ($file) ? undef : $tag{'ICY-TITLE'},
    pos     => $pos,
    length  => defined ($file) ? $length : undef,   # for a radio, it is only what mpv has in memory
    paused  => $pause ? 1 : 0,
    tags    => {map { ($_, $tag{$_}) } qw (TITLE ARTIST ALBUM)},
  };
}

1;
