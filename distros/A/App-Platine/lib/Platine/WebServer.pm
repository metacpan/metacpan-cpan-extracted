package Platine::WebServer;

# Web pages, and actions of their buttons. One of the classes Platine::Player::* controls the player

use strict;
use warnings;
use base qw (HTTP::Server::Simple::CGI);
use CGI ();
use CGI::Util ();
use Cwd qw (cwd realpath);
use Digest::MD5 qw (md5_hex);
use Digest::SHA qw (hmac_sha256_hex);
use Encode ();
use File::Basename;
use File::Path qw (make_path);
use File::Spec;
use File::stat;
use FileHandle;
use JSON::PP ();
use List::Util qw (first shuffle);
use MP3::Info qw (get_mp3tag);
use Platine::Player;
use POSIX ();
use Socket qw (SOL_SOCKET SO_RCVTIMEO SO_SNDTIMEO);
use Unicode::Normalize qw (NFD);

my $PICTURE = qr/\.(?:jpe?g|png|gif)\z/io;

# Largest number of tracks taken from subdirectories, and of search results

my $MAX_TRACKS = 1000;
my $MAX_FOUND  = 200;

my (%opts, $base_data, $base_icon);

sub new
{
  my ($class, $settings) = @_;

  %opts = %$settings;
  ($base_data, $base_icon) = @opts{qw (data icon)};

  my $self = $class->SUPER::new ($opts{port});
  $self->host ($opts{host}) if (length ($opts{host}));

  $self->{player} = 'Platine::Player'->create (%opts);

  # Stop the music with the server

  $SIG{TERM} = $SIG{INT} = sub
    {
      $self->{player}->stop ();
      exit (0);
    };

  return $self;
}

# Requests are handled one at a time: do not wait for a browser which opens a connection and sends nothing

sub accept_hook
{
  my $self = shift;
  $self->SUPER::accept_hook ();   # clears the headers of the previous request
  setsockopt ($self->stdio_handle (), SOL_SOCKET, SO_RCVTIMEO, pack ('l!l!',  2, 0));
  setsockopt ($self->stdio_handle (), SOL_SOCKET, SO_SNDTIMEO, pack ('l!l!', 20, 0));
}

# Pages (GET) and actions (POST); see the subs do_*

my %page   = map { ($_, 1) } qw (browse status search radio state icon view thumb css js shutdown login);
my %action = map { ($_, 1) } qw (play add stop pause next prev next10 prev10 fwrd back loop noloop 
                                 plus minus seek volume tune shutdown login);

# What can be seen without password

my %public = map { ($_, 1) } qw (css login);

# Pictures are sent by another process, because reducing them takes time

my %slow = map { ($_, 1) } qw (view thumb);

sub handle_request 
{
  my ($self, $q) = @_;

  $q->charset ('utf-8');

  (my $name = $q->path_info ()) =~ s,^/,,o;
  $name = 'browse' unless (length ($name));

  my $pid = $slow{$name} ? fork () : undef;

  return if ($pid);

  $SIG{$_} = 'DEFAULT' for (defined ($pid) ? qw (TERM INT CHLD) : ());

  $self->{status} = '200 OK';

  my $content = eval { $self->answer ($q, $name) };

  if (my $c = $@)
    {
      print STDERR $c;
      my ($status) = ($c =~ m/^(4\d\d [\w ]+)/o);
      $self->{status} = $status || '500 Internal Server Error';
      $content = $q->header (-type => 'text/plain', -charset => 'utf-8') . "$self->{status}\n";
    }

  print "HTTP/1.0 $self->{status}\r\n";
  print $content;

  if (defined ($pid))
    {
      STDOUT->flush ();
      &POSIX::_exit (0);
    }
}

