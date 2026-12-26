use strict;
use warnings;
use Test::More;
use Test::Fatal;
use Types::Standard qw(Enum);
use Function::Return;

# The name of a type is shown in the errors: it must not be read as Perl code
for my $value ('!', '!!', '@x', '$y', '\\', '{') {
    my $type = Enum[$value];
    my $sub = Function::Return->wrap_sub(sub { $value }, [$type]);
    is $sub->(), $value, "Enum of $value";

    my $none = Function::Return->wrap_sub(sub { return () }, [$type]);
    like exception { $none->() }, qr/Too few return values .*expected \Q$type\E, got/, '... and its name in the error';
}

done_testing;
