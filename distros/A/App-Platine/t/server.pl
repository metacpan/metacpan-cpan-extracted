#!/usr/bin/env perl

# Tests of the server with a false player and a false amixer (t/bin): no sound, no change of the volume.
# Used by mplayer.t and mpv.t. Run: prove -j2 t

use strict;
use warnings;
use FindBin qw ($Bin);
use File::Path qw (make_path);
use File::Temp qw (tempdir);
use FileHandle;
use HTTP::Tiny;
use IO::Socket::INET;
use JSON::PP qw (decode_json);
use Test::More;

our $player;

my $top = &tempdir (CLEANUP => 1);
my $log = "$top/log";

sub slurp
{
  my $fh = 'FileHandle'->new ($_[0], 'r') or return '';
  local $/ = undef;
  return scalar (<$fh>) // '';
}

sub spew
{
  my ($file, $text) = @_;
  my $fh = 'FileHandle'->new ($file, 'w') or die ("Cannot open $file: $!");
  $fh->print ($text);
  $fh->close ();
}

# MP3 file with ID3v2.3 tags, text in UTF-16

sub mp3
{
  my ($file, %tag) = @_;
  my $frames = '';
  for my $key (sort (keys (%tag)))
    {
      utf8::decode (my $str = $tag{$key});
      my $data = "\x01\xff\xfe" . pack ('v*', unpack ('W*', $str));
      $frames .= $key . pack ('N', length ($data)) . "\0\0" . $data;
    }
  my $n = length ($frames);
  &spew ($file, "ID3\3\0\0" . pack ('C4', map { ($n >> $_) & 0x7f } (21, 14, 7, 0)) . $frames . "\xff\xfb\x90\x00" . ("\0" x 4000));
}

my $data = "$top/data";
my $latin1 = "caf\xe9.mp3";

&make_path (map { "$data/$_" } ('Album', 'Mix/CD1', 'Mix/CD2', 'List', 'Formats', 'R&B;+#%"<i>', "\xc3\x89t\xc3\xa9", 'Empty', 'Discs/CD1', 'Discs/CD2'));
&mp3 ("$data/Album/0$_.mp3", TIT2 => "Title $_") for (1 .. 4);
&mp3 ("$data/Mix/t$_.mp3") for (1 .. 3);
&mp3 ("$data/List/$_.mp3") for ('a', 'b');
&mp3 ("$data/Discs/$_.mp3") for ('CD1/d1', 'CD1/d2', 'CD2/d3');
&spew ("$data/List/z.m3u", "b.mp3\na.mp3\n");
&mp3 ("$data/Formats/$_") for ('1.MP3', '3.txt', '4.ogg');
&mp3 ("$data/R&B;+#%\"<i>/x & y.mp3", TIT2 => '<b>bold</b>');
&mp3 ("$data/\xc3\x89t\xc3\xa9/\xc3\xa9t\xc3\xa9.mp3", TIT2 => "\xd0\x9a\xd0\xb8\xd0\xbd\xd0\xbe");
&mp3 ("$data/\xc3\x89t\xc3\xa9/$latin1", TIT2 => 'Latin');
&spew ("$data/Album/cover.JPG", 'jpeg');
&spew ("$top/outside.png", 'secret');
&spew ("$top/radio.txt", "http://127.0.0.1:1/a?b=1&c=2 Radio <1>\n\nhttp://127.0.0.1:1/b\n");

# FLAC file: STREAMINFO, then comments

sub flac
{
  my ($file, @comment) = @_;
  my $block = pack ('V/a V', 'test', scalar (@comment)) . join ('', map { pack ('V/a', $_) } @comment);
  &spew ($file, 'fLaC' . pack ('N', 34) . ("\0" x 34) . pack ('N', (0x84 << 24) | length ($block)) . $block . ("\0" x 100));
}

