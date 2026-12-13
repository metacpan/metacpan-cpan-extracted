use v5.44;
use utf8;
use Test2::V0;
use JSON::PP;

# The rewrite on `feature 'class'` (#8) prints and returns what 1.0.0 did: t/data/golden.json is the
# record of 1.0.0 (author/record-golden.pl).

use lib 't/lib';
use Test::PrettyCure::Golden qw(collect);

my $golden = do {
    open my $fh, '<:raw', 't/data/golden.json' or die $!;
    local $/;
    JSON::PP->new->utf8->decode(<$fh>);
};
my $now = collect();

# 1.0.0 checked is_precure with Moo, whose message was its own. Only that it dies is the same.
like(
    delete $now->{is_precure_invalid}{error},
    qr/\Adie: 2 is not a boolean/,
    'is_precure only takes a boolean'
);
delete $golden->{is_precure_invalid}{error};

# The images moved on the official site, so the URLs are new ones (t/50_data.t checks them).
delete $_->{image_url} for values $now->{girl}->%*, values $golden->{girl}->%*;

# The series and the teams added after 1.0.0 (HappinessCharge and on, #9) are not in the record: what
# 1.0.0 had is compared, and the new ones are left out.
my %old = map  { $_ => 1 } $golden->{all_series}->@*;
my @new = grep { !$old{$_} } $now->{all_series}->@*;
delete $now->{$_}->@{@new} for qw(team transform);
for my $key (qw(tv_series all_series)) {
    $now->{$key} = [ grep { $old{$_} } $now->{$key}->@* ];
}

# In 1.0.0, the five of FiveGoGo did not say the finale with MilkyRose among them. Now they transform
# as Five does, with the finale, and she transforms after it (#76).
$golden->{transform}{FiveGoGo}{all}{output} =
    $golden->{transform}{Five}{all}{output} . $golden->{alone}{MilkyRose}{output};

# AllStar has the girls of the series after 1.0.0 too (#45), after the girls of 1.0.0: what 1.0.0
# had comes first, as it was, and so does what `allstar` printed.
splice $now->{team}{AllStar}->@*, scalar $golden->{team}{AllStar}->@*;
$now->{allstar}{output} = substr $now->{allstar}{output}, 0, length $golden->{allstar}{output};

# In 1.0.0, ShinyLuminous did not transform with the pair of MaxHeart. Now she does, after it (#75):
# what the pair says comes first, as it was, and then what she says alone.
my $maxheart = $golden->{transform}{MaxHeart}{all};
$maxheart->{output} .= $golden->{alone}{ShinyLuminous}{output};
$maxheart->{names}[2] = $golden->{alone}{ShinyLuminous}{name};

for my $key (sort keys %$golden) {
    is($now->{$key}, $golden->{$key}, $key);
}
is([ sort keys %$now ], [ sort keys %$golden ], 'nothing more is collected');

done_testing;
