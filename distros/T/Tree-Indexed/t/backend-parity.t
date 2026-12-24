# Tree::Indexed::PP and ::XS must behave identically: same results, same errors.
use strict;
use warnings;
no warnings 'uninitialized';
use Test::More;
use Tree::Indexed::PP;
use Tree::Indexed::XS;

my @links  = qw(parent first_child last_child prev_sibling next_sibling);
my @read   = (@links, qw(is_root is_leaf depth size width height children));
my @values = (-1, 0, 1, 2, 3, 5, 1000, 2**32 + 2, undef);

sub call {
    my ($t, $m, @args) = @_;
    my @r;
    if (eval { @r = $t->$m(@args); 1 }) {
        return join ',', map { defined $_ ? $_ : 'undef' } @r;
    }
    (my $err = $@) =~ s/ at \S+ line \d+\.\n?\z//;
    return "died: $err";
}

sub walk {
    my ($t) = @_;
    my @log;
    $t->traverse(1, sub { push @log, "+$_[0]"; return }, sub { push @log, "-$_[0]"; return });
    return "@log";
}

srand($ENV{TEST_SEED} || 1);
my @diff;
for my $round (1 .. 200) {
    my ($pp, $xs) = (Tree::Indexed::PP->new, Tree::Indexed::XS->new);
    for my $step (1 .. 150) {
        my $n  = $pp->next_index;
        my $id = sub { rand() < 0.05 ? $values[ rand @values ] : 1 + int rand($n - 1) };
        my $pos = (undef, -1, 0, 1, 2, 99)[ rand 6 ];
        my $op = (
            [ add_node     => ],
            [ add_child    => $id->() ],
            [ insert_at    => $id->(), $pos ],
            [ attach_child => $id->(), $id->(), $pos ],
            [ remove_node  => $id->() ],
            [ $read[ rand @read ] => $id->() ],
            [ next_index   => ],
        )[ rand 7 ];
        my ($m, @args) = @$op;
        my @r = (call($pp, $m, @args), call($xs, $m, @args));
        push @diff, "round $round step $step $m(@args): PP=$r[0] XS=$r[1]" if $r[0] ne $r[1];
    }
    for my $i (0 .. $pp->next_index) {
        for my $m (@read) {
            my @r = (call($pp, $m, $i), call($xs, $m, $i));
            push @diff, "round $round $m($i): PP=$r[0] XS=$r[1]" if $r[0] ne $r[1];
        }
    }
    push @diff, "round $round: traverse differs" if walk($pp) ne walk($xs);
    last if @diff;
}
is(scalar @diff, 0, 'random operations: identical results') or diag join "\n", @diff[ 0 .. 4 ];

# raw setters and their aliases
my ($pp, $xs) = (Tree::Indexed::PP->new, Tree::Indexed::XS->new);
$_->add_node for $pp, $xs;
for my $f (@links) {
    for my $case ([$f, 2, 1], ["${f}_set", 2, 0], [$f, 2, 99], ["${f}_set", 99, 1], [$f, 2], ["${f}_get", 2]) {
        my ($m, @args) = @$case;
        is(call($xs, $m, @args), call($pp, $m, @args), "$m(@args)");
    }
}
is(call($xs, 'root'), call($pp, 'root'), 'root');
is($xs->depth(1), 0, 'root has depth 0');
is($xs->depth($xs->add_child(1)), 1, 'child of root has depth 1');
# tracked metrics and released rows (used by Tree::Indexed::Simple)
{
    my @got;
    for my $class (qw(Tree::Indexed::PP Tree::Indexed::XS)) {
        my $t = $class->new;
        $t->track_metrics(1);
        my @id = map { $t->add_node } 1 .. 20;
        my @log;
        srand(7);
        for (1 .. 600) {
            my ($p, $c, $what) = (int rand @id, int rand @id, rand);
            if ($what < 0.6) {
                push @log, eval { $t->attach_child($id[$p], $id[$c]); 1 } ? 'ok' : 'no';
            }
            elsif ($what < 0.85) {
                push @log, eval { $t->remove_node($id[$c]); 1 } ? 'ok' : 'no';
            }
            else {
                $t->release_node($id[$c]);
                $id[$c] = $t->add_node;
                push @log, "new $id[$c]";
            }
            push @log, join ' ', map {
                join ':', $t->cached_height($_), $t->cached_width($_), $t->depth($_),
                  $t->children($_)
            } @id;
        }
        push @got, \@log;
    }
    is_deeply($got[1], $got[0], 'metrics and row reuse are identical');
}

done_testing;
