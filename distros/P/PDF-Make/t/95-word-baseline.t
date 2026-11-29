#!/usr/bin/perl
use strict;
use warnings;
use Test::More;
use PDF::Make::Builder;

my $pdf = 'corpus/golden/invoice.pdf';
plan skip_all => "$pdf not found" unless -f $pdf;

my $builder = PDF::Make::Builder->new(file_name => '/tmp/dummy_baseline.pdf');
my $result  = $builder->extract_structured($pdf, page => 0);

my ($heading) = grep { $_->text eq 'Invoice' } $result->words;
ok $heading, 'found the heading word';

is sprintf('%.3f', $heading->baseline), '770.000',
    'heading baseline is the Tm origin, 770';
is sprintf('%.3f', $heading->y0), '765.446',
    'y0 is the descender line below it';
is sprintf('%.3f', $heading->y1), '785.796',
    'y1 is the ascender line above it';

my ($line) = grep { ($_->words)[0]->text eq 'Invoice' }
             map  { $_->lines } $result->blocks;
is $line->baseline, $heading->baseline, 'line baseline is the word baseline';

my ($position) = grep { $_->{text} eq 'Invoice' } $result->text_positions;
is $position->{baseline}, $heading->baseline,
    'text_positions carries the same baseline';

for my $word ($result->words) {
    next if $word->y0 < $word->baseline && $word->baseline < $word->y1;
    fail sprintf "'%s' baseline %s outside y0 %s .. y1 %s",
        $word->text, $word->baseline, $word->y0, $word->y1;
}
pass 'every baseline lies strictly between y0 and y1';

done_testing;
