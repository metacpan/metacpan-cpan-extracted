#!/usr/bin/env perl
# Checks that the image of each girl (image_url of Acme::PrettyCure::Data) is still on the official
# site: each URL must answer 200 with an image. Run it in each pull request that updates the data
# (AGENTS.md), with network access:
#
#     perl -Ilib author/check-image-urls.pl
#
# It is not a test: the site moves the images of the past series from time to time (those of Smile and
# DokiDoki moved from /tv/precure/ to /tv/smile_precure/ and /tv/dokidoki_precure/), and the tests do
# not go out to the network.
use v5.44;
use utf8;
use FindBin;
use lib "$FindBin::Bin/../lib";
use HTTP::Tiny;
use Acme::PrettyCure::Data;

binmode STDOUT, ':encoding(UTF-8)';

my $http = HTTP::Tiny->new(agent => 'Acme-PrettyCure-check', max_redirect => 0, timeout => 30);
my %seen;
my $bad = 0;
for my $name (Acme::PrettyCure::Data->girl_names) {
    my $url = Acme::PrettyCure::Data->girl($name)->{image_url} or next;
    next if $seen{$url}++;
    my $res  = $http->head($url);
    my $type = $res->{headers}{'content-type'} // '';
    my $ok   = $res->{status} == 200 && $type =~ m{\Aimage/};
    $bad++ unless $ok;
    printf "%s %s %-14s %s\n", $ok ? 'ok ' : 'NG ', $res->{status}, $name, $url;
}
say $bad ? "$bad image(s) are gone" : 'all the images are there';
exit($bad ? 1 : 0);
