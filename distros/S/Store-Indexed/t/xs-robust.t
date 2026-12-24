use strict;
use warnings;
use utf8;
use Test::More;
use Store::Indexed::XS;

my $s = Store::Indexed::XS->new(qw(a b));

# Werte muessen unveraendert zurueckkommen
my @values = ('', 'x', 'abc', 'abcd', "a\0b", "\0", '€', 'ü', "gr\xfc\xdfe",
    0, 1, -1, 536870911, 536870912, -536870912, -536870913, 3.5, '007',
    ~0, 'y' x 254, 'z' x 255, '€' x 5000);
for my $i (0 .. $#values) {
    $s->set_a($i, $values[$i]);
    is($s->get_a($i), $values[$i], "Wert $i");
}
is_deeply([ map { $s->get_a($_) } 0 .. $#values ], \@values, 'map liefert Kopien');

$s->set_b(1, undef);
ok(!$s->exists_b(1), 'undef belegt nichts');
is($s->get_b(1), undef, 'und bleibt undef');
$s->set_b(1, 'da');
$s->delete_b(1);
ok(!$s->exists_b(1), 'delete entfernt');

is($s->get_a(-1), undef, 'negative id lesen');
is($s->get_a(2_000_000_000), undef, 'grosse id lesen');
$s->set_a(2_000_000_000, 'weit weg');
is($s->get_a(2_000_000_000), 'weit weg', 'duenn besetzte id');
for my $bad (-1, -100_000_000, 2**31) {
    ok(!eval { $s->set_a($bad, 'x'); 1 }, "set mit id $bad stirbt sauber");
}
ok(!eval { Store::Indexed::XS::I::a::b::get_a(\42, 0); 1 }, 'fremde Referenz');
for my $foreign (\my $empty, \"text", [], {}, sub { }, 'kein Objekt', undef) {
    ok(!eval { Store::Indexed::XS::I::a::b::get_a($foreign, 0); 1 }, 'fremdes Objekt');
}
ok(!eval { Store::Indexed::XS->new(); 1 }, 'keine Spalten');
ok(!eval { Store::Indexed::XS->new('a', 'a'); 1 }, 'doppelte Spalte');

# Ueberschreiben darf nicht wachsen
$s->set_b(5, 'x' x 100);
my $before = $s->memory_bytes;
$s->set_b(5, 'x' x 100) for 1 .. 100_000;
is($s->memory_bytes, $before, 'Block wird wiederverwendet');

# Zufallstest gegen einen Perl-Hash
srand 1;
my $r = Store::Indexed::XS->new(qw(a));
my %ref;
my $errors = 0;
for my $step (1 .. 300_000) {
    my $id = int rand 5000;
    my $op = rand;
    if ($op < 0.55) {
        my $v = rand() < 0.1 ? int(rand 1000) - 500
              : (rand() < 0.5 ? 'q' : '€') x int(rand(rand() < 0.02 ? 600 : 20));
        $r->set_a($id, $v);
        $ref{$id} = $v;
    } elsif ($op < 0.7) {
        $r->delete_a($id);
        delete $ref{$id};
    } else {
        my $got = $r->get_a($id);
        $errors++ unless defined $got ? exists $ref{$id} && $got eq $ref{$id} : !exists $ref{$id};
    }
    $r->compact if $step % 50_000 == 0;
}
is($errors, 0, 'Zufallstest');
$r->delete_a($_) for 0 .. 4999;
$r->compact;
ok($r->memory_bytes < 1000, 'compact gibt alles frei');

done_testing;