sub answer
{
  my ($self, $q, $name) = @_;

  my $post = ($ENV{REQUEST_METHOD} eq 'POST');

  print STDERR "$ENV{REQUEST_METHOD} /$name\n" if ($post);

  die ("404 Not Found: $name\n") unless ($page{$name} || $action{$name});
  die ("405 Method Not Allowed: $name\n") unless ($post ? $action{$name} : $page{$name});

  &checkOrigin () if ($post);

  unless ($public{$name} || &logged ($q))
    {
      die ("401 Unauthorized: $name\n") if ($post || ($name eq 'state'));
      $self->{status} = '401 Unauthorized';
      return $self->do_login ($q);
    }

  my $method = "do_$name";
  my $content = $self->$method ($q, $post);

  return $content if (defined ($content));

  # Action: new state for the script of the page, or page of the directory

  return $self->do_state ($q) if (&param ($q, 'json'));
  return $self->redirect ($q, 'browse', dir => &param ($q, 'dir') // '');
}

# An action asked by a page of another site is refused

sub checkOrigin
{
  my $origin = $ENV{HTTP_ORIGIN} // $ENV{HTTP_REFERER};
  return unless (defined ($origin));
  my ($host) = ($origin =~ m,^https?://([^/]+),o);
  die ("403 Forbidden: request from $origin\n") unless (defined ($host) && (lc ($host) eq lc ($ENV{HTTP_HOST} // '')));
}

# Password: the browser keeps a cookie computed from the password

sub token
{
  return &hmac_sha256_hex ('platine', $opts{password});
}

sub logged
{
  my $q = shift;
  return 1 unless (length ($opts{password}));
  return ($q->cookie ('platine') // '') eq &token ();
}

# Parameter, from the address or from a form

sub param
{
  my ($q, $name) = @_;
  return scalar ($q->param ($name)) // scalar ($q->url_param ($name));
}

# Path received in a request -> path below $base_data; paths which leave this directory are refused

sub data_path
{
  my $path = shift;

  die ("403 Forbidden: $path\n") if (($path =~ m/\0/o) || (grep { $_ eq '..' } split (m,/,o, $path)));
  die ("404 Not Found: $path\n") unless (-e "$base_data/$path");

  return length ($path) ? "$base_data/$path" : $base_data;
}

# Path below $base_data -> path used in requests

sub rel_path
{
  my $path = shift;
  return substr ($path, length ($base_data) + 1);
}

# Address of a page of the server: &href ('browse', dir => $dir, ...); &url is the same address, not written for HTML

sub url
{
  my ($page, @args) = @_;

  my @param;
  while (my ($key, $val) = splice (@args, 0, 2))
    {
      push (@param, "$key=" . &CGI::escape ($val));
    }

  return "/$page" . (@param ? '?' . join ('&', @param) : '');
}

sub href
{
  (my $url = &url (@_)) =~ s/&/&amp;/go;
  return $url;
}

# File name or tag -> characters. What is not UTF-8 is taken as Latin 1. Three accented letters in a row do not 
# exist in Latin 1 languages: it is a text in another character set (setting charset), such as Russian in CP1251

sub text
{
  my $text = shift;

  unless (utf8::is_utf8 ($text))
    {
      my $bytes = $text;
      my $str = eval { &Encode::decode ('UTF-8', $bytes, &Encode::FB_CROAK ()) };
      $text = defined ($str) ? $str : &Encode::decode ('ISO-8859-1', $text);
    }

  if (($text =~ m/[\x{a8}\x{b8}\x{c0}-\x{ff}]{3}/o) && ($text !~ m/[^\x{00}-\x{ff}]/o))
    {
      $text = &Encode::decode ($opts{charset}, &Encode::encode ('ISO-8859-1', $text));
    }

  return $text;
}

# Text -> HTML, in UTF-8

sub html
{
  my ($q, $text) = @_;
  return &Encode::encode ('UTF-8', $q->escapeHTML (&text ($text)));
}

# Text without accents and capitals, for the search

sub fold
{
  my $text = &NFD (lc (&text ($_[0])));
  $text =~ s/\pM//go;
  return $text;
}

sub dir_content
{
  my $dir = shift;
  my $cwd = &cwd ();
  chdir ($dir) or return ();
  my @f = <*>;
  chdir ($cwd);
  @f = map { "$dir/$_" } @f;
  return @f;
}

# All the files and directories below a directory

sub tree
{
  my ($dir, $depth) = (@_, 0);
  return () if ($depth > 15);   # loop of symbolic links
  return map { ($_, -d $_ ? &tree ($_, $depth + 1) : ()) } &dir_content ($dir);
}

# Tracks of a directory; those of its subdirectories if it has none, or if $all is true

sub tracks
{
  my ($dir, $all) = @_;

  my @f = $all ? () : grep { $_ =~ $Platine::Player::AUDIO } &dir_content ($dir);
  @f = grep { $_ =~ $Platine::Player::AUDIO } &tree ($dir) unless (@f);

  return @f;
}

# Tags of FLAC files: comments "NAME=value" of the block number 4

sub flacTag
{
  my $file = shift;

  my %tag;

  my $fh = 'FileHandle'->new ($file, 'r') or return \%tag;
  binmode ($fh);

  read ($fh, my $magic, 4);
  return \%tag unless ($magic eq 'fLaC');

  while ((read ($fh, my $head, 4) // 0) == 4)
    {
      my $n = unpack ('N', $head);
      my ($last, $type, $size) = ($n >> 31, ($n >> 24) & 0x7f, $n & 0xffffff);

      if ($type == 4)
        {
          read ($fh, my $block, $size);
          my (undef, @comment) = eval { unpack ('V/a V/(V/a)', $block) };
          for my $comment (@comment)
            {
              my ($key, $val) = split (m/=/o, $comment, 2);
              $tag{uc ($key)} //= $val;
            }
          last;
        }

      last if ($last);
      seek ($fh, $size, 1);
    }

  return \%tag;
}

# TITLE, ARTIST, ALBUM of a file: read here for mp3 and flac, given by the player for the others if it can; those of the last file are kept, because the state is asked often

my ($tag_file, $tag) = ('');

sub tags
{
  my ($file, $given) = @_;

  if ($file ne $tag_file)
    {
      my $t = ($file =~ m/\.mp3\z/io) ? &get_mp3tag ($file) : ($file =~ m/\.flac\z/io) ? &flacTag ($file) : $given;
      $tag = { map { ($_, &text ($t->{$_} // '')) } qw (TITLE ARTIST ALBUM) };
      $tag->{TITLE} = &text (&basename ($file)) unless ($tag->{TITLE} =~ m/\S/o);
      # The player may not know the tags yet
      $tag_file = $file unless ($given && ($t == $given) && ! grep { defined ($_) } values (%$given));
    }

  return $tag;
}

# Pictures of a directory, the cover first

sub pictures
{
  my @f = grep { $_ =~ $PICTURE } @_;
  my $cover = (first { &basename ($_) =~ m/^(?:cover|folder|front)\b/io } @f) // (first { &basename ($_) =~ m/cover|front/io } @f) // $f[0];
  return defined ($cover) ? ($cover, grep { $_ ne $cover } @f) : ();
}

# Send a picture, with a date which lets the browser keep it

sub image
{
  my ($q, $path) = @_;

  my ($type) = ($path =~ m/\.(jpe?g|png|gif)\z/io) or die ("403 Forbidden: $path is not a picture\n");
  $type = lc ($type);
  $type = 'jpeg' if ($type eq 'jpg');

  my $fh = 'FileHandle'->new ($path, 'r') or die ("404 Not Found: $path\n");
  my $data = do { local $/ = undef; <$fh> };

  return $q->header (-type => "image/$type", -charset => '', -expires => '+3d', 
                     -last_modified => &CGI::Util::expires (stat ($path)->mtime (), 'http')) . $data;
}

my %icon;

sub do_icon
{
  my ($self, $q) = @_;
  
  my $icon = &param ($q, 'icon') // '';

  die ("403 Forbidden: icon $icon\n") unless ($icon =~ m/^\w+\z/o);

  return $icon{$icon} //= &image ($q, "$base_icon/$icon.png");
}

sub picturePath
{
  my $img = &param ($_[0], 'img') // '';
  die ("403 Forbidden: $img is not a picture\n") unless ($img =~ $PICTURE);
  return &data_path ($img);
}

sub do_view
{
  my ($self, $q) = @_;
  return &image ($q, &picturePath ($q));
}

# Reduced picture, made by ffmpeg and kept in the cache; the picture itself if this is not possible

sub do_thumb
{
  my ($self, $q) = @_;

  my $path  = &picturePath ($q);
  my $st    = stat ($path);
  my $thumb = "$opts{cache}/" . &md5_hex (join ("\0", $path, $st->mtime (), $st->size ())) . '.jpg';

  unless (-s $thumb)
    {
      eval { &make_path ($opts{cache}) };
      my $tmp = "$thumb.$$";
      my $pid = fork ();
      if (defined ($pid) && ($pid == 0))
        {
          # The picture is given on the standard input: its name could have a meaning for ffmpeg
          my $in  = &POSIX::open ($path, &POSIX::O_RDONLY ());
          &POSIX::dup2 ($in, 0) if (defined ($in));
          { no warnings 'exec'; exec (qw (ffmpeg -v error -f image2pipe -i pipe:0 -frames:v 1 -vf), 
                                      "scale=w='min(600,iw)':h=-2", qw (-q:v 4 -f mjpeg -y), "file:$tmp"); }
          &POSIX::_exit (1);
        }
      waitpid ($pid, 0) if ($pid);
      (-s $tmp) ? rename ($tmp, $thumb) : unlink ($tmp);
    }

  return &image ($q, -s $thumb ? $thumb : $path);
}

# Style and script of the pages

sub www
{
  my ($q, $file, $type) = @_;
  my $fh = 'FileHandle'->new (&dirname (&realpath (__FILE__)) . "/www/$file", 'r') or die ("404 Not Found: $file\n");
  return $q->header (-type => $type, -charset => 'utf-8', -cache_control => 'no-cache') . do { local $/ = undef; <$fh> };
}

sub do_css { return &www ($_[1], 'style.css', 'text/css'); }

sub do_js  { return &www ($_[1], 'script.js', 'text/javascript'); }

# Icons: lines, in a square of 24 x 24; those which start with * are filled. The colours are in the style sheet

my $repeat  = 'M17 3l3 3-3 3M4 11V9a3 3 0 0 1 3-3h13M7 21l-3-3 3-3M20 13v2a3 3 0 0 1-3 3H4';
my $speaker = '*M3.5 9.5v5H7l4.5 4v-13L7 9.5z';

my %drawing =
(
  play    => ['*M8 5.5v13l10.5-6.5z'],
  pause   => ['M9 6v12M15 6v12'],
  stop    => ['*M6.5 6.5h11v11h-11z'],
  prev    => ['*M18 6v12L9 12z', 'M6 6v12'],
  next    => ['*M6 6v12l9-6z', 'M18 6v12'],
  back    => ['M12 5a7.5 7.5 0 1 1-7.5 7.5M12 2L9 5l3 3', [15.3, 7.5, '10']],
  fwrd    => ['M12 5a7.5 7.5 0 1 0 7.5 7.5M12 2l3 3-3 3', [15.3, 7.5, '10']],
  prev10  => ['M11 3.5L6.5 8l4.5 4.5M17.5 3.5L13 8l4.5 4.5', [21.5, 8, '10']],
  next10  => ['M6.5 3.5L11 8l-4.5 4.5M13 3.5L17.5 8 13 12.5', [21.5, 8, '10']],
  loop    => [$repeat, [14.6, 7.5, '1']],
  noloop  => [$repeat, 'M4.5 4.5l15 15'],
  minus   => [$speaker, 'M15.5 12H21'],
  plus    => [$speaker, 'M15.5 12H21M18.25 9.25v5.5'],
  folder  => ['*M3.5 7a2 2 0 0 1 2-2h4l2 2.5h7a2 2 0 0 1 2 2V17a2 2 0 0 1-2 2h-13a2 2 0 0 1-2-2z'],
  up      => ['M12 19V5M6 11l6-6 6 6'],
  radio   => ['M12 12v8M7.8 13.7a5.5 5.5 0 0 1 0-7.4M16.2 6.3a5.5 5.5 0 0 1 0 7.4M5 16.5a9.5 9.5 0 0 1 0-13M19 3.5a9.5 9.5 0 0 1 0 13',
              '*M12 9a1 1 0 0 1 0 2a1 1 0 0 1 0-2z'],
  add     => ['M12 5.5v13M5.5 12h13'],
  shuffle => ['M4 8h3l7 8h5M4 16h3l7-8h5M17 5.5L19.5 8 17 10.5M17 13.5l2.5 2.5-2.5 2.5'],
);

sub picture
{
  my $icon = shift;

  my $svg = '';

  for my $part (@{$drawing{$icon}})
    {
      if (ref ($part))
        {
          my ($y, $size, $text) = @$part;
          $svg .= "<text x=\"12\" y=\"$y\" font-size=\"$size\">$text</text>";
        }
      else
        {
          (my $d = $part) =~ s/^\*//o;
          $svg .= ($d eq $part ? '<path' : '<path class="full"') . " d=\"$d\"/>";
        }
    }

  return "<svg class=\"$icon\" viewBox=\"-5.6 -5.6 35.2 35.2\" aria-hidden=\"true\">$svg</svg>";
}

# Link to a page, and button for an action (the form is in &page)

sub linkIcon
{
  my ($icon, $label, @href) = @_;
  return '<a class="icon" title="' . $label . '" aria-label="' . $label . '" href="' . &href (@href) . '">' . &picture ($icon) . '</a>';
}

sub button
{
  my ($icon, $label, @href) = @_;
  return '<button class="icon" form="action" title="' . $label . '" aria-label="' . $label . '" formaction="' . &href (@href) . '">' . &picture ($icon) . '</button>';
}

# Page: header (buttons, title, search), content, player

sub page
{
  my ($self, $q, %args) = @_;

  my $s     = $self->state ();
  my $title = &html ($q, $args{title});
  my $dir   = $args{dir} // '';
  my $find  = &html ($q, $args{find} // '');

  my @button = 
  (
    [prev10 => 'Back 10 tracks'], [prev => 'Previous track'], [back => 'Back 10 seconds'], 
    [fwrd => 'Forward 10 seconds'], [next => 'Next track'], [next10 => 'Forward 10 tracks'],
    [noloop => 'Do not repeat'], [loop => 'Repeat'], [stop => 'Stop'], 
    [pause => 'Pause or resume'], [minus => 'Volume down'], [plus => 'Volume up'],
  );

  my $buttons = join ('', map { &button ($_->[0], $_->[1], $_->[0], dir => $dir) } @button);
  my $cover   = $s->{cover} ? 'src="' . $q->escapeHTML ($s->{cover}) . '"' : 'hidden';
  my $now     = &html ($q, $s->{playing} ? $s->{title} : 'Stopped');
  my $artist  = &html ($q, join (" \x{b7} ", grep { length ($_ // '') } @{$s}{qw (artist album)}));

  my $header = join ('', @{ $args{header} || [] });

  return $q->header (-type => 'text/html', -charset => 'utf-8') . << "HTML";
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="light dark">
<title>$title</title>
<link rel="stylesheet" href="/css">
<link rel="icon" href="/icon?icon=platine">
<script src="/js" defer></script>
</head>
<body>
<header>
$header
<h1>$title</h1>
<form action="/search"><input type="search" name="find" value="$find" placeholder="Search" aria-label="Search"></form>
</header>
<main>
$args{content}
</main>
<aside>
<form id="action" method="post"></form>
<img id="cover" class="cover" alt="" $cover>
<p id="title">$now</p>
<p id="artist">$artist</p>
<div id="position" class="slider" hidden><span id="now"></span><input id="pos" type="range" min="0" aria-label="Position"><span id="length"></span></div>
<div class="buttons">$buttons</div>
<div id="volume" class="slider" hidden><span>Volume</span><input id="level" type="range" min="0" max="100" aria-label="Volume"><span id="percent"></span></div>
</aside>
</body>
</html>
HTML
}

# Line of a list, for a directory or a track; the path is displayed if $where is true

sub row
{
  my ($q, $f, $where) = @_;

  my $rel  = &rel_path ($f);
  my $name = &basename ($f);
  my $dir  = ($rel =~ m,^(.*)/,os) ? $1 : '';
  my $html = &html ($q, $name) . ($where && length ($dir) ? '<small>' . &html ($q, $dir) . '</small>' : '');

  my ($icon, $link);

  if (-d $f)
    {
      my $href = &href ('browse', dir => $rel);
      my $img  = -f "$f/.icon.png" ? '<img src="' . &href ('view', img => "$rel/.icon.png") . '" alt="" loading="lazy"/>' : &picture ('folder');
      $icon = "<a class=\"icon folder\" href=\"$href\" tabindex=\"-1\">$img</a>";
      $link = "<a class=\"name\" href=\"$href\">$html</a>";
    }
  elsif (($f =~ $Platine::Player::AUDIO) || ($f =~ $Platine::Player::LIST))
    {
      # Icon: play the directory from this file; name: play this file only
      $icon = &button ('play', 'Play from here', 'play', file => $dir, from => $name, dir => $dir);
      $link = '<button class="name" form="action" formaction="' . &href ('play', file => $rel, dir => $dir) . "\">$html</button>";
    }
  else
    {
      return '';
    }

  return '<li data-file="' . &CGI::escape ($rel) . "\">$icon$link" . &button ('add', 'Add to the list', 'add', file => $rel, dir => $dir) . "</li>\n";
}

sub do_browse 
{
  my ($self, $q) = @_;

  my $dir = &param ($q, 'dir') // '';
  $dir =~ s,^/+|/+\z,,go;

  my @f = &dir_content (&data_path ($dir));

  my ($cover, @other) = &pictures (@f);

  my $content = '';

  $content .= '<img class="cover" alt="" src="' . &href ('thumb', img => &rel_path ($cover)) . "\"/>\n" if (defined ($cover));

  $content .= "<ul>\n" . join ('', map { &row ($q, $_) } @f) . "</ul>\n";

  # The browser loads these pictures only when they are displayed

  $content .= '<details><summary>Other pictures (' . scalar (@other) . ')</summary>' . 
              join ('', map { my $img = &rel_path ($_); '<a href="' . &href ('view', img => $img) . '"><img alt="" loading="lazy" src="' . 
                              &href ('thumb', img => $img) . '"/></a>' } @other) . "</details>\n" if (@other);

  my $up = ($dir =~ m,^(.*)/,os) ? $1 : '';

  return $self->page 
  (
    $q, 
    title   => length ($dir) ? &basename ($dir) : 'Music', 
    dir     => $dir, 
    content => $content,
    header  => 
    [
      (length ($dir) ? &linkIcon ('up', 'Parent directory', 'browse', dir => $up) : ()),
      &button ('play', 'Play this directory', 'play', file => $dir, dir => $dir),
      &button ('shuffle', 'Play in random order, with the subdirectories', 'play', file => $dir, shuffle => 1, dir => $dir),
      (-f $opts{radio} ? &linkIcon ('radio', 'Radios', 'radio') : ()),
    ],
  );
}

# Old address of the player

sub do_status
{
  my ($self, $q) = @_;
  return $self->do_browse ($q);
}

# Search: all the words must be in the path, and one of them at least in the name.
# The list of files is made again if it is older than five minutes

my ($index, $index_time) = ([], 0);

sub do_search
{
  my ($self, $q) = @_;

  my $find  = &param ($q, 'find') // '';
  my @word  = split (m/\s+/o, &fold ($find));
  @word = grep { length ($_) } @word;

  my @found;

  if (@word)
    {
      if (time () - $index_time > 300)
        {
          $index = [map { [$_, &fold (&rel_path ($_)), &fold (&basename ($_))] } 
                    grep { ($_ =~ $Platine::Player::AUDIO) || ($_ =~ $Platine::Player::LIST) || (-d $_) } &tree ($base_data)];
          $index_time = time ();
        }

      for my $entry (@$index)
        {
          my ($path, $all, $name) = @$entry;
          next if (grep { index ($all, $_) < 0 } @word);
          next unless (grep { index ($name, $_) >= 0 } @word);
          push (@found, $path);
        }
    }

  my $count = scalar (@found);
  my $more  = $count > $MAX_FOUND ? ", the first $MAX_FOUND are displayed" : '';
  @found = @found[0 .. $MAX_FOUND-1] if ($more);

  return $self->page 
  (
    $q,
    title   => 'Search',
    find    => $find,
    header  => [&linkIcon ('up', 'Music', 'browse')],
    content => (@word ? "<p class=\"info\">Found: $count$more</p>\n" : '') . "<ul>\n" . join ('', map { &row ($q, $_, 1) } @found) . "</ul>\n",
  );
}

# Web radios: lines "URL name" of the file radio.txt

sub radios
{
  my $fh = 'FileHandle'->new ($opts{radio}, 'r') or return ();
  return map { m,^\s*(\w+://\S+)\s*(.*?)\s*$,o ? {url => $1, name => length ($2) ? $2 : $1} : () } <$fh>;
}

sub do_radio
{
  my ($self, $q) = @_;

  my @radio = &radios ();

  my $content = join ('', map { '<li>' . &button ('play', 'Play', 'tune', num => $_) . '<button class="name" form="action" formaction="' . 
                                &href ('tune', num => $_) . '">' . &html ($q, $radio[$_]{name}) . "</button></li>\n" } (0 .. $#radio));

  return $self->page ($q, title => 'Radios', header => [&linkIcon ('up', 'Music', 'browse')], content => "<ul>\n$content</ul>\n");
}

sub do_tune
{
  my ($self, $q) = @_;

  my $num   = &param ($q, 'num') // '';
  my @radio = &radios ();
  my $radio = ($num =~ m/^\d+\z/o) ? $radio[$num] : undef;

  die ("404 Not Found: radio $num\n") unless ($radio);

  $self->{player}->start (file => [$radio->{url}], title => $radio->{name});

  return undef;
}

sub redirect
{
  my ($self, $q, @url) = @_;
  $self->{status} = '303 See Other';
  return $q->header (-type => 'text/plain', -location => &url (@url));
}

# file: file or directory; from: name of the first file to play in the directory; shuffle: random order

sub do_play
{
  my ($self, $q) = @_;

  my $file = &param ($q, 'file') // '';
  my $from = &param ($q, 'from');
  my $path = &data_path ($file);

  my ($pos, @f) = (0);

  if (! -d $path)
    {
      @f = grep { ($_ =~ $Platine::Player::AUDIO) || ($_ =~ $Platine::Player::LIST) } ($path);
      die ("404 Not Found: no music in $file\n") unless (@f);
    }
  elsif (defined ($from))
    {
      my $first = &data_path (length ($file) ? "$file/$from" : $from);
      if ($first =~ $Platine::Player::LIST)
        {
          @f = ($first);
        }
      else
        {
          @f = &tracks ($path);
          $pos = first { &basename ($f[$_]) eq $from } (0 .. $#f);
          die ("404 Not Found: $from\n") unless (defined ($pos));
        }
    }
  elsif (&param ($q, 'shuffle'))
    {
      @f = &shuffle (&tracks ($path, 1));
    }
  else
    {
      my $list = first { $_ =~ $Platine::Player::LIST } &dir_content ($path);
      @f = defined ($list) ? ($list) : &tracks ($path);
    }

  # The length of a command line is limited

  @f = @f[0 .. $MAX_TRACKS-1] if ((@f > $MAX_TRACKS) && ($pos == 0));

  if (@f)
    {
      $self->{player}->start (file => \@f, pos => $pos);
    }
  else
    {
      $self->{message} = 'No music here';
    }

  return undef;
}

# Add a file or a directory to what is being played

sub do_add
{
  my ($self, $q) = @_;

  my $file = &param ($q, 'file') // '';
  my $path = &data_path ($file);

  my @f = -d $path ? &tracks ($path) : grep { ($_ =~ $Platine::Player::AUDIO) || ($_ =~ $Platine::Player::LIST) } ($path);
  @f = @f[0 .. $MAX_TRACKS-1] if (@f > $MAX_TRACKS);

  if (! @f)
    {
      $self->{message} = 'No music here';
    }
  elsif ($self->{player}->playing ())
    {
      $self->{player}->add (@f);
      $self->{message} = 'Added: ' . (@f > 1 ? scalar (@f) . ' tracks' : &text (&basename ($f[0])));
    }
  else
    {
      $self->{player}->start (file => \@f);
    }

  return undef;
}

# State of the player

sub state
{
  my $self = shift;

  my $player = $self->{player};
  my $state  = $player->state ();
  my $file   = $state->{file};

  my %s = 
  (
    playing => $state->{playing} ? 1 : 0,
    title   => &text ($state->{title} // ''),
    artist  => &text ($state->{song} // ''),
    pos     => ($state->{pos}    // 0) + 0,
    length  => ($state->{length} // 0) + 0,
    paused  => $state->{paused} ? 1 : 0,
    volume  => $self->volume (),
  );

  if (defined ($file))
    {
      @s{qw (title artist album)} = @{ &tags ($file, $state->{tags}) }{qw (TITLE ARTIST ALBUM)};
      if (index ($file, "$base_data/") == 0)
        {
          $s{file} = &CGI::escape (&rel_path ($file));
          my ($cover) = &pictures (&dir_content (&dirname ($file)));
          $s{cover} = &url ('thumb', img => &rel_path ($cover)) if (defined ($cover));
        }
    }

  $s{message} = delete ($self->{message}) if (defined ($self->{message}));

  return \%s;
}

sub do_state
{
  my ($self, $q) = @_;
  return $q->header (-type => 'application/json', -charset => 'utf-8', -cache_control => 'no-store') . &JSON::PP::encode_json ($self->state ());
}

# Volume in %, read at most every five seconds; undef if amixer does not give it

sub amixer
{
  my ($self, @cmd) = @_;
  my $out = '';
  if (open (my $fh, '-|', 'amixer', '-c', $opts{card}, @cmd))
    {
      local $/ = undef;
      $out = <$fh> // '';
    }
  $self->{volume} = ($out =~ m/\[(\d+)%\]/o) ? $1 + 0 : undef;
  $self->{volume_time} = time ();
}

sub volume
{
  my $self = shift;
  $self->amixer ('get', $opts{mixer}) if (time () - ($self->{volume_time} // 0) >= 5);
  return $self->{volume};
}

sub do_plus   { $_[0]->amixer ('set', $opts{mixer}, '5%+'); return undef; }

sub do_minus  { $_[0]->amixer ('set', $opts{mixer}, '5%-'); return undef; }

sub do_volume
{
  my ($self, $q) = @_;
  my $level = &param ($q, 'level') // '';
  die ("400 Bad Request: volume $level\n") unless (($level =~ m/^\d{1,3}\z/o) && ($level <= 100));
  $self->amixer ('set', $opts{mixer}, "$level%");
  return undef;
}

sub do_seek
{
  my ($self, $q) = @_;
  my $pos = &param ($q, 'pos') // '';
  die ("400 Bad Request: position $pos\n") unless ($pos =~ m/^\d{1,6}(?:\.\d+)?\z/o);
  $self->{player}->seek ($pos);
  return undef;
}

# Buttons which call a method of the player

my %command =
(
  loop   => [loop => 1],
  noloop => [loop => 0],
  fwrd   => [move => +10],
  back   => [move => -10],
  next   => [step => +1],
  prev   => [step => -1],
  next10 => [step => +10],
  prev10 => [step => -10],
  pause  => ['pause'],
);

for my $button (keys (%command))
  {
    no strict 'refs';
    *{"do_$button"} = sub
      {
        my $self = shift;
        my ($method, @args) = @{ $command{$button} };
        $self->{player}->$method (@args);
        return undef;
      };
  }

sub do_stop
{
  my $self = shift;
  $self->{player}->stop ();
  return undef;
}

# Page with a single form

sub formPage
{
  my ($q, $title, $form) = @_;
  return $q->header (-type => 'text/html', -charset => 'utf-8') . 
         '<!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><meta name="color-scheme" content="light dark">' .
         "<title>$title</title><link rel=\"stylesheet\" href=\"/css\"></head><body class=\"login\"><form method=\"post\" $form</form></body></html>";
}

sub do_shutdown
{
  my ($self, $q, $post) = @_;

  my @cmd = split (m/\s+/o, $opts{shutdown});
  die ("404 Not Found: shutdown\n") unless (@cmd);

  return &formPage ($q, 'Shutdown', 'action="/shutdown"><button>Power off the machine</button>') unless ($post);

  $self->{player}->stop ();
  system (@cmd);

  return undef;
}

sub do_login
{
  my ($self, $q, $post) = @_;

  my $wrong = '';

  if ($post)
    {
      if (length ($opts{password}) && ((&param ($q, 'password') // '') eq $opts{password}))
        {
          $self->{status} = '303 See Other';
          my $cookie = $q->cookie (-name => 'platine', -value => &token (), -expires => '+1y', -httponly => 1, -samesite => 'Lax');
          return $q->header (-type => 'text/plain', -location => '/', -cookie => $cookie);
        }
      select (undef, undef, undef, 0.5);   # slows down those who try passwords
      $self->{status} = '401 Unauthorized';
      $wrong = '<p>Wrong password</p>';
    }

  return &formPage ($q, 'Password', "action=\"/login\">$wrong<input type=\"password\" name=\"password\" placeholder=\"Password\" autofocus><button>Open</button>");
}

1;
