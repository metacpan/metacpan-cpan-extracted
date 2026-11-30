use strict;
use warnings;
use utf8;
use Test::More;
use open qw(:std :encoding(utf-8));
use File::Temp qw(tempfile tempdir);

use lib '.';
use t::Util;

# The colon of a definition is colored with definition_mark, and a long
# definition is folded with its continuation lines indented by the
# width of the colon and the spaces after it, as without the color.

$ENV{HOME} = tempdir(CLEANUP => 1);

my $long = join ' ', ('definition word') x 6;    # 95 columns
my($fh, $md) = tempfile(SUFFIX => '.md', UNLINK => 1);
binmode $fh, ':encoding(utf-8)';
print $fh "Term\n:   $long\n\nTwo\n: first\n: second\n\nLoose\n\n:   one\n\n    more of one\n\n:   two\n\n| a |\n|---|\n| b |\n\n: pipe caption\n\n  x   y\n ---  ---\n  1   2\n  3   4\n\n: simple caption\n\nTilde\n  ~ indented $long\n  ~ again\n\n```\n: in code\n```\n\nkey: value\n";
close $fh;

sub plain { my $s = shift; $s =~ s/\e\[[0-9;]*[mK]//g; $s }

my $out = run("'-Mmd::config(mode=light,fold=1,fold_width=40)' $md")->stdout;
like($out, qr/^\e\[[0-9;]*m:\e\[m(?:\e\[K)?   definition/m, 'the colon of a definition is colored');
like(plain($out), qr/^:   definition.*\n    \S/m, 'a folded definition is indented after the colored colon');
ok((grep { s/\h+$//r =~ /^.{41,}/ } split /\n/, plain($out)) == 0, 'the definition is folded to the fold width');
my $C0 = qr/\e\[[0-9;]*m/;
my $C = qr/\e\[[0-9;]*m:\e\[m(?:\e\[K)?/;
like($out, qr/^$C first\n$C second$/m, 'each definition of a term');
like($out, qr/^$C   one\n(?s:.*)^$C   two$/m, 'a definition after a paragraph of the one before');
like($out, qr/^: pipe caption$/m, 'not the caption of a pipe table');
like($out, qr/^: simple caption$/m, 'nor of a simple table');
like($out, qr/^  $C0~\e\[m(?:\e\[K)? indented/m, 'a definition by ~, indented by two spaces');
like(plain($out), qr/^  ~ indented.*\n    \S/m, 'and folded after the mark');
like($out, qr/^  $C0~\e\[m(?:\e\[K)? again$/m, 'the next definition by ~');
like($out, qr/^\e\[[0-9;]*m(?:\e\[K)?: in code/m, 'a colon in a code block is not');
like($out, qr/^key: value$/m, 'nor is a colon in a line');

# the lines of a definition by ~ are not joined to those above it
$out = plain(run("'-Mmd::config(mode=light,refill=1,refill_parser=mdperl)' $md")->stdout);
like($out, qr/^Tilde\n  ~ indented .*\n  ~ again$/m, 'refill keeps a definition by ~ on its own line');

$out = run("'-Mmd::config(mode=light)' --show definition_mark=0 -- $md")->stdout;
like($out, qr/^:   definition/m, 'not colored with --show definition_mark=0');

$out = run("'-Mmd::config(mode=light)' --cm definition_mark=R -- $md")->stdout;
like($out, qr/^\e\[31m:\e\[m/m, 'the color is given by --cm definition_mark');

done_testing;
