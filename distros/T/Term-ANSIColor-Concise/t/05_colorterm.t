use v5.14;
use warnings;
use Test::More;

# 24bit mode by the environment: $RGB24 is set when the module is
# loaded, so each case runs in a perl of its own
sub rgb24 {
    my %env = @_;
    local %ENV = %ENV;
    delete @ENV{qw(ANSICOLOR_RGB24 COLORTERM)};
    @ENV{keys %env} = values %env;
    my $out = `$^X -Ilib -MTerm::ANSIColor::Concise -e "print \\\$Term::ANSIColor::Concise::RGB24 ? 1 : 0"`;
    $out;
}

is rgb24(), 0, 'nothing';
is rgb24(COLORTERM => 'truecolor'), 1, 'COLORTERM=truecolor';
is rgb24(COLORTERM => '24bit'), 1, 'COLORTERM=24bit';
is rgb24(COLORTERM => 'yes'), 0, 'COLORTERM=yes';
is rgb24(COLORTERM => '256color'), 0, 'COLORTERM=256color';
is rgb24(COLORTERM => ''), 0, 'COLORTERM is empty';
is rgb24(ANSICOLOR_RGB24 => 1), 1, 'ANSICOLOR_RGB24=1';
is rgb24(ANSICOLOR_RGB24 => 0, COLORTERM => 'truecolor'), 0,
    'ANSICOLOR_RGB24=0 wins over COLORTERM';

done_testing;
