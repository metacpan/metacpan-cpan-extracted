package PETSGI::Reader;

use strict;
use warnings;
use Exporter 'import';
use Unicode::Normalize qw(NFKD);
use PETSGI::Page qw(page text item go back cursor_menu);

our $full_screen;

our @EXPORT_OK = qw(reader section preformatted reader_screen reader_menu clean_text);

sub reader {
    my ($title, @sections) = @_;
    return { title => $title, sections => \@sections };
}

sub section {
    my ($title, @blocks) = @_;
    return { title => $title, blocks => \@blocks, links => [] };
}

sub preformatted { return { code => $_[0] }; }

sub clean_text {
    my ($text) = @_;
    $text //= '';
    $text =~ s/[\x{2018}\x{2019}]/'/g;
    $text =~ s/[\x{201C}\x{201D}]/"/g;
    $text =~ s/[\x{2010}-\x{2015}]/-/g;
    $text =~ s/\x{2026}/.../g;
    $text =~ s/\x{A0}/ /g;
    $text = NFKD($text);
    $text =~ s/\p{M}//g;
    $text =~ s/[^\x20-\x7e\n\t]/?/g;
    return $text;
}

sub label {
    my ($value, $limit) = @_;
    my $text = clean_text($value);
    $text =~ s/\s+/ /g;
    $text =~ s/\A +| +\z//g;
    return length($text) > $limit ? substr($text, 0, $limit - 3) . '...' : ($text || '-');
}

sub screen_lines {
    my ($blocks, $width) = @_;
    my @lines;
    for my $block (@$blocks) {
        push @lines, '' if @lines;
        if (ref $block eq 'HASH') {
            for my $line (split /\n/, clean_text($block->{code}), -1) {
                1 while $line =~ s/^([^\t]*)\t/$1 . (' ' x (8 - length($1) % 8))/e;
                push @lines, $line =~ /(.{1,$width})/g if length $line;
                push @lines, '' unless length $line;
            }
            next;
        }
        my $line = '';
        for my $word (split ' ', clean_text($block)) {
            if (length($line) && length($line) + 1 + length($word) > $width) {
                push @lines, $line;
                $line = '';
            }
            while (length($word) > $width) {
                push @lines, substr($word, 0, $width, '');
            }
            $line .= (length($line) ? ' ' : '') . $word;
        }
        push @lines, $line;
    }
    return @lines;
}

sub reader_menu {
    my ($heading, $choices, $view, $route, $return) = @_;
    my $start = $view->{i} // 0;
    return if $start < 0 || ($start && $start >= @$choices);
    my $count = @$choices - $start;
    my $limit = $full_screen ? 54 : 14;
    $count = $limit if $count > $limit;
    my @items;
    for my $n ($start .. $start + $count - 1) {
        my ($name, $to) = @{$choices->[$n]};
        $to = go(page => ref $to eq 'CODE' ? $to->($n - $start + 1) : $to);
        push @items, $full_screen ? {label => label($name, 78), to => $to}
            : item(label => label($name, 37), to => $to);
    }
    if ($full_screen) {
        return {full_reader => 1, lines => [label($heading, 78)], choices => \@items,
            selected => $view->{row} // 1, return => $return,
            next => $start + $count < @$choices ? $route->({%$view, i => $start + $limit, row => 1}) : undef,
            previous => $start ? $route->({%$view, i => $start - $limit, row => $limit}) : undef};
    }
    if (defined $return) {
        push @items, item(label => 'B/LEFT Back', to => back(page => $return));
    } else {
        push @items, item(label => 'Quit', key => 'Q');
    }
    my %nav = (selected => $view->{row} // 1);
    $nav{next} = $route->({ %$view, i => $start + 14, row => 1 }) if $start + $count < @$choices;
    $nav{previous} = $route->({ %$view, i => $start - 14, row => 14 }) if $start;
    return page { text label($heading, 38); cursor_menu(\%nav, @items); };
}

sub reader_screen {
    my ($doc, $view, $route, $return, $follow) = @_;
    my $sections = $doc->{sections};
    my $s = $view->{s} // 0;
    my $p = $view->{p} // 0;
    return if $s < 0 || $s >= @$sections || $p < 0;
    my $section = $sections->[$s];
    my $mode = $view->{mode} // 'read';
    my $read = $route->({ s => $s, p => $p });
    if ($mode eq 'contents') {
        my @choices = map {
            my $index = $_;
            [$sections->[$index]{title}, sub { $route->({ s => $index, p => 0 }) }]
        } 0 .. $#$sections;
        return reader_menu('Contents', \@choices, $view, $route, $read);
    }
    if ($mode eq 'links' && $follow) {
        my @choices = map {
            my $entry = $_;
            [$entry->[0], sub { $follow->($entry->[1], $route->({%$view, row => $_[0]})) }]
        } @{$section->{links}};
        return reader_menu('Links in this section', \@choices, $view, $route, $read);
    }
    my @lines = screen_lines($section->{blocks}, $full_screen ? 78 : 38);
    my $height = $full_screen ? 54 : 11;
    return if $p && $p * $height >= @lines;
    my @visible = splice @lines, $p * $height, $height;
    my @items;
    push @items, item(label => 'Next', key => 'N', to => go(page => $route->({s => $s, p => $p + 1}))) if @lines > $p * $height;
    push @items, item(label => 'Previous', key => 'P', to => go(page => $route->({s => $s, p => $p - 1}))) if $p;
    push @items, item(label => 'Contents', key => 'C', to => go(page => $route->({s => $s, p => $p, mode => 'contents'})));
    push @items, item(label => 'Links in this section', key => 'L',
        to => go(page => $route->({s => $s, p => $p, mode => 'links'}))) if $follow && @{$section->{links}};
    push @items, item(label => 'B/LEFT Back', to => back(page => $return));
    if ($full_screen) {
        return {full_reader => 1, lines => [label($doc->{title}, 78),
            label($section->{title}, 65) . '  ' . ($p + 1), @visible], controls => \@items};
    }
    my $screen = page {
        text label($doc->{title}, 38);
        text label($section->{title}, 28) . '  ' . ($p + 1);
        text $_ for @visible;
        cursor_menu({}, @items);
    };
    $screen->{preserve_case} = 1;
    return $screen;
}

1;