&flac ("$data/Formats/2.flac", 'title=Flac title', "ARTIST=\xc3\x89ric");
&mp3 ("$data/Formats/5.mp3", TIT2 => "\xc3\x8a\xc3\xa8\xc3\xad\xc3\xae");   # Russian in CP1251, taken as Latin 1

my $port = 'IO::Socket::INET'->new (Listen => 1, LocalAddr => '127.0.0.1')->sockport ();
my $url  = "http://127.0.0.1:$port";
my $http = 'HTTP::Tiny'->new (timeout => 10, max_redirect => 0, proxy => undef, http_proxy => undef);

my @server;

sub startServer
{
  my ($path, @args) = @_;
  my $pid = fork () // die ("Cannot fork: $!");
  if ($pid == 0)
    {
      $ENV{PATH} = $path;
      $ENV{PLATINE_TEST_LOG} = $log;
      open (STDOUT, '>', "$top/server.log");
      open (STDERR, '>&', \*STDOUT);
      exec ($^X, "$Bin/../bin/platine", '--player', $player, '--config', '/dev/null', '--host', '127.0.0.1', '--port', $port, 
            '--data', $data, '--fifo', "$top/fifo", '--radio', "$top/radio.txt", '--cache', "$top/cache", @args);
    }
  for (1 .. 100)
    {
      last if ('IO::Socket::INET'->new (PeerAddr => "127.0.0.1:$port"));
      select (undef, undef, undef, 0.05);
    }
  push (@server, $pid);
  return $pid;
}

# Also when the tests are interrupted

END
{
  my $status = $?;
  kill (15, $_) for (@server);
  $? = $status;
}

sub get
{
  my ($path, %headers) = @_;
  return $http->get ("$url$path", {headers => \%headers});
}

# Action, as with a button of a page

sub post
{
  my ($path, %headers) = @_;
  return $http->post ("$url$path", {headers => {Origin => $url, %headers}, content => ''});
}

sub state
{
  return &decode_json (&get ('/state')->{content});
}

# Addresses of the links of a page, as a browser sees them

sub links
{
  my $html = shift;
  my @href = ($html =~ m/(?:href|formaction)="([^"]*)"/go);
  s/&amp;/&/go for (@href);
  return @href;
}

# Wait until the condition is true, 3 s at most

sub waitFor (&)
{
  my $code = shift;
  for (1 .. 30)
    {
      return 1 if ($code->());
      select (undef, undef, undef, 0.05);
    }
  return 0;
}

sub starts
{
  return grep { m/^start/o } split (m/\n/o, &slurp ($log));
}

# File being played

sub file
{
  my $file = &state ()->{file} // '';
  $file =~ s/%(..)/chr (hex ($1))/geo;
  return $file;
}

sub playing
{
  my $name = shift;
  return &waitFor (sub { index (&file () . &get ('/browse?dir=Empty')->{content}, $name) >= 0 });
}

my $pid = &startServer ("$Bin/bin:$ENV{PATH}", '--shutdown', "$Bin/bin/amixer -c 1 set FAKE-SHUTDOWN");

# Pages

my $r = &get ('/');
is ($r->{status}, 200, '/ shows the music');
like ($r->{content}, qr/Album/, 'directories are listed');
is (&get ('/nope')->{status}, 404, 'unknown page');
is (&get ('/nope')->{content}, "404 Not Found\n", 'error with a text');
is (&get ('/browse?dir=nope')->{status}, 404, 'unknown directory');
is (&get ('/browse?dir=..')->{status}, 403, 'path outside the music');
is (&get ('/view?img=../outside.png')->{status}, 403, 'picture outside the music');
is (&post ('/play?file=../outside.png')->{status}, 403, 'file outside the music');
is (&get ('/icon?icon=../www/platine')->{status}, 403, 'icon with a path');

