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
    title => 'PERLDOC',
    description => 'Explore installed Perl documentation in a native Commodore reader.',
    platform => 'x16',
    client => 'PERLDOC.PRG',
    download => '/downloads/PERLDOC.zip',
);
use Module::Metadata;
use Pod::Simple::SimpleTree;
use PETSGI;
use PETSGI::Reader qw(reader section preformatted reader_screen reader_menu);

my @modules = qw(PETSGI Dispatch::Fu Util::H2O::More);
sub flatten {
    my ($node) = @_;
    return $node unless ref $node;
    return join '', map { flatten($_) } @$node[2 .. $#$node];
}

sub blocks {
    my ($node, $sections) = @_;
    my $kind = $node->[0];
    if ($kind =~ /\Ahead\d\z/) {
        push @$sections, section(flatten($node));
    } elsif ($kind =~ /\A(?:Para|Verbatim|item-text)\z/) {
        my $text = flatten($node);
        push @{$sections->[-1]{blocks}}, $kind eq 'Verbatim' ? preformatted($text) : $text;
    } else {
        blocks($_, $sections) for grep { ref $_ eq 'ARRAY' } @$node[2 .. $#$node];
    }
}

my $menu = sub {
    my ($row) = @_;
    reader_menu('Perl documentation', [map { [$modules[$_], "p-$_-0-0-r-0-1"] } 0 .. $#modules], {row => $row // 1}, sub { 'menu' }, undef);
};
PETSGI->run_x16_pages(
    hello => $menu, menu => $menu,
    resolve => sub {
        my ($token) = @_;
        my ($module, $s, $p, $mode, $i, $row) = $token =~ /\Ap-(\d+)-(\d+)-(\d+)-([rc])-(\d+)-(\d+)\z/;
        return unless defined $row && $module <= $#modules;
        my $path = Module::Metadata->find_module_by_name($modules[$module]) or return;
        my $parser = Pod::Simple::SimpleTree->new;
        $parser->no_errata_section(1);
        $parser->parse_file($path);
        my @sections = (section('Introduction'));
        blocks($parser->root, \@sections);
        shift @sections if !@{$sections[0]{blocks}} && @sections > 1;
        my $route = sub {
            my ($v) = @_;
            return join '-', 'p', $module, $v->{s} // 0, $v->{p} // 0,
                ($v->{mode} // '') eq 'contents' ? 'c' : 'r', $v->{i} // 0, $v->{row} // 1;
        };
        return reader_screen(reader($modules[$module], @sections),
            { s => $s, p => $p, mode => $mode eq 'c' ? 'contents' : 'read', i => $i, row => $row },
            $route, "home-$module");
    },
    map {
        my $n = $_;
        "home-$n" => sub { $menu->($n + 1) };
    } 0 .. $#modules,
);
