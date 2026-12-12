use v5.26;
use warnings;
use feature qw(signatures);
use Test2::V0;
no warnings qw(experimental::signatures); # Test2::V0 turns all warnings on
use FindBin;
use lib "$FindBin::RealBin/lib";

use Perlier;
use Perlier::Test::Scramble qw(scramble);

# Same code, same output: the layout of the input must not show through.
# xt/scramble.pl runs the same check over the whole corpus.
my $perlier = Perlier->new(verify => 0);
my $file = "$FindBin::RealBin/data/constructs.pl";
my $src = do {
  open my $fh, '<:encoding(UTF-8)', $file or die "$file: $!";
  local $/;
  <$fh>;
};
my ($want) = $perlier->format_text($src);

for my $variant (['oneline'], map { ['random', $_] } 1 .. 5) {
  my $scrambled = scramble($perlier, $src, @$variant);
  isnt $scrambled, $src, "@$variant: whitespace changed";
  my ($got) = $perlier->format_text($scrambled);
  is $got, $want, "@$variant: same output";
}

done_testing;
