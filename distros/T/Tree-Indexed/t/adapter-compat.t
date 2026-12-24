# Random operations on Tree::Simple and Tree::Indexed::Simple side by side.
use strict;
use warnings;
use Test::More;
BEGIN {
    plan skip_all => 'Tree::Simple 1.34 required as reference'
      unless eval { require Tree::Simple; Tree::Simple->VERSION(1.34); 1 };
}
use Tree::Indexed::Simple;

my @classes = qw(Tree::Simple Tree::Indexed::Simple);
my @methods = qw(getNodeValue getDepth getHeight getWidth size getChildCount isLeaf isRoot
                 getIndex isFirstChild isLastChild getSiblingCount);

sub run { my ($code) = @_; my @r = eval { $code->() }; return $@ ? (undef, $@) : (\@r, '') }

sub message {
    my ($e) = @_;
    $e =~ s/Tree::Indexed::Simple/Tree::Simple/g;
    $e =~ s/\(Tree::Simple=HASH\(0x\w+\)\)/(obj)/;
    $e =~ s/ at \S+ line \d+\.?\n?\z//;
    return $e;
}

# one state line per node; nodes are identified by their index in the pool
sub state {
    my ($pool) = @_;
    my %name = map { $pool->[$_] => $_ } 0 .. $#$pool;
    my $n = sub { !defined $_[0] ? 'undef' : exists $name{ $_[0] } ? $name{ $_[0] } : $_[0] };
    return join "\n", map {
        my $node = $pool->[$_];
        my @v = map { my ($r, $e) = run(sub { scalar $node->$_ }); $e ? 'died' : $n->($r->[0]) } @methods;
        "$_: @v parent=" . $n->($node->getParent)
          . ' kids=' . join(',', map { $n->($_) } $node->getAllChildren);
    } 0 .. $#$pool;
}

sub is_ancestor {
    my ($a, $node) = @_;
    while (ref $node) { return 1 if $node eq $a; $node = $node->getParent }
    return 0;
}

srand($ENV{TEST_SEED} || 1);
my @diff;
ROUND: for my $round (1 .. 150) {
    my %pool = map { my $c = $_; $c => [ map { $c->new("n$_") } 0 .. 7 ] } @classes;
    for my $step (1 .. 80) {
        my ($i, $j, $k) = map { int rand 8 } 1 .. 3;
        my $at = (-1, 0, 1, 2, 9)[ rand 5 ];
        my @ops = qw(addChild insertChild insertChildren addSibling removeChildAt removeChild
                     getChild getSibling setNodeValue clone insertSibling);
        my $op = $ops[ rand @ops ];

        # moving a node that already has a parent is the one documented difference
        my $ref = $pool{'Tree::Simple'};
        if ($op =~ /^(add|insert)/) {
            my $target = $op =~ /Sibling/ ? $ref->[$i]->getParent : $ref->[$i];
            my @new = $op eq 'insertChildren' ? ($j, $k) : ($j);
            next if @new == 2 && $j == $k;
            next if grep { !$ref->[$_]->isRoot || (ref $target && is_ancestor($ref->[$_], $target)) } @new;
            # Tree::Simple dies on this only after it has already changed the
            # trees; the adapter changes nothing (tested below)
            next if $op =~ /^insert/ && ref $target && $at + $target->getChildCount < 0;
        }

        my @res;
        for my $class (@classes) {
            my $p = $pool{$class};
            my $node = $p->[$i];
            my %do = (
                addChild       => sub { $node->addChild($p->[$j]) },
                insertChild    => sub { $node->insertChild($at, $p->[$j]) },
                insertChildren => sub { $node->insertChildren($at, $p->[$j], $p->[$k]) },
                addSibling     => sub { $node->addSibling($p->[$j]) },
                insertSibling  => sub { $node->insertSibling($at, $p->[$j]) },
                removeChildAt  => sub { $node->removeChildAt($at) },
                removeChild    => sub { $node->removeChild($p->[$j]) },
                getChild       => sub { $node->getChild($at) },
                getSibling     => sub { $node->getSibling($at) },
                setNodeValue   => sub { $node->setNodeValue("v$step") },
                clone          => sub { my $c = $node->clone; join ' ', $c->size, $c->getDepth, $c->getWidth },
            );
            my ($r, $e) = run($do{$op});
            my %name = map { $p->[$_] => $_ } 0 .. $#$p;
            push @res, $e ? message($e)
              : join ' ', map { !defined $_ ? 'undef' : exists $name{$_} ? $name{$_} : ref $_ ? 'ref' : $_ } @$r;
        }
        my @state = map { state($pool{$_}) } @classes;
        if ($res[0] ne $res[1] || $state[0] ne $state[1]) {
            push @diff, "round $round step $step $op($i,$j,$at)\n$res[0]\n$res[1]\n$state[0]\n--\n$state[1]";
            last ROUND;
        }
    }
    # break the parent links, as Tree::Simple requires
    for my $class (@classes) { $_->DESTROY for @{ $pool{$class} } }
}
is(scalar @diff, 0, 'random operations match Tree::Simple') or diag $diff[0];

# a refused insert leaves both trees as they were
{
    my ($p, $c) = map { Tree::Indexed::Simple->new($_) } qw(p c);
    ok(!eval { $p->insertChild(-1, $c); 1 }, 'bad negative index dies');
    like($@, qr/Modification of non-creatable array value/, 'same message');
    ok($c->isRoot && $c->getDepth == -1 && $p->getHeight == 1, 'nothing changed');

    $c->addChild($p);
    my $other = Tree::Indexed::Simple->new('o');
    ok(!eval { $p->addChildren($other, $c); 1 }, 'a cycle among several trees dies');
    ok($other->isRoot && $p->isLeaf && $c->getWidth == 1, 'nothing changed');

    ok(!eval { $other->addChild($c->cloneShallow); 1 },
        'a shallow clone with children cannot be attached');
    ok($other->addChild($p->cloneShallow), 'one without children can');
}

# every public Tree::Simple method exists
no strict 'refs';
for my $m (grep { !/^(?:_|[A-Z]+$)/ && defined &{"Tree::Simple::$_"} } sort keys %{'Tree::Simple::'}) {
    next if $m =~ /^(?:blessed|weaken|import)$/;
    can_ok('Tree::Indexed::Simple', $m);
}
done_testing;
