# Test origin: AI
use Test2::Require::AuthorTesting;
use Test2::V0;

use DBIx::QuickORM::Manual::Glossary();

# The glossary has no code examples. This checks that its terms are in order and its links to its own terms resolve.
open(my $fh, '<', $INC{'DBIx/QuickORM/Manual/Glossary.pm'}) or die "Could not read the glossary: $!";
my $pod = do { local $/; <$fh> };

my @terms = $pod =~ m/^=head2 (.+)$/mg;
ok(scalar(@terms), "The glossary has terms");
is(\@terms, [sort { lc($a) cmp lc($b) } @terms], "Terms are in alphabetical order");

my %term = map { $_ => 1 } @terms;
for my $link ($pod =~ m{L</("[^"]+"|[^>]+)>}g) {
    (my $name = $link) =~ s/^"(.*)"\z/$1/;
    ok($term{$name}, "The link to '$name' names a term");
}

done_testing;
