use strict;
use warnings;
use Test::More;
use Type::Alias ();

{
    package Retry;
    use Type::Alias -alias => ['Bad'];
    type Bad => \1;
}

for my $time (1, 2) {
    ok !eval { Retry::Bad(); 1 }, "call $time of a broken alias fails";
    like $@, qr/This reference is not supported/, '... with the reason';
}

{
    package Named;
    my @aliases = ('T');
    my @functions = ('F');
    Type::Alias->import(-alias => \@aliases, -fun => \@functions);
    $aliases[0] = $functions[0] = 'Other';
}

ok !eval { Named::T(); 1 }, 'an undefined alias fails';
like $@, qr/type alias 'T'/, '... naming the declared one';

ok !eval { &Named::F(); 1 }, 'an undefined function fails';
like $@, qr/type function 'F'/, '... naming the declared one';

{
    my $constraint = bless {}, '0';
    no warnings 'once';
    no strict 'refs';
    *{"0::check"} = sub { 1 };
    *{"0::get_message"} = sub { '' };
    is Type::Alias::to_type($constraint), $constraint, 'a constraint of the package 0';
}

done_testing;
