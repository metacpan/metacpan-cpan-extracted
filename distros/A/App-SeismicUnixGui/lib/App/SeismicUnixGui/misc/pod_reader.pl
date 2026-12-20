#!/usr/bin/perl
use strict;
use warnings;
use File::Basename qw(basename);
use Tk;
use Tk::Pod::Text;
our $VERSION = '0.0.1';

=head1 SeismicUnixGui POD reader

=head2 CHANGES and their DATES

V0.0.1 December 18, 2026. Add section navigation, search and text sizing
to the right-click documentation window. Ctrl-F focuses the search box.
Enter and Shift-Enter move between matches.

=cut

my $file = shift // die "Expected a POD file\n";
die "Cannot read $file\n" unless -f $file && -r _;
my $name = basename($file);
$name =~ s/\.(?:pm|pl|pod)$//;
my ($navy,$ink,$teal,$pale,$white) = qw(153044 203748 006F69 EDF4F6 FFFFFF);
$_ = "#$_" for ($navy,$ink,$teal,$pale,$white);
my $w = MainWindow->new;
$w->withdraw;
$w->title("$name  |  SeismicUnixGui Help");
my $width = int($w->screenwidth * .85);
my $height = int($w->screenheight * .84);
$w->geometry(($width > 1120 ? 1120 : $width).'x'.($height > 820 ? 820 : $height));
$w->minsize(640,400);
my $bar = $w->Frame(-bg=>$navy)->pack(-fill=>'x');
my $ui = ['DejaVu Sans',10];
$bar->Label(-text=>$name,-font=>['DejaVu Sans',14,'bold'],-bg=>$navy,-fg=>$white)
    ->pack(-side=>'left',-padx=>16,-pady=>13);
my $size = 11;
my $side = $w->Frame(-bg=>$pale)->pack(-side=>'left',-fill=>'y');
$side->Label(-text=>'CONTENTS',-bg=>$pale,-fg=>$teal,-font=>['DejaVu Sans',9,'bold'])
    ->pack(-anchor=>'w',-padx=>14,-pady=>13);
my $list = $side->Scrolled('Listbox',-scrollbars=>'oe',-width=>24,-font=>$ui,
    -bg=>$pale,-fg=>$ink,-selectbackground=>$teal,-selectforeground=>$white,
    -activestyle=>'none',-borderwidth=>0,-highlightthickness=>0,-exportselection=>0)
    ->pack(-fill=>'both',-expand=>1,-padx=>6,-pady=>5);
my $pod = $w->PodText(-file=>$file)->pack(-fill=>'both',-expand=>1);
my $text = $pod->Subwidget('more')->Subwidget('text');
$text->configure(-bg=>$white,-fg=>$ink,-padx=>22,-pady=>8,-wrap=>'word',
    -selectbackground=>'#BDE9E3',-selectforeground=>$navy,-borderwidth=>0,
    -highlightthickness=>0,-spacing2=>3);
my @sections;
sub style {
    $text->configure(-font=>['DejaVu Sans',$size]);
    for my $tag ($text->tagNames) {
        next unless $tag =~ /family~(\w+)/;
        my $family = $1;
        my $code = $family eq 'courier';
        my $heading = $family eq 'helvetica' && $tag =~ /underline/;
        my $font = [$code ? 'DejaVu Sans Mono' : 'DejaVu Sans', $size - ($code ? 1 : 0)];
        push @$font, 'bold' if $heading || $tag =~ /weight~bold/;
        push @$font, 'italic' if $tag =~ /slant~italic/;
        $text->tagConfigure($tag,-font=>$font,-wrap=>'word');
        $text->tagConfigure($tag,-background=>'#F1F6F8',-foreground=>'#174964') if $code;
        $text->tagConfigure($tag,-underline=>0) if $heading;
    }
    for my $level (1..4) {
        $text->tagConfigure("level$level",-font=>['DejaVu Sans',$size+($level==1?5:2),'bold'],
            -foreground=>($level==1?$navy:$teal),-spacing1=>7,-underline=>0);
    }
}
sub contents {
    # Tk::Pod records the end index before inserting the heading.
    @sections = map {
        my ($level,$label,$at) = @$_;
        my $prev = $text->index("$at - 1 lines linestart");
        $at = $prev if length $text->get($prev, "$prev lineend");
        [$level,$label,$at]
    } @{$pod->{sections} || []};
    my $base = @sections ? $sections[0][0] : 1;
    $list->delete(0,'end');
    for my $section (@sections) {
        my ($level,$label,$at) = @$section;
        $list->insert('end',('   ' x ($level > $base ? $level-$base : 0)).$label);
        $text->tagAdd("level$level",$at,"$at lineend");
    }
    style();
}
sub jump {
    my ($i) = $list->curselection;
    return unless defined $i && $sections[$i];
    $text->yview($sections[$i][2]);
}
$list->bind('<<ListboxSelect>>',\&jump);
my ($query,$status,$previous) = ('','Find','');
my (@matches,$current);
$text->tagConfigure('result',-background=>'#FFE598',-foreground=>$navy);
$text->tagConfigure('current_hit',-background=>$teal,-foreground=>$white);
sub search {
    my ($step) = @_;
    $text->tagRemove('current_hit','1.0','end');
    if ($query ne $previous || !$step) {
        $previous = $query;
        $text->tagRemove('result','1.0','end');
        @matches = ();
        my $pos = '1.0';
        while (length $query) {
            my $at = $text->search('-nocase','-exact','--',$query,$pos,'end');
            last unless $at;
            $pos = "$at + ".length($query)." chars";
            push @matches, [$at,$pos];
            $text->tagAdd('result',$at,$pos);
        }
        $current = 0;
    } elsif (@matches) {
        $current = ($current+$step) % scalar @matches;
    }
    $status = length($query) ? 'No hits' : 'Find';
    return unless @matches;
    $status = ($current+1).'/'.scalar @matches;
    $text->tagAdd('current_hit',@{$matches[$current]});
    $text->tagRaise('current_hit');
    $text->see($matches[$current][0]);
}
sub button {
    my ($label,$action) = @_;
    $bar->Button(-text=>$label,-command=>$action,-bg=>'#28485E',-fg=>$white,
        -activebackground=>$teal,-activeforeground=>$white,-font=>$ui,-relief=>'flat',
        -highlightthickness=>0,-padx=>7,-pady=>4)->pack(-side=>'right',-padx=>3);
}
button('A+', sub { ++$size if $size < 20; style() });
button('A-', sub { --$size if $size > 8; style() });
button('Next',sub { search(1) });
button('Prev',sub { search(-1) });
my $entry = $bar->Entry(-textvariable=>\$query,-width=>18,-font=>$ui,-relief=>'flat',
    -bg=>$white,-fg=>$navy)->pack(-side=>'right',-ipady=>4,-padx=>5);
$bar->Label(-textvariable=>\$status,-bg=>$navy,-fg=>$white,-font=>$ui)->pack(-side=>'right');
$entry->bind('<Return>',sub { search(1) });
$entry->bind('<Shift-Return>',sub { search(-1) });
$entry->bind('<Escape>',sub { $query=''; search(0); $text->focus });
$w->bind('<Control-f>',sub { $entry->focus; $entry->selectionRange(0,'end') });
$w->update;
contents();
$pod->configure(-poddone=>sub {
    $w->afterIdle(sub { contents(); search(0) });
});
$w->deiconify;
MainLoop;
