use Test2::V0;
use Test2::Require::Module 'Test2::Tools::FastCheck';

use Test2::Tools::FastCheck;
use Syntax::Keyword::Assert;

# Operands such as "a" or undef are compared on purpose
no warnings qw(numeric uninitialized);

my $number = fc->oneof(
    fc->integer(min => -2, max => 2),
    fc->double,
    fc->constant_from(undef, '', '0', '00', '1', '1.0', '1e0', '0 but true', 'a', 'NaN', 'Inf', '-Inf'),
);
my $string = fc->oneof(fc->string(max_length => 3), $number);

# The operator of an assertion is read at compile time: each one needs its own assert
my %NUMERIC = (
    '==' => [ sub { $_[0] == $_[1] }, sub { assert($_[0] == $_[1]) } ],
    '!=' => [ sub { $_[0] != $_[1] }, sub { assert($_[0] != $_[1]) } ],
    '<'  => [ sub { $_[0] <  $_[1] }, sub { assert($_[0] <  $_[1]) } ],
    '>'  => [ sub { $_[0] >  $_[1] }, sub { assert($_[0] >  $_[1]) } ],
    '<=' => [ sub { $_[0] <= $_[1] }, sub { assert($_[0] <= $_[1]) } ],
    '>=' => [ sub { $_[0] >= $_[1] }, sub { assert($_[0] >= $_[1]) } ],
);
my %STRING = (
    'eq' => [ sub { $_[0] eq $_[1] }, sub { assert($_[0] eq $_[1]) } ],
    'ne' => [ sub { $_[0] ne $_[1] }, sub { assert($_[0] ne $_[1]) } ],
    'lt' => [ sub { $_[0] lt $_[1] }, sub { assert($_[0] lt $_[1]) } ],
    'gt' => [ sub { $_[0] gt $_[1] }, sub { assert($_[0] gt $_[1]) } ],
    'le' => [ sub { $_[0] le $_[1] }, sub { assert($_[0] le $_[1]) } ],
    'ge' => [ sub { $_[0] ge $_[1] }, sub { assert($_[0] ge $_[1]) } ],
);

sub agrees {
    my ($perl, $assert, @operands) = @_;
    my $passed = eval { $assert->(@operands); 1 };
    is !!$passed, !!$perl->(@operands), 'passes exactly when Perl says true';
    like $@, qr/^Assertion failed \(/ unless $passed;
}

for my $op (sort keys %NUMERIC) {
    property "numeric $op" => [ $number, $number ], sub { agrees(@{ $NUMERIC{$op} }, @_) };
}

for my $op (sort keys %STRING) {
    property "string $op" => [ $string, $string ], sub { agrees(@{ $STRING{$op} }, @_) };
}

property 'and, or and xor' => [ fc->falsy, fc->falsy, fc->boolean ], sub {
    my @values = @_;
    agrees(
        sub { ($_[0] or $_[2] and not $_[1]) },
        sub { assert($_[0] or $_[2] and !$_[1]) },
        @values,
    );
    agrees(
        sub { ($_[0] xor $_[2]) },
        sub { assert($_[0] xor $_[2]) },
        @values,
    );
};

done_testing;
