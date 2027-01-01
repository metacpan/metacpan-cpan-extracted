#!/usr/bin/env perl
use strict;
use warnings;

# app => [ title, description line 1, description line 2, motif, band, accent, no_sysinit, forms ]
my %profile = (
    'hello-world' => ['HELLO WORLD', 'Your first PETSGI connection', 'A native program, delivered by Perl.', '*  *  *  *  *  *  *', 6, 3, 0, 0],
    catalog       => ['PROGRAM CATALOG', 'Explore the sample program index', 'Choose a title and run a PRG.', '[+]  [+]  [+]  [+]  [+]', 6, 7, 0, 0],
    x16files      => ['X16 FILES', 'Browse programs by category', 'Select a title to download and run.', '[+]  [+]  [+]  [+]  [+]', 6, 3, 0, 0],
    wikipedia     => ['WIKIPEDIA', 'Explore the online encyclopedia', 'Search and read one page at a time.', '====  ====  ====  ====', 6, 7, 0, 0],
    pod           => ['PERLDOC', 'Perl documentation on your X16', 'Read module manuals and code.', '{ }  { }  { }  { }', 6, 13, 0, 0],
    readings      => ['READINGS', 'Readings for reflection', 'Browse and read at your own pace.', '*  ~  *  ~  *  ~  *', 4, 7, 0, 0],
    conference    => ['CONFERENCE DISK', 'Explore native Commodore programs', 'Generated and original PRGs.', '[ DISK ]   [ PRG ]', 6, 3, 0, 0],
    christmas     => ['CHRISTMAS EDITION', 'Merry Christmas from PETSGI!', 'Games, carols, and a Luke reading.', '*  +  *  +  *  +  *', 2, 13, 1, 0],
    santa         => ["SANTA'S GOOD LIST", 'Welcome to the North Pole!', 'Children, toys, and double checks.', '*  +  *  +  *  +  *', 2, 13, 1, 1],
    guestbook     => ['CHRISTMAS GUESTBOOK', 'Welcome, visitors from near and far!', 'Leave a greeting for the 8-bit world.', '*  +  *  +  *  +  *', 2, 13, 1, 1],
    talk          => ['PETSGI CONFERENCE TALK', 'Perl and Commodore computers', 'Slides, examples and live navigation.', '< PREV    TOC    NEXT >', 6, 3, 0, 0],
);
my ($app, $source) = @ARGV;
die "usage: $0 APP loader.p8\n" unless $app && $source && $profile{$app};
my ($title,$intro1,$intro2,$motif,$bg,$accent,$no_sysinit,$forms) = @{$profile{$app}};
for ($title,$intro1,$intro2,$motif) {
    die "profile text must fit the 40-column screen\n" unless /\A[\x20-\x7e]{1,38}\z/ && !/["\\]/;
}
open my $fh, '<', $source or die "$source: $!";
local $/; my $text = <$fh>; close $fh;
my %strings = (app_title=>$title, app_intro1=>$intro1, app_intro2=>$intro2, app_motif=>$motif);
for my $key (sort keys %strings) {
    $text =~ s/^(    str $key = )"[^"]*"$/$1"$strings{$key}"/m or die "missing $key\n";
}
my %alias=('hello-world'=>'hello',x16files=>'files',wikipedia=>'wiki',conference=>'conf');
my $slug=$alias{$app}//$app;
$text =~ s/^(    str default_url = "[^"]*\/)hello"$/$1$slug"/m or die "missing default URL\n";
$text =~ s/^(    const ubyte app_bg = )\d+$/$1$bg/m or die "missing background\n";
$text =~ s/^(    const ubyte app_accent = )\d+$/$1$accent/m or die "missing accent\n";
$text =~ s/^(    const bool forms_enabled = )false$/$1true/m or die "missing forms switch\n" if $forms;
print "%option no_sysinit\n" if $no_sysinit;
print $text;
