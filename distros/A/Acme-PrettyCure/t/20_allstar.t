use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

# The `AllStar` team is every girl that the `allstar` method transforms. DokiDoki was added to
# `allstar` but not to the team (#7).

use Acme::PrettyCure;

my %allstar = map { ref($_) => 1 } Acme::PrettyCure->girls('AllStar');
for my $girl (Acme::PrettyCure->girls('DokiDoki')) {
    ok($allstar{ ref $girl }, ref($girl) . ' is in AllStar');
}

# What `allstar` prints for DokiDoki is the transform of the team, as for the other teams.
my $printed = capture(sub { Acme::PrettyCure->allstar });
my ($mana, @dokidoki) = Acme::PrettyCure->girls('DokiDoki');
my $dokidoki = capture(sub { $mana->transform(@dokidoki) });
ok(index($printed, $dokidoki) >= 0, 'allstar transforms DokiDoki');

# The series after DokiDoki too (#45), and CureFelice, who transforms after the pair of MahoGirls, once
# (#75).
for my $series (qw(HappinessCharge MahoGirls StarDetective)) {
    my ($leader, @buddies) = Acme::PrettyCure->girls($series);
    my $team = capture(sub { $leader->transform(@buddies) });
    ok(index($printed, $team) >= 0, "allstar transforms $series");
}
my ($felice) = grep { ref =~ /CureFelice/ } Acme::PrettyCure->girls('MahoGirls');
my $alone = capture(sub { $felice->transform });
is(scalar(() = $printed =~ /\Q$alone\E/g), 1, 'allstar transforms CureFelice once');

sub capture {
    my ($code) = @_;
    my $output = '';
    open my $out, '>', \$output or die $!;
    local *STDOUT = $out;
    $code->();
    close $out;
    return $output;
}

done_testing;
