#!/usr/bin/env perl
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Brett Estrade
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.
#
use 5.016;
use strict;
use warnings;
use FindBin ();
use lib "$FindBin::RealBin/../lib";
use PETSGI;
use PETSGI::BrowserInfo qw(browser_info);
use PETSGI::Page qw(page theme heading text menu go);
use PETSGI::Target::X16::Music ();
exit if browser_info(
    standalone_id=>'x16-serial-music',
    standalone_note=>'Music-only variant of Christmas Edition; no downloadable games.',
    title=>'PETSGI Christmas Music',description=>'Two native public-domain melodies using the X16 PSG.',
    platform=>'x16',client=>'PETSGI-CHRISTMAS.PRG',download=>'/downloads/PETSGI-CHRISTMAS.zip',
);
my %pages;
$pages{menu}=sub { page {
    theme 'christmas'; heading 'PETSGI CHRISTMAS MUSIC';
    text 'CHOOSE A MELODY';
    menu('1'=>['JINGLE BELLS',go(page=>'jingle')],
        '2'=>['CAROL OF THE BELLS',go(page=>'carol-song')],'Q'=>['QUIT']);
} };
$pages{hello}=sub { page { text 'USE THE CHRISTMAS CLIENT, LOADER 4.'; } };
 $pages{jingle}=sub {
    my $bytes=PETSGI::Target::X16::Music::render(
        title=>'JINGLE BELLS - JAMES LORD PIERPONT',back=>'menu',
        notes=>PETSGI::Target::X16::Music::score(136,q(
            E4 E4 E4:2 E4 E4 E4:2 E4 G4 C4 D4 E4:4
            F4 F4 F4 F4 F4 E4 E4 E4 E4 D4 D4 E4 D4:2 G4:2
            E4 E4 E4:2 E4 E4 E4:2 E4 G4 C4 D4 E4:4
            F4 F4 F4 F4 F4 E4 E4 E4 E4 G4 G4 F4 D4 C4:4
        )));
    return \$bytes;
};
 $pages{'carol-song'}=sub {
    my $bytes=PETSGI::Target::X16::Music::render(
        title=>'CAROL OF THE BELLS - MYKOLA LEONTOVYCH',
        playing=>'PLAYING CAROL OF THE BELLS',back=>'menu',
        notes=>PETSGI::Target::X16::Music::score(152,q(
            G4 F+4 G4 E4:2 G4 F+4 G4 E4:2 G4 F+4 G4 E4:2
            G4 F+4 G4 E4:2 B4 A4 B4 G4:2
            B4 A4 B4 G4:2 E5 D+5 E5 C5:2
            E5 D+5 E5 C5:2 G4 F+4 G4 E4:2
            G4 F+4 G4 E4:2 G4 F+4 G4 E4:4
        )));
    return \$bytes;
};
PETSGI->run_x16_pages(minimum_loader=>4,%pages);
