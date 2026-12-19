package PETSGI::Reader;

use strict;
use warnings;
use Exporter 'import';
use Unicode::Normalize qw(NFKD);
use PETSGI::Page qw(page text item go back cursor_menu);
use PETSGI::Reader::Syntax ();

our $full_screen;

our @EXPORT_OK = qw(reader section preformatted reader_screen reader_menu deck_screen clean_text);

sub reader {
    my ($title, @sections) = @_;
    return { title => $title, sections => \@sections };
}

sub section {
    my ($title, @blocks) = @_;
    return { title => $title, blocks => \@blocks, links => [] };
}

sub preformatted {
    my ($code, %options) = @_;
    my $language = $options{language};
    die "unknown preformatted language\n"
        if defined $language && $language !~ /\A(?:perl|basic)\z/;
    return { code => $code, defined $language ? (language => $language) : () };
}

sub clean_text {
    my ($text) = @_;
    $text //= '';
    $text =~ s/[\x{2018}\x{2019}]/'/g;
    $text =~ s/[\x{201C}\x{201D}]/"/g;
    $text =~ s/[\x{2010}-\x{2015}]/-/g;
    $text =~ s/\x{2026}/.../g;
    $text =~ s/\x{A0}/ /g;
    $text =~ s/\x{D7}/x/g;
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
    my ($blocks, $width, $line_runs) = @_;
    my @lines;
    for my $block (@$blocks) {
        push @lines, '' if @lines;
        if (ref $block eq 'HASH') {
            for my $line (split /\n/, clean_text($block->{code}), -1) {
                1 while $line =~ s/^([^\t]*)\t/$1 . (' ' x (8 - length($1) % 8))/e;
                if ($line_runs && $block->{language} && length $line) {
                    my $runs = PETSGI::Reader::Syntax::highlight($block->{language}, $line);
                    for my $row (@{PETSGI::Reader::Syntax::wrap($runs, $width)}) {
                        $line_runs->{scalar @lines} = $row;
                        push @lines, join '', map {$_->[1]} @$row;
                    }
                } else {
                    push @lines, $line =~ /(.{1,$width})/g if length $line;
                    push @lines, '' unless length $line;
                }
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

# A slide deck is a reader document with a linear sequence of sections.
# The initial target is the full-screen X16 reader; do not silently
# truncate or paginate a slide intended to be presented as one screen.
sub deck_screen {
    my ($doc, $view, $route) = @_;
    return unless $full_screen;
    my $s = $view->{s} // 0;
    my $sections = $doc->{sections};
    my $count = @$sections;
    die "deck exceeds 54 slides\n" if $count > 54;
    return unless $s =~ /\A(?:0|[1-9][0-9]*)\z/ && $s < $count;
    my $here = $route->({s => $s});
    if (($view->{mode} // '') eq 'contents') {
        my @choices = map {
            [sprintf('%02d  %s', $_+1, $sections->[$_]{title}), $route->({s => $_})]
        } 0 .. $#$sections;
        my $menu = reader_menu('Contents - ' . $doc->{title}, \@choices,
            {i => int($s/54)*54, row => $s%54+1}, $route, $here);
        # The reader's menu receives a separate back destination; Quit
        # must still be available.
        $menu->{controls} = [item(label => 'Quit', key => 'Q')];
        $menu->{deck_toc} = 1;
        return $menu;
    }
    my @controls = (
        ($s > 0 ? (item(label => 'Previous', key => 'P', to => go(page => $route->({s => $s-1}))),
                   item(label => 'Previous', to => back(page => $route->({s => $s-1})))) : ()),
        ($s+1 < $count ? item(label => 'Next', key => 'N', to => go(page => $route->({s => $s+1}))) : ()),
        item(label => 'TOC', key => 'T', to => go(page => $route->({s => $s, mode => 'contents'}))),
        item(label => 'Quit', key => 'Q'),
    );
    my $section = $sections->[$s];
    # A presentation trades reader density for larger native text.
    # The TOC still uses the 80-column reader menu.
    my %body_runs;
    my @body = screen_lines($section->{blocks}, 38, \%body_runs);
    my @title = screen_lines([$section->{title}], 38);
    my @lines = (sprintf('PETSGI                          %02d/%02d', $s+1, $count),
        '', @title, '', @body);
    die "deck slide exceeds 26 display rows\n" if @lines > 26;
    my $body_start = 3 + @title;
    return {full_reader => 1, deck_slide => 1, lines => \@lines,
        line_runs => {map {($_ + $body_start) => $body_runs{$_}} keys %body_runs},
        controls => \@controls};
}

1;
