use strict;
use warnings;
use utf8;
use Test::More;
use Scalar::Util qw(refaddr weaken);
use Store::Indexed;

my %s = map { $_ => Store::Indexed->new(fields => [qw(b a)], backend => $_) } qw(PP XS);

# Ergebnis samt Typ beschreiben
sub show {
    my ($v) = @_;
    return 'undef' unless defined $v;
    return 'ref ' . refaddr($v) if ref $v;
    no warnings;
    return builtin_is_bool($v) . "[$v]" . sprintf('%.17g', $v);
}
sub builtin_is_bool { $] >= 5.036 && do { no warnings; builtin::is_bool($_[0]) } ? 'bool' : '' }
sub both {
    my ($name, $code) = @_;
    my @r = map {
        my $obj = $s{$_};
        my @out = eval { map { show($_) } $code->($obj) };
        $@ ? 'died' : "@out"
    } qw(PP XS);
    is($r[1], $r[0], $name);
}

my $shared = { x => 1 };
my @values = (undef, '', 'ab', 'abcd', "a\0b", '€', '007', '1.50', 0, -7, 2**29,
    -2**40, 9223372036854775807, 18446744073709551615, 0.1, 1/3, -2.5, 1e300,
    9**9**9, !!1, !!0, $shared, [1], sub { 1 }, \'text', 'z' x 1000);
for my $i (0 .. $#values) {
    both("set $i liefert", sub { scalar $_[0]->set_a($i, $values[$i]) });
    both("get $i",         sub { $_[0]->get_a($i) });
    both("exists $i",      sub { $_[0]->exists_a($i) ? 1 : 0 });
}
for my $id (-1, -100, 1.5, 999_999, undef) {
    no warnings 'uninitialized';
    both('get mit id ' . ($id // 'undef'), sub { $_[0]->get_a($id) });
}
both('set negativ',     sub { $_[0]->set_a(-1, 'x') });
both('set ohne Wert',   sub { $_[0]->set_a(3); $_[0]->get_a(3) });
both('set 1.5 -> 1',    sub { $_[0]->set_b(1.5, 'eins'); $_[0]->get_b(1) });
both('delete',          sub { $_[0]->delete_a(2); $_[0]->get_a(2) });
both('delete daneben',  sub { $_[0]->delete_a(5_000_000); $_[0]->get_a(5_000_000) });
use Scalar::Util qw(dualvar);
use Tie::Scalar;
for my $case ([dualvar => dualvar(5, 'five')], [dualnum => dualvar(5, '7')],
              [used_as_number => do { my $v = '42'; my $n = $v + 0; $v }],
              [regex => do { 'ab12' =~ /(\d+)/; "$1" }]) {
    my ($name, $value) = @$case;
    both("$name Text", sub { $_[0]->set_a(7, $value); my $v = $_[0]->get_a(7); "$v" });
    both("$name Zahl", sub { no warnings; 0 + $_[0]->get_a(7) });
}
tie my $tied, 'Tie::StdScalar';
$tied = 'gebunden';
both('tie',            sub { $_[0]->set_a(8, $tied); $_[0]->get_a(8) });
both('set ohne id',    sub { $_[0]->set_a() });
both('get ohne id',    sub { $_[0]->get_a() });
both('delete ohne id', sub { $_[0]->delete_a() });
both('Seitengrenzen',  sub {
    my $st = $_[0];
    $st->set_a($_, "w$_") for 1023, 1024, 2047, 2048;
    map { $st->get_a($_) } 1023, 1024, 2047, 2048;
});
both('fields',          sub { $_[0]->fields });
is(ref($s{XS}) =~ s/XS/PP/r, ref($s{PP}), 'gleiches Paketschema');

for my $type (qw(PP XS)) {
    my $st = Store::Indexed->new(fields => ['a'], backend => lc $type);
    my $weak;
    { my $obj = {}; $st->set_a(1, $obj); weaken($weak = $obj); }
    ok($weak, "$type haelt Referenzen fest");
    $st->get_a(1);
    $st->set_a(1, 'weg');
    ok(!$weak, "$type gibt beim Ueberschreiben frei");
    { my $obj = {}; $st->set_a(2, $obj); weaken($weak = $obj); }
    undef $st;
    ok(!$weak, "$type gibt mit dem Store frei");
}

isa_ok(Store::Indexed->new(qw(username email)), 'Store::Indexed::XS', 'new(@spalten)');
{ local $ENV{STORE_BACKEND} = 'pp';
  isa_ok(Store::Indexed->new('a'), 'Store::Indexed::PP', 'STORE_BACKEND klein geschrieben'); }
ok(!eval { Store::Indexed->new(fields => ['a'], backend => 'foo'); 1 }, 'falsches Backend');
ok(!eval { Store::Indexed->new(backend => 'pp'); 1 }, 'backend ohne fields');
done_testing;
