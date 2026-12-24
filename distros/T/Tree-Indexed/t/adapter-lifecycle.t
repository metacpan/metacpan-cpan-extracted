# Random lifecycle test against Tree::Simple, with use_weak_refs: nodes are
# dropped and freed, so index and store rows get released and reused.
use strict; use warnings;
use Test::More;

# getIndex on a node whose parent was destroyed warns, in Tree::Simple as well
local $SIG{__WARN__} = sub { warn @_ unless $_[0] =~ /uninitialized value in string eq/ };
BEGIN {
    plan skip_all => 'Tree::Simple 1.34 required as reference'
      unless eval { require Tree::Simple; Tree::Simple->VERSION(1.34); 1 };
}
use Tree::Indexed::Simple;

my @classes = qw(Tree::Simple Tree::Indexed::Simple);
$_->import('use_weak_refs') for @classes;
my @m = qw(getNodeValue getDepth getHeight getWidth size getChildCount isLeaf isRoot getIndex getSiblingCount);
sub state {
    my ($pool) = @_;
    my %name = map { $pool->[$_] => $_ } 0..$#$pool;
    my $n; $n = sub { my $x = shift; !defined $x ? 'u' : exists $name{$x} ? $name{$x} : ref $x ? 'x:'.($x->getNodeValue//'') : $x };
    join "\n", map { my $node = $pool->[$_];
        my @v = map { my $r = eval { scalar $node->$_ }; $@ ? 'died' : $n->($r) } @m;
        "$_: @v p=".$n->($node->getParent).' k='.join(',', map { $n->($_) } $node->getAllChildren) } 0..$#$pool;
}
sub under { my ($t,$from,$s)=@_; $s||={}; return 1 if $from eq $t; return 0 if $s->{$from}++; for ($from->getAllChildren) { return 1 if under($t,$_,$s) } 0 }
sub anc { my ($a,$node)=@_; my %s; while (ref $node) { return 1 if $node eq $a; return 1 if $s{$node}++; $node=$node->getParent } 0 }
my $bad = 0;
for my $offset (0..49) {
    my $seed = ($ENV{TEST_SEED} || 1) + $offset;
    srand $seed;
    my @plan = map { [ rand(), map({ int rand 8 } 1..3), (-1,0,1,2,9)[rand 5] ] } 1..120;
    my @out;
    for my $class (@classes) {
        my @p = map { $class->new("n$_") } 0..7;
        my @log;
        my $step = 0;
        for (@plan) {
            my ($r,$i,$j,$k,$at) = @$_; $step++;
            my @ops = qw(addChild insertChild insertChildren addSibling removeChildAt removeChild setNodeValue clone generateChild drop);
            push @ops, qw(teardown cloneShallow fix);
            my $op = $ops[ int($r*@ops) ];
            my $node = $p[$i];
            if ($op =~ /^(add|insert)/) {
                $at = 0 if $at < 0;
                my $t = $op =~ /Sibling/ ? $node->getParent : $node;
                next if $op eq 'insertChildren' && $p[$j] eq $p[$k];
                next if grep { !$p[$_]->isRoot || $p[$_] eq $node || (ref $t && (anc($p[$_],$t) || under($t,$p[$_]))) } ($op eq 'insertChildren' ? ($j,$k) : $j);
            }
            my $res = eval {
                  $op eq 'addChild'       ? $node->addChild($p[$j])
                : $op eq 'insertChild'    ? $node->insertChild($at,$p[$j])
                : $op eq 'insertChildren' ? $node->insertChildren($at,$p[$j],$p[$k])
                : $op eq 'addSibling'     ? $node->addSibling($p[$j])
                : $op eq 'removeChildAt'  ? do { my $c = $node->removeChildAt($at); $p[$j] = $c if $k < 4; 1 }
                : $op eq 'removeChild'    ? $node->removeChild($p[$j])
                : $op eq 'setNodeValue'   ? $node->setNodeValue("v$step")
                : $op eq 'clone'          ? do { $p[$j] = $node->clone; 1 }
                : $op eq 'generateChild'  ? $node->generateChild("g$step")
                # DESTROY a whole tree and forget the destroyed node
                : $op eq 'teardown'       ? do {
                      if ($node->isRoot) {
                          $node->DESTROY;
                          my $new = $class->new("t$step");
                          $_ = $new for grep { $_ eq $node } @p;
                      }
                      1 }
                : $op eq 'cloneShallow'   ? do { my $c = $node->cloneShallow; push @log, join(' ', map { eval { scalar $c->$_ } // 'u' } qw(getNodeValue getDepth getHeight getWidth size getChildCount getUID)) =~ s/0x\w+/ADDR/r; 1 }
                : $op eq 'fix'            ? do { $node->fixHeight; $node->fixWidth; $node->fixDepth; 1 }
                :                           do { $p[$i] = $class->new("d$step"); 1 };
                1 };
            my $e = $res ? '' : $@; $e =~ s/ at \S+ line.*//s; $e =~ s/Tree::Indexed::Simple/Tree::Simple/g; $e =~ s/\(Tree::Simple=HASH\(0x\w+\)\)//;
            push @log, "$step $op($i,$j,$k,$at) $e\n" . state(\@p);
        }
        push @out, \@log;
        $_->DESTROY for @p;
    }
    for my $s (0..$#{$out[0]}) {
        next if $out[0][$s] eq ($out[1][$s]//'');
        my @a = split /\n/, $out[0][$s]; my @b = split /\n/, $out[1][$s];
        diag "seed $seed: $a[0]\n", map({ $a[$_] ne $b[$_] ? " ref $a[$_]\n new $b[$_]\n" : () } 0..$#a) unless $bad > 2;
        $bad++; last;
    }
}
is($bad, 0, 'random operations match Tree::Simple');

# everything has been dropped: except for the root row of the index and the row
# of $x all rows must be free, so filling them does not make the index grow
my $x     = Tree::Indexed::Simple->new('x');
my $index = $x->node->tree->tree;
my $high  = $index->next_index;
my @fill  = map { Tree::Indexed::Simple->new($_) } 4 .. $high;
is($index->next_index, $high, 'every row was released');

done_testing;
