#!/usr/bin/perl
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
use strict;
use warnings;
use FindBin ();
use lib "$FindBin::RealBin/../../../lib";
use PETSGI::BrowserInfo qw(browser_info);
exit if browser_info(
    standalone_id=>'x16-serial-talk',
    title => 'PETSGI Conference Talk',
    description => 'The conference slides delivered as generated Commodore programs.',
    platform => 'x16',
    client => 'PETSGI-TALK.PRG',
    download => '/downloads/PETSGI-TALK.zip',
);
use JSON::PP qw(decode_json);
use PETSGI;
use PETSGI::ExampleContent ();
use PETSGI::Page qw(page text);
use PETSGI::Reader qw(reader section preformatted deck_screen);

# Trusted, editable presentation source. No CGI parameters select a path.
my $path = "$FindBin::RealBin/../../../server/x16/apps/talk/slides.json";
my $source=decode_json(PETSGI::ExampleContent::load($path,"talk"));
my $doc = reader($source->{title},
    map { section($_->{title}, map {ref $_ eq 'HASH' ? preformatted($_->{code}, language => $_->{language}) : $_} @{$_->{blocks}}) }
    @{$source->{slides}});
my $route = sub {
    my ($v) = @_;
    return (($v->{mode} // '') eq 'contents' ? 'toc-' : 'slide-') . ($v->{s} // 0);
};
my $start = sub { deck_screen($doc, {s => 0}, $route) };
PETSGI->run_x16_pages(
    minimum_loader => 4,
    hello => sub { $PETSGI::Reader::full_screen ? $start->() : page { text 'Use PETSGI-TALK.PRG (loader 4).'; } },
    menu => $start,
    resolve => sub {
        my ($name) = @_;
        my ($kind, $n) = $name =~ /\A(slide|toc)-(0|[1-9][0-9]?)\z/;
        return unless defined $n;
        return deck_screen($doc, {s => $n, mode => $kind eq 'toc' ? 'contents' : 'read'}, $route);
    },
);
