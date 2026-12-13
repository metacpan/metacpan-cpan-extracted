#!/usr/bin/env perl
# How long a picture takes: a flight drawn from beginning to end, every frame of
# it, on a terminal that is not there.
#
#     perl -Mblib bench/terminal.pl --columns 200 --rows 60

use 5.014;
use strict;
use warnings;

use Game::Terminal::Kit::Screen ();
use Getopt::Long ();
use Rocket::Touchdown::CLI ();
use Time::HiRes ();

my %option = (columns => 200, rows => 60, depth => 24, seed => 5, fine => 1);
Getopt::Long::GetOptions(\%option, 'columns=i', 'rows=i', 'depth=i', 'seed=i', 'fine!') or exit 2;

my $text = '';
open my $out, '>:encoding(UTF-8)', \$text or die "cannot open the screen: $!";
my $screen = Game::Terminal::Kit::Screen->new(
    out => $out, interactive => 1, colour => $option{depth} ? 1 : 0, map { $_ => $option{$_} } qw/depth columns rows/);
my $cli = Rocket::Touchdown::CLI->new(option => { fine => $option{fine} }, screen => $screen);
my $session = $cli->{session} = Rocket::Touchdown::Session->new(seed => $option{seed});
$cli->_open;
$cli->draw;

my (@took, $bytes);
while ($session->advance) {
    $cli->{view}->update;
    $out->flush;
    $text = '';
    seek $out, 0, 0;
    my $from = Time::HiRes::time();
    $cli->draw;
    push @took, 1000 * (Time::HiRes::time() - $from);
    $out->flush;
    $bytes += length $text;
}
@took = sort { $a <=> $b } @took;
my $sum = 0;
$sum += $_ for @took;
printf "%d pictures of %d by %d: %.1f ms each, %.1f at the middle, %.1f at 99%%, %.1f at worst; %.1f kB each\n",
    scalar @took, @option{qw/columns rows/}, $sum / @took, @took[ @took / 2, @took * 0.99, -1 ], $bytes / @took / 1000;
