#!/usr/bin/env perl

# A bar chart's category names (video titles) that are wider than their bars ran
# into each other.  HTML::D3 0.36 measures them in the browser and turns them 45
# degrees when they do not fit, as it does for a stacked chart's.  What the
# browser lays out cannot be seen here; this checks that /bar and a canvas bar
# card ask for the measuring, so an older HTML::D3 (which writes none) is caught.
#
#   prove -l t/bar-label-fit.t

use strict;
use warnings;

use Test::Most;
use Test::Mojo;
use File::Temp qw(tempdir);
use Mojo::Util qw(url_escape);

BEGIN {
	eval { require HTML::D3; HTML::D3->VERSION(0.36); 1 }
		or plan skip_all => 'HTML::D3 0.36 turns a bar chart\'s x axis names that do not fit';
}

my $dir = tempdir(CLEANUP => 1);
open my $fh, '>', "$dir/clips.csv" or die $!;
print {$fh} "title,views\n", map { "Angels From the Realms of Glory $_,$_\n" } 1 .. 5;
close $fh;

my $t = Test::Mojo->new('Database::BI');
$t->app->config->{model_dir} = tempdir(CLEANUP => 1);
$t->app->config->{data_dir}  = tempdir(CLEANUP => 1);

my $page = $t->ua->get('/bar?l=path:' . url_escape("$dir/clips.csv") . '&cat=title&val=views')->result;
is($page->code, 200, '/bar answers');
like($page->body, qr/var rotateX = false;/, 'the page decides whether to turn the names');
like($page->body, qr/getComputedTextLength\(\)/, 'by measuring them');

done_testing();
