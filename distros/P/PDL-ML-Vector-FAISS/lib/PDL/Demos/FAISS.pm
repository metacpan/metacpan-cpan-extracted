package PDL::Demos::FAISS;

use strict;
use warnings;

sub info { ('faiss', 'Fast vector similarity search with FAISS and PDL') }

my @demo = (
[comment => q|
Welcome to the PDL::ML::Vector::FAISS demo!

PDL::ML::Vector::FAISS wraps Meta's FAISS library for fast exact and
approximate nearest-neighbor search over float32 PDL ndarrays.
|],

[act => q|
use PDL;
use PDL::ML::Vector::FAISS;

# 4-dimensional database of 5 vectors (cols = dim, rows = vectors)
my $db = float([
    [1, 0, 0, 0],
    [0, 1, 0, 0],
    [0, 0, 1, 0],
    [0, 0, 0, 1],
    [0.9, 0.1, 0, 0],
]);

my $index = PDL::ML::Vector::FAISS->new(dim => 4, metric => 'L2');
$index->add($db);
print "Indexed ", $index->ntotal, " vectors of dim 4\n";

my $query = float([[0.95, 0.05, 0, 0]]);
my ($distances, $labels) = $index->search($query, 3);
print "Top-3 nearest neighbor IDs:       $labels\n";
print "Top-3 squared L2 distances:       $distances\n";
|],

[comment => q|
That's PDL::ML::Vector::FAISS! See `perldoc PDL::ML::Vector::FAISS` for
inner-product / cosine search, IVF indexes, and saving/loading indexes.
|],
);

sub demo { @demo }

1;
