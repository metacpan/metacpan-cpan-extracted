#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Temp ();
use B ();
use Template::Stencil;

# The zero-allocation contract at steady state, asserted through the
# deterministic slow-path counters: no buffer grows and no scratch
# vectors once a template's profile is warm, for each render shape.

my $dir = File::Temp::tempdir(CLEANUP => 1);
open my $fh, '>', "$dir/inc.tmpl" or die $!;
binmode $fh;
print $fh 'I:{% v %}';
close $fh;
open $fh, '>', "$dir/wrap.tmpl" or die $!;
binmode $fh;
print $fh '[{% content %}]';
close $fh;

my $s = Template::Stencil->new(
    template_dir => $dir,
    stat_ttl     => -1,
    filters      => { f => sub { $_[0] } },
);

my %shapes = (
    'plain output'   => [ '{% v %} and {% w.x %} text', {} ],
    'array loop'     => [ '{% for i in l %}<li>{% i %}</li>{% end %}', {} ],
    'if/set/expr'    => [ '{% set a = v %}{% if a eq "V" && n > 1 %}{% a %}{% end %}', {} ],
    'builtin filters'=> [ '{% v | trim | upper | lower %}{% w.x | default("d") %}', {} ],
    'include'        => [ 'X {% include inc.tmpl %} Y', {} ],
    'wrapper'        => [ '{% v %}', { wrapper => 'wrap.tmpl' } ],
    # every kind of case, including a data pattern compiled per evaluation
    # (on the C stack) and a predicate (a perl call)
    'switch'         => [ '{% for i in l %}{% switch i %}{% case "item1" %}s'
                        . '{% case 2 %}n{% case [3 .. 4] %}r{% case ["item5", 6] %}l'
                        . '{% case /^item1\d$/ %}x{% case == n %}p{% case eq v %}e'
                        . '{% case =~ pat %}d{% case ref %}f{% case \&f %}q'
                        . '{% default %}.{% end %}{% end %}', {} ],
    # 6+ string arms: a dispatch table (binary search, no per-arm tests)
    'switch table'   => [ '{% for i in l %}{% switch i %}'
                        . join('', map { "{% case \"item$_\" %}$_," } 1, 3, 5, 7, 9, 11, 13, 15, 17, 19)
                        . '{% default %}-{% end %}{% end %}', {} ],
);

my %data = (
    v => 'V', n => 2, w => { x => 'W' },
    l => [ map "item$_", 1 .. 20 ],
    pat => qr/^item2/,
);

# The capacity of the buffer a render returns (assigning the returned temp
# steals its buffer, so this is the buffer the render allocated).
sub out_capacity {
    my $out = $s->render(@_);
    return B::svref_2object(\$out)->LEN;
}

for my $name (sort keys %shapes) {
    my ($tmpl, $opts) = @{ $shapes{$name} };
    $s->render($tmpl, \%data, $opts) for 1 .. 3;   # warm profile
    my $cap0 = out_capacity($tmpl, \%data, $opts);
    my $s0 = Template::Stencil::_stencil_stats();
    $s->render($tmpl, \%data, $opts) for 1 .. 100;
    my $s1 = Template::Stencil::_stencil_stats();
    # The size profile must settle: a buffer born a little bigger on every
    # render shows up here, not in the grow count.
    is(out_capacity($tmpl, \%data, $opts), $cap0,
       "$name: the output buffer is the same size every render");
    is($s1->{buf_grows} - $s0->{buf_grows}, 0,
       "$name: zero buffer grows");
    is($s1->{scratch_allocs} - $s0->{scratch_allocs}, 0,
       "$name: zero scratch allocs");
    is($s1->{stats} - $s0->{stats}, 0, "$name: zero stat syscalls");
    is($s1->{compiles} - $s0->{compiles}, 0, "$name: zero compiles");
}

# Hash iteration is the documented exception: exactly one scratch
# vector per hash loop execution, still no buffer grows.
{
    my $tmpl = '{% for k, v in h %}{% k %}{% end %}';
    my %d = (h => { map { $_ => 1 } 'a' .. 'j' });
    $s->render($tmpl, \%d) for 1 .. 3;
    my $s0 = Template::Stencil::_stencil_stats();
    $s->render($tmpl, \%d) for 1 .. 100;
    my $s1 = Template::Stencil::_stencil_stats();
    is($s1->{scratch_allocs} - $s0->{scratch_allocs}, 100,
       'hash loop: one key vector per render (documented)');
    is($s1->{buf_grows} - $s0->{buf_grows}, 0,
       'hash loop: zero buffer grows');
}

done_testing;