$r = &get ('/view?img=Album/cover.JPG');
is ($r->{headers}{'content-type'}, 'image/jpeg', 'type of JPEG pictures');
like ($r->{headers}{'last-modified'}, qr/^\w{3}, \d\d \w{3} \d{4} \d\d:\d\d:\d\d GMT$/, 'date in GMT');
like (&get ('/browse?dir=Album')->{content}, qr/thumb\?img=Album%2Fcover\.JPG/, 'JPG pictures are displayed');
is (&get ('/thumb?img=Album/cover.JPG')->{content}, 'jpeg', 'picture which cannot be reduced: sent as it is');
is (&get ('/thumb?img=../outside.png')->{status}, 403, 'reduced picture outside the music');

$r = &get ('/browse?dir=Formats')->{content};
like ($r, qr/>\Q$_\E</, "$_ is listed") for ('1.MP3', '2.flac', '4.ogg');
unlike ($r, qr/3\.txt/, 'text files are not listed');

# Injection

for my $page ('status?dir=', 'browse?dir=', 'search?find=')
  {
    unlike (&get ("/$page%22%3E%3Cscript%3E")->{content}, qr/<script>/, "no injection in $page");
  }
is (&post ('/stop?dir=%0d%0aX-Test:1')->{headers}{'x-test'}, undef, 'no injection of a header');

# Play from a track

&post ('/play?file=Album');
ok (&playing ('01.mp3'), 'directory: first track') or &BAIL_OUT (&slurp ("$top/server.log"));

my ($link) = grep { m/from=03/o } &links (&get ('/browse?dir=Album')->{content});
&post ($link);
ok (&playing ('03.mp3'), 'button of track 3');
&post ('/prev');
ok (&playing ('02.mp3'), 'previous track is available');
like (&get ('/browse?dir=Empty')->{content}, qr/Title 2/, 'tag');

($link) = grep { m/from=t1/o } &links (&get ('/browse?dir=Mix')->{content});
&post ($link);
ok (&playing ('t1.mp3'), 'directory with subdirectories: right track');

my $n = scalar (&starts ());
&post ('/play?file=Mix/CD1');
&post ('/play?file=../outside.png');
is (scalar (&starts ()), $n, 'nothing to play: mplayer is not started');
ok (&playing ('t1.mp3'), '... and the music continues');

# Playlists

&post ('/play?file=List');
ok (&waitFor (sub { ((&starts ())[-1]) =~ m,playlist \Q$data\E/List/z\.m3u$,o }), 'directory with a playlist: the playlist is played');
&post ('/play?file=List&from=b.mp3');
ok (&playing ('b.mp3'), 'file of a directory with a playlist');
&post ('/play?file=List&from=z.m3u');
ok (&waitFor (sub { ((&starts ())[-1]) =~ m,playlist \Q$data\E/List/z\.m3u$,o }), 'button of a playlist');

# Special characters

($link) = grep { m/dir=R/o } &links (&get ('/')->{content});
$r = &get ($link)->{content};
like ($r, qr/x &amp; y\.mp3/, 'directory with special characters');
($link) = grep { m/from=x/o } &links ($r);
&post ($link);
ok (&playing ('x & y.mp3'), 'file with special characters');
like (&get ('/browse?dir=Empty')->{content}, qr/&lt;b&gt;bold/, 'tags are escaped');

# Accents

($link) = grep { m/dir=%C3%89t/o } &links (&get ('/')->{content});
$r = &get ($link)->{content};
like ($r, qr/caf\xc3\xa9\.mp3/, 'Latin 1 name is displayed');
($link) = grep { m/file=.*%C3%A9t%C3%A9\.mp3/o } &links ($r);
&post ($link);
ok (&playing ("\xc3\xa9t\xc3\xa9.mp3"), 'name with accents');
like (&get ('/browse?dir=Empty')->{content}, qr/\xd0\x9a\xd0\xb8\xd0\xbd\xd0\xbe/, 'tags of a file with accents, in UTF-8');
($link) = grep { m/file=.*caf%E9/o } &links ($r);
&post ($link);
ok (&playing ('Latin'), 'file with a Latin 1 name');

# State, sliders

