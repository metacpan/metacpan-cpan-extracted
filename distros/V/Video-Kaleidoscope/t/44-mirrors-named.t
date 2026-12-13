#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Video::Kaleidoscope qw(kaleidoscope);

my @colours = ('#ff0044', '#ffd400', '#0b3d91');
my %how = (colours => \@colours, seconds => 1, size => 48);
my @chambers = ('rectangle', '45-45-90', '60-60-60', '30-60-90');

sub made { kaleidoscope(%how, seed => 'tulip', @_) }

# What is not a choice of mirrors: every shape, the ground and the slide.
sub rest {
    my ($k) = @_;
    my $seen = $k->_seen;
    return [ @$seen{qw(colours ground shapes slide)} ];
}

my $own = made();
my $chosen = $own->about->{mirrors};

# Each kind by name is that kind, check one holds in it, and everything
# that is not a choice of mirrors is the seed's own.
for my $name ('rosette', @chambers) {
    my $k = made(mirrors => $name);
    is($k->about->{mirrors}, $name, "mirrors named $name are those mirrors");
    my $held = $k->mirrors_hold(7);
    ok($held->{ok}, 'check one holds in them') or diag "$held->{differ} of $held->{compared} differ";
    is_deeply(rest($k), rest($own), 'and the shapes, the ground and the slide are the seed\'s own');
    is($k->frame(7), made(mirrors => $name)->frame(7), 'made again it is the same frame');
}

# A rosette and its n.
for my $n (2 .. 12) {
    my $k = made(mirrors => "rosette $n");
    my $about = $k->about;
    is_deeply([ $about->{mirrors}, $about->{copies}, $about->{angle} ], [ 'rosette', 2 * $n, [ 180, $n ] ], "rosette $n has two mirrors at 180 / $n degrees and " . 2 * $n . ' copies');
    ok($k->mirrors_hold(3)->{ok}, 'and check one holds in it');
}
{
    my %frame = map { $_ => made(mirrors => "rosette $_")->frame(5) } 2 .. 12;
    my %different = map { $_ => 1 } values %frame;
    is(scalar keys %different, 11, 'each n from 2 to 12 is another picture');
}

# The mirrors a seed would choose, named, are the seed's own, to the byte.
{
    is(made(mirrors => $chosen)->frame(11), $own->frame(11), "the kind a seed chooses, named, gives the seed's own frame ($chosen)");
    is_deeply(made(mirrors => $chosen)->about, $own->about, 'and says of itself what the seed\'s own does');
    my %kinds;
    for my $seed (1 .. 40) {
        my $plain = kaleidoscope(%how, seed => "seed $seed");
        my $about = $plain->about;
        $kinds{ $about->{mirrors} }++;
        my $name = $about->{mirrors} eq 'rosette' ? 'rosette ' . $about->{copies} / 2 : $about->{mirrors};
        my $named = kaleidoscope(%how, seed => "seed $seed", mirrors => $name);
        $kinds{differ}++ unless $named->frame(4) eq $plain->frame(4);
    }
    is($kinds{differ}, undef, 'for 40 seeds the seed\'s own mirrors by name give the seed\'s own frame');
    is(scalar(grep { $kinds{$_} } 'rosette', @chambers), 5, 'which were of all five kinds');
}

# Another kind is another picture of the same shapes.
{
    my %frame = map { $_ => made(mirrors => $_)->frame(11) } 'rosette', @chambers;
    my %different = map { $_ => 1 } values %frame;
    is(scalar keys %different, 5, 'the five kinds are five pictures');
}

# In a chain: of every seed, or a seed's own.
{
    my %chain = (colours => \@colours, size => 48, rate => 10, seconds => 2);
    my $all = kaleidoscope(%chain, seeds => [ 'tulip', 'amber' ], mirrors => '60-60-60');
    is_deeply([ map { $_->{mirrors} } @{ $all->about->{parts} } ], [ '60-60-60', '60-60-60' ], 'mirrors named for a chain are the mirrors of each seed');
    my $each = kaleidoscope(%chain, seeds => [ 'tulip', { seed => 'amber', mirrors => 'rosette 5' }, { seed => 'glass', mirrors => 'rectangle' } ], mirrors => '60-60-60');
    is_deeply([ map { $_->{mirrors} } @{ $each->about->{parts} } ], [ '60-60-60', 'rosette', 'rectangle' ], 'and a seed that names its own has its own');
    is($each->about->{parts}[1]{copies}, 10, 'with its n');
    ok($each->mirrors_hold(15)->{ok}, 'check one holds where two of them blend');
    is($each->frame(3), kaleidoscope(%chain, seed => 'tulip', mirrors => '60-60-60')->frame(3), 'and outside a blend a seed\'s frame is its own');
}

# A name that is text of any kind: marked as characters, or an object that
# says its name.
{
    my $marked = 'rosette 6';
    utf8::upgrade($marked);
    is(made(mirrors => $marked)->frame(2), made(mirrors => 'rosette 6')->frame(2), 'a name marked as characters is the same name');
    {
        package Named;
        use overload '""' => sub { ${ $_[0] } }, fallback => 1;
    }
    my $name = '30-60-90';
    is(made(mirrors => bless \$name, 'Named')->about->{mirrors}, '30-60-90', 'and so is an object that says it');
}

done_testing;
