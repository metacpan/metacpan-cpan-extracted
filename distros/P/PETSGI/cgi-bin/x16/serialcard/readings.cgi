#!/usr/bin/perl
use strict;
use warnings;
use FindBin ();
use lib "$FindBin::RealBin/../../../lib";
use PETSGI;
use PETSGI::Reader qw(reader section reader_screen reader_menu);

my @works = (
    ['Rerum Novarum', 'Pope Leo XIII', '20', 'rerum-novarum',
        'Justice at work means respecting the worker as a person with family, faith, and duties beyond the job.'],
    ['Magnifica Humanitas', 'Pope Leo XIV', '105', 'magnifica-humanitas',
        'Developers and users of AI bear responsibility for how it affects people. They need ways to question decisions and address harm.'],
);
my @sources = (
    'https://www.vatican.va/content/leo-xiii/en/encyclicals/documents/hf_l-xiii_enc_15051891_rerum-novarum.html',
    'https://www.vatican.va/content/leo-xiv/en/encyclicals/documents/20260515-magnifica-humanitas.html',
);
my $menu = sub {
    my ($row) = @_;
    reader_menu('Catholic social teaching', [map { [$works[$_][0], "r-$_-0-0-r"] } 0 .. $#works],
        {row => $row // 1}, sub { 'menu' }, undef);
};
PETSGI->run_x16_pages(
    hello => sub { $menu->() }, menu => sub { $menu->() },
    'home-0' => sub { $menu->(1) }, 'home-1' => sub { $menu->(2) },
    resolve => sub {
        my ($token) = @_;
        my ($work, $s, $p, $mode) = $token =~ /\Ar-([01])-(\d+)-(\d+)-([rc])\z/;
        return unless defined $mode;
        my ($title, $author, $number, $slug, $summary) = @{$works[$work]};
        open my $source, '<', "$FindBin::RealBin/../../../server/x16/apps/hello-world/readings/$slug.txt" or die $!;
        my $text = do { local $/; <$source> };
        close $source;
        my @paragraphs = split /\n\n/, $text;
        my $commentary = $paragraphs[-1];
        $commentary =~ s/\s+/ /g;
        my $doc = reader($title,
            section("Paraphrase of section $number", "$author, section $number", $summary),
            section('PETSGI commentary', $commentary,
                'Readers choose what to open and can return to the source. The same document can be served by an independent operator.'),
            section('Source', "$title, $author.", "This reader presents a project paraphrase and commentary.", $sources[$work]));
        my $route = sub {
            my ($v) = @_;
            return join '-', 'r', $work, $v->{s} // 0, $v->{p} // 0,
                ($v->{mode} // '') eq 'contents' ? 'c' : 'r';
        };
        return reader_screen($doc, {s => $s, p => $p, mode => $mode eq 'c' ? 'contents' : 'read'},
            $route, "home-$work");
    },
);
