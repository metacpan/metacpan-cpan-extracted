use strict;
use warnings;
use utf8;
use Test::More;
use open qw(:std :encoding(utf-8));
use Text::ANSI::Fold::Util qw(ansi_width);
use File::Temp qw(tempfile);

use lib '.';
use t::Util;

# fold_runin and fold_runout are given to ansifold, so that the lines
# it folds run in by that width and not more.  "。" may not start a
# line; with run-in it goes past the width, without it the line is
# broken before the word.

$ENV{HOME} = File::Temp::tempdir(CLEANUP => 1);

my($fh, $md) = tempfile(SUFFIX => '.md', UNLINK => 1);
binmode $fh, ':encoding(utf-8)';
# "- " + 14 double-width chars = 30 columns, then "。" (2 columns)
print $fh "- " . ("あ" x 14) . "。" . ("い" x 10) . "。\n";
close $fh;

sub max_width {
    my $out = shift;
    $out =~ s/\e\[[0-9;]*[mK]//g;
    my $max = 0;
    for (split /\n/, $out) {
	my $w = ansi_width($_);
	$max = $w if $w > $max;
    }
    $max;
}

for my $case ([ 0, 30 ], [ 2, 32 ], [ 4, 32 ]) {
    my($run, $want) = @$case;
    my $out = run("'-Mmd::config(colorize=0,fold=1,fold_width=30,fold_runin=$run,fold_runout=$run)' $md")->stdout;
    is(max_width($out), $want, "fold_runin=$run: widest line is $want columns");
}

# fold_boundary is given to ansifold as --boundary: with "word" a line
# may be broken after the hyphen of "rabbit-hole", with "space" only at
# a space, so the word goes to the next line whole
{
    my($bfh, $bmd) = tempfile(SUFFIX => '.md', UNLINK => 1);
    binmode $bfh, ':encoding(utf-8)';
    # 27 columns before "rabbit-hole", which goes across the width of 34
    print $bfh "- aaaa bbbb cccc dddd eeee rabbit-hole ffff\n";
    close $bfh;
    my %out;
    for my $b (qw(word space)) {
	($out{$b} = run("'-Mmd::config(colorize=0,fold=1,fold_width=34,fold_boundary=$b)' $bmd")->stdout) =~ s/\e\[[0-9;]*[mK]//g;
    }
    like($out{word}, qr/rabbit-\n\s+hole/, 'fold_boundary=word: broken after the hyphen');
    like($out{space}, qr/eeee\n\s+rabbit-hole/, 'fold_boundary=space: broken at the space');
    my $r = run("'-Mmd::config(colorize=0,fold=1,fold_boundary=wrong)' $bmd");
    isnt($r->status, 0, 'fold_boundary: a wrong value is an error');
}

done_testing;