&post ('/play?file=Formats/2.flac');
ok (&waitFor (sub { (&state ()->{file} // '') eq 'Formats%2F2.flac' }), 'state: file');
my $state = &state ();
is ($state->{title}, 'Flac title', 'title of a FLAC file');
is ($state->{artist}, "\x{c9}ric", 'artist of a FLAC file');
is_deeply ([@{$state}{qw (pos length paused volume playing)}], [1.5, 180, 0, 51, 1], 'position, length, volume');
is (&decode_json (&post ('/seek?pos=60&json=1')->{content})->{pos}, 60, 'position is changed');
is (&decode_json (&post ('/pause?json=1')->{content})->{paused}, 1, 'pause');
$state = &decode_json (&post ('/fwrd?json=1')->{content});
is ($state->{pos}, 70, 'move during a pause');
is ($state->{paused}, 1, '... which goes on');
is (&decode_json (&post ('/pause?json=1')->{content})->{paused}, 0, 'end of the pause');
&post ('/volume?level=30');
like (&slurp ($log), qr/amixer -c 1 set PCM 30%/, 'volume is changed');
is (&post ("/$_")->{status}, 400, "$_ is refused") for ('volume?level=101', 'volume?level=x', 'seek?pos=1%0aquit');
&post ('/play?file=Formats/5.mp3');
ok (&waitFor (sub { (&state ()->{title} // '') eq "\x{41a}\x{438}\x{43d}\x{43e}" }), 'Russian tag in CP1251');

# List: subdirectories, add, random order

&post ('/play?file=Discs');
ok (&waitFor (sub { ((&starts ())[-1]) =~ m,d1\.mp3\|.*d2\.mp3\|.*d3\.mp3$,o }), 'directory without track: its subdirectories are played');
like (&post ('/add?file=Album&json=1')->{content}, qr/Added: 4 tracks/, 'add a directory');
my ($special) = grep { m/^\/add.*x%20%26/o } map { &links (&get ($_)->{content}) } grep { m/browse\?dir=R/o } &links (&get ('/')->{content});
&post ($special);
&post ('/next') for (1 .. 7);
ok (&waitFor (sub { (&state ()->{file} // '') =~ m/x%20%26%20y\.mp3$/o }), 'added file with special characters is played');
&post ('/play?file=&shuffle=1');
ok (&waitFor (sub { my $s = (&starts ())[-1]; ($s =~ m/d3\.mp3/o) && ($s =~ m/04\.mp3/o) && ($s !~ m/m3u|txt/o) }), 'random order: all the tracks');

# Search

like (&get ('/search?find=ETE')->{content}, qr/\xc3\xa9t\xc3\xa9\.mp3/, 'search without accents nor capitals');
$r = &get ('/search?find=album+02')->{content};
like ($r, qr/02\.mp3/, 'search: words of the path');
like ($r, qr/Found: 1</, '... and only what matches');
like (&get ('/search?find=zzz')->{content}, qr/Found: 0</, 'nothing found');

# Requests of other sites

$n = scalar (&starts ());
is (&get ('/play?file=Album')->{status}, 405, 'action by a link');
is (&post ('/play?file=Album', Origin => 'http://example.org')->{status}, 403, 'action from another site');
is (&post ('/play?file=Album', Origin => 'null')->{status}, 403, 'action from an unknown site');
is (scalar (&starts ()), $n, '... nothing is played');
is (&get ('/shutdown?now=1')->{status}, 200, 'shutdown: a page');
unlike (&slurp ($log), qr/FAKE-SHUTDOWN/, '... a link does not power off');
is (&post ('/shutdown', Origin => 'http://example.org')->{status}, 403, '... nor another site');
&post ('/shutdown');
like (&slurp ($log), qr/FAKE-SHUTDOWN/, '... the button does');

# A connection without request does not block the server

my $idle = 'IO::Socket::INET'->new (PeerAddr => "127.0.0.1:$port");
is (&get ('/state')->{status}, 200, 'silent connection: the server answers');
close ($idle);

# Radios

$r = &get ('/radio')->{content};
like ($r, qr/Radio &lt;1&gt;/, 'list of radios');
&post ('/tune?num=0');
ok (&playing ('Radio &lt;1&gt;'), 'name of the radio');
ok (&waitFor (sub { ((&starts ())[-1]) =~ m,http://127\.0\.0\.1:1/a\?b=1&c=2$,o }), 'address of the radio');
is (&post ('/tune?num=9')->{status}, 404, 'unknown radio');

# Volume

&post ('/plus');
like (&slurp ($log), qr/amixer -c 1 set PCM 5%\+/, 'volume');

# Processes

&post ('/play?file=Album');
my ($process) = ((&starts ())[-1] =~ m/^start (\d+)/o);
&post ('/play?file=Mix');
ok (! kill (0, $process), 'the old mplayer has ended when a new one starts');
($process) = ((&waitFor (sub { ((&starts ())[-1]) =~ m/Mix/o }), (&starts ())[-1])[1] =~ m/^start (\d+)/o);

&post ('/seek?pos=999');   # end of the false mplayer
ok (&waitFor (sub { ! kill (0, $process) }), 'mplayer dies');
is (&post ('/next')->{status}, 303, '... a button does not block the server');
is (&post ('/stop')->{status}, 303, 'stop');
ok (! -e "$top/fifo", '... removes the pipe');

&post ('/play?file=Album');
ok (&playing ('01.mp3'), 'play again');
($process) = ((&starts ())[-1] =~ m/^start (\d+)/o);
kill (15, $pid);
waitpid ($pid, 0);
@server = ();
ok (! kill (0, $process), 'the end of the server stops the music');

# mpv: "previous" sets the position in the list, from 2 to 1

my @count = (&slurp ("$top/server.log") =~ ($player eq 'mpv' ? qr/^command: .*"set_property","playlist-pos",1\D/m : qr/^command: pt_step -1$/m));
is (scalar (@count), 1, 'commands are logged once');
unlike (&slurp ("$top/server.log"), qr/uninitialized|Wide character/, 'no warning');

# mplayer not installed

&spew ($log, '');
$pid = &startServer ('/nonexistent');
is (&post ('/play?file=Album')->{status}, 303, 'player missing: one answer');
select (undef, undef, undef, 0.3);
is (scalar (() = &slurp ("$top/server.log") =~ m/Cannot execute $player/g), 1, '... and a message');
is (&get ('/')->{status}, 200, '... the server continues');
is (&get ('/shutdown')->{status}, 404, 'no page to power off by default');
my $children = "/proc/$pid/task/$pid/children";
is (-e $children ? &slurp ($children) : '', '', '... and there is no second server');
kill (15, $pid);
waitpid ($pid, 0);
@server = ();

# Password

$pid = &startServer ("$Bin/bin:$ENV{PATH}", '--password', 'secret');
$r = &get ('/');
is ($r->{status}, 401, 'password');
unlike ($r->{content}, qr/Album/, '... nothing is displayed without it');
is (&get ($_)->{status}, 401, "... $_") for ('/state', '/view?img=Album/cover.JPG', '/thumb?img=Album/cover.JPG', '/search?find=a');
is (&post ('/play?file=Album')->{status}, 401, '... no action');
is ($http->post_form ("$url/login", {password => 'wrong'})->{status}, 401, 'wrong password');
$r = $http->post_form ("$url/login", {password => 'secret'});
my ($cookie) = (($r->{headers}{'set-cookie'} // '') =~ m/^(platine=\w+)/o);
is (&get ('/', Cookie => $cookie // '')->{status}, 200, 'right password');
is (&get ('/')->{status}, 401, '... which does not open the server to the others');
unlike ($cookie, qr/secret/, 'the password is not in the cookie');
kill (15, $pid);
waitpid ($pid, 0);
@server = ();

&done_testing ();

1;
