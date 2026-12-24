# Tree-Indexed

Fast, small trees for Perl. A node is an integer, the links between the nodes
are held in C (with a Pure-Perl backend that behaves the same), the data in
[Store::Indexed](https://metacpan.org/dist/Store-Indexed).

| Module | Purpose |
|---|---|
| `Tree::Indexed` | the structure: ids and links, the fastest layer |
| `Tree::Indexed::Data`, `Tree::Indexed::Node` | data per node and node objects (optional) |
| `Tree::Indexed::Simple` | the `Tree::Simple` 1.34 API on top of it |

## Installation

Requires Perl 5.14, a C compiler and `Store::Indexed` 0.2 or newer.

    cpanm Store::Indexed
    perl Makefile.PL
    make
    make test
    make install

## Ubuntu package

The package needs `libstore-indexed-perl` 0.2 or newer. Build and install that
one first (same commands in the `Store-Indexed` sources), then:

    sudo apt install debhelper perl-xs-dev libtree-simple-perl \
        libtest-exception-perl libtest-memory-cycle-perl
    dpkg-buildpackage -us -uc -b        # runs the tests as well
    sudo apt install ../libtree-indexed-perl_*.deb

The result is written to the parent directory. For another release than
`noble`, add an entry to `debian/changelog`.

## Usage

Fastest access, without node objects:

```perl
use Tree::Indexed;
use Store::Indexed;

my $tree  = Tree::Indexed->new(backend => 'xs');
my $store = Store::Indexed->new(backend => 'xs', fields => ['value']);

my $id = $tree->add_child(1);                       # 1 is the root
$store->set_value($id, 'some text');

print $store->get_value($_), "\n" for $tree->preorder($id);
```

As a replacement for `Tree::Simple`:

```perl
use Tree::Indexed::Simple;

my $root = Tree::Indexed::Simple->new('root');
$root->addChild(Tree::Indexed::Simple->new('child'));
$root->traverse(sub { print $_[0]->getNodeValue, "\n" });
```

See `perldoc Tree::Indexed`, `perldoc Tree::Indexed::Data` and
`perldoc Tree::Indexed::Simple`, the latter also for the differences to
`Tree::Simple`.

## Testing

If `Store::Indexed` is not installed but only built, point Perl to it first:

    export PERL5LIB=/path/to/Store-Indexed/blib/lib:/path/to/Store-Indexed/blib/arch

After `make` (`-b` is needed to find the compiled module):

    prove -b t/*.t                      # everything, XS
    TREE_BACKEND=PP prove -b t/*.t      # everything, Pure-Perl
    prove -bv t/fastpath.t              # one file, every test shown

Optional modules: `Tree::Simple` 1.34, `Test::Exception`,
`Test::Memory::Cycle`. Tests that need a missing module are skipped.

The unchanged tests of `Tree::Simple` live in `t/SimpleTree`:

    prove -b t/tree-simple-suite.t      # against the adapter
    prove -b -It/shim t/SimpleTree/*.t  # the same with full output
    prove t/SimpleTree/*.t              # against the real Tree::Simple

Random tests with other seeds:

    for s in $(seq 1 30); do TEST_SEED=$s prove -b t/adapter-compat.t t/backend-parity.t || break; done

Author tests (POD) and the release archive, with Dist::Zilla:

    dzil test --author
    dzil build

## Benchmarks

The benchmarks are part of the source repository, not of the CPAN archive.
After `make`; the argument is the number of runs, the median is reported.

    perl bench/bench_typical.pl 7           # about 1 minute
    perl bench/compare_tree_simple.pl 5     # about 4 minutes, Linux only

`bench_typical.pl` builds, walks and frees trees of 10,000 nodes with values of
40 characters and depth 2, 5 and 10. `compare_tree_simple.pl` measures single
operations against `Tree::Simple`.

Typical result (perl 5.38, milliseconds, 10,000 nodes):

| | Tree::Simple | Tree::Indexed::Simple | Tree::Indexed + Store::Indexed |
|---|---|---|---|
| build | 89-145 | 36-38 | 6 |
| walk 10 times | 162-192 | 120-161 | 12-14 |

## License

Copyright (c) 2026 by Milan Chrobok. You can choose: the same terms as Perl 5 itself, or the GNU General Public
License, version 3 or any later version. See `LICENSE`.
The behaviour of the adapter and the tests in `t/SimpleTree` come from
`Tree::Simple` by Stevan Little and Ron Savage (same terms as Perl itself).
