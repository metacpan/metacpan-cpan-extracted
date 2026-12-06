use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure ();
use ExtUtils::Configure::Provider ();

my $root = Fixture::dist(
    'Prov-Thing/lib/Prov/Thing.pm'           => Fixture::module('Prov::Thing', '0.06'),
    'Prov-Thing/include/prov_abi.h'          => "\n",
    'Deep-Thing/lib/Deep/Thing.pm'           => Fixture::module('Deep::Thing', '0.02'),
    'Deep-Thing/include/thing/deep_abi.h'    => "\n",
    'Deep-Thing/include/thing/private.h'     => "\n",
    'Odd-Place/lib/Odd/Place.pm'             => Fixture::module('Odd::Place', '3'),
    'Odd-Place/headers/public/odd.h'         => "\n",
    'Cons-Thing/lib/Cons/Thing.pm'           => Fixture::module('Cons::Thing', '0.01'),
    'Cons-Thing/Cons-Thing-0.01/lib/Cons/Thing.pm' => Fixture::module('Cons::Thing', '0.01'),
    'Cons-Thing/include/cons.h'              => "\n",
);
my $prefix = Fixture::dist();
Fixture::installed_record($prefix, 'Prov::Thing', version => '0.05', headers => ['prov_abi.h']);

sub args {
    my ($in, @more) = @_;
    local @INC = ($prefix, @INC);
    return Fixture::in_dir("$root/$in", sub {
        return ExtUtils::Configure::arguments(NAME => 'Cons::Thing', INC => '-Iinclude', @more);
    });
}

{
    my $args = args('Cons-Thing', uses => { 'Prov::Thing' => '0.05' });
    is($args->{INC}, "-Iinclude -I$root/Prov-Thing/include",
        "a provider that is a sibling and also installed: the sibling's directory, after the dist's own, and absolute");
    my $answer = ExtUtils::Configure->answer('Prov::Thing');
    is($answer->{from}, 'sibling', 'the answer says it is a sibling');
    is($answer->{version}, '0.06', "with the version of the sibling's module");
    is($answer->{root}, "$root/Prov-Thing", 'and where it is');
}

{
    my $args = args('Cons-Thing/Cons-Thing-0.01', uses => { 'Prov::Thing' => '0.05' });
    is($args->{INC}, "-Iinclude -I$root/Prov-Thing/include", 'from one directory deeper it is still found');
}

{
    my $args = args('Cons-Thing', uses => [ { name => 'Deep::Thing', header => 'deep_abi.h' } ]);
    is($args->{INC}, "-Iinclude -I$root/Deep-Thing/include/thing",
        'with a header named, the directory is the one of the two guesses that holds it');
    $args = args('Cons-Thing', uses => ['Deep::Thing']);
    is($args->{INC}, "-Iinclude -I$root/Deep-Thing/include -I$root/Deep-Thing/include/thing",
        'with none named, both guesses that are there');
}

{
    my $args = args('Cons-Thing', uses => [ { name => 'Odd::Place', sibling => '../Odd-Place/headers/public', header => 'odd.h' } ]);
    is($args->{INC}, "-Iinclude -I$root/Odd-Place/headers/public", 'a sibling directory that is given is used');
    $args = args('Cons-Thing/Cons-Thing-0.01', uses => [ { name => 'Odd::Place', sibling => '../Odd-Place/headers/public' } ]);
    is($args->{INC}, "-Iinclude -I$root/Odd-Place/headers/public", 'and is looked for upward as a guess is');
}

{
    my $args = args('Cons-Thing', uses => [ 'Prov::Thing', 'Deep::Thing' ]);
    is($args->{INC}, "-Iinclude -I$root/Prov-Thing/include -I$root/Deep-Thing/include -I$root/Deep-Thing/include/thing",
        'two providers, in the order they are named');
}

{
    my $alone = Fixture::dist('lib/Cons/Thing.pm' => Fixture::module('Cons::Thing', '0.01'));
    local @INC = ($prefix, @INC);
    my $args = Fixture::in_dir($alone, sub {
        return ExtUtils::Configure::arguments(NAME => 'Cons::Thing', uses => { 'Prov::Thing' => '0.05' });
    });
    is($args->{INC}, "-I$prefix/Prov/Thing/Install", 'with no sibling in reach the installed one is the provider');
    is(ExtUtils::Configure->answer('Prov::Thing')->{from}, 'record', 'and is said to be from its record');
}

{
    my $self = Fixture::dist('Cons-Thing/include/cons.h' => "\n", 'Cons-Thing/lib/Cons/Thing.pm' => Fixture::module('Cons::Thing', '1'));
    my $found = Fixture::in_dir("$self/Cons-Thing", sub {
        return ExtUtils::Configure::Provider::find('Cons::Thing', inc => []);
    });
    is($found, undef, 'a dist is not its own sibling');
}

done_testing;
