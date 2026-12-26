use Test2::V0;
use Test2::Require::Module 'Test2::Tools::FastCheck';
use Test2::Require::Module 'Type::Tiny', '2.000000';

use v5.36;

use Test2::Tools::FastCheck;
use Type::Tiny;
use Types::Common qw(Int IntRange);

use kura ();

my $package = 'TestTypeTiny00';

# Each one makes a constraint accepting the integers from 0 to the maximum
my %DECLARATION = (
    'code reference' => sub ($max) { sub { Int->check($_[0]) && $_[0] >= 0 && $_[0] <= $max } },
    'hash reference' => sub ($max) { { parent => Int, constraint => sub { $_ >= 0 && $_ <= $max } } },
    'anonymous type' => sub ($max) { Int->where(sub { $_ >= 0 && $_ <= $max }) },
    'cached type'    => sub ($max) { IntRange[0, $max] },
);

my $value = fc->oneof(
    fc->integer(min => -3, max => 12),
    fc->constant_from(undef, '', '0 but true', '1.5'),
    fc->string,
    fc->array(fc->integer),
);

property 'every kind of declaration accepts the same values' => [ $value, fc->nat(9) ], sub ($value, $max) {
    $package++;
    my $expected = Int->check($value) && $value >= 0 && $value <= $max;

    for my $kind (sort keys %DECLARATION) {
        my $name = 'Item' . $kind =~ s/\W//gr;
        kura->import_into($package, $name => $DECLARATION{$kind}->($max));

        my $type = $package->can($name)->();
        is $type->name, $name, "$kind: name";
        is !!$type->check($value), !!$expected, "$kind: check";
    }
};

property 'a constraint can be declared under many names' => [
    fc->constant_from(sort keys %DECLARATION),
    fc->nat(9),
    fc->unique_array(fc->nat, min_length => 1),
    fc->boolean,
], sub ($kind, $max, $numbers, $read_before) {
    $package++;
    my $constraint = $DECLARATION{$kind}->($max);
    $constraint->display_name if $read_before && $constraint isa Type::Tiny;

    my @names = map { "Item$_" } @$numbers;
    kura->import_into($package, $_ => $constraint) for @names;

    is [ map { $package->can($_)->()->name } @names ], \@names;
    is $package->can($_)->()->display_name, $_ for $kind eq 'cached type' ? () : @names;
};

done_testing;
