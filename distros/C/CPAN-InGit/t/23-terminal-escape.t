use FindBin;
use lib "$FindBin::Bin/lib";
use Test2AndUtils;
use CPAN::InGit::TerminalEscape;
use v5.36;

my $esc= CPAN::InGit::TerminalEscape->can('_escape');
is( $esc->("plain text\twith tab\n"), "plain text\twith tab\n", 'tab and newline unchanged' );
is( $esc->("\e[2J\e]0;title\a"), '^[[2J^[]0;title^G', 'escape sequences made visible' );
is( $esc->("over\rwrite \x00\x7F"), 'over^Mwrite ^@^?', 'CR, NUL and DEL' );
is( $esc->("C1 \xC2\x9B2J \xC2\x85"), 'C1 \u009B2J \u0085', 'UTF-8 C1 controls' );
is( $esc->("caf\xC3\xA9 \xC2\xA0 \xE2\x80\x94"), "caf\xC3\xA9 \xC2\xA0 \xE2\x80\x94", 'other UTF-8 unchanged' );

# As a layer
my $out= '';
open my $fh, '>', \$out or die;
binmode $fh, ':via(CPAN::InGit::TerminalEscape)' or die "binmode: $!";
print $fh "Evil::Name\e[1A\e[2K\n";
printf $fh "%s %s\n", "x\xC2\x9B", 'y';
close $fh;
is( $out, "Evil::Name^[[1A^[[2K\n" . 'x\u009B y' . "\n", 'layer escapes what is printed' );

# apply() only adds the layer for a terminal
open my $file, '>', \my $plain or die;
CPAN::InGit::TerminalEscape->apply($file);
print $file "\e[0m";
close $file;
is( $plain, "\e[0m", 'output to a file is unchanged' );

done_testing;
