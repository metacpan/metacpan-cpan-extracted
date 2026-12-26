use Test2::V0;
use Test2::Require::Module 'Type::Tiny', '2.000000';

use Scalar::Util qw(refaddr weaken);
use Type::Coercion;
use Type::Tiny;
use Types::Common qw(Enum Int Num Str StrLength);

use kura ();

# Declare the constraint, and return what is stored
my $package = 'TestShared00';
sub store {
    my ($name, $constraint) = @_;

    $package++;
    kura->import_into($package, $name => $constraint);
    return $package->can($name)->();
}

subtest 'A parameterized type, which Type::Tiny caches' => sub {
    my $shared = StrLength[1, 255];
    ref_is $shared, StrLength[1, 255], 'It is the same object';

    is store(Name  => StrLength[1, 255])->name, 'Name';
    is store(Title => StrLength[1, 255])->name, 'Title';

    ok $shared->is_anon, 'The shared type has no name';
};

subtest 'The copy behaves as the original' => sub {
    my $even = Int->where(sub { $_ % 2 == 0 });
    my $Even = store(Even => $even);

    ok $Even->equals($even);
    ok $Even->is_subtype_of(Int);
    ok $Even->check(2);
    ok !$Even->check(1);

    my $Color = store(Color => Enum['red', 'green']);
    isa_ok $Color, 'Type::Tiny::Enum';
    is $Color->values, ['red', 'green'];

    # Nothing but the copy refers to the original
    my $Floor = store(Floor => Int->where(sub { $_ > 0 })->plus_coercions(Num, sub { int $_ }));
    is $Floor->coerce(2.5), 2;
};

subtest 'A recursive type referring to itself weakly' => sub {
    my $nested = do {
        my $self;
        my $type = Type::Tiny->new(
            constraint => sub { !ref $_ || ref $_ eq 'ARRAY' && !grep { !$self->check($_) } @$_ },
        );
        weaken($self = $type);
        store(Nested => $type);
    };

    ok $nested->check([1, [2, []]]);
    ok !$nested->check([1, [{}]]);
};

subtest 'A coercion referring to another type, or to none' => sub {
    for my $args ([], [ type_constraint => Int ]) {
        my $coercion = Type::Coercion->new(@$args, type_coercion_map => [ Str, sub { length $_ } ]);
        my $length   = Type::Tiny->new(parent => Str, coercion => $coercion);
        is $length->coerce('abc'), 3;
        is store(Length => $length)->coerce('abc'), 3;
    }
};

subtest 'The copy has its own coercion' => sub {
    my $positive = Int->where(sub { $_ > 0 })->plus_coercions(Num, sub { int $_ });
    is [ $positive->map(2.5) ], [2];

    my $Positive = store(Positive => $positive);

    is $Positive->coerce(2.5), 2;
    is dies { $Positive->assert_coerce(-2.5) }->type->name, 'Positive';

    $Positive->coercion->i_really_want_to_unfreeze->add_type_coercions(Str, sub { length $_ });
    is $Positive->coerce('abc'), 3;
    is [ $Positive->map('abc') ], [3];
    is $positive->coerce('abc'), 'abc', 'The original is not changed';
    is [ $positive->map('abc') ], ['abc'], 'The original is not changed';
};

subtest 'Type::Tiny and Moo know both the original and the copy' => sub {
    for my $type (Int->where(sub { $_ % 2 == 0 }), Enum['blue', 'green']) {
        my $count = keys %Moo::HandleMoose::TYPE_MAP;
        {
            my ($copy) = kura::create_constraint($type, { name => 'Copy' });
            is $copy->name, 'Copy';
            ref_is $Type::Tiny::ALL_TYPES{ $copy->{uniq} }, $copy;
            ref_is $Moo::HandleMoose::TYPE_MAP{ overload::StrVal($copy) }->(), $copy;
        }
        ref_is $Type::Tiny::ALL_TYPES{ $type->{uniq} }, $type;
        ref_is $Moo::HandleMoose::TYPE_MAP{ overload::StrVal($type) }->(), $type;
        is scalar(keys %Moo::HandleMoose::TYPE_MAP), $count, 'nothing is left when the copy is destroyed';
    }
};

subtest 'What the original has cached is not given to the copy' => sub {
    my $even = Int->where(sub { $_ % 2 == 0 });
    is $even->display_name, '__ANON__';
    is $even->(2), 2;
    unlike $even->validate(1), qr/Even/;
    my $odd = $even->complementary_type;
    is $odd->display_name, '~__ANON__';

    my $Even = store(Even => $even);
    is $Even->display_name, 'Even';
    is $Even->complementary_type->display_name, '~Even';

    my $exception = dies { $Even->(1) };
    is $exception->type->name, 'Even';
    like $Even->validate(1), qr/did not pass type constraint "Even"/;
};

subtest 'A hash reference used twice' => sub {
    {
        package TestShared::Custom;
        our @ISA = ('Type::Tiny');
        $INC{'TestShared/Custom.pm'} = __FILE__;
    }

    my $args = { blessed => 'TestShared::Custom', constraint => sub { length $_ } };

    for my $name (qw(First Second)) {
        my $type = store($name => $args);
        isa_ok $type, 'TestShared::Custom';
        is $type->name, $name;
    }

    is [ sort keys %$args ], [qw(blessed constraint)];
};

subtest 'A code reference is released with its type' => sub {
    my $weak;
    {
        my $captured = [1];
        weaken($weak = $captured);

        my ($type) = kura::create_constraint(sub { @$captured }, { name => 'Temporary' });
        ok $type->check(1);
    }
    is $weak, undef;
};

subtest 'An object of a class with a false name' => sub {
    no strict 'refs';
    local *{'0::check'} = sub { 0 };

    my $object = bless {}, '0';
    is refaddr(store(Zero => $object)), refaddr($object);
};

done_testing;
