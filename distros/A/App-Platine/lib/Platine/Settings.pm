package Platine::Settings;

# Settings: defaults, then configuration file, then command line

use strict;
use warnings;
use Cwd qw (realpath);
use Encode ();
use File::Basename;
use File::Spec;
use FileHandle;
use Getopt::Long;

# password: none; shutdown: command which powers off the machine, empty = no page /shutdown;
# ao: audio output, empty = chosen by the class of the player, from the card

# The files are next to the program when it runs from its repository ($top), and in the home directory when it is installed

sub defaults
{
  my $top = shift;

  my $home = $ENV{HOME} // '/tmp';

  return
  (
    cache    => "$home/.cache/platine",
    charset  => 'cp1251',
    password => '',
    player   => 'mplayer',
    shutdown => '',
    host     => '',
    port     => 8282,
    data     => defined ($top) ? "$top/data" : "$home/Music",
    icon     => &dirname (&realpath (__FILE__)) . '/www',
    radio    => defined ($top) ? "$top/radio.txt" : "$home/.config/platine/radio.txt",
    fifo     => (defined ($top) ? $top : $ENV{XDG_RUNTIME_DIR} // $home) . '/platine.fifo',
    card     => 1,
    mixer    => 'PCM',
    ao       => '',
  );
}

sub usage
{
  my $self = shift;
  return << "USAGE";
Usage: $0 [options]
  --config FILE   configuration file ($self->{file})
  --player NAME   mplayer or mpv ($self->{player})
  --host   ADDR   address to listen on (all)
  --port   N      port ($self->{port})
  --data   DIR    music directory ($self->{data})
  --icon   DIR    directory of the icon of the browser tab ($self->{icon})
  --radio  FILE   list of web radios, lines "URL name" ($self->{radio})
  --fifo   FILE   named pipe (mplayer) or socket (mpv) used to control the player ($self->{fifo})
  --card   CARD   ALSA card, number or name, see aplay -l; the name is safer ($self->{card})
  --mixer  NAME   volume control, see amixer -c CARD scontrols ($self->{mixer})
  --ao     AO     audio output of the player: pulse, null, ... (ALSA, on the card CARD)
  --cache  DIR    reduced pictures ($self->{cache})
  --charset NAME  character set of the names and tags which are not UTF-8 nor Latin 1 ($self->{charset})
  --password PW   password asked to the browsers (none); better in the configuration file
  --shutdown CMD  command used by the page /shutdown, empty = no such page ($self->{shutdown})
  --show          print the settings and exit
  --help          print this help and exit
The configuration file contains lines such as: port = 8282
USAGE
}

sub readConfig
{
  my ($self, $file) = @_;

  my $fh = 'FileHandle'->new ($file, 'r') or die ("Cannot open $file: $!");

  my %conf;

  while (my $line = <$fh>)
    {
      next if ($line =~ m/^\s*(?:#|$)/o);
      my ($key, $val) = ($line =~ m/^\s*(\w+)\s*=\s*(.*?)\s*$/o) or die ("$file:$.: expected `key = value'\n");
      die ("$file:$.: unknown setting `$key'\n") unless (exists ($self->{$key}) && ($key ne 'file'));
      $conf{$key} = $val;
    }

  return %conf;
}

sub new
{
  my ($class, $top) = @_;

  $top = &realpath ($top) if (defined ($top));

  my %defaults = &defaults ($top);
  my $file = defined ($top) ? "$top/platine.conf" : ($ENV{HOME} // '/tmp') . '/.config/platine/platine.conf';
  my $self = bless {%defaults, file => $file}, $class;

  my %cli;

  &GetOptions
  (
    \%cli,
    (map { "$_=s" } sort (keys (%defaults))),
    'config=s', 'show', 'help',
  ) or die ($self->usage ());

  die ($self->usage ()) if (@ARGV);

  if ($cli{help})
    {
      print $self->usage ();
      exit (0);
    }

  my $show   = delete ($cli{show});
  my $config = delete ($cli{config});

  $config = $file if ((! defined ($config)) && (-f $file));

  %$self = (%$self, defined ($config) ? $self->readConfig ($config) : (), %cli);

  for my $key (qw (data icon radio fifo cache))
    {
      $self->{$key} =~ s,^~(?=/|$),$ENV{HOME},o;
      $self->{$key} = 'File::Spec'->rel2abs ($self->{$key});
    }

  if ($show)
    {
      printf ("%-8s = %s\n", $_, (($_ eq 'password') && length ($self->{$_})) ? '(hidden)' : $self->{$_}) for (sort (keys (%defaults)));
      exit (0);
    }

  die ("Unknown player: $self->{player}\n") unless ($self->{player} =~ m/^(?:mplayer|mpv)\z/o);
  die ("Unknown character set: $self->{charset}\n") unless (&Encode::find_encoding ($self->{charset}));
  die ("Invalid port: $self->{port}\n") unless ($self->{port} =~ m/^\d+$/o);

  for my $key (qw (data icon))
    {
      die ("Directory not found: $self->{$key} (setting `$key')\n") unless (-d $self->{$key});
    }

  return $self;
}

1;
